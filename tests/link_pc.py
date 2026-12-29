#!/usr/bin/env python3
# Copyright 2026 Amplified Architect
"""link_pc.py: a computer for the iPhone app to link with: a real Sumo of its own, headless, with a model.

  link_pc.py SUMO_DIR FOLDER MODEL_URL MODEL

SUMO_DIR: an unpacked Sumo for Linux. FOLDER: gets its profile and what this says. It runs until FOLDER/stop is there.
FOLDER/ask holds one word at a time, answered in FOLDER/answer: code (a new code to type), state, shot, js EXPRESSION, off and on (it
closes and starts again with what it had)."""
import importlib.util
import json
import os
import shutil
import sys
import time

SCRIPTS = os.environ["SUMO_REPO"] + "/packages/browser/sumo/scripts"  # the browser's repository
sys.path.insert(0, SCRIPTS)
spec = importlib.util.spec_from_file_location("computers", SCRIPTS + "/verify-link-computers.py")
computers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(computers)


def answered(pc, word, rest):
    if word in ("off", "on"):
        pc.stop() if word == "off" else pc.start()
        return {"is": word}
    if word == "js":
        return {"js": pc.js(rest)}
    if word == "shot":
        pc.shot(rest or "pc")
        return {"shot": rest or "pc"}
    pc.go(computers.SETTINGS)
    if word == "code":
        pc.click("Pair device")
        pc.click("Code for a phone", 60)
        return {"code": computers.wait_for(lambda: pc.read("sumo-link-code"), 60)}
    return {"text": pc.text()}


def main():
    sumo, folder, url, model = sys.argv[1:]
    os.makedirs(folder, exist_ok=True)
    computers.WORK = folder
    computers.PORT = 9860
    shutil.rmtree(os.path.join(folder, "linux"), ignore_errors=True)
    pc = computers.Computer("linux", sumo)
    answer, ask, stop = (f"{folder}/{name}" for name in ("answer", "ask", "stop"))

    def say(what):
        with open(answer + ".new", "w") as f:
            json.dump(what, f)
        os.replace(answer + ".new", answer)
        print(time.strftime("%T"), json.dumps(what)[:300], flush=True)

    try:
        pc.start()
        has_model = pc.use("local", {"type": "llama-cpp", "name": "Test", "modelId": model, "baseUrl": url,
                                     "contextWindow": 131072, "supportsImages": True})
        say({"ready": pc.link_on(), "model": has_model, "status": pc.read("sumo-link-status")})
        while not os.path.exists(stop):
            if not os.path.exists(ask):
                time.sleep(0.3)
                continue
            os.replace(ask, ask + ".taken")
            with open(ask + ".taken") as f:
                word, _, rest = f.read().strip().partition(" ")
            try:
                say(answered(pc, word, rest))
            except OSError:  # the page's connection had ended
                pc.next_tab()
                say(answered(pc, word, rest))
    finally:
        pc.stop()
        print("the test computer is closed", flush=True)


if __name__ == "__main__":
    main()
