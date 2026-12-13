#!/usr/bin/env python3
"""Draw the app icon: a card on a dark field, mint to blue.

Rendered at 4x and downsampled, so the rounded edges and the thin chip lines stay
clean at 1024. iOS masks the corners itself, so the art is full bleed.
"""
from PIL import Image, ImageDraw, ImageFilter

S = 4                     # supersample factor
W = 1024 * S


def radial(size, centre, radius, colour, strength=255):
    """A soft radial glow on its own layer."""
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    steps = 64
    for i in range(steps, 0, -1):
        t = i / steps
        r = radius * t
        alpha = int(strength * (1 - t) ** 2)
        draw.ellipse([centre[0] - r, centre[1] - r, centre[0] + r, centre[1] + r],
                     fill=colour + (alpha,))
    return layer.filter(ImageFilter.GaussianBlur(40 * S))


def vertical_gradient(size, top, bottom):
    grad = Image.new("RGB", (1, size[1]))
    for y in range(size[1]):
        t = y / (size[1] - 1)
        grad.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return grad.resize(size, Image.BILINEAR)


def rounded(size, radius, **kwargs):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1],
                                           radius=radius, fill=255)
    tile = Image.new("RGBA", size, kwargs.get("fill", (255, 255, 255, 255)))
    tile.putalpha(mask)
    return tile


background = vertical_gradient((W, W), (16, 18, 40), (7, 8, 18)).convert("RGBA")
background.alpha_composite(radial((W, W), (int(W * 0.78), int(W * 0.16)), int(W * 0.62),
                                  (92, 220, 200), 150))
background.alpha_composite(radial((W, W), (int(W * 0.16), int(W * 0.9)), int(W * 0.55),
                                  (40, 120, 240), 120))

card_w, card_h = int(W * 0.63), int(W * 0.40)
card = Image.new("RGBA", (card_w, card_h), (0, 0, 0, 0))
body = Image.new("RGB", (card_w, card_h))
for y in range(card_h):
    t = y / (card_h - 1)
    row = tuple(int(a + (b - a) * t) for a, b in zip((120, 245, 225), (52, 150, 245)))
    ImageDraw.Draw(body).line([(0, y), (card_w, y)], fill=row)
card.paste(rounded((card_w, card_h), int(W * 0.045)), (0, 0), rounded((card_w, card_h), int(W * 0.045)))
card.paste(body, (0, 0), rounded((card_w, card_h), int(W * 0.045)).getchannel("A"))

draw = ImageDraw.Draw(card)
# stripe
draw.rectangle([0, int(card_h * 0.30), card_w, int(card_h * 0.44)],
               fill=(255, 255, 255, 46))
# chip
chip_w, chip_h = int(card_w * 0.13), int(card_h * 0.20)
chip_x, chip_y = int(card_w * 0.10), int(card_h * 0.55)
draw.rounded_rectangle([chip_x, chip_y, chip_x + chip_w, chip_y + chip_h],
                       radius=int(chip_w * 0.18), fill=(20, 24, 44, 210))
for i in range(1, 3):
    y = chip_y + chip_h * i // 3
    draw.line([(chip_x, y), (chip_x + chip_w, y)], fill=(90, 110, 150, 200), width=max(2, S))
# two lines standing in for the number
for i in range(2):
    y = int(card_h * (0.82 + i * 0.08))
    draw.rounded_rectangle([int(card_w * 0.36), y, int(card_w * (0.72 - i * 0.18)), y + int(6 * S)],
                           radius=int(3 * S), fill=(255, 255, 255, 150))

card = card.rotate(-13, expand=True, resample=Image.BICUBIC)

shadow = Image.new("RGBA", background.size, (0, 0, 0, 0))
pos = ((W - card.width) // 2, (W - card.height) // 2)
shadow.paste((0, 0, 0, 110), pos, card.getchannel("A"))
background.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(28 * S)))
background.alpha_composite(card, pos)

# a small mint dot, like a notification badge, top-right of the card
dot = Image.new("RGBA", background.size, (0, 0, 0, 0))
d = int(W * 0.055)
cx, cy = int(W * 0.74), int(W * 0.31)
ImageDraw.Draw(dot).ellipse([cx - d // 2, cy - d // 2, cx + d // 2, cy + d // 2],
                            fill=(236, 255, 250, 255))
background.alpha_composite(dot)

master = background.convert("RGB").resize((1024, 1024), Image.LANCZOS)

# Loose PNGs next to the Info.plist keys instead of an asset catalog: actool cannot run
# its simulator agent in every build environment, and CFBundleIcons works without it.
for points, scale in [(20, 2), (20, 3), (29, 2), (29, 3), (40, 2), (40, 3), (60, 2), (60, 3)]:
    side = points * scale
    name = f"Sources/Icon{points}x{points}@{scale}x.png"
    master.resize((side, side), Image.LANCZOS).save(name, "PNG", optimize=True)

master.save("Sources/Icon1024.png", "PNG", optimize=True)
print("icons written")
