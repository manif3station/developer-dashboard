#!/usr/bin/env python3
"""Draw the collector flow infographic as a PNG.

Usage: draw-collector-flow.py [OUTPUT.png]

The diagram shows how a collector flows: a definition in config, the
runner executing it on its interval, the store keeping the latest
result, and the two places the result shows up - the browser pages and
the shell prompt. Regenerate the PNG by running this script.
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


W, H = 1240, 560
BG = (250, 250, 248)
INK = (30, 34, 40)
BOX = (255, 255, 255)
EDGE = (70, 90, 120)
ACCENT = (30, 100, 160)
SUB = (90, 98, 108)


def main():
    global REG, BOLD
    REG = find_font(REG)
    BOLD = find_font(BOLD)
    OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/collector-flow.png"
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    title = ImageFont.truetype(BOLD, 34)
    head = ImageFont.truetype(BOLD, 21)
    body = ImageFont.truetype(REG, 18)

    d.text((W / 2, 38), "How a collector flows", font=title, fill=INK, anchor="mm")

    def box(x, y, w, h, heading, lines):
        d.rounded_rectangle([x, y, x + w, y + h], radius=14, fill=BOX, outline=EDGE, width=2)
        d.text((x + w / 2, y + 30), heading, font=head, fill=ACCENT, anchor="mm")
        for i, ln in enumerate(lines):
            d.text((x + w / 2, y + 66 + i * 26), ln, font=body, fill=SUB, anchor="mm")

    def arrow(x1, y1, x2, y2):
        d.line([x1, y1, x2, y2], fill=EDGE, width=3)
        d.polygon([(x2, y2), (x2 - 12, y2 - 6), (x2 - 12, y2 + 6)], fill=EDGE)

    bw, bh, by = 330, 130, 110
    box(40, by, bw, bh, "1. You define it", ["A command and an interval,", "saved in config.json."])
    box(455, by, bw, bh, "2. The runner runs it", ["On its interval, in the", "background, no window open."])
    box(870, by, bw, bh, "3. The store keeps it", ["The latest output, its health", "and when it last ran."])
    arrow(370 + 6, by + bh / 2, 455 - 6, by + bh / 2)
    arrow(785 + 6, by + bh / 2, 870 - 6, by + bh / 2)

    # split from the store down to the two readers
    mid_x = 870 + bw / 2
    d.line([mid_x, by + bh, mid_x, 330], fill=EDGE, width=3)
    d.line([290, 330, 1035, 330], fill=EDGE, width=3)
    d.line([290, 330, 290, 372], fill=EDGE, width=3)
    d.polygon([(290, 384), (282, 370), (298, 370)], fill=EDGE)
    d.line([1035, 330, 1035, 372], fill=EDGE, width=3)
    d.polygon([(1035, 384), (1027, 370), (1043, 370)], fill=EDGE)

    box(110, 386, 360, 120, "Browser pages", ["The result shows on your", "saved pages, next to your links."])
    box(855, 386, 360, 120, "Shell prompt", ["The status shows in your", "prompt, every time it draws."])

    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
