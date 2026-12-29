// Copyright 2026 Amplified Architect

import Foundation

/// How much the assistant may do without asking.
enum ChatMode: String, CaseIterable, Sendable {
  case auto, social, manual

  var name: String {
    switch self {
    case .auto: Words.auto
    case .social: Words.social
    case .manual: Words.manual
    }
  }

  var shortName: String { self == .social ? Words.socialShort : name }

  var hint: String {
    switch self {
    case .auto: Words.autoHint
    case .social: Words.socialHint
    case .manual: Words.manualHint
    }
  }
}

/// A step that waits for the user's yes.
struct Ask: Identifiable, Sendable {
  enum Choice: String, Sendable {
    case once, task, deny
  }

  let id: String
  let title: String
  let detail: String
  let canAllowTask: Bool
}

/// A running turn as it is now.
struct Turn: Sendable {
  var status = Words.thinking
  var answer = Answer()
  var asks: [Ask] = []
}

struct ChatSummary: Identifiable, Sendable {
  let id: String
  let title: String
  let date: Date
}

struct ChatMessage: Identifiable, Sendable {
  enum Content: Sendable {
    case question(String)
    case answer(Answer)
    case note(String)
  }

  let id = UUID()
  let content: Content

  init(_ content: Content) {
    self.content = content
  }
}

/// An assistant that works in this browser: Sumo on the PC, or one on this phone.
@MainActor protocol ChatAgent: AnyObject {
  /// Runs one turn. Each value is the turn as it is then; an error is what the user reads.
  func send(_ question: String, in chat: String, mode: ChatMode) -> AsyncThrowingStream<Turn, any Error>
  /// Ends the turn. False: the assistant could not be told.
  func stop(_ chat: String) async -> Bool
  func answer(_ ask: Ask, _ choice: Ask.Choice, in chat: String) async
  func chats() async throws -> [ChatSummary]
  func messages(of chat: String) async throws -> [ChatMessage]
  func delete(_ chat: String) async -> Bool
}
