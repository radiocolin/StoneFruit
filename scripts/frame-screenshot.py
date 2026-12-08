#!/usr/bin/env python3
"""Puts simulator screenshots inside one of Apple's product bezels.

The bezels come from https://developer.apple.com/design/resources/ under Apple's Design
Resources license, so they aren't in this repository. The screenshot is placed in the
bezel's transparent screen opening and clipped to its shape.

    scripts/frame-screenshot.py --bezel "Apple Watch S11 - 46mm ... .png" shot.png ... -o out_dir
"""
import argparse
import os

from PIL import Image, ImageDraw


def screen_mask(bezel):
    """The bezel's screen opening: the transparent area around its centre."""
    alpha = bezel.split()[3]
    marker = alpha.point(lambda v: 0 if v < 128 else 255).convert("L")
    w, h = bezel.size
    ImageDraw.floodfill(marker, (w // 2, h // 2), 128)
    return marker.point(lambda v: 255 if v == 128 else 0)


def frame(shot, bezel, mask):
    box = mask.getbbox()
    sw, sh = box[2] - box[0], box[3] - box[1]
    shot = shot.convert("RGBA")
    if shot.width == sw:
        # Phones: the opening is cut short at the Dynamic Island, so centre vertically.
        top = (bezel.height - shot.height) // 2
    else:
        shot = shot.resize((sw, int(shot.height * sw / shot.width)), Image.LANCZOS)
        top = box[1]
    screen = Image.new("RGBA", bezel.size, (0, 0, 0, 0))
    screen.paste(shot, (box[0], top))
    # Clip to the opening, grown by a pixel so no seam shows under the bezel's edge.
    grown = mask.resize(bezel.size)
    out = Image.new("RGBA", bezel.size, (0, 0, 0, 0))
    out.paste(screen, (0, 0), grown)
    out.alpha_composite(bezel)
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--bezel", required=True)
    p.add_argument("--width", type=int, help="scale the result to this width")
    p.add_argument("shots", nargs="+")
    p.add_argument("-o", "--out", required=True)
    a = p.parse_args()
    bezel = Image.open(a.bezel).convert("RGBA")
    mask = screen_mask(bezel)
    os.makedirs(a.out, exist_ok=True)
    for path in a.shots:
        im = frame(Image.open(path), bezel, mask)
        if a.width:
            im = im.resize((a.width, int(im.height * a.width / im.width)), Image.LANCZOS)
        im.save(os.path.join(a.out, os.path.basename(path)), optimize=True)


if __name__ == "__main__":
    main()
