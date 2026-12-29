"""What the iPhone's assistant must do with a page, whichever program runs it."""
import sys

failed = []


def check(what, got, want):
    ok = want(got) if callable(want) else got == want
    print(("ok    " if ok else "FAIL  ") + what + ("" if ok else f": {got!r}"))
    if not ok:
        failed.append(what)


class Refused(Exception):
    pass


class Tab:
    """The page as the PC sees it: DevTools commands in, answers out. `send` is the browser's own."""

    def send(self, method, **params):
        raise NotImplementedError

    def evaluate(self, expression, **params):
        return self.send("Runtime.evaluate", **{"expression": expression, "returnByValue": True, **params})

    def refusal(self, method, **params):
        """Why a command is refused."""
        try:
            return f"answered {self.send(method, **params)}"
        except Refused as refused:
            return str(refused)

    def value(self, expression):
        return self.evaluate(expression)["result"].get("value")

    def tree(self):
        return self.send("Accessibility.getFullAXTree")["nodes"]

    def find(self, role, name):
        found = [n for n in self.tree() if n["role"]["value"] == role and n["name"]["value"] == name]
        assert found, f"no {role} {name!r} in " + outline(self.tree())
        return found[0]

    def center(self, node):
        quad = self.send("DOM.getContentQuads", backendNodeId=node["backendDOMNodeId"])["quads"][0]
        return sum(quad[::2]) / 4, sum(quad[1::2]) / 4

    def click(self, role, name, **more):
        node = self.find(role, name)
        self.send("DOM.scrollIntoViewIfNeeded", backendNodeId=node["backendDOMNodeId"])
        x, y = self.center(node)
        return self.press(x, y, **more)

    def press(self, x, y, **more):
        answer = {}
        for kind in ("mouseMoved", "mousePressed", "mouseReleased"):
            answer = self.send("Input.dispatchMouseEvent", type=kind, x=x, y=y, **{"button": "left", "clickCount": 1, **more})
        return answer

    def key(self, key, code=0, modifiers=0, text=""):
        for kind in ("keyDown", "keyUp"):
            self.send("Input.dispatchKeyEvent", type=kind, key=key, windowsVirtualKeyCode=code, modifiers=modifiers, **({"text": text} if text and kind == "keyDown" else {}))

    def type(self, text):
        for char in text:
            self.send("Input.dispatchKeyEvent", type="keyDown", key=char)
            self.send("Input.dispatchKeyEvent", type="char", key=char, text=char)
            self.send("Input.dispatchKeyEvent", type="keyUp", key=char)


def outline(nodes):
    by_id = {n["nodeId"]: n for n in nodes}
    lines = []

    def walk(node, depth):
        states = " ".join(f"{p['name']}={p['value']['value']}" for p in node.get("properties", []))
        lines.append("  " * depth + f"{node['role']['value']} {node['name']['value']!r} {states} {node.get('value', {}).get('value', '')}")
        for child in node.get("childIds", []):
            walk(by_id[child], depth + 1)

    walk(nodes[0], 0)
    return "\n".join(lines)


def states(node):
    return {p["name"]: p["value"]["value"] for p in node["properties"]}


def tree_checks(tab):
    nodes = tab.tree()
    if "-v" in sys.argv:
        print(outline(nodes))
    has = lambda role, name: any(n["role"]["value"] == role and n["name"]["value"] == name for n in nodes)
    for role, name in [
        ("heading", "Test shop"), ("link", "Help page"), ("button", "Add to cart"), ("button", "Close"), ("textbox", "Your name"),
        ("textbox", "Note"), ("checkbox", "I agree"), ("combobox", "Color"), ("option", "Green"), ("searchbox", "Search the shop"),
        ("button", "In the shadow"), ("button", "Slotted"), ("image", "A red shoe"), ("DisclosureTriangle", "More"), ("slider", "Volume"),
        ("navigation", "Main menu"), ("switch", "Night mode"), ("textbox", "Message"),
    ]:
        check(f"tree has {role} {name!r}", has(role, name), True)
    for name in ("Hidden one", "Off screen reader", "Folded away", "Not shown"):
        check(f"tree leaves out {name!r}", any(n["name"]["value"] == name for n in nodes), False)
    check("states of the heading", states(tab.find("heading", "Test shop")), {"level": 1})
    check("states of the check box", states(tab.find("checkbox", "I agree")), {"checked": "false", "required": True})
    check("a link says where it goes", states(tab.find("link", "Help page"))["url"], lambda url: url.endswith("://shop.test/help"))
    check("a disabled button", states(tab.find("button", "Sold out")), {"disabled": True})
    check("a password is not told", tab.find("textbox", "Password")["value"]["value"], "••••••")
    check("a list tells its choice", tab.find("combobox", "Color")["value"]["value"], "Red")
    check("a clickable box keeps its words", [n["name"]["value"] for n in nodes if n["role"]["value"] == "StaticText"], ["Buy now", "First card"])


def handle_checks(tab):
    node = tab.find("button", "Add to cart")["backendDOMNodeId"]
    handle = tab.send("DOM.resolveNode", backendNodeId=node)["object"]["objectId"]
    called = tab.send("Runtime.callFunctionOn", functionDeclaration="function (more) { return this.textContent + more }", objectId=handle, arguments=[{"value": "!"}], returnByValue=True)
    check("a function runs on an element", called["result"]["value"], "Add to cart!")
    check("a handle leads back to its node", tab.send("DOM.describeNode", objectId=handle)["node"]["backendNodeId"], node)
    listed = tab.evaluate("['a', document.body]", returnByValue=False, objectGroup="g")["result"]
    items = tab.send("Runtime.getProperties", objectId=listed["objectId"], ownProperties=True)["result"]
    check("a list gives its items", (items[0]["value"]["value"], items[1]["value"]["subtype"]), ("a", "node"))
    tab.send("Runtime.releaseObjectGroup", objectGroup="g")
    check("a released handle is gone", tab.refusal("Runtime.getProperties", objectId=listed["objectId"]), "Could not find object with given id")
    check("an error comes back as one", tab.evaluate("missing.thing")["exceptionDetails"]["exception"]["description"], lambda d: "missing" in d)
    check("a promise is waited for", tab.evaluate("Promise.resolve(7)", awaitPromise=True)["result"]["value"], 7)


def mouse_checks(tab):
    tab.click("button", "Add to cart")
    check("a click reaches the button", tab.value("log.join(' ')"), lambda log: log.endswith("pointerdown mousedown pointerup mouseup click"))
    tab.click("checkbox", "I agree")
    check("a click ticks the box", states(tab.find("checkbox", "I agree"))["checked"], "true")
    tab.click("button", "In the shadow")
    check("a click reaches into a shadow root", tab.value("document.body.dataset.shadow"), "yes")
    tab.click("button", "Add to cart", clickCount=2)
    check("a double click", tab.value("log.includes('dblclick')"), True)
    tab.click("link", "Jump")
    check("a click follows a link", tab.value("location.hash"), "#end")
    tab.value("scrollTo(0, 0)")
    tab.send("Input.dispatchMouseEvent", type="mouseWheel", x=100, y=100, deltaX=0, deltaY=300)
    check("the wheel scrolls the page", tab.value("scrollY"), 300)
    tab.value("scrollTo(0, 0)")
    source, target = tab.value("[...document.querySelectorAll('.card')].map((c) => { const r = c.getBoundingClientRect(); return [r.x + 5, r.y + 5] })")
    tab.send("Input.dispatchMouseEvent", type="mousePressed", x=source[0], y=source[1], button="left", buttons=1)
    for x, y in [(source[0] + 10, source[1]), target]:
        tab.send("Input.dispatchMouseEvent", type="mouseMoved", x=x, y=y, button="left", buttons=1)
    tab.send("Input.dispatchMouseEvent", type="mouseReleased", x=target[0], y=target[1], button="left")
    check("a card is dragged onto another", tab.value("document.body.dataset.dropped"), "first")


def keyboard_checks(tab):
    tab.click("textbox", "Your name")
    tab.type("Ada L")
    check("typing in a field", tab.value("document.querySelector('#name').value"), "Ada L")
    check("the page hears each letter", tab.value("inputs"), 5)
    tab.key("a", 65, modifiers=2)
    tab.key("Backspace", 8)
    check("the field is cleared", tab.value("document.querySelector('#name').value"), "")
    tab.type("Ada")
    tab.key("Tab", 9, text="\t")
    check("Tab goes to the next field", tab.value("document.activeElement.id"), "note")
    check("the field tells its change when left", tab.value("document.body.dataset.changed"), "Ada")
    tab.type("one")
    tab.send("Input.insertText", text="\n")
    tab.type("two")
    check("a line break in a text area", tab.value("document.querySelector('#note').value"), "one\ntwo")
    tab.key("ArrowLeft", 37)
    tab.type("-")
    check("an arrow moves the caret", tab.value("document.querySelector('#note').value"), "one\ntw-o")
    tab.click("textbox", "Message")
    tab.type("hi")
    tab.send("Input.insertText", text="\n")
    tab.type("you")
    check("typing in an editor", tab.value("document.querySelector('#editor').innerText.trim()"), "hi\nyou")
    tab.click("searchbox", "Search the shop")
    tab.type("shoes")
    tab.key("Enter", 13, text="\r")
    check("Enter sends the form", tab.value("document.body.dataset.sent"), "shoes")
    tab.click("textbox", "Digits")
    tab.type("1a2")
    check("a key that the page refuses is not typed", tab.value("document.querySelector('#digits').value"), "12")
    tab.send("DOM.focus", backendNodeId=tab.find("slider", "Volume")["backendDOMNodeId"])
    tab.key("ArrowRight", 39)
    check("an arrow moves a slider", tab.value("document.querySelector('#volume').value"), "51")
    tab.send("DOM.focus", backendNodeId=tab.find("combobox", "Color")["backendDOMNodeId"])
    tab.key("ArrowDown", 40)
    check("an arrow picks from a list", tab.find("combobox", "Color")["value"]["value"], "Green")
    tab.send("DOM.focus", backendNodeId=tab.find("Date", "Day")["backendDOMNodeId"])
    tab.send("Input.insertText", text="2026-12-25")
    check("a date field takes a date", tab.value("document.querySelector('#day').value"), "2026-12-25")


def inner_page_checks(tab, same):
    """`same` answers for the frame of the same site."""
    button = same.find("button", "Inside")
    tab.send("DOM.scrollIntoViewIfNeeded", backendNodeId=button["backendDOMNodeId"])
    tab.press(*tab.center(button))
    check("a click reaches into a frame of the same site", same.tree()[1]["name"]["value"], "pressed")


def end():
    print(f"{len(failed)} failed" if failed else "all passed")
    return bool(failed)
