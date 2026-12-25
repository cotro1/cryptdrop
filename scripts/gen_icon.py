"""Generate CryptDrop app icon (PNG + Windows ICO + Android mipmaps)."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
ASSETS.mkdir(exist_ok=True)

S = 512
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
# Rounded teal background
d.rounded_rectangle([16, 16, S - 16, S - 16], radius=110, fill=(15, 118, 110, 255))
d.rounded_rectangle([34, 34, S - 34, S - 34], radius=96, outline=(45, 212, 191, 255), width=8)

# Padlock body
d.rounded_rectangle([156, 246, 356, 392], radius=28, fill=(255, 255, 255, 255))
# Shackle
d.arc([196, 148, 316, 286], start=180, end=360, fill=(255, 255, 255, 255), width=30)
d.line([196, 216, 196, 258], fill=(255, 255, 255, 255), width=30)
d.line([316, 216, 316, 258], fill=(255, 255, 255, 255), width=30)
# Keyhole
d.ellipse([238, 292, 274, 328], fill=(15, 118, 110, 255))
d.rectangle([250, 318, 262, 356], fill=(15, 118, 110, 255))

# Transfer arrows (top-left / bottom-right accents)
d.line([100, 130, 148, 130], fill=(167, 243, 208, 255), width=14)
d.polygon([(160, 130), (136, 112), (136, 148)], fill=(167, 243, 208, 255))
d.line([364, 420, 412, 420], fill=(167, 243, 208, 255), width=14)
d.polygon([(352, 420), (376, 402), (376, 438)], fill=(167, 243, 208, 255))

png = ASSETS / "app_icon.png"
img.save(png)
ico = ASSETS / "app_icon.ico"
img.save(ico, format="ICO", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])

# Android adaptive / legacy launcher icons
res = ROOT / "CryptDrop" / "android" / "app" / "src" / "main" / "res"
sizes = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap xxxhdpi".replace(" ", "-"): 192,
}
for folder, sz in sizes.items():
    p = res / folder
    p.mkdir(parents=True, exist_ok=True)
    img.resize((sz, sz), Image.Resampling.LANCZOS).save(p / "ic_launcher.png")
    # Round icon uses same artwork cropped to circle
    img.resize((sz, sz), Image.Resampling.LANCZOS).save(p / "ic_launcher_round.png")

# Windows runner icon
win_res = ROOT / "CryptDrop" / "windows" / "runner" / "resources"
win_res.mkdir(parents=True, exist_ok=True)
img.save(win_res / "app_icon.ico", format="ICO", sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])

# iOS AppIcon: iOS masks corners itself, so flatten onto an opaque full-bleed teal canvas (App Store rejects alpha)
ios_res = ROOT / "CryptDrop" / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
ios_res.mkdir(parents=True, exist_ok=True)
big = img.resize((1024, 1024), Image.Resampling.LANCZOS)
flat = Image.new("RGB", (1024, 1024), (15, 118, 110))
flat.paste(big, (0, 0), big)
ios_sizes = {
    "Icon-App-20x20@1x.png": 20, "Icon-App-20x20@2x.png": 40, "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29, "Icon-App-29x29@2x.png": 58, "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40, "Icon-App-40x40@2x.png": 80, "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120, "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76, "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}
for name, sz in ios_sizes.items():
    flat.resize((sz, sz), Image.Resampling.LANCZOS).save(ios_res / name, "PNG")

# Linux runner / desktop icon
linux_res = ROOT / "CryptDrop" / "linux" / "runner" / "resources"
linux_res.mkdir(parents=True, exist_ok=True)
img.resize((256, 256), Image.Resampling.LANCZOS).save(linux_res / "app_icon.png")

print("Generated:", png, ico, "-> Android mipmaps, Windows ICO, iOS AppIcon, Linux icon")
