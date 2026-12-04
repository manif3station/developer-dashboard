#!/usr/bin/env python3
"""Render a captured terminal session text file as a terminal window PNG.

Usage: render-terminal-image.py SESSION.txt OUTPUT.png [TITLE]

The session file holds real command output, with the commands that
produced it written as lines starting with "$ ". The rendering is a
plain transcription: same text, monospace font, dark window. Anyone
can regenerate the PNG from the session file with this script.
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

FONT = "DejaVuSansMono.ttf"
FONT_B = "DejaVuSansMono-Bold.ttf"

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

SIZE = 17
PAD = 22
BAR = 40
LINE_H = 25

def main():
    if len(sys.argv) < 3:
        print("Usage: render-terminal-image.py SESSION.txt OUTPUT.png [TITLE]",
              file=sys.stderr)
        return 1
    src, out = sys.argv[1], sys.argv[2]
    title = sys.argv[3] if len(sys.argv) > 3 else "d2"
    with open(src, encoding="utf-8") as fh:
        lines = fh.read().split("\n")
    while lines and lines[-1] == "":
        lines.pop()
    if not any(ln.strip() for ln in lines):
        print(f"render-terminal-image.py: {src} holds no session text to render",
              file=sys.stderr)
        return 1
    global FONT, FONT_B
    FONT = find_font(FONT)
    FONT_B = find_font(FONT_B)
    font = ImageFont.truetype(FONT, SIZE)
    fontb = ImageFont.truetype(FONT_B, SIZE)
    probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    def drawn_width(ln):
        return probe.textlength(ln, font=fontb if ln.startswith("$ ") else font)
    width = max(drawn_width(ln) for ln in lines) + PAD * 2
    height = BAR + PAD + LINE_H * len(lines) + PAD // 2
    img = Image.new("RGB", (int(width), int(height)), (24, 24, 27))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, width, BAR], fill=(45, 45, 50))
    for i, colour in enumerate(((237, 106, 94), (245, 191, 79), (98, 197, 84))):
        cx = 22 + i * 26
        d.ellipse([cx - 7, BAR // 2 - 7, cx + 7, BAR // 2 + 7], fill=colour)
    d.text((width / 2, BAR / 2), title, font=font, fill=(200, 200, 205), anchor="mm")
    y = BAR + PAD
    for ln in lines:
        if ln.startswith("$ "):
            d.text((PAD, y), ln, font=fontb, fill=(140, 220, 140))
        else:
            d.text((PAD, y), ln, font=font, fill=(225, 225, 225))
        y += LINE_H
    img.save(out)
    print("wrote", out, img.size)
    return 0

if __name__ == "__main__":
    sys.exit(main())
