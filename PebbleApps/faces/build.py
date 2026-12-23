#!/usr/bin/env python3
"""Builds StoneFruit's watchfaces and puts them in the iPhone app.

Each face is a directory here with src/c/main.c and src/pkjs/face.js; what
they share is in common/. This writes each face's package.json and
CMakeLists.txt, builds it with the Pebble SDK in PebbleOS/build/sdk, and
copies the .pbw to PhoneApp/Samples.

    PebbleApps/faces/build.py [face ...]
"""
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
SAMPLES = os.path.join(ROOT, "PhoneApp", "Samples")

# Directory, name, last part of the UUID.
FACES = [
    ("solar", "Solar", "fa0000000001"),
    ("luna", "Luna", "fa0000000002"),
    ("orrery", "Orrery", "fa0000000003"),
    ("planisphere", "Planisphere", "fa0000000004"),
    ("forecast", "Forecast", "fa0000000005"),
    ("gale", "Gale", "fa0000000006"),
    ("almanac", "Almanac", "fa0000000007"),
    ("revolution", "Révolution", "fa0000000008"),
    ("chronometrics", "Chronometrics", "fa0000000009"),
    ("eclipse", "Eclipse", "fa000000000a"),
    ("lido", "Lido", "fa000000000b"),
    ("poe", "Poe", "fa000000000c"),
    ("meridian", "Meridian", "fa000000000d"),
]

MESSAGE_KEYS = [
    "Request", "Temp", "TempLow", "TempHigh", "TempC", "Cond", "Wind", "WindKph", "WindDir",
    "WindUnit", "Humidity", "Precip", "HourlyStart", "HourlyTemp", "HourlyPrecip", "City",
    "Lat", "Lon", "Clock", "ShowDate", "DateFormat", "ShowWeather", "Theme", "Opt1", "Opt2",
    "Opt3", "TideStart", "TideLevels", "ShowSteps", "ShowHeartRate",
]

# Faces that show steps and heart rate, from common/health.h.
HEALTH = {"solar", "forecast", "gale", "almanac", "poe", "meridian"}

# What only one face is sent.
OWN_KEYS = {"meridian": ["Layers", "StepGoal", "BusyStart", "Busy", "CompSlot", "CompText", "CompIcon"]}

# What else a face reads from the iPhone, and why.
OWN_PERMISSIONS = {"meridian": [
    ("Calendar", "To show when you're busy"),
    ("ReadMusic", "To show what's playing as a complication"),
    ("HomeControl", "To show your home as a complication"),
]}

CMAKE = """cmake_minimum_required(VERSION 3.20)
find_package(PebbleSDK REQUIRED HINTS $ENV{PEBBLE_SDK})
project(%s C)
include(../common/face.cmake)
"""


def permissions(directory):
    """What the phone allows the face: it refuses its JavaScript anything these don't name."""
    result = [{"name": "Location", "reason": "To show the sky and the weather where you are", "required": False}]
    with open(os.path.join(HERE, directory, "src", "pkjs", "face.js")) as f:
        if "tides: true" in f.read():
            result.append({"name": "Internet", "parameters": {"domains": ["marine-api.open-meteo.com"]},
                           "reason": "To get the tides", "required": False})
    if directory in HEALTH:
        result.append({"name": "Health", "reason": "To show your steps and heart rate", "required": False})
    for name, reason in OWN_PERMISSIONS.get(directory, []):
        result.append({"name": name, "reason": reason, "required": False})
    return result


def package(directory, name, uuid):
    result = {
        "name": directory,
        "author": "StoneFruit",
        "version": "1.0.0",
        "keywords": ["pebble-app"],
        "private": True,
        "dependencies": {},
        "pebble": {
            "displayName": name,
            "uuid": "5f0e5d3c-7a1b-4e8e-9b0a-" + uuid,
            "sdkVersion": "3",
            "enableMultiJS": False,
            "targetPlatforms": ["emery"],
            "capabilities": ["configurable", "location"],
            "usesPermissions": permissions(directory),
            "watchapp": {"watchface": True},
            "messageKeys": MESSAGE_KEYS + OWN_KEYS.get(directory, []),
            "resources": {"media": []},
        },
    }
    if directory in HEALTH:
        result["pebble"]["capabilities"].append("health")
    if directory == "poe":
        sheets = ["poe", "poe_tumble", "poe_roll", "poe_graze", "poe_friend", "poe_fire", "poe_ufo", "poe_bath"]
        result["pebble"]["resources"]["media"] = [
            {"type": "bitmap", "name": n.upper(), "file": n + ".png", "memoryFormat": "8Bit", "storageFormat": "pbi"}
            for n in sheets]
    return result


def build(directory, name, uuid):
    src = os.path.join(HERE, directory)
    with open(os.path.join(src, "package.json"), "w") as f:
        json.dump(package(directory, name, uuid), f, indent=2, ensure_ascii=False)
        f.write("\n")
    with open(os.path.join(src, "CMakeLists.txt"), "w") as f:
        f.write(CMAKE % directory)
    env = dict(os.environ)
    env["PATH"] = os.path.join(ROOT, ".build", "arm-shim") + os.pathsep + env["PATH"]
    out = os.path.join(src, "build")
    subprocess.run(["cmake", "-G", "Ninja", "-S", src, "-B", out, "-DCMAKE_BUILD_TYPE=Release", "-DFACE_SHIFT=" + os.environ.get("FACE_SHIFT", "0"),
                    "-DPebbleSDK_DIR=" + os.path.join(ROOT, "PebbleOS", "build", "sdk", "cmake")],
                   env=env, check=True, stdout=subprocess.DEVNULL if "-v" not in sys.argv else None)
    result = subprocess.run(["ninja", "-C", out], env=env, capture_output=True, text=True)
    if result.returncode:
        sys.exit(result.stdout + result.stderr)
    file = name.replace("é", "e") + ".pbw"
    shutil.copy(os.path.join(out, directory + ".pbw"), os.path.join(SAMPLES, file))
    print("built", file)


if __name__ == "__main__":
    wanted = [a for a in sys.argv[1:] if not a.startswith("-")]
    for face in FACES:
        if not wanted or face[0] in wanted:
            build(*face)
