"""A stand-in for a model that always does the same steps, to test the assistant's tabs: python3 steps_model.py PORT [links].

It talks as an OpenAI-compatible service. It opens an article, uses its search box (the phone's own assistant), opens a
second page in a new tab, looks at it and answers with a link: time enough for the tester to go to another tab. The last picture it
gets is kept as picture.jpg. It works for the phone's own assistant and for the PC's.

With "links" the phone's assistant reads a list of items and answers with the first of them and with the page, by their
numbers, and with a number that leads nowhere: its name has to stay as words."""
import base64
import http.server
import json
import re
import sys
import time

FIRST, SECOND = "https://en.wikipedia.org/wiki/Eiffel_Tower", "https://example.com"

def control(results, word):
    """The number of a control in the page's text as the phone's assistant last read it."""
    return next((int(n) for text in reversed(results) for n in re.findall(rf"^.*(?:{word}).*\[(\d+)\]", text, re.I | re.M)), 1)


PHONE = [
    ("navigate", lambda _: {"url": FIRST}),
    ("wait", lambda _: {"seconds": 5}),
    ("click", lambda r: {"control": control(r, "search")}),
    ("wait", lambda _: {"seconds": 2}),
    ("read", lambda _: {}),
    ("type", lambda r: {"control": control(r, "combobox|searchbox|textbox"), "text": "Golden Gate Bridge", "enter": True}),
    ("wait", lambda _: {"seconds": 3}),
    ("navigate", lambda _: {"url": SECOND, "new_tab": True}),
    ("screenshot", lambda _: {}),
    ("wait", lambda _: {"seconds": 5}),
    ("read", lambda _: {}),
]


LIST = "https://books.toscrape.com/"
if sys.argv[2:] == ["links"]:
    PHONE = [("navigate", lambda _: {"url": LIST}), ("wait", lambda _: {"seconds": 3}), ("read", lambda _: {})]


def answer(results):
    if sys.argv[2:] != ["links"]:
        return f"[The article]({FIRST})"
    shop = re.findall(r"^.*\[(\d+)\]$", results[-1].split("\n")[0])[0]
    return f"[A Light in the Attic](#{control(results, 'A Light in the')}) from [the shop](#{shop}), not [a wrong number](#99999)"


def own(results):
    """The number of the page that the PC takes for the assistant's: the last one it was told about, or the first."""
    found = re.findall(r"page\W+(\d+)", " ".join(results[1:]), re.I)
    return int(found[-1]) if found else 1


PC = [
    ("tabs", lambda _: {"action": "list"}),
    ("navigate", lambda r: {"action": "url", "url": FIRST, "page": own(r)}),
    ("wait", lambda r: {"for": "time", "value": 8000, "page": own(r)}),
    ("snapshot", lambda r: {"page": own(r)}),
    ("wait", lambda r: {"for": "time", "value": 5000, "page": own(r)}),
    ("grep", lambda r: {"pattern": "330", "over": "content", "page": own(r)}),
]


class Model(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        print(time.strftime("%T"), "asked for the models", flush=True)
        self.reply("application/json", json.dumps({"object": "list", "data": [{"id": "steps", "object": "model"}]}))

    def do_POST(self):
        asked = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        messages = asked.get("messages", [])
        # A picture comes in a message of its own after the step that took it.
        last = max((i for i, m in enumerate(messages) if m["role"] == "user" and "image_url" not in str(m)), default=0)
        for picture in re.findall(r"data:image/\w+;base64,([\w+/=]+)", str(messages[last:])):
            open("picture.jpg", "wb").write(base64.b64decode(picture))
        results = [str(m.get("content")) for m in messages[last:] if m["role"] == "tool"]
        names = {tool["function"]["name"] for tool in asked.get("tools") or []}
        steps = PC if "snapshot" in names else PHONE if names else []
        if len(results) < len(steps):
            name, fields = steps[len(results)]
            call = {"name": name, "arguments": json.dumps(fields(results))}
            delta = {"tool_calls": [{"index": 0, "id": f"call_{len(messages)}", "type": "function", "function": call}]}
            end = "tool_calls"
        else:
            delta, end = {"content": f"Finished {len(steps)} steps. {answer(results)}"}, "stop"
        print(time.strftime("%T"), delta, "| last result:", (results or [""])[-1][:300].replace("\n", " / "), flush=True)
        time.sleep(1)
        head = {"id": "steps", "object": "chat.completion.chunk", "created": 0, "model": "steps"}
        lines = [{"delta": {"role": "assistant", **delta}, "index": 0, "finish_reason": None}, {"delta": {}, "index": 0, "finish_reason": end}]
        if asked.get("stream"):
            self.reply("text/event-stream", "".join(f"data: {json.dumps({**head, 'choices': [line]})}\n\n" for line in lines) + "data: [DONE]\n\n")
        else:
            choice = {"index": 0, "message": {"role": "assistant", **delta}, "finish_reason": end}
            self.reply("application/json", json.dumps({**head, "object": "chat.completion", "choices": [choice]}))

    def reply(self, kind, text):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(text.encode())))
        self.end_headers()
        self.wfile.write(text.encode())

    def log_message(self, *_):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Model).serve_forever()
