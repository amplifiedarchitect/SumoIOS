// Copyright 2026 Amplified Architect

import DesignSystem
import SwiftUI

/// The open chat, its newest line in view.
struct ChatView: View {
  let chat: Chat

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        ForEach(chat.messages) { MessageView(message: $0) }
        if let turn = chat.turn {
          AnswerView(answer: turn.answer)
          ForEach(turn.asks) { ask in
            AskCard(ask: ask) { chat.answer(ask, $0) }
          }
          if turn.asks.isEmpty {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Note(text: turn.status)
            }
          }
        }
      }
      .padding(16)
    }
    .defaultScrollAnchor(.bottom, for: .initialOffset)
    .defaultScrollAnchor(.bottom, for: .sizeChanges)
    .scrollDismissesKeyboard(.interactively)
  }
}

struct MessageView: View {
  let message: ChatMessage

  var body: some View {
    switch message.content {
    case .question(let text):
      Text(text)
        .textSelection(.enabled)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.sumo, in: .rect(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    case .answer(let answer): AnswerView(answer: answer)
    case .note(let text): Note(text: text)
    }
  }
}

private struct Note: View {
  let text: String

  var body: some View {
    Text(text).font(.footnote).foregroundStyle(.secondary)
  }
}

private struct AnswerView: View {
  let answer: Answer

  var body: some View {
    ForEach(answer.parts) { part in
      switch part {
      case .text(_, let text):
        MarkdownText(text)
      case .step(_, let label, let state):
        HStack(spacing: 6) {
          switch state {
          case .running: Image(systemName: "circle.dotted")
          case .done: Image(systemName: "checkmark")
          case .failed: Image(systemName: "exclamationmark.triangle")
          }
          Text(state == .failed ? Words.stepFailed(label) : label)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
      }
    }
  }
}

/// A step that needs the user's yes.
private struct AskCard: View {
  let ask: Ask
  let answer: (Ask.Choice) -> Void

  /// The card can come up under a finger: its buttons wait a moment.
  @State private var isReady = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(Words.approval).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
      Text(ask.title).font(.headline)
      if !ask.detail.isEmpty { Text(ask.detail).font(.subheadline) }
      ViewThatFits(in: .horizontal) {
        HStack { buttons }
        VStack(alignment: .leading) { buttons }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
    .task {
      try? await Task.sleep(for: .seconds(0.6))
      isReady = true
    }
  }

  @ViewBuilder private var buttons: some View {
    Button(Words.allowOnce) { choose(.once) }.buttonStyle(.borderedProminent).tint(.sumo)
    if ask.canAllowTask {
      Button(Words.allowForTask) { choose(.task) }.buttonStyle(.bordered)
    }
    Button(Words.deny, role: .destructive) { choose(.deny) }.buttonStyle(.bordered)
  }

  private func choose(_ choice: Ask.Choice) {
    if isReady { answer(choice) }
  }
}
