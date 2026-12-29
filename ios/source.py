#!/usr/bin/env python3
# Copyright 2026 Amplified Architect
"""source.py apply TREE | export TREE: Sumo's iPhone source, from Brave's and back.

apply   TREE is a clean checkout of Brave's tag. Gives the iPhone code Sumo's name (a commit), then takes out removed.txt,
        applies patches/, copies overlay/ and puts the translations right with texts.py (a second commit).
export  TREE is an applied tree with changes: writes removed.txt, patches/ and overlay/ again from it.
"""
import glob
import os
import shutil
import subprocess
import sys

import names
import texts

HERE = os.path.dirname(os.path.realpath(__file__))
REMOVED, PATCHES, OVERLAY = (os.path.join(HERE, n) for n in ("removed.txt", "patches", "overlay"))
APP = "ios/sumo-ios"
RENAMED = "The iPhone code in Sumo's names"
COMMIT = ["-c", "user.name=Sumo", "-c", "user.email=", "-c", "core.hooksPath=/dev/null", "commit", "-q", "--no-verify", "-m"]


def git(*args, **more):
    return subprocess.run(["git", "-c", "core.autocrlf=false", *args], check=True, stdout=subprocess.PIPE, **more).stdout


def apply(tree):
    names.rename(tree)
    git("add", "-A", "-f")   # Brave tracks files that its .gitignore names
    git(*COMMIT, RENAMED)
    for path in open(REMOVED).read().splitlines():
        shutil.rmtree(path) if path.endswith("/") else os.remove(path)
    git("apply", "--whitespace=nowarn", *sorted(glob.glob(PATCHES + "/*.patch")))
    shutil.copytree(OVERLAY, ".", dirs_exist_ok=True, copy_function=shutil.copyfile)   # not their modes
    texts.clean(APP)
    left = names.addresses(tree)
    if left:
        sys.exit("Addresses of Brave's that no patch takes out:\n" + "\n".join(left))
    git("add", "-A", "-f")
    git(*COMMIT, "Sumo for iPhone")


def folders(removed, base):
    """The removed files, with a folder in place of its files where nothing of it is left."""
    kept = {folder for f in base - removed for folder in parents(f)}
    return sorted({next((d for d in parents(f) if d not in kept), f) for f in removed})


def parents(path):
    parts = path.split("/")
    return ["/".join(parts[:n]) + "/" for n in range(1, len(parts))]


def export(tree):
    base = git("log", "-1", "--format=%H", "--fixed-strings", "--grep", RENAMED).decode().strip()
    git("add", "-A")
    changes = git("diff", "--cached", "--no-renames", "--name-status", "-z", base).decode().split("\0")[:-1]
    changes = dict(zip(changes[1::2], changes[::2]))
    binary = {line.split("\t")[2] for line in git("diff", "--cached", "--no-renames", "--numstat", "-z", base).decode().split("\0")
              if line.startswith("-\t")}
    whole = {f for f, how in changes.items() if how == "A" or how != "D" and (f in binary or os.path.exists(f"{OVERLAY}/{f}"))}
    removed = {f for f, how in changes.items() if how == "D"}
    shown = texts.Shown(APP)

    with open(REMOVED, "w") as out:
        out.writelines(f + "\n" for f in folders(removed, set(git("ls-tree", "-r", "-z", "--name-only", base).decode().split("\0")[:-1])))
    shutil.rmtree(PATCHES, ignore_errors=True)
    os.makedirs(PATCHES)
    for f in sorted(changes.keys() - removed - whole):
        if f.endswith(".strings"):
            if shown.ours(os.path.basename(f), texts.decode(git("show", f"{base}:{f}"))[0]) != texts.read(f)[0]:
                print("translations are changed in texts.py, not by hand:", f)
            continue
        with open(f"{PATCHES}/{f.replace('/', '-')}.patch", "wb") as out:
            out.write(git("diff", "--cached", "--no-renames", "--full-index", "--src-prefix=a/", "--dst-prefix=b/", base, "--", f))
    for f in whole:
        os.makedirs(os.path.dirname(f"{OVERLAY}/{f}"), exist_ok=True)
        shutil.copyfile(f, f"{OVERLAY}/{f}")
    for folder, _, files in os.walk(OVERLAY):
        for f in (os.path.relpath(os.path.join(folder, n), OVERLAY) for n in files):
            if f not in whole:
                print("in the overlay, not in the tree:", f)
    print(f"{len(removed)} removed, {len(os.listdir(PATCHES))} patches, {len(whole)} whole files")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("apply", "export"):
        sys.exit(__doc__)
    os.chdir(sys.argv[2])
    {"apply": apply, "export": export}[sys.argv[1]](os.getcwd())
