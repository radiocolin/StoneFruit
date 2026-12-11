import SwiftUI
import WidgetKit

/// A complication that opens StoneFruit from the watch face: watchOS returns to the clock after a
/// while, and this puts the Pebble one tap away.
@main
struct StoneFruitWidgets: WidgetBundle {
    var body: some Widget {
        LaunchComplication()
        TimelineWidget()
    }
}

struct LaunchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StoneFruitLaunch", provider: Provider()) { _ in
            ComplicationView()
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("StoneFruit")
        .description("Opens PebbleOS.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// Nothing changes over time: one entry, never refreshed.
struct Provider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 8) {
                PebbleGlyph().frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text("StoneFruit").font(.headline).widgetAccentable()
                    Text("PebbleOS").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        case .accessoryInline:
            Label("StoneFruit", systemImage: "applewatch")
        case .accessoryCorner:
            PebbleGlyph()
                .padding(6)
                .widgetLabel("StoneFruit")
        default:
            ZStack {
                AccessoryWidgetBackground()
                PebbleGlyph().padding(9)
            }
        }
    }
}

/// A Pebble's rounded body with a stone fruit on its screen, drawn so that it takes the watch
/// face's tint.
struct PebbleGlyph: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.22)
                    .strokeBorder(lineWidth: max(1.5, w * 0.08))
                Circle()
                    .frame(width: w * 0.46, height: w * 0.46)
                    .offset(y: h * 0.05)
                    .widgetAccentable()
                Capsule()
                    .frame(width: w * 0.08, height: h * 0.16)
                    .offset(y: -h * 0.22)
                    .widgetAccentable()
            }
        }
        .aspectRatio(5.0 / 6.0, contentMode: .fit)
    }
}
