#!/usr/bin/env python3
"""Draw the Docker compose layering diagram for Guide::Docker.

    python3 script/draw-docker-compose.py [output.png]

The base stack plus the optional overlays: develop.yml opts the
project into the development overlay, disabled.yml markers take
single services out.
"""
import sys
from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/docker-compose.png"
REG = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
W, H = 1240, 430
def main():
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(BOLD, 34)
    f_box = ImageFont.truetype(BOLD, 25)
    f_small = ImageFont.truetype(REG, 21)
    d.text((40, 26), "How the compose stack is assembled", font=f_title, fill="#111111")

    boxes = [
        ("Base stack", "compose.yml in the\nservice folder"),
        ("Development overlay", "loads only when\ndevelop.yml is present"),
        ("Disabled markers", "disabled.yml takes one\nservice out"),
        ("Running services", "what docker compose\nactually starts"),
    ]
    bw, bh, gap, y0 = 265, 130, 30, 120
    x = 40
    for i, (name, sub) in enumerate(boxes):
        d.rounded_rectangle([x, y0, x + bw, y0 + bh], radius=14, fill="#eef3fb",
                            outline="#33527a", width=3)
        tw = d.textlength(name, font=f_box)
        d.text((x + (bw - tw) / 2, y0 + 16), name, font=f_box, fill="#16324f")
        for j, line in enumerate(sub.split("\n")):
            lw = d.textlength(line, font=f_small)
            d.text((x + (bw - lw) / 2, y0 + 62 + j * 26), line, font=f_small, fill="#444444")
        if i < 3:
            ax = x + bw + 4
            d.line([ax, y0 + bh / 2, ax + gap - 8, y0 + bh / 2], fill="#33527a", width=4)
            d.polygon([(ax + gap - 8, y0 + bh / 2 - 8), (ax + gap - 8, y0 + bh / 2 + 8),
                       (ax + gap + 2, y0 + bh / 2)], fill="#33527a")
        x += bw + gap
    note = "d2 docker list shows the marker state of every service before anything starts."
    nw = d.textlength(note, font=f_small)
    d.text(((W - nw) / 2, y0 + bh + 40), note, font=f_small, fill="#444444")
    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
