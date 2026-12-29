# Copyright 2026 Amplified Architect
"""Sumo's name for the iPhone code: the words, files and folders of the app (ios/brave-ios) and of the engine's own iPhone
code. A word that the shared C++ code defines keeps its name, and so do the license notices and Brave Search, a search
engine Sumo offers.
"""
import os
import re
import subprocess

APP = "ios/brave-ios/"
ENGINE = re.compile(r"(chromium_src/|build/)?ios/|components/.*/ios/|build/commands/scripts/iosCommands\.js$|script/ios_bootstrap\.py$"
                    r"|\.(git|prettier)ignore$")
NOT_CODE = re.compile(r"(\.github|agents|docs)/|.*\.md$")
WORD = re.compile(r"\w+")
NOTICE = re.compile(r"The Brave Authors|Brave Software|github\.com/brave/|@brave/|Copyright")
SEARCH = re.compile(r"Brave(?= Search)|(?<=[/.])brave4\w+|\b[bB]rave[sS]earch\w*")
# Words the shared code happens to use too.
OURS = {"BraveCore", "BraveShieldsSettings", "BraveShieldsTabHelper", "isBraveShieldsEnabled", "setBraveShieldsEnabled",
        "brave_icon"}
ADDRESS = re.compile(r"\bbrave(software)?(?=\.(com|app|org|io|software)\b)|(?<=\bsearch\.)brave\b")
DATA = re.compile(r"/Tests/.*\.(txt|json|dat|html|js)$|^ios/third_party/|/resources/shields/|/ContentBlocker/Lists/|/LICENSE")


def renamed(word):
    return word.replace("Brave", "Sumo").replace("brave", "sumo").replace("BRAVE", "SUMO")


def text(path):
    """The text of a file and its encoding, or None for a picture or a link."""
    if os.path.islink(path):
        return None, None
    data = open(path, "rb").read()
    encoding = "utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8"
    try:
        return data.decode(encoding), encoding
    except UnicodeDecodeError:
        return None, None


def words(paths):
    found = set()
    for path in paths:
        content, _ = text(path)
        found |= {w for w in WORD.findall(content or "") if "brave" in w.lower()}
    return found


def named(match, line):
    """Whether the word is Brave Search's name or part of an address."""
    return any(p.search(line, match.start(), match.end() + len(" Search")) for p in (SEARCH, ADDRESS))


def new_path(path, rename):
    return "/".join(WORD.sub(lambda m, part=part: rename(m, part), part) for part in path.split("/"))


def tracked(tree):
    os.chdir(tree)
    listed = subprocess.run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], capture_output=True, text=True,
                            check=True).stdout.split("\0")
    return [f for f in listed if f and os.path.lexists(f)]


def rename(tree):
    """Gives the iPhone code of a whole checkout Sumo's name: texts, files and folders."""
    files = tracked(tree)
    ours = [f for f in files if ENGINE.match(f)]
    shared = words(f for f in files if not ENGINE.match(f) and not NOT_CODE.match(f)) - OURS
    keep = (shared & words(f for f in ours if not f.startswith(APP))) - {"Brave", "brave", "BRAVE"}

    def in_app(match, line):
        word = match[0]
        return word if "brave" not in word.lower() or word in keep or named(match, line) else renamed(word)

    def in_engine(match, line):
        word = match[0]
        if word == "brave":
            name = line[:match.start()].endswith("com.") or line.startswith(("-ios", "://"), match.end())
            return "sumo" if name else word
        if "brave" not in word.lower() or word in shared and word != "Brave":
            return word
        return word if named(match, line) else renamed(word)

    for f in ours:
        rule = in_app if f.startswith(APP) else in_engine
        old, encoding = (None, None) if DATA.search(f) else text(f)
        if old and "brave" in old.lower():
            new = "\n".join(line if NOTICE.search(line) else WORD.sub(lambda m, line=line: rule(m, line), line)
                            for line in old.split("\n"))
            if new != old:
                with open(f, "w", encoding=encoding, newline="") as out:
                    out.write(new)
        elif os.path.islink(f):
            target = os.readlink(f)
            os.remove(f)
            os.symlink(new_path(target, in_app), f)
        new = new_path(f, rule)
        if new != f:
            os.makedirs(os.path.dirname(new), exist_ok=True)
            os.rename(f, new)
    for folder, _, _ in os.walk("ios", topdown=False):
        if not os.listdir(folder):
            os.rmdir(folder)


def addresses(tree):
    """The lines outside the tests that hold an address of Brave's, except Brave Search's."""
    return [f"{f}: {line.strip()[:150]}" for f in tracked(tree) if ENGINE.match(f) and not DATA.search(f) and "test" not in f.lower()
            for line in (text(f)[0] or "").split("\n")
            if ADDRESS.search(re.sub(r"search\.brave|brave\.com\.cer", "", line)) and not NOTICE.search(line)]
