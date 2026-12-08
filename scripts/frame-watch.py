#!/usr/bin/env python3
"""Puts Apple Watch simulator screenshots in a drawn Apple Watch case.

    scripts/frame-watch.py in.png [in2.png ...] -o out_dir
"""
import argparse
import os

from PIL import Image, ImageDraw, ImageFilter

S = 3  # supersampling


def rounded(size, radius, fill):
    im = Image.new("L", size, 0)
    ImageDraw.Draw(im).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius, fill=fill)
    return im


def vertical_gradient(size, top, bottom):
    w, h = size
    im = Image.new("RGBA", size)
    d = ImageDraw.Draw(im)
    for y in range(h):
        t = y / max(h - 1, 1)
        d.line([(0, y), (w, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4)))
    return im


def frame(shot):
    sw, sh = shot.size
    bezel = 22          # black glass around the display
    case = 18           # metal rim
    band = 40           # band stubs above and below
    crown_w = 20
    screen_r = int(sw * 0.2)
    glass_r = screen_r + bezel
    case_r = glass_r + case

    cw, ch = sw + 2 * (bezel + case), sh + 2 * (bezel + case)
    W, H = cw + crown_w + 16, ch + 2 * band
    ox, oy = 8, band  # case origin

    out = Image.new("RGBA", (W * S, H * S), (0, 0, 0, 0))

    def box(x, y, w, h):
        return [int(v * S) for v in (x, y, x + w, y + h)]

    # Band stubs.
    bw = int(cw * 0.78)
    bx = ox + (cw - bw) // 2
    for y0, h in ((0, band + 40), (H - band - 40, band + 40)):
        stub = vertical_gradient((bw * S, h * S), (40, 40, 44, 255), (24, 24, 27, 255))
        out.paste(stub, box(bx, y0, bw, h)[:2], rounded(stub.size, 26 * S, 255))

    # Crown and side button.
    crown_h = int(ch * 0.17)
    cy = oy + int(ch * 0.24)
    crown = vertical_gradient((crown_w * S, crown_h * S), (120, 120, 126, 255), (60, 60, 66, 255))
    d = ImageDraw.Draw(crown)
    for i in range(0, crown_h * S, 3 * S):  # knurling
        d.line([(0, i), (crown_w * S, i)], fill=(40, 40, 44, 255), width=S)
    out.paste(crown, box(ox + cw - 6, cy, 0, 0)[:2], rounded(crown.size, 6 * S, 255))
    btn_h = int(ch * 0.2)
    btn = vertical_gradient((12 * S, btn_h * S), (90, 90, 96, 255), (50, 50, 55, 255))
    out.paste(btn, box(ox + cw - 6, cy + crown_h + int(ch * 0.1), 0, 0)[:2], rounded(btn.size, 5 * S, 255))

    # Case, with a lighter rim catching the light at the top.
    shell = vertical_gradient((cw * S, ch * S), (98, 98, 104, 255), (34, 34, 38, 255))
    out.paste(shell, box(ox, oy, 0, 0)[:2], rounded(shell.size, case_r * S, 255))
    inner = vertical_gradient(((cw - 6) * S, (ch - 6) * S), (58, 58, 63, 255), (26, 26, 29, 255))
    out.paste(inner, box(ox + 3, oy + 3, 0, 0)[:2], rounded(inner.size, (case_r - 3) * S, 255))

    # Glass.
    gw, gh = sw + 2 * bezel, sh + 2 * bezel
    glass = Image.new("RGBA", (gw * S, gh * S), (6, 6, 8, 255))
    out.paste(glass, box(ox + case, oy + case, 0, 0)[:2], rounded(glass.size, glass_r * S, 255))

    # Display.
    big = shot.convert("RGBA").resize((sw * S, sh * S), Image.NEAREST)
    out.paste(big, box(ox + case + bezel, oy + case + bezel, 0, 0)[:2], rounded(big.size, screen_r * S, 255))

    # A soft reflection across the glass.
    sheen = Image.new("RGBA", out.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    gx, gy = (ox + case) * S, (oy + case) * S
    sd.polygon([(gx, gy), (gx + gw * S * 0.55, gy), (gx, gy + gh * S * 0.38)], fill=(255, 255, 255, 14))
    mask = Image.new("L", out.size, 0)
    mask.paste(rounded((gw * S, gh * S), glass_r * S, 255), (gx, gy))
    out = Image.composite(Image.alpha_composite(out, sheen), out, mask)

    out = out.resize((W, H), Image.LANCZOS)

    # Drop shadow.
    shadow = Image.new("RGBA", (W + 40, H + 40), (0, 0, 0, 0))
    a = out.split()[3].point(lambda v: v * 0.35)
    shadow.paste((0, 0, 0, 255), (20, 26), a)
    shadow = shadow.filter(ImageFilter.GaussianBlur(10))
    shadow.alpha_composite(out, (20, 20))
    return shadow


def main():
    p = argparse.ArgumentParser()
    p.add_argument("shots", nargs="+")
    p.add_argument("-o", "--out", required=True)
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    for path in a.shots:
        im = frame(Image.open(path))
        im.save(os.path.join(a.out, os.path.basename(path)), optimize=True)


if __name__ == "__main__":
    main()
