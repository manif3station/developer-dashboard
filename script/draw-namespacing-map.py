#!/usr/bin/env python3
"""Draw the module namespacing map for Guide::Namespacing.

    python3 script/draw-namespacing-map.py [output.png]

One root module, and the families beneath it: the runtime engines,
the web layer, the CLI helpers and the guide pods themselves.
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

W, H = 1240, 470
def main():
    global REG, BOLD
    REG = find_font(REG)
    BOLD = find_font(BOLD)
    OUT = sys.argv[1] if len(sys.argv) > 1 else "docs/images/namespacing-map.png"
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(BOLD, 34)
    f_box = ImageFont.truetype(BOLD, 24)
    f_small = ImageFont.truetype(REG, 20)
    d.text((40, 26), "The Developer::Dashboard namespace", font=f_title, fill="#111111")

    rx, ry, rw, rh = 420, 92, 400, 84
    d.rounded_rectangle([rx, ry, rx + rw, ry + rh], radius=14, fill="#dbe7f7",
                        outline="#33527a", width=3)
    t = "Developer::Dashboard"
    tw = d.textlength(t, font=f_box)
    d.text((rx + (rw - tw) / 2, ry + 14), t, font=f_box, fill="#16324f")
    s = "the front door and the d2 handle"
    sw = d.textlength(s, font=f_small)
    d.text((rx + (rw - sw) / 2, ry + 48), s, font=f_small, fill="#444444")

    kids = [
        ("Engines", "GoRoutine, collectors,\nprocess supervision"),
        ("Web layer", "pages, actions,\nauth and serving"),
        ("CLI helpers", "share/private-cli,\none file per command"),
        ("Guide::", "the manual itself,\none pod per topic"),
    ]
    bw, bh, gap, y0 = 265, 118, 30, 268
    x = 40
    for name, sub in kids:
        d.rounded_rectangle([x, y0, x + bw, y0 + bh], radius=14, fill="#eef3fb",
                            outline="#33527a", width=3)
        tw = d.textlength(name, font=f_box)
        d.text((x + (bw - tw) / 2, y0 + 13), name, font=f_box, fill="#16324f")
        for j, line in enumerate(sub.split("\n")):
            lw = d.textlength(line, font=f_small)
            d.text((x + (bw - lw) / 2, y0 + 52 + j * 25), line, font=f_small, fill="#444444")
        cx = x + bw / 2
        d.line([620, ry + rh, cx, y0], fill="#33527a", width=3)
        x += bw + gap
    img.save(OUT)
    print("wrote", OUT, img.size)

if __name__ == "__main__":
    main()
