#!/usr/bin/env python3
"""Draw the skill install flow diagram for Guide::Skills.

    python3 script/draw-skills-flow.py [output.png]

A skill travels from its source repository into the runtime's own
skill root, is registered, and then answers to its dotted command.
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
    OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/skills-flow.png"
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(BOLD, 34)
    f_box = ImageFont.truetype(BOLD, 25)
    f_small = ImageFont.truetype(REG, 21)
    d.text((40, 26), "How a skill is installed", font=f_title, fill="#111111")

    boxes = [
        ("Skill source", "a git URL or a local\nchecked-out repo"),
        ("d2 skills install", "cloned or synced into\nthe skill root"),
        ("Registered", "commands, hooks and\npages are picked up"),
        ("d2 <skill>.<cmd>", "runs in its own root,\nstate stays separate"),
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
            d.text((x + (bw - lw) / 2, y0 + 60 + j * 26), line, font=f_small, fill="#444444")
        if i < 3:
            ax = x + bw + 4
            d.line([ax, y0 + bh / 2, ax + gap - 8, y0 + bh / 2], fill="#33527a", width=4)
            d.polygon([(ax + gap - 8, y0 + bh / 2 - 8), (ax + gap - 8, y0 + bh / 2 + 8),
                       (ax + gap + 2, y0 + bh / 2)], fill="#33527a")
        x += bw + gap
    note = "Dependencies a skill declares are installed for the skill, never into the core."
    nw = d.textlength(note, font=f_small)
    d.text(((W - nw) / 2, y0 + bh + 36), note, font=f_small, fill="#444444")
    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
