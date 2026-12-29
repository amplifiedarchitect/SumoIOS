#!/usr/bin/env python3
# Copyright 2026 Amplified Architect
"""art.py [--check]: draws every picture of the iPhone app that carries Sumo's logo or colors, into ios/overlay.

The wrestler comes from the desktop's logo through Android's scripts/android-brand.py, which traces it into flat shapes:
the app shows those as vectors, and the logo itself only on the app icon and in the empty widget. Needs a Python with
OpenCV and fontTools:

    ~/ComfyUI/venv/bin/python ios/art.py

--check: exit 1 if a file would change.
"""
import importlib.util
import io
import json
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.realpath(__file__))
OVERLAY = os.path.join(HERE, "overlay/ios/sumo-ios")
ANDROID = os.environ.get("SUMO_ANDROID_REPO", os.path.join(HERE, "../../sumo-android"))
spec = importlib.util.spec_from_file_location("brand", os.path.join(ANDROID, "scripts/android-brand.py"))
brand = importlib.util.module_from_spec(spec)
spec.loader.exec_module(brand)

NAVY, BLUE, LIGHT, PALE, GREY = "#1F3B73", "#2E6DDF", "#5B9BFF", "#DCE8FF", "#9AA0A6"
SHIELD = "#4A86F0"          # reads on the light and on the dark toolbar
ICON_TOP, ICON_BOTTOM, ICON_PAD = (1.0, 1.0, 1.0), (0.77, 0.86, 1.0), 0.09
IMAGES = "Sources/Sumo/Assets/Images.xcassets/"
SHARED = "Sources/SumoUI/Images/Shared.xcassets/Colored PDF/"
WIDGETS = "App/SumoWidgets/Assets.xcassets/"
FOCUS = "Sources/Onboarding/WelcomeFocus/Resources/FocusOnboardingImages.xcassets/"
files = {}


def svg(w, h, body, gradient=(LIGHT, NAVY)):
    top, bottom = gradient
    defs = (f'<defs><linearGradient id="g" x1="0" y1="0" x2="{w}" y2="{h}" gradientUnits="userSpaceOnUse">'
            f'<stop stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient></defs>\n')
    return (f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}" fill="none" xmlns="http://www.w3.org/2000/svg">\n'
            f'{defs if "url(#g)" in body else ""}{body}</svg>\n').encode()


def path(d, fill, more=""):
    return f'<path fill-rule="evenodd" d="{d}" fill="{fill}"{more}/>\n'


def rect(x, y, w, h, r, fill, more=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{more}/>\n'


def wrestler(x, y, w, h, color=None):
    """The wrestler inside a box: in his colors, or as a silhouette."""
    # Android writes a color as #AARRGGBB.
    return "".join(path(d, color or "#" + fill[-6:]) for d, fill, _ in
                   brand.wrestler_paths((x, y, w, h), flat=not color, color=color))


def png(image):
    out = io.BytesIO()
    image.save(out, "PNG", optimize=True)
    return out.getvalue()


def image_set(folder, name, *variants, template=False):
    """An image of the asset catalog. `variants` = (file name, bytes, the keys that pick it)."""
    contents = {"images": [{"filename": n, "idiom": "universal", **keys} for n, _, keys in variants],
                "info": {"author": "xcode", "version": 1}}
    properties = {}
    if variants[0][0].endswith(".svg"):
        properties["preserves-vector-representation"] = True
    if template:
        properties["template-rendering-intent"] = "template"
    if properties:
        contents["properties"] = properties
    base = f"{folder}{name}.imageset/"
    files[base + "Contents.json"] = (json.dumps(contents, indent=2) + "\n").encode()
    for n, data, _ in variants:
        files[base + n] = data


def vector(folder, name, data, template=False):
    image_set(folder, name, (name + ".svg", data, {}), template=template)


def page(x, y, w, h, scale=1.0, logo=True):
    """A web page: the wrestler and lines of text."""
    s = scale
    lines = [(0.30, 0.10, 0.62), (0.30, 0.22, 0.50), (0.08, 0.46, 0.84), (0.08, 0.60, 0.84), (0.08, 0.74, 0.60)]
    body = "".join(rect(round(x + w * a, 2), round(y + h * b, 2), round(w * c, 2), round(3 * s, 2), round(1.5 * s, 2), PALE)
                   for a, b, c in lines)
    side = min(w, h) * 0.30
    return body + (wrestler(x + w * 0.05, y + h * 0.06, w * 0.21, side) if logo else "")


def laptop(x, y, w):
    h = w * 0.66
    return (rect(x + w * 0.06, y, w * 0.88, h, w * 0.05, "url(#g)") +
            rect(x + w * 0.10, y + w * 0.04, w * 0.80, h - w * 0.08, w * 0.02, "#FFFFFF") +
            page(x + w * 0.10, y + w * 0.04, w * 0.80, h - w * 0.08, w / 99) +
            path(f"M{x + w * 0.06:.2f},{y + h:.2f}H{x + w * 0.94:.2f}L{x + w:.2f},{y + h + w * 0.10:.2f}H{x:.2f}Z", NAVY))


def handset(x, y, w, h):
    edge = w * 0.07
    return (rect(x, y, w, h, w * 0.12, "url(#g)", ' stroke="#FFFFFF" stroke-width="1.5"') +
            rect(x + edge, y + edge, w - 2 * edge, h - 2.6 * edge, w * 0.05, "#FFFFFF") +
            page(x + edge, y + edge, w - 2 * edge, h - 2.6 * edge, w / 60) +
            rect(x + w * 0.36, y + h - edge * 1.1, w * 0.28, edge * 0.45, edge * 0.2, "#FFFFFF"))


def arrow(x1, y1, x2, y2):
    """A dashed line with a head at its middle."""
    mx, my, dx, dy = (x1 + x2) / 2, (y1 + y2) / 2, x2 - x1, y2 - y1
    n = (dx * dx + dy * dy) ** 0.5
    ux, uy = dx / n * 7, dy / n * 7
    head = f"M{mx + ux:.2f},{my + uy:.2f}L{mx - ux - uy:.2f},{my - uy + ux:.2f}L{mx - ux + uy:.2f},{my - uy - ux:.2f}Z"
    return (f'<path d="M{x1},{y1}L{x2},{y2}" stroke="{GREY}" stroke-width="2" stroke-dasharray="6 5"/>\n' + path(head, GREY))


def soft_background(corner, middle):
    """A square that goes from one color to another, with the lighter one behind the text."""
    n = 600
    y, x = np.mgrid[0:n, 0:n] / n
    k = np.clip(np.hypot(x - 0.8, y - 0.15) / 1.1, 0, 1)[..., None]
    rgb = [np.array([int(c[i:i + 2], 16) for i in (1, 3, 5)]) for c in (middle, corner)]
    return png(Image.fromarray(np.round(rgb[0] * (1 - k) + rgb[1] * k).astype(np.uint8), "RGB"))


def app_icon(size):
    """The app icon as one picture, as iOS draws it from AppIcon.icon."""
    t = np.linspace(0, 1, size)[:, None, None]
    rgb = (np.array(ICON_TOP) * (1 - t) + np.array(ICON_BOTTOM) * t) * 255
    icon = Image.fromarray(np.broadcast_to(rgb, (size, size, 3)).round().astype(np.uint8), "RGB").convert("RGBA")
    icon.alpha_composite(brand.logo_rgba(size, pad=ICON_PAD))
    return icon


def draw():
    logo = svg(24, 24, wrestler(1, 1, 22, 22))
    word = brand.word_path("Sumo", (0, 1, 86, 22))
    vector(SHARED, "sumo.logo", logo)
    vector(SHARED, "sumo.wordmark", svg(86, 24, path(word, "#000000")), template=True)
    for name, color in (("sumo.shields", SHIELD), ("sumo.shields.off", GREY)):
        shield = (path(brand.shield_path(), color, f' fill-opacity="0.22" stroke="{color}" stroke-width="1.25"'
                       ' stroke-linejoin="round"') + wrestler(5.5, 4, 13, 13, color))
        vector(SHARED, name, svg(24, 24, shield))
        if name == "sumo.shields":
            vector(IMAGES, "shields-menu-icon", svg(24, 24, shield))
    vector("Sources/FaviconModels/Resources/Images.xcassets/", "sumoWebUIFavicon", logo)
    vector("Sources/Onboarding/Assets/Images.xcassets/WelcomeView/", "welcome-view-ntp-logo", svg(40, 40, wrestler(1, 1, 38, 38)))

    tall = brand.word_path("Sumo", (0, 0, 852, 282))
    vector(FOCUS, "focus-logo-sumo", svg(282, 852, path(tall, "#000000", ' transform="translate(0 852) rotate(-90)"')),
           template=True)
    image_set(FOCUS, "focus-background-large", ("light.png", soft_background("#C6DAFF", "#FFFFFF"), {}),
              ("dark.png", soft_background("#0A1226", NAVY),
               {"appearances": [{"appearance": "luminosity", "value": "dark"}]}))

    vector(WIDGETS, "sumo-icon-no-bg", logo)
    vector(WIDGETS, "sumo-logo-no-bg-small", logo)
    vector(WIDGETS, "sumo-silhouette", svg(28, 28, wrestler(1, 1, 26, 26, "#000000")), template=True)
    image_set(WIDGETS, "sumo-icon", *((f"sumo-icon@{k}x.png", png(app_icon(40 * k).convert("RGB")), {"scale": f"{k}x"})
                                      for k in (2, 3)))

    vector(IMAGES + "Sync/", "sync-art", svg(200, 202, arrow(132, 42, 168, 100) + arrow(130, 178, 78, 178) + arrow(32, 98, 70, 42)
                                             + handset(77, 2, 46, 88) + laptop(0, 108, 82) + handset(130, 110, 68, 88)))
    vector(IMAGES + "Sync/", "sync-computer", svg(99, 78, laptop(0, 2, 99)))
    vector(IMAGES + "Sync/", "sync-mobile", svg(85, 90, handset(1, 1, 70, 88) + handset(47, 22, 37, 66)))
    vector(IMAGES, "sumo_document", svg(38, 49, path("M4,1H25L37,13V45Q37,48 34,48H4Q1,48 1,45V4Q1,1 4,1Z", "#FFFFFF",
                                                     f' stroke="{PALE}"') + path("M25,1L37,13H27Q25,13 25,11Z", PALE)
                                        + wrestler(7, 17, 24, 24)))
    keyhole = "M50,30A12,12 0 0 1 57,51.7L61,70H39L43,51.7A12,12 0 0 1 50,30Z"
    vector(IMAGES, "browser-lock-icon", svg(100, 100, '<circle cx="50" cy="50" r="46" stroke="url(#g)" stroke-width="7"/>\n'
                                            + path(keyhole, "none", ' stroke="url(#g)" stroke-width="6" stroke-linejoin="round"')))
    image_set(IMAGES + "Shields/Share/", "share-activity-background", ("share-activity-background.svg", svg(
        600, 315, rect(0, 0, 600, 315, 0, "url(#g)") + rect(68, 72, 464, 202, 8, "#FFFFFF", ' fill-opacity="0.12"')
        + '<circle cx="300" cy="72" r="44" fill="#FFFFFF"/>\n' + wrestler(272, 44, 56, 56), (BLUE, NAVY)), {}))

    files["Sources/Sumo/Assets/InterstitialPages/Images/warning-triangle-outline.svg"] = svg(
        64, 65, '<path d="M32,14L56,51H8Z" stroke="url(#g)" stroke-width="4.5" stroke-linejoin="round"/>\n'
        + rect(29.7, 25, 4.6, 13, 2.3, "url(#g)") + '<circle cx="32" cy="44" r="2.8" fill="url(#g)"/>\n', (LIGHT, BLUE))

    alpha = brand.logo_rgba(1024, pad=0.06).getchannel("A")
    icons = "App/ActionExtension/ActionExtensionIcons.xcassets/ActionExtensionIcons.appiconset/"
    files[icons + "sumo-silhouette.png"] = png(Image.merge("LA", (Image.new("L", alpha.size, 0), alpha)))
    files[icons + "Contents.json"] = (json.dumps({"images": [{"filename": "sumo-silhouette.png", "idiom": "universal",
        "platform": "ios", "size": "1024x1024"}], "info": {"author": "xcode", "version": 1}}, indent=2) + "\n").encode()

    p3 = ["srgb:" + ",".join(f"{c:.5f}" for c in color) + ",1.00000" for color in (ICON_TOP, ICON_BOTTOM)]
    files["App/iOS/AppIcons/AppIcon.icon/icon.json"] = (json.dumps({
        "fill": {"linear-gradient": p3, "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}},
        "groups": [{"layers": [{"glass": False, "image-name": "sumo.png", "name": "sumo"}],
                    "shadow": {"kind": "neutral", "opacity": 0.3}, "translucency": {"enabled": False, "value": 0.5}}],
        "supported-platforms": {"squares": "shared"}}, indent=2) + "\n").encode()
    files["App/iOS/AppIcons/AppIcon.icon/Assets/sumo.png"] = png(brand.logo_rgba(1024, pad=ICON_PAD))


if __name__ == "__main__":
    draw()
    changed = []
    for name, data in files.items():
        target = os.path.join(OVERLAY, name)
        if not os.path.exists(target) or open(target, "rb").read() != data:
            changed.append(name)
            if "--check" not in sys.argv:
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with open(target, "wb") as out:
                    out.write(data)
    print(f"{len(files)} files, {len(changed)} changed")
    sys.exit(bool(changed and "--check" in sys.argv))
