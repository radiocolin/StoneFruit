#!/usr/bin/env python3
"""Generates WatchWidget/TimelineIcons.xcassets from PebbleOS's timeline icon artwork: one
template image per timeline resource id, "timeline-ID", drawn from the tiny (25 px) SVG, or the
small one where there's no tiny. The icons are black lines on white; the dark parts become opaque
and the white transparent, so watchOS can tint them."""
import io
import json
import shutil
import subprocess
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parent.parent
res = root / "PebbleOS/pebble/resources"
out = root / "WatchWidget/TimelineIcons.xcassets"
resource_map = json.loads((res / "normal/base/resource_map.json").read_text())
files = {m["name"]: m["file"] for m in resource_map["media"] if "name" in m and "file" in m}

shutil.rmtree(out, ignore_errors=True)
out.mkdir(parents=True)
(out / "Contents.json").write_text('{"info":{"author":"xcode","version":1}}\n')
count = 0
for entry in resource_map["timeline"]:
    svg = None
    for size in ("tiny", "small"):
        f = files.get(entry["sizes"].get(size, "").removeprefix("RESOURCE_ID_"), "")
        if f.endswith(".svg"):
            svg = res / f
            break
    if not svg:
        continue
    png = subprocess.run(["rsvg-convert", "-w", "75", "-h", "75", "--keep-aspect-ratio", str(svg)],
                         check=True, capture_output=True).stdout
    art = Image.open(io.BytesIO(png)).convert("RGBA")
    paper = Image.new("RGBA", art.size, "white")
    paper.alpha_composite(art)
    alpha = paper.convert("L").point(lambda v: 255 - v)
    icon = Image.new("RGBA", art.size, "white")
    icon.putalpha(alpha)
    folder = out / f"timeline-{entry['id']}.imageset"
    folder.mkdir()
    icon.save(folder / "icon.png")
    (folder / "Contents.json").write_text(json.dumps({
        "images": [{"filename": "icon.png", "idiom": "universal", "scale": "2x"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }) + "\n")
    count += 1
print(f"{count} icons")
