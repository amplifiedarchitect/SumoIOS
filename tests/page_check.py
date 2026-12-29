# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright==1.60.0"]
# ///
"""The iPhone's page script alone, in WebKit on this computer.

  WEBKIT=/path/to/webkit uv run tests/page_check.py
"""
import json
import os
import pathlib
import sys

from playwright.sync_api import Error, sync_playwright

import checks
from checks import check

TESTS = pathlib.Path(__file__).parent
SOURCES = TESTS.parent / "ios/overlay/ios/sumo-ios/Sources/SumoAssistant/Page"
SCRIPT = "\n".join((SOURCES / name).read_text() for name in ("nodes.js", "tree.js", "input.js", "page.js"))


class Tab(checks.Tab):
    def __init__(self, frame):
        self.frame = frame

    def send(self, method, **params):
        code = params.get("functionDeclaration") or (f"() => ({params['expression']})" if "expression" in params else "null")
        try:
            return json.loads(self.frame.evaluate(f"async () => sumoPage.answer({json.dumps(method)}, {json.dumps(params)}, ({code}))"))
        except Error as error:
            raise checks.Refused(str(error).splitlines()[0].removeprefix("Frame.evaluate: Error: ").removeprefix("Page.evaluate: Error: "))

    def place(self):
        return json.loads(self.frame.evaluate("sumoPage.place()"))


def frame_checks(tab, same, other):
    check("a frame of the same site is part of the page", same.place()["outermost"], [])
    frame = tab.find("Iframe", "Another site")["backendDOMNodeId"]
    path = tab.send("DOM.describeNode", backendNodeId=frame)["node"]["framePath"]
    check("a frame is found by its place", other.place(), {"path": path, "outermost": path})
    tab.send("DOM.scrollIntoViewIfNeeded", backendNodeId=frame)
    box = tab.send("DOM.getBoxModel", backendNodeId=frame)["model"]["border"]
    answer = tab.press(box[0] + 40, box[1] + 35)["elsewhere"]
    check("another site's frame is named, not touched", answer["framePath"], path)
    other.press(answer["x"], answer["y"])
    check("a click goes on inside it", other.tree()[1]["name"]["value"], "pressed")


def serve(route):
    name = route.request.url.removesuffix("/").rpartition("/")[2]
    page = TESTS / "pages" / f"{'index' if name == 'shop.test' else name}.html"
    policy = "script-src 'unsafe-inline'; require-trusted-types-for 'script'"
    route.fulfill(body=page.read_text(), content_type="text/html", headers={"content-security-policy": policy})


with sync_playwright() as p:
    browser = p.webkit.launch(executable_path=os.environ.get("WEBKIT"))
    page = browser.new_context(viewport={"width": 390, "height": 844}, has_touch=True, is_mobile=True).new_page()
    # WebKit notes every look at another site's frame in the console; it is no error of the script.
    page.on("pageerror", lambda error: "Protocols, domains, and ports" in str(error) or check(str(error), "thrown", "nothing"))
    page.route("**/*", serve)
    page.add_init_script("globalThis.webkit = { messageHandlers: { sumoPage: { postMessage() {} } } };")
    page.add_init_script(f"(() => {{\n{SCRIPT}\n}})();")
    page.goto("https://shop.test/", wait_until="networkidle")
    tab = Tab(page.main_frame)
    same, other = (Tab(next(f for f in page.frames if f.url == f"https://{host}/inner")) for host in ("shop.test", "other.test"))
    for group in (checks.tree_checks, checks.handle_checks, checks.mouse_checks, checks.keyboard_checks):
        group(tab)
    checks.inner_page_checks(same, same)
    frame_checks(tab, same, other)
    browser.close()

sys.exit(checks.end())
