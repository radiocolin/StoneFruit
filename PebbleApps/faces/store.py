#!/usr/bin/env python3
"""Builds watchfaces for the Pebble appstore, with the official Pebble SDK.

Makes a standard SDK project for each face in <face>/build/store, from the
same sources build.py uses, and runs `pebble build` there. These builds define
FACE_STORE, which drops the margins the Apple Watch's screen needs. The .pbw
goes to store/<face>, with the face's description and screenshots.

    PebbleApps/faces/store.py [face ...]
"""
import json
import os
import shutil
import subprocess
import sys

from build import FACES, HERE, package

# What's ready for the store.
VERSION = "1.0.3"
STORE = ["solar", "luna", "lido", "almanac"]

WSCRIPT = """top = '.'
out = 'build'


def options(ctx):
    ctx.load('pebble_sdk')


def configure(ctx):
    ctx.load('pebble_sdk')


def build(ctx):
    ctx.load('pebble_sdk')
    binaries = []
    cached_env = ctx.env
    for platform in ctx.env.TARGET_PLATFORMS:
        ctx.env = ctx.all_envs[platform]
        ctx.env.append_value('DEFINES', %(defines)r)
        ctx.set_group(ctx.env.PLATFORM_NAME)
        app_elf = '{}/pebble-app.elf'.format(ctx.env.BUILD_DIR)
        ctx.pbl_build(source=ctx.path.ant_glob('src/c/**/*.c'), target=app_elf, bin_type='app')
        binaries.append({'platform': platform, 'app_elf': app_elf})
    ctx.env = cached_env
    ctx.set_group('bundle')
    ctx.pbl_bundle(binaries=binaries, js=ctx.path.ant_glob('src/pkjs/**/*.js'),
                   js_entry_file='src/pkjs/index.js')
"""


def read(*path):
    with open(os.path.join(HERE, *path)) as f:
        return f.read()


def build(directory, name, uuid):
    out = os.path.join(HERE, directory, "build", "store")
    for part in ("src", "resources"):
        shutil.rmtree(os.path.join(out, part), ignore_errors=True)
    os.makedirs(os.path.join(out, "src", "pkjs"))
    shutil.copytree(os.path.join(HERE, directory, "src", "c"), os.path.join(out, "src", "c"))
    for file in ("face.c", "face.h", "astro.c", "astro.h", "health.h"):
        shutil.copy(os.path.join(HERE, "common", file), os.path.join(out, "src", "c"))
    with open(os.path.join(out, "src", "pkjs", "index.js"), "w") as f:
        f.write("var FACE_STORE = true;\n" + read(directory, "src", "pkjs", "face.js") + "\n" + read("common", "face.js"))
    info = package(directory, name, uuid)
    info["version"] = VERSION
    info["pebble"]["enableMultiJS"] = True
    info["pebble"]["messageKeys"] = info["pebble"]["messageKeys"] + ["ShowBattery"]
    with open(os.path.join(out, "package.json"), "w") as f:
        json.dump(info, f, indent=2, ensure_ascii=False)
    defines = ["FACE_STORE", "FACE_SHIFT=" + os.environ.get("FACE_SHIFT", "0")]
    if os.environ.get("FACE_TIMING"):  # logs how long each drawing takes
        defines.append("FACE_TIMING")
    with open(os.path.join(out, "wscript"), "w") as f:
        f.write(WSCRIPT % {"defines": defines})
    result = subprocess.run(["pebble", "build"], cwd=out, capture_output=True, text=True)
    if result.returncode or "-v" in sys.argv:
        print(result.stdout + result.stderr)
    if result.returncode:
        sys.exit(directory + " didn't build")
    listing = os.path.join(HERE, "store", directory)
    os.makedirs(listing, exist_ok=True)
    file = os.path.join(listing, name + ".pbw")
    shutil.copy(os.path.join(out, "build", "store.pbw"), file)
    print("built", file)


if __name__ == "__main__":
    wanted = [a for a in sys.argv[1:] if not a.startswith("-")] or STORE
    for face in FACES:
        if face[0] in wanted:
            build(*face)
