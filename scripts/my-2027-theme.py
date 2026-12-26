#!/usr/bin/env python3
"""
my-2027-theme.py: gives the My 2027 board the same look as Glance.

  my-2027-theme.py          put the look on (safe to run again)
  my-2027-theme.py --undo   go back to the board's original look

Only colors and type change. Your board's data is never touched. Run it again
after changing stacks/my-2027/theme/lab.css or updating the board itself.
"""
import hashlib
import os
import re
import shutil
import sys

REPO = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
BOARD = os.environ.get("MY_2027_DIR", os.path.join(REPO, "data/my-2027"))
APP, KEEP = os.path.join(BOARD, "app"), os.path.join(BOARD, "before-theme")
THEME, FONTS = os.path.join(REPO, "stacks/my-2027/theme/lab.css"), os.path.join(REPO, "stacks/glance/assets/fonts")
TOUCHED = ("index.html", "sw.js", "lab/build.txt")
START, END = "<!-- lab theme -->", "<!-- /lab theme -->"


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


if not os.path.isfile(os.path.join(APP, "index.html")):
    sys.exit(f"The board isn't in {APP}. Nothing changed.")

if "--undo" in sys.argv:
    if not os.path.isdir(KEEP):
        sys.exit("The original look is already on. Nothing changed.")
    for name in TOUCHED:
        shutil.copyfile(os.path.join(KEEP, name), os.path.join(APP, name))
    sys.exit("Original look is back. Reload the board, twice if it looks the same.")

# Start from the originals every time. A page without our marker is an original
# (first run, or the board was just updated), so keep a copy of it.
if START not in read(os.path.join(APP, "index.html")):
    for name in TOUCHED:
        os.makedirs(os.path.dirname(os.path.join(KEEP, name)), exist_ok=True)
        shutil.copyfile(os.path.join(APP, name), os.path.join(KEEP, name))

page, worker, build = (read(os.path.join(KEEP, n)) for n in TOUCHED)
build = build.strip()
css = read(THEME)
# A new build name is what tells phones and browsers to fetch the new look.
new = f"{build}-{hashlib.sha256((css + read(__file__)).encode()).hexdigest()[:6]}"
if not build or build not in page or build not in worker or "</head>" not in page or 'const FILES = ["./",' not in worker:
    sys.exit("The board's files aren't laid out the way this script expects. Nothing changed.")

page = re.sub(r'<link [^>]*fonts\.(?:googleapis|gstatic)\.com[^>]*>\n?', "", page)   # fonts now come from the Beelink
page = page.replace("%2308090A", "%230a1a13").replace("%2300D2BE", "%23e3c274").replace('content="#08090A"', 'content="#0a1a13"')
page = page.replace(build, new).replace("</head>",
    f'{START}<link rel="stylesheet" href="lab/theme.css?v={new}">'
    f"<script>if(self!==top)document.documentElement.classList.add('framed')</script>{END}\n</head>", 1)
fonts = sorted(n for n in os.listdir(FONTS) if n.endswith(".woff2"))
extra = "".join(f' "{n}",' for n in [f"lab/theme.css?v={new}"] + [f"lab/fonts/{n}" for n in fonts])
worker = worker.replace(build, new).replace('const FILES = ["./",', 'const FILES = ["./",' + extra, 1)

os.makedirs(os.path.join(APP, "lab/fonts"), exist_ok=True)
for n in fonts + ["OFL.txt"]:
    shutil.copyfile(os.path.join(FONTS, n), os.path.join(APP, "lab/fonts", n))
write(os.path.join(APP, "lab/theme.css"), css)
write(os.path.join(APP, "sw.js"), worker)
write(os.path.join(APP, "lab/build.txt"), new + "\n")
write(os.path.join(APP, "index.html"), page)
print("The board now matches Glance. Reload it, twice if it looks the same.")
