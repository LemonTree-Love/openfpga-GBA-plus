#!/usr/bin/env python3
"""
Package the PLUS build for the SD card.

Takes the bitstream from a CI build (the package zip, the artifact zip that contains it, or a
bitstream.rbf_r) and writes an SD-card staging tree:

  Cores/custom.GBAPlus/        core definition: mincer_ray JSONs + aspect menu + Audio Smoothing
                               + scaler sharpness 3 (video.json defaults)
  (optional) Cores/custom.PAL1/  the Chinese Paladin entry (instance JSON chooser, shared save),
                                 rebuilt on the PLUS bitstream with 7x9 Pixel Fill as its default shape

Usage: package_plus.py <ci_zip_or_rbf_r> <out_dir> [--pal1 <old custom.PAL1 dir>] [--version V]
"""
import argparse
import copy
import io
import json
import os
import shutil
import time
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC_PKG = os.path.join(REPO, "pkg", "Cores", "mincer_ray.GBA")

ASPECT = {
    "name": "Aspect Ratio", "id": 35, "type": "list", "enabled": True, "address": "0x94",
    "persist": True, "writeonly": True, "defaultval": 0,
    "options": [
        {"name": "3:2 Native", "value": 0},
        {"name": "5:4 DOS", "value": 1},
        {"name": "4:3", "value": 2},
        {"name": "Fill / TV 16:9", "value": 3},
        {"name": "7x9 Pixel Fill", "value": 4},
    ],
}
PIXEL_FILL = 4
SMOOTH = {
    "name": "Audio Smoothing", "id": 40, "type": "list", "enabled": True, "address": "0x98",
    "persist": True, "writeonly": True, "defaultval": 0,
    "options": [
        {"name": "Off", "value": 0},
        {"name": "Light 11kHz", "value": 1},
        {"name": "Medium 8kHz", "value": 2},
        {"name": "Strong 6kHz", "value": 3},
    ],
}
# scaler slot order must match the aspect values above (video_adapter sends the slot number):
# (width, height, aspect_w, aspect_h, dock_aspect_w, dock_aspect_h)
# Slot 4 is the 7x9 pixel fill: video_adapter drops 6 columns at each side (228x160) and
# 133:120 makes the Pocket's 1600x1440 screen show it at exactly 7x and 9x (1596x1440).
# Docked there is no integer fit, so the TV gets the DOS pixel shape (228*5/6 : 160 = 19:16).
SCALER_SHAPES = [
    (240, 160, 3, 2, 3, 2),
    (240, 160, 5, 4, 5, 4),
    (240, 160, 4, 3, 4, 3),
    (240, 160, 10, 9, 16, 9),
    (228, 160, 133, 120, 19, 16),
]
# Pocket scaler sharpness when no Display Mode is on: 0 softest .. 3 sharpest (video.json
# "defaults"). 7x9 is an exact integer scale, so the sharpest setting costs nothing there; at
# the other shapes GBA pixels alternate 6/7 screen pixels wide, too fine to see at 615 ppi.
SHARPNESS = 3


def read_bitstream(src):
    if src.endswith(".rbf_r"):
        return open(src, "rb").read()
    z = zipfile.ZipFile(src)
    for n in z.namelist():
        if n.endswith("bitstream.rbf_r"):
            return z.read(n)
    for n in z.namelist():                      # artifact zip wrapping the package zip
        if n.endswith(".zip"):
            inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
            for m in inner.namelist():
                if m.endswith("bitstream.rbf_r"):
                    return inner.read(m)
    raise SystemExit("no bitstream.rbf_r in " + src)


def dump(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False)
        f.write("\n")


def video_json():
    v = json.load(open(os.path.join(SRC_PKG, "video.json")))
    base = v["video"]["scaler_modes"][0]
    modes = []
    for w, h, aw, ah, dw, dh in SCALER_SHAPES:
        m = dict(base)
        m.update({"width": w, "height": h, "aspect_w": aw, "aspect_h": ah,
                  "dock_aspect_w": dw, "dock_aspect_h": dh})
        modes.append(m)
    assert len(modes) == len(ASPECT["options"]) <= 8
    v["video"]["scaler_modes"] = modes
    assert "defaults" not in v["video"]
    v["video"]["defaults"] = {"sharpness": SHARPNESS}
    return v


def interact_json(aspect_default=0, smooth_default=0):
    it = json.load(open(os.path.join(SRC_PKG, "interact.json")))
    a = copy.deepcopy(ASPECT)
    a["defaultval"] = aspect_default
    s = copy.deepcopy(SMOOTH)
    s["defaultval"] = smooth_default
    it["interact"]["variables"] += [a, s]
    return it


def build_plus(out, rbf, version):
    d = os.path.join(out, "Cores", "custom.GBAPlus")
    os.makedirs(d, exist_ok=True)
    core = json.load(open(os.path.join(SRC_PKG, "core.json")))
    meta = core["core"]["metadata"]
    base = meta["version"]
    meta.update({
        "shortname": "GBAPlus",
        "author": "custom",
        "description": "mincer_ray GBA %s + aspect menu + Audio Smoothing" % base,
        "version": version or (base + "-plus.1"),
        "date_release": time.strftime("%Y-%m-%d"),
    })
    assert len(meta["description"]) <= 63
    dump(os.path.join(d, "core.json"), core)
    dump(os.path.join(d, "video.json"), video_json())
    dump(os.path.join(d, "interact.json"), interact_json())
    for n in ("data.json", "input.json", "audio.json", "variants.json", "icon.bin"):
        shutil.copy(os.path.join(SRC_PKG, n), os.path.join(d, n))
    with open(os.path.join(SRC_PKG, "info.txt")) as f:
        info = f.read().rstrip()
    with open(os.path.join(d, "info.txt"), "w") as f:
        f.write(info + "\n\nPLUS build (personal): mincer_ray GBA %s plus\n"
                "- Aspect Ratio menu: 3:2, 5:4, 4:3, Fill (TV 16:9),\n"
                "  7x9 Pixel Fill (whole screen at 7x/9x pixels, drops 6 columns per side)\n"
                "- Audio Smoothing: optional 11/8/6 kHz low-pass\n"
                "- Scaler sharpness 3 (sharpest) when no Display Mode is on\n" % base)
    open(os.path.join(d, "bitstream.rbf_r"), "wb").write(rbf)
    return d


def build_pal1(out, rbf, old_pal1, version):
    """Rebuild the Chinese Paladin entry on the PLUS bitstream; keep its data.json (volume chooser)."""
    d = os.path.join(out, "Cores", "custom.PAL1")
    os.makedirs(d, exist_ok=True)
    core = json.load(open(os.path.join(old_pal1, "core.json")))
    meta = core["core"]["metadata"]
    meta["description"] = "Chinese Paladin on GBA PLUS: 7x9 full screen, shared save"
    assert len(meta["description"]) <= 63
    meta["version"] = (version or "1.1.0-plus.1") + "-pal1"
    meta["date_release"] = time.strftime("%Y-%m-%d")
    dump(os.path.join(d, "core.json"), core)
    shutil.copy(os.path.join(old_pal1, "data.json"), os.path.join(d, "data.json"))
    dump(os.path.join(d, "video.json"), video_json())
    dump(os.path.join(d, "interact.json"), interact_json(aspect_default=PIXEL_FILL, smooth_default=0))
    for n in ("input.json", "audio.json", "variants.json", "icon.bin"):
        shutil.copy(os.path.join(old_pal1, n), os.path.join(d, n))
    with open(os.path.join(SRC_PKG, "info.txt")) as f:
        info = f.read().rstrip()
    with open(os.path.join(d, "info.txt"), "w") as f:
        f.write(info + "\n\nPAL1 entry (personal): the GBA PLUS bitstream with its own platform and a\n"
                "volume chooser sharing one save. Default shape 7x9 Pixel Fill (turn Display Mode\n"
                "off to see it), scaler sharpness 3.\n")
    open(os.path.join(d, "bitstream.rbf_r"), "wb").write(rbf)
    return d


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("out")
    ap.add_argument("--pal1")
    ap.add_argument("--version")
    a = ap.parse_args()
    rbf = read_bitstream(a.src)
    print("bitstream", len(rbf), "bytes")
    print("staged", build_plus(a.out, rbf, a.version))
    if a.pal1:
        print("staged", build_pal1(a.out, rbf, a.pal1, a.version))
