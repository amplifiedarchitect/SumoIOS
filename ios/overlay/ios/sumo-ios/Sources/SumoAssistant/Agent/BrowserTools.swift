// Copyright 2026 Amplified Architect

import CoreGraphics
import Foundation

/// What an assistant on this phone can do in the browser.
@MainActor final class BrowserTools {
  private static func input(_ fields: JSONObject, required: [String] = []) -> String {
    JSON.text(["type": "object", "properties": fields, "required": required, "additionalProperties": false])
  }

  private static func field(_ type: String, _ about: String, _ choices: [String]? = nil) -> JSONObject {
    var field: JSONObject = ["type": type, "description": about]
    field["enum"] = choices
    return field
  }

  private static let control = field("integer", "The control's number, as the page's text gives it in [brackets].")

  static let all: [ToolSpec] = [
    ToolSpec(
      name: "tabs",
      about: "Lists the open tabs, moves you to one or closes one. The other tools work in the tab that you are in.",
      input: input([
        "action": field("string", "What to do. Default: list.", ["list", "move", "close"]),
        "tab": field("integer", "The tab's number, for move and close."),
      ])
    ),
    ToolSpec(
      name: "navigate",
      about: "Opens an address, or goes back, forward, or reloads. Answers with the new page's text.",
      input: input([
        "url": field("string", "The full address, starting with https://."),
        "new_tab": field("boolean", "Open it in a new tab."),
        "go": field("string", "Instead of an address.", ["back", "forward", "reload"]),
      ])
    ),
    ToolSpec(
      name: "read",
      about: "The page as text: its words, and its controls with their numbers. A long page comes in parts.",
      input: input([
        "part": field("integer", "Which part of a long page. Default: 1."),
        "find": field("string", "Only the lines with these words, and the lines around them."),
      ])
    ),
    ToolSpec(
      name: "click",
      about: "Taps a control. Answers with the page's text after it.",
      input: input(["control": control], required: ["control"])
    ),
    ToolSpec(
      name: "type",
      about: "Types into a text field, in place of what it holds.",
      input: input(
        [
          "control": control,
          "text": field("string", "What to type."),
          "enter": field("boolean", "Press Enter after it, to search or send."),
          "add": field("boolean", "Keep what the field holds and type at its end."),
        ],
        required: ["control", "text"]
      )
    ),
    ToolSpec(
      name: "choose",
      about: "Chooses an option of a list (combobox or listbox).",
      input: input(["control": control, "option": field("string", "The option's words.")], required: ["control", "option"])
    ),
    ToolSpec(
      name: "press",
      about: "Presses a key: Enter, Escape, Tab, Backspace, ArrowUp, ArrowDown, ArrowLeft, ArrowRight.",
      input: input(["key": field("string", "The key.")], required: ["key"])
    ),
    ToolSpec(
      name: "scroll",
      about: "Scrolls the page by one screen, which also loads more of an endless page.",
      input: input(["direction": field("string", "Default: down.", ["down", "up"])])
    ),
    ToolSpec(
      name: "screenshot",
      about: "A picture of what is on the screen. Use it for pictures, maps, charts, or when the text does not make sense.",
      input: input([:])
    ),
    ToolSpec(
      name: "wait",
      about: "Waits for a page that is still working.",
      input: input(["seconds": field("number", "At most 15.")], required: ["seconds"])
    ),
  ]

  /// The tools that change something on a site.
  static let acting: Set = ["click", "type", "choose", "press"]

  private struct Node {
    let tab: UUID
    /// None for a page itself.
    let id: Int?
    var name: String
    /// Where a link leads.
    var link: String?
  }

  private let pages: Pages
  private let place: Workplace
  /// The controls that the model was told about, by the number it knows them by.
  private var told: [Node] = []
  private var numbers: [Int: Int] = [:]
  /// The numbers of pages, by address. An answer links a page by its number.
  private var pageNumbers: [String: Int] = [:]
  private var loading: Set<UUID> = []

  init(pages: Pages, place: Workplace) {
    self.pages = pages
    self.place = place
    pages.listen(self) { [weak self] event in
      switch event {
      case .navigating(let page): self?.loading.insert(page.tab.id)
      case .ready(let page, let document) where document.frame.isMainFrame: self?.loading.remove(page.tab.id)
      case .stopped(let page), .crashed(let page), .closed(let page): self?.loading.remove(page.tab.id)
      default: break
      }
    }
  }

  // MARK: - The tools

  /// `byHand`: taps and types at a person's pace.
  func run(_ call: ToolCall, byHand: Bool = false) async -> ToolResult {
    var result = ToolResult(call: call, text: "")
    do {
      switch call.name {
      case "screenshot": result.picture = try await screenshot()
      default: result.text = try await answer(call.name, call.fields, byHand)
      }
      if result.picture != nil { result.text = try heading(current()) }
    } catch {
      result.text = error.localizedDescription
      result.failed = true
    }
    return result
  }

  private func answer(_ tool: String, _ input: JSONObject, _ byHand: Bool) async throws -> String {
    let isWork = !["tabs", "read", "wait"].contains(tool) && input["new_tab"] as? Bool != true
    if isWork, let tab = place.tab { place.move(to: tab) }
    switch tool {
    case "tabs":
      return try await tabs(input["action"] as? String ?? "list", input["tab"] as? Int)
    case "navigate":
      return try await navigate(input)
    case "read":
      let page = try current()
      return try await text(of: page, part: input["part"] as? Int ?? 1, about: input["find"] as? String)
    case "click":
      let (page, node) = try control(input)
      try await tap(node, on: page, byHand)
    case "type":
      let (page, node) = try control(input)
      try await tap(node, on: page, byHand)
      if input["add"] as? Bool == true {
        try await key("End", 35, on: page)
      } else {
        try await key("a", 65, modifiers: 4, on: page)
      }
      let text = input["text"] as? String ?? ""
      if !text.isEmpty, byHand {
        try await write(text, on: page)
      } else if !text.isEmpty {
        _ = try await page.input("Input.insertText", ["text": text], in: page.mainDocument())
      } else if input["add"] as? Bool != true {
        try await key("Backspace", 8, on: page)
      }
      guard input["enter"] as? Bool == true else { return "Typed." }
      try await key("Enter", 13, text: "\r", on: page)
    case "choose":
      let (page, node) = try control(input)
      try await choose(input["option"] as? String ?? "", in: node, on: page)
    case "press":
      let name = input["key"] as? String ?? ""
      guard let code = Self.keys[name] else { throw AssistantError("There is no key \(name).") }
      try await key(name, code, text: name == "Enter" ? "\r" : nil, on: current())
    case "scroll":
      let page = try current()
      let view = try await screen(of: page)
      let distance = view.height * 0.8 * (input["direction"] as? String == "up" ? -1 : 1)
      let params: JSONObject = [
        "type": "mouseWheel", "x": view.width / 2, "y": view.height / 2, "deltaX": 0, "deltaY": distance,
      ]
      _ = try await page.input("Input.dispatchMouseEvent", params, in: page.mainDocument())
    case "wait":
      try await Task.sleep(for: .seconds(min(max(input["seconds"] as? Double ?? 1, 0), 15)))
    default:
      throw AssistantError("There is no tool \(tool).")
    }
    return try await afterward()
  }

  private static let keys = [
    "Enter": 13, "Escape": 27, "Tab": 9, "Backspace": 8, "ArrowUp": 38, "ArrowDown": 40, "ArrowLeft": 37, "ArrowRight": 39,
  ]

  private func tabs(_ action: String, _ number: Int?) async throws -> String {
    let tabs = pages.browser.tabs
    if action != "list" {
      guard let number, tabs.indices.contains(number - 1) else { throw AssistantError("There is no tab with that number.") }
      let tab = tabs[number - 1]
      if action == "close" {
        place.close(tab)
      } else {
        place.move(to: tab)
        return try await afterward()
      }
    }
    return pages.browser.tabs.enumerated().map { index, tab in
      "Tab \(index + 1)\(tab.id == place.id ? " (you are here)" : ""): \(heading(tab).replacing("\n", with: " "))"
    }
    .joined(separator: "\n")
  }

  private func navigate(_ input: JSONObject) async throws -> String {
    if let way = input["go"] as? String {
      let page = try current()
      loading.insert(page.tab.id)
      switch way {
      case "back": _ = try await page.evaluate("history.back()", waits: false, in: page.mainDocument())
      case "forward": _ = try await page.evaluate("history.forward()", waits: false, in: page.mainDocument())
      default: page.tab.reload()
      }
      return try await afterward()
    }
    let address = input["url"] as? String ?? ""
    guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()) else {
      throw AssistantError("The address has to start with https://.")
    }
    if input["new_tab"] as? Bool != true, let page = try? current() {
      loading.insert(page.tab.id)
      page.tab.load(url)
    } else {
      loading.insert(try place.open(url).id)
    }
    return try await afterward()
  }

  // MARK: - Pages

  private func current() throws -> Page {
    guard let tab = place.tab else { throw AssistantError("You are in no tab. Open an address, or move to a tab.") }
    return pages.page(of: tab)
  }

  private func heading(_ page: Page) -> String { heading(page.tab) }

  private func heading(_ tab: any AssistantTab) -> String {
    guard let address = tab.url?.absoluteString else { return "\(tab.title)\n" }
    if let known = pageNumbers[address] {
      told[known - 1].name = tab.title
    } else {
      told.append(Node(tab: tab.id, id: nil, name: tab.title, link: address))
      pageNumbers[address] = told.count
    }
    return "\(tab.title) [\(pageNumbers[address]!)]\n\(address)"
  }

  /// The page once it has come to rest.
  private func afterward() async throws -> String {
    try await Task.sleep(for: .seconds(0.5))
    let end = ContinuousClock.now + .seconds(12)
    while let id = try? current().tab.id, loading.contains(id), ContinuousClock.now < end {
      try await Task.sleep(for: .seconds(0.2))
    }
    try await Task.sleep(for: .seconds(0.3))
    return try await text(of: current(), part: 1, about: nil)
  }

  private func text(of page: Page, part: Int, about words: String?) async throws -> String {
    let main = try await page.mainDocument()
    var text = PageText { [unowned self] in number(of: $0, called: $1, link: $2, in: page.tab.id) }
    for (document, _) in await page.places() {
      guard let tree = try? await page.answer("Accessibility.getFullAXTree", ["text": true], in: document) else { continue }
      text.add(JSON.object(tree), frame: document.id == main.id ? nil : document.url)
    }
    if let words, !words.isEmpty {
      let found = text.lines(about: words)
      return found.isEmpty
        ? "\(heading(page))\nNothing on this page has the words “\(words)”."
        : "\(heading(page))\n\(PageText.part(1, of: found).text)"
    }
    let (shown, count) = PageText.part(part, of: text.lines)
    return "\(heading(page))\(count > 1 ? "\nPart \(min(max(part, 1), count)) of \(count)" : "")\n\(shown)"
  }

  private func number(of node: Int, called name: String, link: String?, in tab: UUID) -> Int {
    if let known = numbers[node] {
      told[known - 1].name = name
      told[known - 1].link = link
      return known
    }
    told.append(Node(tab: tab, id: node, name: name, link: link))
    numbers[node] = told.count
    return told.count
  }

  /// The answer with the address of every link that the model named by its number, as in `[Name](#12)`. A name whose
  /// number leads nowhere stays as words.
  func withAddresses(_ answer: String) -> String {
    answer
      // Some models write a link's number once more after it.
      .replacing(#/(\]\(\s*#(\d+)\s*\))\s*\[\2\]/#) { match in String(match.1) }
      .replacing(#/\[([^\[\]]*)\]\(\s*#(\d+)\s*\)/#) { match in
        address(match.2) == nil ? String(match.1) : String(match.0)
      }
      .replacing(#/\]\(\s*#(\d+)\s*\)/#) { match in address(match.1).map { "](\($0))" } ?? "]" }
  }

  private func address(_ number: Substring) -> String? {
    guard let number = Int(number), told.indices.contains(number - 1), let link = told[number - 1].link,
      let address = URL(string: link), ["http", "https"].contains(address.scheme?.lowercased())
    else { return nil }
    // A parenthesis would end the link.
    return link.replacing("(", with: "%28").replacing(")", with: "%29")
  }

  private func control(_ input: JSONObject) throws -> (Page, Int) {
    guard let number = input["control"] as? Int, told.indices.contains(number - 1) else {
      throw AssistantError("There is no control with that number. Read the page again.")
    }
    let node = told[number - 1]
    let page = try current()
    guard page.tab.id == node.tab else { throw AssistantError("That control is in another tab. Move to that tab first.") }
    guard let id = node.id else { throw AssistantError("That number is the page itself, not a control on it.") }
    return (page, id)
  }

  /// What a call is about to do, for the user who is asked about it; nil when it only looks.
  func words(for call: ToolCall) -> String? {
    let input = call.fields
    switch call.name {
    case "press": return Words.press(input["key"] as? String ?? "")
    case "tabs":
      let tabs = pages.browser.tabs
      guard input["action"] as? String == "close", let number = input["tab"] as? Int, tabs.indices.contains(number - 1) else {
        return nil
      }
      return Words.closeTab(String(tabs[number - 1].title.prefix(80)))
    case "navigate":
      return switch input["go"] as? String {
      case nil: Words.open(String((input["url"] as? String ?? "").prefix(200)))
      case "back": Words.goBack
      case "forward": Words.goForward
      default: Words.reload
      }
    default: break
    }
    guard let number = input["control"] as? Int, told.indices.contains(number - 1) else { return nil }
    let control = String(told[number - 1].name.prefix(80))
    let text = input["text"] as? String ?? ""
    return switch call.name {
    case "click": Words.click(control)
    case "type": input["enter"] as? Bool == true ? Words.typeAndEnter(text, in: control) : Words.type(text, in: control)
    case "choose": Words.choose(input["option"] as? String ?? "", in: control)
    default: nil
    }
  }

  // MARK: - Taps, keys and pictures

  private func tap(_ node: Int, on page: Page, _ byHand: Bool = false) async throws {
    let own = try document(of: node, on: page)
    _ = try await page.answer("DOM.scrollIntoViewIfNeeded", ["backendNodeId": node], in: own)
    try await Task.sleep(for: .seconds(0.15))
    let quads = JSON.object(try await page.answer("DOM.getContentQuads", ["backendNodeId": node], in: own))["quads"]
    guard let quad = (quads as? [[Double]])?.first, quad.count == 8 else {
      throw AssistantError("That control is not on the screen.")
    }
    let spot: JSONObject = ["x": (quad[0] + quad[2]) / 2, "y": (quad[1] + quad[5]) / 2, "button": "left", "clickCount": 1]
    // The place is measured in the outermost page of the same site.
    let places = await page.places()
    let outermost = places.first { $0.document.id == own.id }?.place.outermost
    let target = places.first { $0.place.path == outermost }?.document ?? own
    for (type, buttons) in [("mouseMoved", 0), ("mousePressed", 1), ("mouseReleased", 0)] {
      if byHand, type == "mouseReleased" { try? await Task.sleep(for: .seconds(.random(in: 0.06...0.14))) }
      let params = spot.merging(["type": type, "buttons": buttons]) { $1 }
      _ = try await page.input("Input.dispatchMouseEvent", params, in: target)
    }
  }

  private func document(of node: Int, on page: Page) throws -> Page.Document {
    do {
      return try page.document(node >> 20)
    } catch {
      throw AssistantError("The page has changed. Read it again.")
    }
  }

  private func key(_ name: String, _ code: Int, modifiers: Int = 0, text: String? = nil, on page: Page) async throws {
    var params: JSONObject = ["key": name, "windowsVirtualKeyCode": code, "modifiers": modifiers]
    for type in ["keyDown", "keyUp"] {
      params["type"] = type
      params["text"] = type == "keyDown" ? text : nil
      _ = try await page.input("Input.dispatchKeyEvent", params, in: page.mainDocument())
    }
  }

  /// What a long text may take, in seconds.
  private static let longestWriting = 80.0

  /// Types one key after the other, unevenly, with a longer wait after a word or a sentence.
  private func write(_ text: String, on page: Page) async throws {
    let pace = min(1, Self.longestWriting / (Double(text.count) * 0.16))
    for letter in text {
      var wait = Double.random(in: 0.04...0.1) + .random(in: 0.04...0.1)
      if letter.isNewline {
        // Never as Enter, which would send a chat's message.
        _ = try await page.input("Input.insertText", ["text": "\n"], in: page.mainDocument())
        wait += .random(in: 0.25...0.7)
      } else {
        let code = letter.isLetter || letter.isNumber || letter == " " ? letter.uppercased().first?.asciiValue ?? 0 : 0
        try await key(String(letter), Int(code), modifiers: letter.isUppercase ? 8 : 0, text: String(letter), on: page)
      }
      switch letter {
      case ".", "!", "?": wait += .random(in: 0.15...0.45)
      case ",", ";", ":": wait += .random(in: 0.06...0.2)
      case " " where Int.random(in: 0..<12) == 0: wait += .random(in: 0.25...0.6)
      default: break
      }
      try await Task.sleep(for: .seconds(wait * pace))
    }
  }

  private func choose(_ option: String, in node: Int, on page: Page) async throws {
    let document = try document(of: node, on: page)
    let list = JSON.object(try await page.answer("DOM.resolveNode", ["backendNodeId": node], in: document))
    let id = (list["object"] as? JSONObject)?["objectId"] as? String ?? ""
    let answer = try await page.answer(
      "Runtime.callFunctionOn",
      ["objectId": id, "returnByValue": true, "arguments": [["value": option]]],
      code: """
        function (words) {
          const wanted = words.trim().toLowerCase();
          const options = [...(this.options ?? [])];
          const found = options.find((o) => o.label.trim().toLowerCase() === wanted)
            ?? options.find((o) => o.label.toLowerCase().includes(wanted));
          if (!found) return options.map((o) => o.label.trim()).join(', ') || 'not a list';
          this.focus();
          found.selected = true;
          for (const type of ['input', 'change']) this.dispatchEvent(new Event(type, { bubbles: true }));
          return '';
        }
        """,
      in: document
    )
    let others = (JSON.object(answer)["result"] as? JSONObject)?["value"] as? String ?? ""
    if others == "not a list" { throw AssistantError("That control has no list of its own. Click it, then click the option.") }
    if !others.isEmpty { throw AssistantError("There is no such option. The options: \(others.prefix(1500))") }
  }

  private func screen(of page: Page) async throws -> CGSize {
    let metrics = JSON.object(try await page.answer("Page.getLayoutMetrics", [:], in: page.mainDocument()))
    let view = metrics["cssVisualViewport"] as? JSONObject ?? [:]
    return CGSize(width: view["clientWidth"] as? Double ?? 390, height: view["clientHeight"] as? Double ?? 700)
  }

  private func screenshot() async throws -> Data {
    guard let image = try await current().tab.picture(of: nil),
      let picture = Picture.encode(Picture.shrink(image, to: 1200), format: "jpeg", quality: 0.7)
    else {
      throw AssistantError("The screen could not be read.")
    }
    return picture
  }
}
