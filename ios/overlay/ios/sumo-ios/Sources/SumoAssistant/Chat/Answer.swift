// Copyright 2026 Amplified Architect

import Foundation

/// What the assistant said and did in one turn, in order.
struct Answer: Sendable {
  enum Part: Identifiable, Sendable {
    case text(id: String, String)
    case step(id: String, label: String, state: StepState)

    var id: String {
      switch self {
      case .text(let id, _), .step(let id, _, _): id
      }
    }
  }

  enum StepState: Sendable {
    case running, done, failed
  }

  private(set) var parts: [Part] = []
  /// The text that is being written: its id in the stream. A step ends it.
  private var openText: String?

  var isEmpty: Bool { parts.isEmpty }

  /// What it says last.
  var lastText: String {
    parts.reversed().lazy.compactMap { if case .text(_, let text) = $0 { text } else { nil } }.first ?? ""
  }

  var hasText: Bool {
    parts.contains { if case .text = $0 { true } else { false } }
  }

  /// The words of the newest step or line, for the small view.
  var newest: String? {
    switch parts.last {
    case .text(_, let text): text.split(whereSeparator: \.isNewline).last.map(String.init)
    case .step(_, let label, _): label
    case nil: nil
    }
  }

  init() {}

  /// The answer of a chat that the assistant has stored.
  init(stored parts: [[String: Any]]) {
    for part in parts {
      let type = part["type"] as? String ?? ""
      if type == "text" {
        write(part["text"] as? String ?? "", id: UUID().uuidString)
      } else if type == "dynamic-tool" || type.hasPrefix("tool-") {
        let id = part["toolCallId"] as? String ?? UUID().uuidString
        let tool = part["toolName"] as? String ?? String(type.dropFirst(5))
        let failed = (part["state"] as? String ?? "").hasSuffix("error")
        step(id, tool, part["input"] as? [String: Any], failed ? .failed : .done)
      }
    }
  }

  /// Takes one part of the assistant's stream.
  mutating func read(_ part: [String: Any]) {
    let step = part["toolCallId"] as? String ?? ""
    switch part["type"] as? String {
    case "text-delta":
      write(part["delta"] as? String ?? "", id: part["id"] as? String ?? "")
    case "tool-input-start", "tool-input-available":
      self.step(step, part["toolName"] as? String ?? "", part["input"] as? [String: Any], .running)
    case "tool-output-available":
      end(step, .done)
    case "tool-output-error", "tool-input-error":
      end(step, .failed)
    default:
      break
    }
  }

  mutating func write(_ text: String, id: String) {
    if openText == id, case .text(let part, let before) = parts.last {
      parts[parts.count - 1] = .text(id: part, before + text)
    } else if !text.isEmpty {
      openText = id
      parts.append(.text(id: "\(parts.count) \(id)", text))
    }
  }

  mutating func step(_ id: String, _ tool: String, _ input: [String: Any]?, _ state: StepState) {
    openText = nil
    let step = Part.step(id: id, label: Self.label(tool, input ?? [:]), state: state)
    if let index = parts.lastIndex(where: { $0.id == id }) {
      parts[index] = step
    } else {
      parts.append(step)
    }
  }

  mutating func end(_ id: String, _ state: StepState) {
    guard let index = parts.lastIndex(where: { $0.id == id }), case .step(_, let label, _) = parts[index] else { return }
    parts[index] = .step(id: id, label: label, state: state)
  }

  static func label(_ tool: String, _ input: [String: Any]) -> String {
    let tool = tool.range(of: "__", options: .backwards).map { String(tool[$0.upperBound...]) } ?? tool
    let address = input["url"] as? String ?? ""
    let site = URL(string: address)?.host()?.replacing(#/^www\./#, with: "") ?? address
    return switch tool {
    case "navigate" where !site.isEmpty, "tabs" where !site.isEmpty: Words.opening(site)
    case "navigate": Words.waiting
    case "tabs": Words.checkingTabs
    case "snapshot", "read", "grep", "diff": Words.reading
    case "act", "run", "evaluate", "click", "type", "choose", "press", "scroll": Words.acting
    case "screenshot": Words.viewing
    case "wait": Words.waiting
    default: Words.otherStep(tool)
    }
  }
}
