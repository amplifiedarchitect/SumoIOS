#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["brotli", "fonttools", "numpy", "opencv-python-headless", "pillow", "playwright==1.60.0"]
# ///
# Copyright 2026 Amplified Architect
"""animations.py TREE: puts Sumo's icon and name into the start screens' animations, and films the two videos from them.

TREE is Brave's checkout, untouched. The results go into ios/overlay. Run it again after the app icon changes. Needs
ffmpeg, npm and Playwright's Chromium:

    uv run ios/animations.py TREE
"""
import base64
import io
import json
import os
import subprocess
import sys
import tarfile
import tempfile
import zipfile

from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw
from playwright.sync_api import sync_playwright

import art

TREE = sys.argv[1]
FOLDER = "Sources/Onboarding/WelcomeFocus/Resources/"
SOURCE = os.path.join(TREE, "ios/brave-ios", FOLDER, "LottieAssets")
TARGET = os.path.join(art.OVERLAY, FOLDER)
FONT = os.path.join(TREE, "ui/webui/resources/fonts/third_party/inter/inter-latin-400.woff2")  # holds every weight
WIDTH, HEIGHT, FPS = 720, 1280, 30
LOTTIE_WEB = "lottie-web@5.12.2"


class Outline(BasePen):
    """Collects a glyph's contours as Lottie paths."""

    def __init__(self, glyphs, x, y, scale):
        super().__init__(glyphs)
        self.paths, self.place = [], lambda p: [round(x + p[0] * scale, 2), round(y - p[1] * scale, 2)]

    def _moveTo(self, p):
        self.paths.append({"c": True, "v": [self.place(p)], "i": [[0, 0]], "o": [[0, 0]]})

    def _lineTo(self, p):
        self._curveToOne(self._getCurrentPoint(), p, p)

    def _curveToOne(self, a, b, p):
        k, end = self.paths[-1], self.place(p)
        k["o"][-1] = [round(m - n, 2) for m, n in zip(self.place(a), k["v"][-1])]
        k["v"].append(end)
        k["i"].append([round(m - n, 2) for m, n in zip(self.place(b), end)])
        k["o"].append([0, 0])


def text(words, weight, size, x, y, color, centered=False):
    """The words as one filled shape, from x (or around it) on the baseline y."""
    font = TTFont(FONT)
    glyphs, names, scale = font.getGlyphSet(location={"wght": weight}), font.getBestCmap(), size / font["head"].unitsPerEm
    letters = [glyphs[names[ord(c)]] for c in words]
    if centered:
        x -= sum(g.width for g in letters) * scale / 2
    paths = []
    for glyph in letters:
        pen = Outline(glyphs, x, y, scale)
        glyph.draw(pen)
        paths += pen.paths
        x += glyph.width * scale
    return [{"ty": "gr", "it": [{"ty": "sh", "ks": {"a": 0, "k": p}} for p in paths]
             + [{"ty": "fl", "c": {"a": 0, "k": color}, "o": {"a": 0, "k": 100}}, {"ty": "tr", "o": {"a": 0, "k": 100}}]}]


def icon(size, corner):
    """The app icon as a picture inside the animation."""
    n = size * 4
    mask = Image.new("L", (n * 4, n * 4))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, n * 4 - 1, n * 4 - 1), corner * 16, 255)
    picture = art.app_icon(n)
    picture.putalpha(mask.resize((n, n), Image.LANCZOS))
    return {"id": "icon", "w": size, "h": size, "u": "", "e": 1,
            "p": "data:image/png;base64," + base64.b64encode(art.png(picture)).decode()}


def color_of(shapes):
    """The color of the first filled shape."""
    return next(filter(None, (color_of(s["it"]) if s["ty"] == "gr" else s["ty"] == "fl" and s["c"]["k"] for s in shapes)), None)


def replace(layers, root, shapes=None, **new):
    """Puts one layer where everything under the root was. shapes: gets the color of what was there."""
    gone = {root}
    while more := {l["ind"] for l in layers if l.get("parent") in gone} - gone:
        gone |= more
    old = [l for l in layers if l["ind"] in gone - {root}]
    place = layers.index(old[0])
    if shapes:
        new["shapes"] = shapes(color_of(next(l["shapes"] for l in old if l["ty"] == 4)))
    layers[:] = [l for l in layers if l not in old]
    layers.insert(place, {"ind": old[0]["ind"], "parent": root, "ks": {}, "ip": old[0]["ip"], "op": old[0]["op"], "st": 0, **new})


def add_icon(animation, size, corner):
    """Adds the app icon's picture, and takes out the assets that nothing shows any more."""
    assets, used, open_ = {a["id"]: a for a in animation["assets"]}, set(), list(animation["layers"])
    while open_:
        name = open_.pop().get("refId")
        if name in assets and name not in used:
            used.add(name)
            open_ += assets[name]["layers"]
    animation["assets"] = [a for a in animation["assets"] if a["id"] in used] + [icon(size, corner)]


def settings(animation, name, page=None):
    """The Settings app: Sumo's page, then the list of browsers. name: the id of the name in that list; the lion's face
    comes 8 after it. page: the ids of Sumo's page and of the two texts on it that name the app."""
    assets = {a["id"]: a["layers"] for a in animation["assets"]}
    word = assets[str(name)][1]
    word["shapes"] = text("Sumo", 600, 12, 0, 8.73, color_of(word["shapes"]))
    rows = next(layers for layers in assets.values() if any(l.get("refId") == str(name + 8) for l in layers))
    parent = {l["ind"]: l.get("parent") for l in rows}
    face = next(l["ind"] for l in rows if l.get("refId") == str(name + 8))
    replace(rows, parent[parent[parent[face]]], ty=2, refId="icon", ks={"p": {"a": 0, "k": [-2, -2]}})
    if page:
        layers, title, access = assets[str(page[0])], *page[1:]
        replace(layers, title, lambda color: text("Sumo", 600, 17, 23.76, 16.7, color, centered=True), ty=4)
        replace(layers, access, lambda color: text("ALLOW SUMO TO ACCESS", 400, 14, 0, 13.6, color), ty=4)
    add_icon(animation, 28, 7)


def dock(animation):
    """The home screen: the icon goes into the dock. Layers 5 to 8 draw the lion, on the white square of layer 9."""
    layers = []
    for l in animation["layers"]:
        l["nm"] = l["nm"].replace("Brave", "Sumo")
        if l["ind"] == 5:
            layers.append({"ind": 5, "parent": l["parent"], "ty": 2, "nm": "Sumo", "refId": "icon", "sr": 1, "st": l["st"],
                           "ip": l["ip"], "op": l["op"], "ks": {"p": {"a": 0, "k": [1, 1]}}})
        elif l["ind"] not in (6, 7, 8):
            layers.append(l)
    animation["layers"] = layers
    add_icon(animation, 56, 16)


def film(page, animation, target):
    """The animation as a video of a whole phone screen, for the picture-in-picture window."""
    ground = "#000" if "dark" in target else "#f0f0f4"
    page.evaluate("""([data, ground]) => {
        const box = document.getElementById('box');
        document.body.style.background = ground;
        box.replaceChildren();
        window.film = lottie.loadAnimation({container: box, renderer: 'svg', autoplay: false, animationData: data});
    }""", [animation, ground])
    coder = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "image2pipe", "-framerate", str(FPS), "-i", "-", "-vf",
                              "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", "-c:v", "libx264", "-profile:v", "main",
                              "-preset", "slow", "-crf", "18", "-threads", "4", "-colorspace", "bt709", "-color_primaries", "bt709",
                              "-color_trc", "bt709", "-movflags", "+faststart", target], stdin=subprocess.PIPE)
    step = animation["fr"] / FPS
    for k in range(round(animation["op"] / step)):
        page.evaluate("frame => film.goToAndStop(frame, true)", k * step)
        coder.stdin.write(page.screenshot())
    coder.stdin.close()
    if coder.wait():
        sys.exit(f"ffmpeg failed on {target}")


def write(name, data):
    target = os.path.join(TARGET, "LottieAssets", name)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "wb") as out:
        out.write(data)


def main():
    lists = {}
    for name, *ids in (("en/browser-default-light", 96, (440, 178, 136)), ("en/browser-default-dark", 97, (441, 179, 137)),
                       ("browser-default-light", 59), ("browser-default-dark", 60)):
        packed = io.BytesIO()
        with zipfile.ZipFile(os.path.join(SOURCE, name + ".lottie")) as old, zipfile.ZipFile(packed, "w") as new:
            for entry in old.infolist():
                data = old.read(entry)
                if entry.filename.startswith("animations/"):
                    lists[name] = json.loads(data)
                    settings(lists[name], *ids)
                    data = json.dumps(lists[name], separators=(",", ":")).encode()
                new.writestr(entry, data, zipfile.ZIP_DEFLATED)
        write(name + ".lottie", packed.getvalue())
    for name in ("onboarding-add-to-dock-light.json", "onboarding-add-to-dock-dark.json"):
        with open(os.path.join(SOURCE, name)) as source:
            animation = json.load(source)
        dock(animation)
        write(name, json.dumps(animation, separators=(",", ":")).encode())

    os.makedirs(os.path.join(TARGET, "Videos"), exist_ok=True)
    with tempfile.TemporaryDirectory() as work, sync_playwright() as p:
        subprocess.run(["npm", "pack", "--silent", LOTTIE_WEB], cwd=work, check=True, stdout=subprocess.DEVNULL)
        with tarfile.open(os.path.join(work, os.listdir(work)[0])) as package:
            player = package.extractfile("package/build/player/lottie.min.js").read().decode()
        page = p.chromium.launch().new_page(viewport={"width": WIDTH, "height": HEIGHT})
        page.set_content("<body style='margin:0;display:flex;align-items:center;height:100vh'>"
                         "<div id=box style='width:100vw'></div>")
        page.add_script_tag(content=player)
        for scheme in ("light", "dark"):
            film(page, lists[f"browser-default-{scheme}"], os.path.join(TARGET, f"Videos/set-default-pip-{scheme}.mp4"))


if __name__ == "__main__":
    main()
