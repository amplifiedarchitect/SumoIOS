"""The iPhone's DevTools side with real WebKit pages, in the test browser of tests/host on a Mac.

  python3 tests/devtools_check.py ssh minimac sumo-build/tmp/assistant/host/run.sh
"""
import itertools
import json
import queue
import subprocess
import sys
import threading
import time

import checks
from checks import check

WAIT_S = 20


class Browser:
    """The test browser: one message a line, in and out."""

    def __init__(self, command):
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.ids = itertools.count(1)
        self.answers = {}
        self.events = []
        self.news = threading.Condition()
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        for line in self.process.stdout:
            message = json.loads(line)
            with self.news:
                if "id" in message:
                    self.answers[message["id"]] = message
                else:
                    self.events.append(message)
                self.news.notify_all()

    def user(self, does):
        """What the person at the browser does; it answers with the number of the tab in front."""
        before = len(self.events)
        self.process.stdin.write(does + "\n")
        self.process.stdin.flush()
        return self.event("front", since=before)["tab"]

    def ask(self, method, params=None, session=None):
        message = {"id": next(self.ids), "method": method, "params": params or {}}
        if session:
            message["sessionId"] = session
        self.process.stdin.write(json.dumps(message) + "\n")
        self.process.stdin.flush()
        return message["id"]

    def wait(self, what, test):
        with self.news:
            if not self.news.wait_for(test, WAIT_S):
                raise TimeoutError(f"no {what} in {WAIT_S} s; events: {[e['method'] for e in self.events]}")

    def answer(self, call):
        self.wait(f"answer to call {call}", lambda: call in self.answers)
        message = self.answers.pop(call)
        if "error" in message:
            raise checks.Refused(message["error"]["message"])
        return message["result"]

    def send(self, method, params=None, session=None):
        return self.answer(self.ask(method, params, session))

    def event(self, method, session=None, since=0):
        def find():
            return next((e for e in self.events[since:] if e["method"] == method and session in (None, e.get("sessionId"))), None)
        self.wait(method, find)
        return find()["params"]


class Tab(checks.Tab):
    """One session, or one frame of it."""

    def __init__(self, browser, session, frame=None):
        self.browser, self.session, self.frame = browser, session, frame

    def send(self, method, **params):
        if self.frame and method == "Accessibility.getFullAXTree":
            params["frameId"] = self.frame
        return self.browser.send(method, params, self.session)


def page_checks(browser, tab, target):
    tree = tab.send("Page.getFrameTree")["frameTree"]
    check("the page's frame has the tab's id", tree["frame"]["id"], target)
    check("the frame of the same site is in the page's tree", [c["frame"]["url"] for c in tree["childFrames"]], ["test://shop.test/inner"])
    same = Tab(browser, tab.session, tree["childFrames"][0]["frame"]["id"])
    checks.inner_page_checks(tab, same)

    attached = browser.event("Target.attachedToTarget", tab.session)
    other = Tab(browser, attached["sessionId"])
    check("the other site's frame has a session", attached["targetInfo"]["url"], "test://other.test/inner")
    frame = tab.find("Iframe", "Another site")["backendDOMNodeId"]
    check("its element leads to that session", tab.send("DOM.describeNode", backendNodeId=frame)["node"]["frameId"], attached["targetInfo"]["targetId"])
    tab.send("DOM.scrollIntoViewIfNeeded", backendNodeId=frame)
    box = tab.send("DOM.getBoxModel", backendNodeId=frame)["model"]["border"]
    tab.press(box[0] + 40, box[1] + 35)
    check("a click on the page goes on inside it", other.tree()[1]["name"]["value"], "pressed")

    context = tab.send("Page.createIsolatedWorld", frameId=target, worldName="w")["executionContextId"]
    check("the page does not see the assistant", tab.value("typeof sumoPage"), "undefined")
    check("the assistant does not see the page's scripts", tab.value("typeof log"), "object")
    check("nor in its own world", tab.evaluate("typeof log", contextId=context)["result"]["value"], "undefined")


def mute_checks(tab):
    """A field that gets the focus from the assistant's input must not bring the phone's keyboard up."""
    mode = "document.activeElement.id + ' ' + document.activeElement.inputMode"
    tab.click("textbox", "Your name")
    check("a field the assistant goes into is mute", tab.value(mode), "name none")
    tab.key("Tab", 9)
    check("so is the next one", tab.value(mode), "note none")
    check("the last one is as it was", tab.value("document.querySelector('#name').getAttribute('inputmode')"), None)
    tab.value("document.querySelector('#digits').inputMode = 'numeric', document.querySelector('#note').onclick = () => document.querySelector('#digits').focus()")
    tab.click("textbox", "Note")
    check("and one that the page goes into", tab.value(mode), "digits none")
    tab.click("textbox", "Your name")
    check("which gets its own keyboard back", tab.value("document.querySelector('#digits').inputMode"), "numeric")
    tab.value("document.querySelector('#note').onclick = null, document.querySelector('#digits').removeAttribute('inputmode')")
    for kind, name in (("combobox", "Color"), ("Date", "Day")):
        tab.send("DOM.focus", backendNodeId=tab.find("textbox", "Your name")["backendDOMNodeId"])
        tab.click(kind, name)
        check(f"a click goes into {name}", tab.value("document.activeElement.parentElement.firstChild.data.trim()"), name)


def order_checks(browser, tab):
    tab.click("textbox", "Your name")
    tab.key("a", 65, modifiers=2)
    tab.key("Backspace", 8)
    text = "The quick brown fox jumps over the lazy dog"
    calls = [
        browser.ask("Input.dispatchKeyEvent", {"type": kind, "key": char, **({"text": char} if kind == "char" else {})}, tab.session)
        for char in text for kind in ("keyDown", "char", "keyUp")
    ]
    started = time.monotonic()
    for call in calls:
        browser.answer(call)
    check(f"{len(calls)} keys sent at once keep their order ({time.monotonic() - started:.2f} s)", tab.value("document.querySelector('#name').value"), text)


def picture_checks(tab):
    import base64
    import struct

    def size(**params):
        data = base64.b64decode(tab.send("Page.captureScreenshot", format="png", **params)["data"])
        return struct.unpack(">II", data[16:24])
    shown = size()
    check("a picture of the view", shown[0] / shown[1], 390 / 844)
    check("a picture of the whole page", size(captureBeyondViewport=True), lambda s: s[0] == 390 and s[1] > 2000)
    part = size(clip={"x": 0, "y": 0, "width": 100, "height": 50, "scale": 1})
    check("a picture of a part", part[0] / part[1], 2)
    check("a sheet for printing", base64.b64decode(tab.send("Page.printToPDF")["data"])[:4], b"%PDF")


def dialog_checks(browser, tab):
    asked = browser.ask("Runtime.evaluate", {"expression": "confirm('Sure?')", "returnByValue": True}, tab.session)
    check("a question of the page is told", browser.event("Page.javascriptDialogOpening", tab.session)["message"], "Sure?")
    tab.send("Page.handleJavaScriptDialog", accept=True)
    check("the answer reaches the page", browser.answer(asked)["result"]["value"], True)
    browser.event("Page.javascriptDialogClosed", tab.session)


def navigation_checks(browser, tab, target):
    old = tab.find("button", "Add to cart")["backendDOMNodeId"]
    since = len(browser.events)
    tab.send("Page.navigate", url="test://other.test/inner")
    for event in ("Page.frameStartedLoading", "Page.frameNavigated", "Page.domContentEventFired", "Page.frameStoppedLoading"):
        browser.event(event, tab.session, since)
    check("the new page is told", browser.event("Page.frameNavigated", tab.session, since)["frame"]["url"], "test://other.test/inner")
    check("an element of the old page is gone", tab.refusal("DOM.getContentQuads", backendNodeId=old), "No node with given id found")
    since = len(browser.events)
    tab.evaluate("history.back()", returnByValue=False)
    browser.event("Page.frameNavigated", tab.session, since)
    check("back brings the old page", tab.value("location.host"), "shop.test")
    targets = browser.send("Target.getTargets")["targetInfos"]
    check("the tab is listed", [(t["targetId"], t["title"], t["attached"]) for t in targets], [(target, "Test shop", True)])
    since = len(browser.events)
    browser.send("Target.closeTarget", {"targetId": target})
    browser.event("Target.detachedFromTarget", since=since)
    check("a closed tab is gone", browser.send("Target.getTargets")["targetInfos"], [])


def place_checks(browser, tab):
    """The assistant has a tab of its own; the user goes where they like."""
    browser.user("start")
    other = browser.send("Target.createTarget", {"url": "test://other.test/inner"})["targetId"]
    second = Tab(browser, browser.send("Target.attachToTarget", {"targetId": other, "flatten": True})["sessionId"])
    browser.event("Page.frameStoppedLoading", second.session)

    def places():
        """The tab that the assistant takes for its own, and the one in front."""
        return tab.value("document.visibilityState"), second.value("document.visibilityState"), browser.user("front")

    check("the user watches: a new tab comes to the front", places(), ("hidden", "visible", 1))
    tab.value("document.title")
    check("reading another tab changes nothing", places(), ("hidden", "visible", 1))
    tab.send("Input.dispatchMouseEvent", type="mouseMoved", x=1, y=1, buttons=0)
    check("the user watches: work in another tab shows it", places(), ("visible", "hidden", 0))
    browser.user("show 1")
    tab.send("Input.dispatchMouseEvent", type="mouseMoved", x=2, y=2, buttons=0)
    check("the user has left: the assistant stays in its tab", places(), ("visible", "hidden", 1))
    third = browser.send("Target.createTarget", {"url": "test://other.test/inner"})["targetId"]
    check("the user has left: a new tab opens behind", places(), ("hidden", "hidden", 1))
    for target in (third, other):
        browser.send("Target.closeTarget", {"targetId": target})


def group_checks(browser, tab):
    """The tabs that a chat works in form a group, each put in once."""
    def joined(act):
        since = len(browser.events)
        act()
        browser.user("front")
        return [e["params"] for e in browser.events[since:] if e["method"] == "grouped"]

    title = "sumo/find-the-first-ferry-of"
    check("asking puts no tab in a group", joined(lambda: browser.user("ask Find the first ferry of the day!")), [])
    check("nor does reading the page", joined(lambda: tab.value("document.title")), [])
    move = {"type": "mouseMoved", "x": 3, "y": 3, "buttons": 0}
    check("the tab that it works in joins", joined(lambda: tab.send("Input.dispatchMouseEvent", **move)), [{"tab": 0, "title": title}])
    check("once", joined(lambda: tab.send("Input.dispatchMouseEvent", **move)), [])
    opened = []
    check("a tab that it opens joins too",
          joined(lambda: opened.append(browser.send("Target.createTarget", {"url": "test://other.test/inner"})["targetId"])),
          [{"tab": 1, "title": title}])
    browser.send("Target.closeTarget", {"targetId": opened[0]})


browser = Browser(sys.argv[1:])
target = browser.send("Target.createTarget", {"url": "test://shop.test/"})["targetId"]
session = browser.send("Target.attachToTarget", {"targetId": target, "flatten": True})["sessionId"]
tab = Tab(browser, session)
browser.event("Page.frameStoppedLoading", session)
tab.send("Target.setAutoAttach", autoAttach=True, waitForDebuggerOnStart=False, flatten=True)
for group in (checks.tree_checks, checks.handle_checks, checks.mouse_checks, checks.keyboard_checks):
    group(tab)
page_checks(browser, tab, target)
mute_checks(tab)
order_checks(browser, tab)
picture_checks(tab)
dialog_checks(browser, tab)
place_checks(browser, tab)
group_checks(browser, tab)
navigation_checks(browser, tab, target)
browser.process.stdin.close()
sys.exit(checks.end())
