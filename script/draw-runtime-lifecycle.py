#!/usr/bin/env python3
"""Draw the runtime lifecycle diagram for Guide::Runtime.

    python3 script/draw-runtime-lifecycle.py [output.png]

Four states in a row with the commands that move between them:
stopped, starting, running, stopping. d2 serve starts the web app,
d2 restart cycles it, d2 stop ends it, and the supervisor restarts a
worker that dies while the app is running.
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

REG = "DejaVuSans.ttf"
BOLD = "DejaVuSans-Bold.ttf"

FONT_DIRS = [
    "/usr/share/fonts/truetype/dejavu",
    "/usr/share/fonts/dejavu",
    "/usr/share/fonts/dejavu-sans-fonts",
    "/usr/local/share/fonts",
    "/Library/Fonts",
    os.path.expanduser("~/Library/Fonts"),
    "/opt/local/share/fonts/dejavu",
    "/Applications/LibreOffice.app/Contents/Resources/fonts/truetype",
    "C:\\Windows\\Fonts",
]

def find_font(filename):
    tried = []
    override = os.environ.get("D2_FONT_DIR")
    dirs = ([override] if override else []) + FONT_DIRS
    for directory in dirs:
        path = os.path.join(directory, filename)
        tried.append(path)
        if os.path.exists(path):
            return path
    raise SystemExit(
        "no usable font found for " + filename + "; tried: "
        + ", ".join(tried)
        + ". Set D2_FONT_DIR to a directory holding the DejaVu fonts.")

W, H = 1240, 400
def main():
    global REG, BOLD
    REG = find_font(REG)
    BOLD = find_font(BOLD)
    OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/runtime-lifecycle.png"
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(BOLD, 34)
    f_box = ImageFont.truetype(BOLD, 27)
    f_small = ImageFont.truetype(REG, 22)
    d.text((40, 26), "The runtime lifecycle", font=f_title, fill="#111111")

    boxes = [
        ("Stopped", "nothing runs"),
        ("Starting", "config loads,\nworkers spawn"),
        ("Running", "pages, collectors\nand prompt live"),
        ("Stopping", "workers drain,\nports close"),
    ]
    bw, bh, gap, y0 = 265, 130, 30, 110
    x = 40
    for i, (name, sub) in enumerate(boxes):
        d.rounded_rectangle([x, y0, x + bw, y0 + bh], radius=14, fill="#eef3fb",
                            outline="#33527a", width=3)
        tw = d.textlength(name, font=f_box)
        d.text((x + (bw - tw) / 2, y0 + 16), name, font=f_box, fill="#16324f")
        for j, line in enumerate(sub.split("\n")):
            lw = d.textlength(line, font=f_small)
            d.text((x + (bw - lw) / 2, y0 + 58 + j * 27), line, font=f_small, fill="#444444")
        if i < 3:
            ax = x + bw + 4
            d.line([ax, y0 + bh / 2, ax + gap - 8, y0 + bh / 2], fill="#33527a", width=4)
            d.polygon([(ax + gap - 8, y0 + bh / 2 - 8), (ax + gap - 8, y0 + bh / 2 + 8),
                       (ax + gap + 2, y0 + bh / 2)], fill="#33527a")
        x += bw + gap

    labels = [("d2 serve", 40 + bw + gap / 2 - 40, y0 - 34),
              ("ready", 40 + 2 * (bw + gap) + gap / 2 - 22, y0 - 34),
              ("d2 stop", 40 + 3 * (bw + gap) + gap / 2 - 36, y0 - 34)]
    for text, lx, ly in labels:
        d.text((lx, ly), text, font=f_small, fill="#33527a")
    note = "While Running, the supervisor watches every worker and restarts one that dies."
    nw = d.textlength(note, font=f_small)
    d.text(((W - nw) / 2, y0 + bh + 36), note, font=f_small, fill="#444444")
    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
