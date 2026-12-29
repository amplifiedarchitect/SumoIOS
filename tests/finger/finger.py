#!/usr/bin/python3
# Copyright 2026 Amplified Architect
"""finger.py: uses Sumo in the simulator as a person does. Runs on the Mac, over the test in Finger/.

  finger.py build                     builds the driver
  finger.py start                     starts it on the simulator "Sumo test"
  finger.py do ACT [ON] [TEXT] [-s N] one act: launch, front, home, tap NAME, type NAME TEXT, see NAME, words, tree,
                                      point X,Y, hold X,Y and drag X,Y,X,Y (parts of the screen), fold DEGREES,
                                      quit. TEST_RUNNER_APP=ID at the start: another app than Sumo
  finger.py shot FILE                 a picture of the screen"""
import json
import os
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FOLDER = "/tmp/sumo-finger"
BUILT = os.path.expanduser("~/sumo-build/ios.noindex/finger")
PHONE = os.environ.get("PHONE", "Sumo test")


def xcodebuild(action):
    return ["nice", "-n", "19", "xcodebuild", action, "-project", f"{HERE}/Finger.xcodeproj", "-scheme", "Finger",
            "-destination", f"platform=iOS Simulator,name={PHONE}", "-derivedDataPath", BUILT, "-quiet"]


def do(act, on=None, text=None, seconds=None):
    path = f"{FOLDER}/reply.json"
    number = int(time.time() * 10)
    with open(f"{FOLDER}/next", "w") as f:
        json.dump({k: v for k, v in dict(id=number, act=act, on=on, text=text, seconds=seconds).items() if v is not None}, f)
    os.replace(f"{FOLDER}/next", f"{FOLDER}/command.json")
    end = time.time() + 90 + (seconds or 0)
    while time.time() < end:
        try:
            with open(path) as f:
                reply = json.load(f)
            if reply["id"] == number:
                return reply["answer"]
        except (OSError, ValueError):
            pass
        time.sleep(0.1)
    return "no answer from the driver"


def end_driver():
    """Two drivers on one phone end each other."""
    try:
        with open(f"{FOLDER}/driver.pid") as f:
            os.killpg(int(f.read()), signal.SIGTERM)
        time.sleep(3)
    except (OSError, ValueError):
        pass


def main():
    args = sys.argv[1:]
    seconds = None
    if "-s" in args:
        i = args.index("-s")
        seconds = float(args[i + 1])
        del args[i:i + 2]
    os.makedirs(FOLDER, exist_ok=True)
    if args[0] == "build":
        return subprocess.run(xcodebuild("build-for-testing")).returncode
    if args[0] == "start":
        end_driver()
        for name in ("command.json", "reply.json"):
            if os.path.exists(f"{FOLDER}/{name}"):
                os.remove(f"{FOLDER}/{name}")
        with open(f"{FOLDER}/driver.log", "w") as log:
            driver = subprocess.Popen(xcodebuild("test-without-building"), stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                                      start_new_session=True, env={**os.environ, "TEST_RUNNER_FINGER": FOLDER})
        with open(f"{FOLDER}/driver.pid", "w") as f:
            f.write(str(driver.pid))
        print(do("launch", seconds=150))
        return 0
    if args[0] == "shot":
        return subprocess.run(["xcrun", "simctl", "io", PHONE, "screenshot", "--type=jpeg", args[1]], capture_output=True).returncode
    if args[1] == "drag":
        args[2:] = [",".join(args[2:])]
    answer = do(*args[1:], seconds=seconds)
    print(answer)
    return 1 if answer in ("missing", "unknown command", "no answer from the driver") else 0


if __name__ == "__main__":
    sys.exit(main())
