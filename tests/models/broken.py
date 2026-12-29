#!/usr/bin/env python3
# Copyright 2026 Amplified Architect
"""Whether the phone agent tells a whole answer of a cloud model from one that broke off.

  broken.py PROGRAM      the program that build.sh made"""
import http.server
import json
import subprocess
import sys
import threading

ANSWER = "7431, 58, empty"
# What each API sends after the words, by the way the answer ends.
ENDS = {
    "/chat/completions": {
        "whole": {"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]},
        "too long": {"choices": [{"index": 0, "delta": {}, "finish_reason": "length"}]},
    },
    "/responses": {
        "whole": {"type": "response.completed", "response": {}},
        "too long": {"type": "response.incomplete", "response": {"incomplete_details": {"reason": "max_output_tokens"}}},
    },
    "/messages": {
        "whole": {"type": "message_delta", "delta": {"stop_reason": "end_turn"}},
        "too long": {"type": "message_delta", "delta": {"stop_reason": "max_tokens"}},
    },
}
WORDS = {
    "/chat/completions": [{"choices": [{"index": 0, "delta": {"content": ANSWER}, "finish_reason": None}]}],
    "/responses": [{"type": "response.output_text.delta", "delta": ANSWER}],
    "/messages": [
        {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}},
        {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": ANSWER}},
        {"type": "content_block_stop", "index": 0},
    ],
}
# What the program has to say for each.
EXPECTED = {"whole": ANSWER, "too long": "too long", "cut off": "cut off"}


class Server(http.server.BaseHTTPRequestHandler):
    end = ""

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        last = ENDS[self.path].get(Server.end)
        for event in WORDS[self.path] + ([last] if last else []):
            self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())

    def log_message(self, *_):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
threading.Thread(target=server.serve_forever, daemon=True).start()
wrong = 0
for Server.end, words in EXPECTED.items():
    said = subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}", "test"], capture_output=True, text=True, timeout=60)
    lines = [line for line in said.stdout.splitlines() if "|" in line and not line.startswith("SIGNED")]
    for line in lines:
        right = words in line
        wrong += not right
        print("ok   " if right else "WRONG", f"{Server.end:9}", line[6:])
    wrong += len(lines) != len(ENDS)
sys.exit(wrong > 0)
