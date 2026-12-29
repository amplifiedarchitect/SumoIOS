// Copyright 2026 Amplified Architect

import SwiftUI

/// An answer's markdown: headings, lists, code, tables as plain rows, and links.
struct MarkdownText: View {
  private struct Block: Identifiable {
    enum Kind {
      case plain, heading, code
      case listItem(mark: String, level: Int)
    }

    let id: Int
    let kind: Kind
    var text: String
  }

  private let blocks: [Block]

  init(_ markdown: String) {
    blocks = Self.blocks(of: markdown)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(blocks) { block in
        // Without its own shape, selectable text also takes the taps on the lower half of the line above it.
        view(of: block).contentShape(.rect)
      }
    }
    .textSelection(.enabled)
    .tint(.sumo)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func view(of block: Block) -> some View {
    switch block.kind {
    case .plain:
      Text(Self.inline(block.text))
    case .heading:
      Text(Self.inline(block.text)).font(.headline).padding(.top, 4)
    case .code:
      ScrollView(.horizontal) {
        Text(block.text).font(.footnote.monospaced()).padding(10)
      }
      .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))
    case .listItem(let mark, let level):
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(mark).foregroundStyle(.secondary)
        Text(Self.inline(block.text))
      }
      .padding(.leading, CGFloat(level) * 16)
    }
  }

  /// The words alone, for a list or a notification.
  static func plain(_ text: String) -> String { String(inline(text).characters) }

  private static func inline(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace,
      failurePolicy: .returnPartiallyParsedIfPossible
    )
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
  }

  private static func blocks(of markdown: String) -> [Block] {
    var blocks: [Block] = []
    var isCode = false
    var continues = false
    func add(_ kind: Block.Kind, _ text: some StringProtocol) {
      blocks.append(Block(id: blocks.count, kind: kind, text: String(text)))
    }
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
      let words = line.trimmingCharacters(in: .whitespaces)
      if words.hasPrefix("```") {
        isCode.toggle()
        if isCode { add(.code, "") }
        continues = false
      } else if isCode {
        blocks[blocks.count - 1].text += (blocks[blocks.count - 1].text.isEmpty ? "" : "\n") + line
      } else if words.isEmpty || words.wholeMatch(of: #/[-*_ ]{3,}|\|[-:| ]+\|/#) != nil {
        continues = false
      } else if let heading = words.wholeMatch(of: #/\#{1,6}\s+(.*?)\s*\#*/#) {
        add(.heading, heading.1)
        continues = false
      } else if let item = line.wholeMatch(of: #/(\s*)(?:[-*+]|(\d+[.)]))\s+(.*)/#) {
        add(.listItem(mark: item.2.map(String.init) ?? "•", level: item.1.count / 2), item.3)
        continues = false
      } else if words.hasPrefix("|"), words.hasSuffix("|") {
        let cells = words.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        add(.plain, cells.filter { !$0.isEmpty }.joined(separator: "  ·  "))
        continues = false
      } else if continues {
        blocks[blocks.count - 1].text += "\n" + words
      } else {
        add(.plain, words)
        continues = true
      }
    }
    return blocks
  }
}
