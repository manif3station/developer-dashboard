#!/usr/bin/env python3
"""Draw the layered env files diagram for Guide::EnvFiles.

    python3 script/draw-env-layers.py [output.png]

Env files layer from the home runtime down to the deepest project
folder; the deeper layer wins where both set the same name.
"""
import sys
from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/env-layers.png"
REG = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
W, H = 900, 520
def main():
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(BOLD, 32)
    f_box = ImageFont.truetype(BOLD, 25)
    f_small = ImageFont.truetype(REG, 21)
    d.text((40, 24), "Layered env files: the deeper layer wins", font=f_title, fill="#111111")

    layers = [
        ("Home runtime .env", "your defaults, everywhere"),
        ("Project .env", "this project's settings"),
        ("Subfolder .env", "the folder you are standing in"),
    ]
    bw, bh, x0, y0, step = 620, 104, 140, 96, 128
    for i, (name, sub) in enumerate(layers):
        y = y0 + i * step
        d.rounded_rectangle([x0, y, x0 + bw, y + bh], radius=14, fill="#eef3fb",
                            outline="#33527a", width=3)
        tw = d.textlength(name, font=f_box)
        d.text((x0 + (bw - tw) / 2, y + 14), name, font=f_box, fill="#16324f")
        lw = d.textlength(sub, font=f_small)
        d.text((x0 + (bw - lw) / 2, y + 58), sub, font=f_small, fill="#444444")
        if i < 2:
            ax = x0 + bw / 2
            d.line([ax, y + bh + 4, ax, y + step - 4], fill="#33527a", width=4)
            d.polygon([(ax - 8, y + step - 12), (ax + 8, y + step - 12), (ax, y + step - 2)],
                      fill="#33527a")
    note = "A name set in two layers takes the deeper value; names set once apply as written."
    nw = d.textlength(note, font=f_small)
    d.text(((W - nw) / 2, y0 + 3 * step + 6), note, font=f_small, fill="#444444")
    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
