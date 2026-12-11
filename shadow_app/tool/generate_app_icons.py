"""Generate all platform app icons from assets/logo.png (1024x1024 master).

Replaces flutter_launcher_icons for this project (its image/archive
transitive deps currently fail to build). Run from anywhere:

    python tool/generate_app_icons.py

Generates:
  * Android legacy mipmaps (48..192) + adaptive icon (foreground mipmaps,
    background colour resource, anydpi-v26 XML for ic_launcher + round)
  * iOS / macOS AppIcon.appiconset sizes (from each Contents.json)
  * Web icons (192/512 + maskable)
  * Windows .ico (multi-size)
"""

import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MASTER_PATH = ROOT / "assets" / "logo.png"
# Sampled from the logo's dark background corners.
BG_HEX = "#0F1720"

ANDROID_LEGACY = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}
# Adaptive icon canvas is 108dp at every density.
ANDROID_FOREGROUND = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}

ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""

BACKGROUND_XML = f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">{BG_HEX}</color>
</resources>
"""


def save_resized(master: Image.Image, dest: Path, size: int) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    master.resize((size, size), Image.LANCZOS).save(dest)
    print(f"  {dest.relative_to(ROOT)} ({size}x{size})")


def generate_android(master: Image.Image) -> None:
    res = ROOT / "android" / "app" / "src" / "main" / "res"
    print("android legacy:")
    for density, size in ANDROID_LEGACY.items():
        save_resized(master, res / f"mipmap-{density}" / "ic_launcher.png", size)
    print("android adaptive foreground:")
    for density, size in ANDROID_FOREGROUND.items():
        save_resized(
            master, res / f"mipmap-{density}" / "ic_launcher_foreground.png", size
        )
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        (anydpi / name).write_text(ADAPTIVE_XML, encoding="utf-8")
        print(f"  {anydpi.relative_to(ROOT)}/{name}")
    values = res / "values"
    values.mkdir(parents=True, exist_ok=True)
    (values / "ic_launcher_background.xml").write_text(
        BACKGROUND_XML, encoding="utf-8"
    )
    print(f"  {values.relative_to(ROOT)}/ic_launcher_background.xml")


def generate_appiconset(master: Image.Image, appiconset: Path, label: str) -> None:
    contents = json.loads((appiconset / "Contents.json").read_text(encoding="utf-8"))
    print(f"{label}:")
    seen = set()
    for image in contents.get("images", []):
        filename = image["filename"]
        if filename in seen:
            continue
        seen.add(filename)
        size_pt = float(image["size"].split("x")[0])
        scale = float(image["scale"].rstrip("x"))
        px = int(size_pt * scale)
        save_resized(master, appiconset / filename, px)


def generate_web(master: Image.Image) -> None:
    icons = ROOT / "web" / "icons"
    print("web:")
    for name, size in [
        ("Icon-192.png", 192),
        ("Icon-512.png", 512),
        ("Icon-maskable-192.png", 192),
        ("Icon-maskable-512.png", 512),
    ]:
        save_resized(master, icons / name, size)


def generate_windows(master: Image.Image) -> None:
    dest = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    sizes = [(16, 16), (20, 20), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    master.save(dest, format="ICO", sizes=sizes)
    print(f"windows: {dest.relative_to(ROOT)} sizes={[s[0] for s in sizes]}")


def main() -> None:
    master = Image.open(MASTER_PATH).convert("RGB")
    if master.size != (1024, 1024):
        master = master.resize((1024, 1024), Image.LANCZOS)
    generate_android(master)
    generate_appiconset(
        master,
        ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset",
        "ios",
    )
    generate_appiconset(
        master,
        ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset",
        "macos",
    )
    generate_web(master)
    generate_windows(master)
    print("done")


if __name__ == "__main__":
    main()
