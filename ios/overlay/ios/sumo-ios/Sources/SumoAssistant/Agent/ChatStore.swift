// Copyright 2026 Amplified Architect

import Foundation

/// A chat with an assistant on this phone, as it is kept. A field added later has to be optional: older files lack it.
struct StoredChat: Codable {
  let id: String
  /// The agent it is with. Its messages are in the form of that agent's provider.
  let agent: UUID
  let title: String
  var date = Date.now
  var start: String?
  var messages: [ModelMessage] = []

  init(id: String, agent: UUID, title: String) {
    self.id = id
    self.agent = agent
    self.title = title
  }

  /// When it began, in the same words each time: a model reads a chat faster when its beginning stays the same.
  mutating func started(_ now: String) -> String {
    if start == nil { start = now }
    return start ?? now
  }

  /// Leaves out the pages of long ago once the chat is longer than `room` characters.
  mutating func shorten(to room: Int) {
    let kept = 4
    let results = messages.indices.filter { if case .results = messages[$0] { true } else { false } }
    guard results.count > kept, messages.reduce(0, { $0 + $1.length }) > room else { return }
    for index in results.dropLast(kept) {
      guard case .results(let old) = messages[index] else { continue }
      messages[index] = .results(old.map { ToolResult(call: $0.call, text: "(Left out. Read the page again.)", failed: $0.failed) })
    }
  }

  /// The chat as the panel shows it.
  var shown: [ChatMessage] {
    var shown: [ChatMessage] = []
    var answer = Answer()
    for message in messages {
      switch message {
      case .user(let text):
        if !answer.isEmpty { shown.append(ChatMessage(.answer(answer))) }
        answer = Answer()
        shown.append(ChatMessage(.question(text)))
      case .model(let said):
        answer.write(said.text, id: UUID().uuidString)
        for call in said.calls { answer.step(call.id, call.name, call.fields, .running) }
      case .results(let results):
        for result in results { answer.end(result.call.id, result.failed ? .failed : .done) }
      }
    }
    if !answer.isEmpty { shown.append(ChatMessage(.answer(answer))) }
    return shown
  }
}

/// The chats on this phone, one encrypted file each.
struct ChatStore: Sendable {
  /// What the history shows of a chat.
  private struct Entry: Decodable {
    let id: String
    let agent: UUID
    let title: String
    let date: Date
  }

  private let folder = URL.applicationSupportDirectory.appending(path: "SumoAssistant/Chats", directoryHint: .isDirectory)

  private func file(_ id: String) -> URL { folder.appending(path: "\(id).json") }

  func chat(_ id: String) -> StoredChat? {
    guard let data = try? Data(contentsOf: file(id)) else { return nil }
    return try? JSONDecoder().decode(StoredChat.self, from: data)
  }

  func save(_ chat: StoredChat) {
    var chat = chat
    chat.date = .now
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? JSONEncoder().encode(chat).write(to: file(chat.id), options: [.atomic, .completeFileProtectionUnlessOpen])
  }

  /// Reads every file, so not on the main actor.
  @concurrent func list(of agent: UUID?) async -> [ChatSummary] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return files.compactMap { try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0)) }
      .filter { $0.agent == agent }
      .map { ChatSummary(id: $0.id, title: $0.title, date: $0.date) }
      .sorted { $0.date > $1.date }
  }

  func deleteAll(of agent: UUID) async {
    for chat in await list(of: agent) { delete(chat.id) }
  }

  @discardableResult func delete(_ id: String) -> Bool {
    (try? FileManager.default.removeItem(at: file(id))) != nil
  }
}
