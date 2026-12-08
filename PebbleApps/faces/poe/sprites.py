#!/usr/bin/env python3
"""Cuts Poe's sprite sheets out of the Scmpoo bitmaps.

Usage: python3 PebbleApps/faces/poe/sprites.py path/to/Scmpoo

Each source bitmap (101.bmp … 111.bmp) is a strip of sixteen 40×40 frames on a
blue background. Every sheet written here is a grid eight frames wide, with
the blue made transparent; frames are listed in the order main.c indexes them.
Poe faces left in every frame; the face mirrors frames at runtime.
"""
import os
import sys

from PIL import Image

CELL = 40
BLUE = (0, 0, 255)

SHEETS = {
    # Always loaded.
    "poe": [
        "101:0", "101:1",                          # asleep, head tucked
        "101:2", "101:3", "101:4", "101:5",        # walking
        "101:6", "101:7",                          # standing, blinking
        "101:9", "101:10", "101:11",               # turning through the front
        "101:12", "101:13", "101:14",              # turning away, from behind
        "103:2", "103:3", "103:4",                 # sitting: awake, drowsy, eyes shut
        "103:5", "103:6", "103:7",                 # bleating
        "103:14", "103:15",                        # hooves up
        "104:8", "104:9",                          # lying down, blinking
    ],
    # Loaded while their event plays.
    "poe_tumble": ["102:8", "102:9", "102:10", "102:11", "102:12", "102:13", "102:14", "102:15",
                   "102:7", "104:15", "104:0"],
    "poe_roll": ["106:11", "106:12", "106:13", "106:14", "106:15", "107:1", "107:2", "107:3", "107:4"],
    "poe_graze": ["110:8", "110:9", "110:5", "110:6", "110:7", "104:12", "104:13", "107:13"],
    "poe_friend": ["110:10", "110:11", "110:12", "110:13"],
    "poe_fire": [f"109:{i}" for i in range(16)] + ["110:0", "110:1"],
    "poe_ufo": ["110:14", "110:15"] + [f"111:{i}" for i in range(9)],
    "poe_bath": ["110:2", "110:3", "110:4", "111:9", "111:10", "111:11"],
}


def frame(source, ref):
    strip, index = ref.split(":")
    im = Image.open(os.path.join(source, strip + ".bmp")).convert("RGB")
    x = int(index) * CELL
    cell = im.crop((x, 0, x + CELL, CELL)).convert("RGBA")
    cell.putdata([(0, 0, 0, 0) if p[:3] == BLUE else p for p in cell.getdata()])
    return cell


def main():
    source = sys.argv[1]
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "resources")
    for name, refs in SHEETS.items():
        cols = min(8, len(refs))
        sheet = Image.new("RGBA", (cols * CELL, (len(refs) + 7) // 8 * CELL), (0, 0, 0, 0))
        for i, ref in enumerate(refs):
            sheet.paste(frame(source, ref), ((i % 8) * CELL, i // 8 * CELL))
        sheet.save(os.path.join(out, name + ".png"))
        print("wrote", name + ".png", len(refs), "frames")


if __name__ == "__main__":
    main()
