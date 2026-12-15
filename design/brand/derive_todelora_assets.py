"""Derives the Apple clients' Todelora brand assets from the approved light leaves master (D-046).

Input: heygenda-strategy 04-design/brand/source/todelora-leaves-light-approved.png (1536x1024 RGBA, transparent
background, SHA-256 8acc221cb5927383b4a660302f1b17ea10fc68574ba60819c3eed0c45b2f6888). The glow master is marketing
only and is never used here. The artwork is never redrawn or recoloured: the only operations are a crop to the leaves
(alpha >= 2; outside it the master holds only alpha-1 noise), premultiplied-alpha Lanczos resizing, centring on a
transparent canvas or on a white (#FFFFFF, the master's own canvas and the light surface token) icon tile, and a
rounded-square mask, following heygenda-strategy 04-design/brand/build_brand_assets.py (symbol 90 % fill, macOS icon
grid 824 px tile in 1024 px with corner radius 0.225, ICNS sizes 16-1024; iOS a full-bleed opaque square).

    python3 -I design/brand/derive_todelora_assets.py <master.png> <out dir>   # needs Pillow and NumPy
Writes the files and MANIFEST.json (sha256 of every output); tools/test_brand_assets.py pins the copies in the repo.
"""
from __future__ import annotations

import hashlib
import io
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, __version__ as PIL_VERSION

MASTER_SHA256 = "8acc221cb5927383b4a660302f1b17ea10fc68574ba60819c3eed0c45b2f6888"
TILE_FILL = 0.70   # longer side of the leaves on an app-icon tile, as a share of the tile
WHITE = (255, 255, 255, 255)


def leaves(master: Image.Image) -> Image.Image:
    a = np.array(master)[..., 3]
    ys, xs = np.where(a >= 2)
    crop = master.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))
    # Zero the colour under fully transparent pixels (the master keeps glow colour there, which viewers that ignore
    # alpha show); visible pixels are unchanged.
    arr = np.array(crop)
    arr[arr[..., 3] == 0] = 0
    return Image.fromarray(arr)


def fit(img: Image.Image, size: int, fill: float, background=(0, 0, 0, 0)) -> Image.Image:
    w, h = img.size
    scale = fill * size / max(w, h)
    nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
    canvas = Image.new("RGBA", (size, size), background)
    canvas.alpha_composite(img.resize((nw, nh), Image.LANCZOS), ((size - nw) // 2, (size - nh) // 2))
    return canvas


def rounded_tile(sym: Image.Image, canvas: int, tile: int, radius: float) -> Image.Image:
    big = fit(sym, tile * 4, TILE_FILL, WHITE)
    mask = Image.new("L", big.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, big.size[0] - 1, big.size[1] - 1), radius=round(radius * big.size[0]), fill=255)
    big.putalpha(mask)
    out = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    out.alpha_composite(big.resize((tile, tile), Image.LANCZOS), ((canvas - tile) // 2, (canvas - tile) // 2))
    return out


def png(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    return buf.getvalue()


def build(master_path: Path) -> dict[str, bytes]:
    data = master_path.read_bytes()
    if hashlib.sha256(data).hexdigest() != MASTER_SHA256:
        raise SystemExit(f"{master_path} is not the approved light master")
    sym = leaves(Image.open(io.BytesIO(data)).convert("RGBA"))
    out = {f"symbol/todelora-symbol-{s}.png": png(fit(sym, s, 0.9)) for s in (64, 512, 1024)}
    ios = fit(sym, 1024, TILE_FILL, WHITE).convert("RGB")  # App Store icons are opaque, no alpha
    out["ios/AppIcon-1024.png"] = png(ios)
    mac = rounded_tile(sym, 1024, 824, 0.225)
    out["macos/AppIcon-1024.png"] = png(mac)
    buf = io.BytesIO()
    mac.save(buf, "ICNS", sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    out["macos/AppIcon.icns"] = buf.getvalue()
    return out


def main() -> int:
    master, dest = Path(sys.argv[1]), Path(sys.argv[2])
    files = build(master)
    for rel, blob in files.items():
        (dest / rel).parent.mkdir(parents=True, exist_ok=True)
        (dest / rel).write_bytes(blob)
    manifest = {"master": {"file": "todelora-leaves-light-approved.png", "sha256": MASTER_SHA256},
                "pillow": PIL_VERSION, "numpy": np.__version__,
                "files": {rel: hashlib.sha256(blob).hexdigest() for rel, blob in sorted(files.items())}}
    (dest / "MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
