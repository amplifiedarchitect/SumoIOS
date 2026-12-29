// Copyright 2026 Amplified Architect

import Foundation

/// A page as text for a model: what it says and what can be used on it, each control with a number to name it by.
struct PageText {
  /// A part that fits in one answer.
  static let partLength = 9000

  private static let quiet: Set = ["generic", "list", "group", "RootWebArea", "StaticText", "paragraph", "none", "rowgroup"]
  private static let usable: Set = [
    "button", "checkbox", "combobox", "ColorWell", "Date", "DateTime", "DisclosureTriangle", "gridcell", "InputTime",
    "link", "listbox", "menuitem", "menuitemcheckbox", "menuitemradio", "option", "radio", "searchbox", "slider",
    "spinbutton", "switch", "tab", "textbox", "treeitem",
  ]

  private(set) var lines: [String] = []
  private var nodes: [String: JSONObject] = [:]
  private var endsInText = false
  private let number: (Int, String, String?) -> Int

  /// `number` gives the short number of a node and hears what the node is called and where it leads, for a link.
  init(number: @escaping (Int, String, String?) -> Int) {
    self.number = number
  }

  mutating func add(_ tree: JSONObject, frame url: String?) {
    let list = tree["nodes"] as? [JSONObject] ?? []
    nodes = Dictionary(list.compactMap { node in (node["nodeId"] as? String).map { ($0, node) } }) { $1 }
    if let url { lines.append("Frame \(url)") }
    if let root = list.first { write(root, depth: 0) }
  }

  private func value(_ node: JSONObject, _ field: String) -> String {
    (node[field] as? JSONObject)?["value"].map { "\($0)" } ?? ""
  }

  private mutating func write(_ node: JSONObject, depth: Int) {
    let children = (node["childIds"] as? [String] ?? []).compactMap { nodes[$0] }
    let role = value(node, "role")
    let name = value(node, "name")
    let id = node["backendDOMNodeId"] as? Int ?? 0
    let canUse = Self.usable.contains(role) || (role == "generic" && id != 0)
    if role == "StaticText" {
      say(name, depth, isText: true)
      return
    }
    if Self.quiet.contains(role), !canUse {
      children.forEach { write($0, depth: depth) }
      return
    }
    var words = role == "heading" ? "# \(name)" : role == "generic" ? "item" : role
    if role != "heading", !name.isEmpty { words += " \"\(name.prefix(200))\"" }
    let holds = value(node, "value")
    if !holds.isEmpty { words += " = \"\(holds.prefix(200))\"" }
    var link: String?
    for state in node["properties"] as? [JSONObject] ?? [] {
      let kind = state["name"] as? String ?? ""
      let now = value(state, "value")
      if kind == "url", role == "link" { link = now }
      guard kind != "url", kind != "level", now != "false", now != "0" else { continue }
      words += now == "true" || now == "1" ? " (\(kind))" : " (\(kind) \(now))"
    }
    if canUse { words += " [\(number(id, name.isEmpty ? role : name, link))]" }
    let isNamed = !name.isEmpty && role != "row" && role != "cell"
    say(words, depth, isText: false)
    // What a control says is its name already.
    for child in children where !(isNamed && value(child, "role") == "StaticText") { write(child, depth: depth + 1) }
  }

  /// Loose text that follows loose text goes on in its line.
  private mutating func say(_ words: String, _ depth: Int, isText: Bool) {
    if isText, endsInText, let last = lines.last, last.count < 400 {
      lines[lines.count - 1] = "\(last) \(words)"
    } else {
      lines.append(String(repeating: " ", count: min(depth, 8)) + words)
    }
    endsInText = isText
  }

  /// The lines about `words`, each with its neighbors.
  func lines(about words: String) -> [String] {
    var found: [String] = []
    var end = 0
    for index in lines.indices where lines[index].localizedCaseInsensitiveContains(words) {
      let from = max(end, index - 2)
      if from > end, !found.isEmpty { found.append("…") }
      end = max(end, min(lines.count, index + 4))
      if from < end { found += lines[from..<end] }
    }
    return found
  }

  /// One part of the lines, from 1, and how many there are.
  static func part(_ wanted: Int, of lines: [String]) -> (text: String, count: Int) {
    var parts = [""]
    for line in lines {
      if parts[parts.count - 1].count + line.count > partLength { parts.append("") }
      parts[parts.count - 1] += line + "\n"
    }
    return (parts[min(max(wanted, 1), parts.count) - 1], parts.count)
  }
}
