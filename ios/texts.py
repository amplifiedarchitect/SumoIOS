# Copyright 2026 Amplified Architect
"""The app's translations (.strings files) as Sumo ships them: without the texts that nothing shows, and without links to
Brave's help pages."""
import os
import re

ENTRY = re.compile(r'(?:/\*(?:(?!\*/).)*\*/\s*?\n)?"((?:\\.|[^"\\])*)"\s*=\s*"(?:\\.|[^"\\])*";[ \t]*\n(?:[ \t]*\n)*', re.S)
LITERAL = re.compile(r'"""\n(.*?)\n *"""|"((?:\\.|[^"\\\n])*)"', re.S)
EDITS = ((re.compile(r'^("(?:GoogleSafeBrowsingUsingWebKitDescription|shields\.siteSeemsBroken)" = ".*?)\s*\[[^]]*\]\s*\(%@\)', re.M), r"\1"),
         (re.compile(r"https://support\.brave\.app/[^)\s]*#h_01HHFR[^)\s]*"), "https://globalprivacycontrol.org"),
         (re.compile(r"\btalk\.brave\.com\b"), "meet.example.com"))
FOLDERS = ("Sources", "App", "Tests")


def decode(data):
    encoding = "utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8"
    return data.decode(encoding, "replace"), encoding


def read(path):
    with open(path, "rb") as source:
        return decode(source.read())


class Shown:
    """The keys that the app's code, its shortcuts and its property lists use."""

    def __init__(self, app):
        self.code, self.intents, self.properties = set(), "", ""
        for path in (os.path.join(d, n) for top in FOLDERS for d, _, names in os.walk(os.path.join(app, top)) for n in names):
            if path.endswith(".swift"):
                self.code |= {a or b for a, b in LITERAL.findall(read(path)[0])}
            elif path.endswith(".intentdefinition"):
                self.intents += read(path)[0]
            elif path.endswith((".plist", ".xcconfig", ".storyboard")):
                self.properties += read(path)[0]

    def ours(self, name, content):
        """A .strings file as Sumo ships it, from Brave's."""
        keys = (self.intents if name in ("SumoWidgets.strings", "BrowserIntents.strings")
                else self.properties if name == "InfoPlist.strings" else self.code)
        content = ENTRY.sub(lambda m: m[0] if m[1] in keys else "", content)
        for old, new in EDITS:
            content = old.sub(new, content)
        return content


def clean(app):
    shown = Shown(app)
    for path in (os.path.join(d, n) for d, _, names in os.walk(app) for n in names if n.endswith(".strings")):
        content, encoding = read(path)
        new = shown.ours(os.path.basename(path), content)
        if new != content:
            with open(path, "w", encoding=encoding, newline="") as out:
                out.write(new)
