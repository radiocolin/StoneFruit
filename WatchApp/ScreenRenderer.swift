import SpriteKit
import SwiftUI
import WatchKit

/// Draws the Pebble's framebuffer on the GPU with a fragment shader (watchOS has no Metal or
/// SwiftUI shaders for apps, but SpriteKit's SKShader compiles to Metal):
///
/// - Sharp bilinear: flat inside each Pebble pixel and blended across one device pixel at its
///   edges, so every Pebble pixel comes out the same width at the watch's non-integer scale,
///   with neither the uneven columns of nearest-neighbour scaling nor the blur of bilinear.
/// - Pebble LCD: a faint grid between pixels and the colour response of the reflective panel,
///   whose white is paper rather than light.
/// - Dimming: whites come down when the watch reduces its luminance (Always On).
///
/// The view renders only when the frame or the settings change, then pauses: no GPU work
/// while the Pebble's screen is still.
final class ScreenScene: SKScene {
    private let sprite = SKSpriteNode()
    private let screenShader = SKShader(source: ScreenScene.source, uniforms: [
        SKUniform(name: "u_src", vectorFloat2: .zero),
        SKUniform(name: "u_scale", vectorFloat2: .zero),
        SKUniform(name: "u_lcd", float: 0),
        SKUniform(name: "u_dim", float: 0),
    ])

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .black
        anchorPoint = .zero
        sprite.anchorPoint = .zero
        sprite.shader = screenShader
        addChild(sprite)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: CGImage, pointSize: CGSize, lcd: Bool, dim: Float) {
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .nearest
        sprite.texture = texture
        sprite.size = pointSize
        let src = vector_float2(Float(image.width), Float(image.height))
        let deviceScale = Float(WKInterfaceDevice.current().screenScale)
        screenShader.uniformNamed("u_src")?.vectorFloat2Value = src
        screenShader.uniformNamed("u_scale")?.vectorFloat2Value =
            vector_float2(Float(pointSize.width) * deviceScale, Float(pointSize.height) * deviceScale) / src
        screenShader.uniformNamed("u_lcd")?.floatValue = lcd ? 1 : 0
        screenShader.uniformNamed("u_dim")?.floatValue = dim
    }

    private static let source = """
    // SpriteKit only exposes uniforms and u_texture in main(): a macro rather than a function.
    #define TEXEL(i) texture2D(u_texture, (clamp((i), vec2(0.0), u_src - 1.0) + 0.5) / u_src)

    void main() {
        vec2 s = v_tex_coord * u_src;               // position in Pebble pixels
        vec2 base = floor(s);
        vec2 cd = fract(s) - 0.5;
        vec2 region = 0.5 - 0.5 / u_scale;          // u_scale: device pixels per Pebble pixel
        vec2 f = (cd - clamp(cd, -region, region)) * u_scale + 0.5;
        vec2 p = base + f - 0.5;
        vec2 i0 = floor(p);
        vec2 w = p - i0;
        vec4 color = mix(mix(TEXEL(i0), TEXEL(i0 + vec2(1.0, 0.0)), w.x),
                         mix(TEXEL(i0 + vec2(0.0, 1.0)), TEXEL(i0 + vec2(1.0, 1.0)), w.x), w.y);

        float luma = dot(color.rgb, vec3(0.299, 0.587, 0.114));
        if (u_lcd > 0.0) {
            vec3 rgb = mix(vec3(luma), color.rgb, 0.9);
            rgb *= mix(vec3(1.0), vec3(0.97, 0.95, 0.88), luma);
            vec2 cell = fract(s);
            vec2 edge = min(cell, 1.0 - cell) * u_scale;
            float line = 1.0 - smoothstep(0.0, 0.4, min(edge.x, edge.y));
            color.rgb = rgb * (1.0 - 0.1 * line);
        }
        if (u_dim > 0.0) {
            color.rgb *= (1.0 - u_dim) * (1.0 - 0.35 * luma * u_dim);
        }
        gl_FragColor = vec4(color.rgb, 1.0);
    }
    """
}

/// The Pebble's screen through ScreenScene.
struct ShadedScreen: View {
    let frame: CGImage
    let size: CGSize
    let lcd: Bool
    let dim: Float
    @State private var scene = ScreenScene(size: CGSize(width: 200, height: 228))
    @State private var paused = false
    @State private var renderID = 0

    var body: some View {
        SpriteView(scene: scene, isPaused: paused, preferredFramesPerSecond: 60)
            .frame(width: size.width, height: size.height)
            .onAppear { redraw() }
            .onChange(of: frame) { _, _ in redraw() }
            .onChange(of: size) { _, _ in redraw() }
            .onChange(of: lcd) { _, _ in redraw() }
            .onChange(of: dim) { _, _ in redraw() }
    }

    private func redraw() {
        scene.size = size
        scene.show(frame, pointSize: size, lcd: lcd, dim: dim)
        // Render a couple of frames, then pause until the next change.
        renderID += 1
        let id = renderID
        paused = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if id == renderID { paused = true }
        }
    }
}
