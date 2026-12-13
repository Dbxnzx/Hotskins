#!/usr/bin/env python3
"""Generate the exact image set Apple Wallet reads for a card skin.

Mirrors AirCard-iOS's ImageEngine.prepareAllCardSkins (Models.swift:309-341):
aspect-fill crop, never stretch, and the same 11 filenames under the same
resolutions. Nothing here touches a device; it only writes files.

    python3 make_skins.py photo.jpg --out skins_visa
    python3 make_skins.py photo.jpg --out skins_visa --card-id 6A1B...=
    python3 make_skins.py --verify skins_visa

Then copy the contents of the output folder into the card's
/private/var/mobile/Library/Passes/Cards/<card-id>.pkpass/ replacing the
existing files, and invalidate the cache (see APPLY.md).
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageOps

# Wallet renders the Apple Pay card from cardBackgroundCombined; the other names
# are what different pass types (transit, store, event) ask for instead, and
# AirCard writes all of them from one image so any card gets covered.
RASTER_BASES = ("cardBackgroundCombined", "diffuse", "background", "strip")
PDF_BASES = ("cardBackgroundCombined", "background", "strip")

# Exact pixel sizes. @3x is 1536x969 for the 6.1"/6.3"/6.9" grid; @2x is the
# same aspect at 1024x646.
SCALES = {"@3x": (1536, 969), "@2x": (1024, 646)}


def aspect_fill(img: Image.Image, size: tuple[int, int]) -> Image.Image:
    """Scale up to cover `size`, then centre-crop the overflow.

    Same arithmetic as AirCard's resizeImage (scale = max(w/iw, h/ih)), which
    fills the target rect and lets the renderer clip the rest.
    """
    width, height = size
    if img.width <= 0 or img.height <= 0:
        raise ValueError("image has no pixels")
    scale = max(width / img.width, height / img.height)
    new_w = max(1, round(img.width * scale))
    new_h = max(1, round(img.height * scale))
    scaled = img.resize((new_w, new_h), Image.LANCZOS)
    left = (new_w - width) // 2
    top = (new_h - height) // 2
    return scaled.crop((left, top, left + width, top + height))


def load_source(path: Path) -> Image.Image:
    img = Image.open(path)
    img = ImageOps.exif_transpose(img)  # honour camera orientation
    return img.convert("RGBA")


def build(photo: Path, out_dir: Path) -> list[Path]:
    src = load_source(photo)
    out_dir.mkdir(parents=True, exist_ok=True)
    written: list[Path] = []

    for suffix, size in SCALES.items():
        raster = aspect_fill(src, size)
        for base in RASTER_BASES:
            target = out_dir / f"{base}{suffix}.png"
            raster.save(target, "PNG", optimize=True)
            written.append(target)

    # Transit passes (Suica, PASMO, ICOCA) prefer the vector variant. One page,
    # 1536x969 pt, image drawn full bleed; saved at 72 dpi so the page size in
    # points matches the pixel grid Wallet lays out against.
    pdf_source = aspect_fill(src, SCALES["@3x"]).convert("RGB")
    for base in PDF_BASES:
        target = out_dir / f"{base}.pdf"
        pdf_source.save(target, "PDF", resolution=72.0)
        written.append(target)

    return written


def verify(out_dir: Path) -> int:
    """Check every expected file exists and has the exact dimensions."""
    problems = 0
    for suffix, size in SCALES.items():
        for base in RASTER_BASES:
            path = out_dir / f"{base}{suffix}.png"
            if not path.exists():
                print(f"MISSING  {path.name}")
                problems += 1
                continue
            with Image.open(path) as img:
                ok = img.size == size
                print(f"{'ok      ' if ok else 'BAD SIZE'} {path.name:<34} {img.size[0]}x{img.size[1]}")
                if not ok:
                    problems += 1
    for base in PDF_BASES:
        path = out_dir / f"{base}.pdf"
        if path.exists() and path.stat().st_size > 1000:
            print(f"ok       {path.name:<34} {path.stat().st_size} bytes")
        else:
            print(f"MISSING  {path.name}")
            problems += 1
    return problems


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Build Apple Wallet card skin files from one image.")
    ap.add_argument("photo", nargs="?", type=Path, help="source image (jpeg/png/heic via Pillow)")
    ap.add_argument("--out", "-o", type=Path, default=Path("skins"), help="output folder (default: ./skins)")
    ap.add_argument("--card-id", help="the .pkpass folder name, for the printed instructions only")
    ap.add_argument("--verify", type=Path, metavar="DIR", help="check an existing skin folder instead of generating")
    args = ap.parse_args(argv)

    if args.verify:
        problems = verify(args.verify)
        print(f"\n{'all files present and sized correctly' if not problems else f'{problems} problem(s)'}")
        return 1 if problems else 0

    if not args.photo:
        ap.error("a source photo is required (or use --verify DIR)")
    if not args.photo.exists():
        ap.error(f"no such file: {args.photo}")

    written = build(args.photo, args.out)
    print(f"wrote {len(written)} files to {args.out}/")
    for path in written:
        print(f"  {path.name:<34} {path.stat().st_size:>8} bytes")

    card = args.card_id or "<card-id>"
    print(
        "\nNext (on the device, in WQ Files):\n"
        f"  1. /private/var/mobile/Library/Passes/Cards/{card}.pkpass/  <- replace these files\n"
        f"  2. /private/var/mobile/Library/Passes/Cards/{card}.cache/   <- replace FrontFace, Preview, PlaceHolder\n"
        f"  3. /private/var/mobile/Library/Passes/Cards/{card}.pkcache/ <- same three, if the folder exists\n"
        "  4. close Wallet from the app switcher and open it again\n"
        "See APPLY.md for the exact taps."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
