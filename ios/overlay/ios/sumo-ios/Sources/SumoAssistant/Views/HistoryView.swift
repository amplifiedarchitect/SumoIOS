// Copyright 2026 Amplified Architect

import SwiftUI

/// The stored chats, the newest first. A tap opens one, a swipe deletes it.
struct HistoryView: View {
  let chat: Chat
  let close: () -> Void

  @State private var chats: [ChatSummary]?
  @State private var problem = ""

  var body: some View {
    List {
      ForEach(chats ?? []) { summary in
        Button {
          open(summary)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(summary.title.isEmpty ? Words.untitled : summary.title).lineLimit(2)
            Text(summary.date, format: .relative(presentation: .named))
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(chat.turn != nil && summary.id != chat.id)
        .swipeActions {
          if chat.turn == nil {
            Button(Words.delete, systemImage: "trash", role: .destructive) { delete(summary) }
          }
        }
      }
    }
    .listStyle(.plain)
    .overlay {
      if !problem.isEmpty {
        Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24)
      } else if let chats {
        if chats.isEmpty { Text(Words.historyEmpty).foregroundStyle(.secondary) }
      } else {
        ProgressView(Words.loading)
      }
    }
    .task { await load() }
  }

  private func load() async {
    do {
      chats = try await chat.list()
      problem = ""
    } catch {
      problem = error.localizedDescription
    }
  }

  private func open(_ summary: ChatSummary) {
    Task {
      do {
        try await chat.open(summary)
        close()
      } catch {
        problem = error.localizedDescription
      }
    }
  }

  private func delete(_ summary: ChatSummary) {
    chats?.removeAll { $0.id == summary.id }
    Task {
      if await !chat.delete(summary) { await load() }
    }
  }
}
