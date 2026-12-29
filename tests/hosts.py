"""Shows which servers the app talks to by itself: python3 hosts.py SECONDS < NAMES (on the Mac, the app in a simulator).

It starts the app anew and notes every address that its processes connect to. NAMES, one server name a line, are looked
up to give the addresses their names back; an address without one is shown as it is."""
import concurrent.futures
import re
import socket
import subprocess
import sys
import time

APP = "com.sumo.browser"


def out(*words):
    return subprocess.run(words, capture_output=True, text=True).stdout


def addresses(name):
    try:
        return name, {entry[4][0] for entry in socket.getaddrinfo(name, 443, type=socket.SOCK_STREAM)}
    except (OSError, UnicodeError):
        return name, set()


def ours():
    """The processes of the simulator's app and of its web engine."""
    lines = out("ps", "-axo", "pid=,command=").splitlines()
    return [line.split()[0] for line in lines if re.search(r"CoreSimulator.*(Client\.app|WebKit\.(Networking|WebContent))", line)]


def main():
    names = sorted({line.strip() for line in sys.stdin if "." in line})
    subprocess.run(["xcrun", "simctl", "terminate", "booted", APP], capture_output=True)
    subprocess.run(["xcrun", "simctl", "launch", "booted", APP], check=True, capture_output=True)
    seen = {}
    end = time.time() + float(sys.argv[1])
    while time.time() < end:
        for line in out("lsof", "-nP", "-i", "-a", "-p", ",".join(ours())).splitlines():
            found = re.search(r"^(\S+).*->\[?([0-9a-f.:]+?)\]?:(\d+)", line)
            if found and not found[2].startswith("127.") and found[2] != "::1":
                seen.setdefault((found[2], found[3]), found[1])
        time.sleep(0.2)
    known = {}
    with concurrent.futures.ThreadPoolExecutor(32) as pool:
        for name, found in pool.map(addresses, names):
            for address in found:
                known.setdefault(address, []).append(name)
    for (address, port), process in sorted(seen.items()):
        print(process, address, port, " ".join(known.get(address, ["?"]))[:200])
    print(len(seen), "servers in", sys.argv[1], "seconds")


main()
