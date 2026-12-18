#!/usr/bin/env python3
"""Draw the guide diagrams in this folder.

One renderer for every drawn diagram, so the rules hold everywhere:
text is wrapped to the box and measured before drawing (a title that
does not fit is an error, never an overflow), boxes are sized from
their text with padding, and arrows live wholly in the gaps between
boxes with a filled head that no box can cover.

Run: python3 docs/images/diagrams.py   (needs Pillow and DejaVu Sans)
"""
from PIL import Image, ImageDraw, ImageFont
import math, os

HERE = os.path.dirname(os.path.abspath(__file__))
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
    """Same discovery as the script/draw-*.py generators: D2_FONT_DIR
    first when set, then the usual system directories, and a message
    that says how to fix it rather than a bare OSError."""
    tried = []
    override = os.environ.get("D2_FONT_DIR")
    for directory in ([override] if override else []) + FONT_DIRS:
        path = os.path.join(directory, filename)
        tried.append(path)
        if os.path.exists(path):
            return path
    raise SystemExit(
        "no usable font found for " + filename + "; tried: "
        + ", ".join(tried)
        + ". Install DejaVu Sans, or set D2_FONT_DIR to a directory "
          "holding the DejaVu fonts.")

S = 2  # draw at 2x, downscale for clean edges
INK, NAVY, GREY, FILL, EDGE = "#111111", "#14324f", "#3d3d3d", "#edf2fa", "#1d4066"
PAD_X, PAD_Y, GAP = 18 * S, 14 * S, 64 * S
TITLE = BOX_T = BOX_B = NOTE = LABEL = None

def load_fonts():
    """Resolve and load the fonts on first use, never at import: a
    machine without DejaVu can still import this file, and only an
    attempt to draw fails, with find_font's message saying how to
    fix it."""
    global TITLE, BOX_T, BOX_B, NOTE, LABEL
    if TITLE is not None:
        return
    bold = find_font("DejaVuSans-Bold.ttf")
    regular = find_font("DejaVuSans.ttf")
    loaded = (ImageFont.truetype(bold, 30 * S),
              ImageFont.truetype(bold, 20 * S),
              ImageFont.truetype(regular, 17 * S),
              ImageFont.truetype(regular, 17 * S),
              ImageFont.truetype(regular, 16 * S))
    TITLE, BOX_T, BOX_B, NOTE, LABEL = loaded

def w(d, t, f): return d.textbbox((0, 0), t, font=f)[2]
def h(f): return f.size + 6 * S

def wrap(d, text, font, maxw, where=None):
    lines, cur = [], ""
    for word in text.split():
        trial = (cur + " " + word).strip()
        if cur and w(d, trial, font) > maxw:
            lines.append(cur); cur = word
        else:
            cur = trial
    if cur: lines.append(cur)
    for line in lines:
        # An explicit raise, not an assert: python -O strips asserts,
        # and this guard is the whole point of measuring first.
        if w(d, line, font) > maxw:
            raise ValueError(
                (f"{where}: " if where else "")
                + f"text does not fit: {line!r}")
    return lines

def box_size(d, title, body, maxw):
    load_fonts()
    inner = maxw - 2 * PAD_X
    tl = wrap(d, title, BOX_T, inner)
    bl = wrap(d, body, BOX_B, inner) if body else []
    need = max([w(d, x, BOX_T) for x in tl] + [w(d, x, BOX_B) for x in bl] + [0])
    return need + 2 * PAD_X, 2 * PAD_Y + len(tl) * h(BOX_T) + (6 * S + len(bl) * h(BOX_B) if bl else 0), tl, bl

def draw_box(d, x, y, bw, bh, tl, bl, fill=FILL):
    load_fonts()
    d.rounded_rectangle([x, y, x + bw, y + bh], 14 * S, fill=fill, outline=EDGE, width=2 * S)
    total = len(tl) * h(BOX_T) + (6 * S + len(bl) * h(BOX_B) if bl else 0)
    cy = y + (bh - total) // 2
    for line in tl:
        d.text((x + (bw - w(d, line, BOX_T)) // 2, cy), line, font=BOX_T, fill=NAVY); cy += h(BOX_T)
    if bl: cy += 6 * S
    for line in bl:
        d.text((x + (bw - w(d, line, BOX_B)) // 2, cy), line, font=BOX_B, fill=GREY); cy += h(BOX_B)

def arrow(d, x1, y1, x2, y2):
    """Straight arrow; head is a filled triangle ending at (x2, y2)."""
    a = math.atan2(y2 - y1, x2 - x1)
    head, spread = 16 * S, 0.45
    bx, by = x2 - head * math.cos(a), y2 - head * math.sin(a)
    d.line([x1, y1, bx, by], fill=EDGE, width=3 * S)
    d.polygon([(x2, y2),
               (x2 - head * math.cos(a - spread), y2 - head * math.sin(a - spread)),
               (x2 - head * math.cos(a + spread), y2 - head * math.sin(a + spread))], fill=EDGE)

def canvas(title, width, height):
    load_fonts()
    img = Image.new("RGB", (width, height), "white")
    d = ImageDraw.Draw(img)
    d.text((28 * S, 22 * S), title, font=TITLE, fill=INK)
    return img, d

def save(img, name):
    img.resize((img.width // S, img.height // S), Image.LANCZOS).save(os.path.join(HERE, name))
    print(name, img.width // S, "x", img.height // S)

def flow(name, title, boxes, note=None, labels=None, maxw=240 * S):
    # One label per arrow, checked before any drawing: a short list
    # would otherwise die as a bare IndexError part-way through, and
    # a long one would silently drop its tail. None or empty means
    # unlabelled arrows, as before.
    if labels and len(labels) != len(boxes) - 1:
        raise ValueError(
            f"{name}: {len(labels)} labels for {len(boxes) - 1} arrows")
    load_fonts()
    probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    sized = [box_size(probe, t, b, maxw) for t, b in boxes]
    bw = max(s[0] for s in sized); bh = max(s[1] for s in sized)
    n = len(boxes)
    width = 56 * S + n * bw + (n - 1) * GAP
    top = 96 * S if labels else 84 * S
    # Wrap the note with the probe before sizing the canvas, so the
    # height carries every line it will draw and none is clipped.
    lines = wrap(probe, note, NOTE, width - 56 * S, where=name + " note") if note else []
    height = top + bh + (22 * S + len(lines) * h(NOTE) + 19 * S if lines else 30 * S)
    img, d = canvas(title, width, height)
    xs = [28 * S + i * (bw + GAP) for i in range(n)]
    for x, s in zip(xs, sized):
        draw_box(d, x, top, bw, bh, s[2], s[3])
    for i in range(n - 1):
        y = top + bh // 2
        arrow(d, xs[i] + bw + 8 * S, y, xs[i + 1] - 8 * S, y)
        if labels:
            t = labels[i]
            d.text((xs[i] + bw + GAP // 2 - w(d, t, LABEL) // 2, top - 30 * S), t, font=LABEL, fill=EDGE)
    if lines:
        cy = top + bh + 22 * S
        for line in lines:
            d.text(((width - w(d, line, NOTE)) // 2, cy), line, font=NOTE, fill=GREY); cy += h(NOTE)
    save(img, name)

def stack(name, title, boxes, note):
    load_fonts()
    probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    bw, gap = 560 * S, 52 * S
    sized = [box_size(probe, t, b, bw) for t, b in boxes]
    bh = max(s[1] for s in sized)
    width = 820 * S; top = 84 * S
    lines = wrap(probe, note, NOTE, width - 56 * S, where=name + " note")
    height = (top + len(boxes) * bh + (len(boxes) - 1) * gap
              + 20 * S + len(lines) * h(NOTE) + 27 * S)
    img, d = canvas(title, width, height)
    x = (width - bw) // 2
    for i, s in enumerate(sized):
        y = top + i * (bh + gap)
        draw_box(d, x, y, bw, bh, s[2], s[3])
        if i < len(boxes) - 1:
            arrow(d, width // 2, y + bh + 7 * S, width // 2, y + bh + gap - 7 * S)
    cy = top + len(boxes) * bh + (len(boxes) - 1) * gap + 20 * S
    for line in lines:
        d.text(((width - w(d, line, NOTE)) // 2, cy), line, font=NOTE, fill=GREY); cy += h(NOTE)
    save(img, name)

def tree(name, title, root, children):
    load_fonts()
    probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    sized = [box_size(probe, t, b, 240 * S) for t, b in children]
    bw = max(s[0] for s in sized); bh = max(s[1] for s in sized)
    rs = box_size(probe, root[0], root[1], 420 * S)
    gap = 36 * S; n = len(children)
    # The canvas carries whichever row is wider: a root wider than
    # its children would otherwise centre at a negative x and be
    # silently clipped by Pillow. The narrower row centres under it.
    children_width = 56 * S + n * bw + (n - 1) * gap
    width = max(children_width, rs[0] + 56 * S)
    top, row = 84 * S, 84 * S + rs[1] + 90 * S
    img, d = canvas(title, width, row + bh + 30 * S)
    rx = (width - rs[0]) // 2
    left = 28 * S + (width - children_width) // 2
    xs = [left + i * (bw + gap) for i in range(n)]
    for x in xs:  # lines first, boxes over their ends by design
        d.line([width // 2, top + rs[1], x + bw // 2, row], fill=EDGE, width=2 * S)
    draw_box(d, rx, top, rs[0], rs[1], rs[2], rs[3], fill="#dbe7f7")
    for x, s in zip(xs, sized):
        draw_box(d, x, row, bw, bh, s[2], s[3])
    save(img, name)

def collector():
    load_fonts()
    probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    top_boxes = [("1. You define it", "A command and an interval, saved in config.json."),
                 ("2. The runner runs it", "On its interval, in the background, no window open."),
                 ("3. The store keeps it", "The latest output, its health and when it last ran.")]
    low = [("Browser pages", "The result shows on your saved pages, next to your links."),
           ("Shell prompt", "The status shows in your prompt, every time it draws.")]
    sized = [box_size(probe, t, b, 300 * S) for t, b in top_boxes + low]
    bw = max(s[0] for s in sized); bh = max(s[1] for s in sized)
    width = 56 * S + 3 * bw + 2 * GAP
    top, row = 84 * S, 84 * S + bh + 110 * S
    img, d = canvas("How a collector flows", width, row + bh + 30 * S)
    xs = [28 * S + i * (bw + GAP) for i in range(3)]
    for x, s in zip(xs, sized[:3]): draw_box(d, x, top, bw, bh, s[2], s[3])
    for i in range(2):
        arrow(d, xs[i] + bw + 8 * S, top + bh // 2, xs[i + 1] - 8 * S, top + bh // 2)
    lx = [xs[0] + bw // 4, xs[2] - bw // 4]
    src = xs[2] + bw // 2; mid = top + bh + 52 * S
    d.line([src, top + bh, src, mid], fill=EDGE, width=3 * S)
    d.line([lx[0] + bw // 2, mid, src, mid], fill=EDGE, width=3 * S)
    for x, s in zip(lx, sized[3:]):
        arrow(d, x + bw // 2, mid, x + bw // 2, row - 8 * S)
        draw_box(d, x, row, bw, bh, s[2], s[3])
    save(img, "collector-flow.png")

if __name__ == "__main__":
    flow("docker-compose.png", "How the compose stack is assembled",
         [("Base stack", "compose.yml in the service folder"),
          ("Development overlay", "loads only when develop.yml is present"),
          ("Disabled markers", "disabled.yml takes one service out"),
          ("Running services", "what docker compose actually starts")],
         "d2 docker list shows the marker state of every service before anything starts.")
    flow("skills-flow.png", "How a skill is installed",
         [("Skill source", "a git URL or a local checked-out repo"),
          ("d2 skills install", "cloned or synced into the skill root"),
          ("Registered", "commands, hooks and pages are picked up"),
          ("d2 <skill>.<cmd>", "runs in its own root, state stays separate")],
         "Dependencies a skill declares are installed for the skill, never into the core.")
    flow("runtime-lifecycle.png", "The runtime lifecycle",
         [("Stopped", "nothing runs"),
          ("Starting", "config loads, workers spawn"),
          ("Running", "pages, collectors and prompt live"),
          ("Stopping", "workers drain, ports close")],
         "While Running, the supervisor watches every worker and restarts one that dies.",
         labels=["d2 serve", "ready", "d2 stop"])
    stack("env-layers.png", "Layered env files: the deeper layer wins",
          [("Home runtime .env", "your defaults, everywhere"),
           ("Project .env", "this project's settings"),
           ("Subfolder .env", "the folder you are standing in")],
          "A name set in two layers takes the deeper value; names set once apply as written.")
    tree("namespacing-map.png", "The Developer::Dashboard namespace",
         ("Developer::Dashboard", "the front door and the d2 handle"),
         [("Engines", "GoRoutine, collectors, process supervision"),
          ("Web layer", "pages, actions, auth and serving"),
          ("CLI helpers", "share/private-cli, one file per command"),
          ("Guide::", "the manual itself, one pod per topic")])
    collector()
