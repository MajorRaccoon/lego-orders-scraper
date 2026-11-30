"""Draws the simple original app icons (a LEGO-style brick on a rounded tile). Not any LEGO(R) logo.
Needs Pillow.

    python make_icon.py                      # icon.png: red 3x2 brick (LEGO Order Scraper)
    python make_icon.py --mail               # icon-mail.png: blue 2x2 brick (LEGO Mail Orders)

The Mac build scripts turn these into .icns; the Windows build into .ico."""
import sys
from PIL import Image, ImageDraw

STYLES = {
    # name: (studs per row, body, top highlight, stud side, shadow)
    "red": (3, (214, 36, 36), (232, 70, 70), (176, 24, 24), (120, 20, 20)),
    "blue": (2, (30, 98, 200), (66, 134, 230), (20, 72, 160), (14, 44, 110)),
}


def draw(style, size=1024, opaque=False):
    studs, body, top, side, shadow = STYLES[style]
    S = size
    k = S / 1024
    img = Image.new("RGBA", (S, S), (250, 244, 232, 255) if opaque else (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if not opaque:
        d.rounded_rectangle((40 * k, 40 * k, S - 40 * k, S - 40 * k), radius=210 * k, fill=(250, 244, 232, 255))
    pitch = 171
    half = studs * pitch / 2
    bx0, bx1, by0, by1 = 512 - half, 512 + half, 430, 780
    R = lambda *v: tuple(x * k for x in v)
    d.rounded_rectangle(R(bx0 + 14, by0 + 22, bx1 + 14, by1 + 22), radius=36 * k, fill=shadow + (255,))
    d.rounded_rectangle(R(bx0, by0, bx1, by1), radius=36 * k, fill=body + (255,))
    # studs: cylinders rising from the top face (back row first, then front row)
    for cy_top, cy_base in ((330, 400), (395, 470)):
        for i in range(studs):
            cx = bx0 + pitch / 2 + i * pitch
            d.rectangle(R(cx - 62, cy_top, cx + 62, cy_base), fill=side + (255,))
            d.ellipse(R(cx - 62, cy_base - 30, cx + 62, cy_base + 30), fill=side + (255,))
            d.ellipse(R(cx - 62, cy_top - 30, cx + 62, cy_top + 30), fill=top + (255,))
    d.rounded_rectangle(R(bx0, by0 + 40, bx1, by1), radius=36 * k, fill=body + (255,))  # body over stud bases
    d.rounded_rectangle(R(bx0, by0 + 30, bx1, by0 + 82), radius=30 * k, fill=top + (255,))
    return img


if __name__ == "__main__":
    if "--mail" in sys.argv:
        draw("blue").save("icon-mail.png"); print("wrote icon-mail.png")
    else:
        draw("red").save("icon.png"); print("wrote icon.png")
