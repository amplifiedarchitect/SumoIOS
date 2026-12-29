// Copyright 2026 Amplified Architect

import Foundation

/// Sumo's assistant on a PC. It works in this phone's browser through SumoLink.
@MainActor final class PCAgent: ChatAgent {
  private static let patience = Duration.seconds(600)

  private let link: SumoLink
  /// The last stop. A question that came after it also reaches the PC after it.
  private var stopping: Task<Bool, Never>?

  init(link: SumoLink) {
    self.link = link
  }

  // MARK: - A turn

  @MainActor private final class Report {
    var turn = Turn() { didSet { send(turn) } }
    private let send: (Turn) -> Void

    init(_ send: @escaping (Turn) -> Void) {
      self.send = send
    }
  }

  func send(_ question: String, in chat: String, mode: ChatMode) -> AsyncThrowingStream<Turn, any Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
      let report = Report { continuation.yield($0) }
      let work = Task {
        do {
          try await run(question, chat, mode, report)
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  private func run(_ question: String, _ chat: String, _ mode: ChatMode, _ report: Report) async throws {
    _ = await stopping?.value
    try await connect(report)
    let asking = mode == .manual ? Task { try await watchAsks(chat, report) } : nil
    defer { asking?.cancel() }

    let end = ContinuousClock.now + Self.patience
    while true {
      let (code, lines) = try await link.stream(
        "POST",
        "agent/chat",
        ["conversationId": chat, "message": question, "mode": "agent", "consentMode": mode.rawValue]
      )
      if code == 200 {
        if try await !read(lines, report) { try await followAgain(chat, report) }
        return
      }
      // The PC still works on the chat's last question: this one waits for it.
      guard code == 409 else { throw try await AssistantError(problem(code, lines)) }
      guard ContinuousClock.now < end else { throw AssistantError(Words.stillWorking) }
      report.turn.status = Words.stillWorking
      try await Task.sleep(for: .seconds(3))
    }
  }

  /// Has the PC take hold of this browser. A link that just started needs Tor first.
  private func connect(_ report: Report) async throws {
    let end = ContinuousClock.now + .seconds(180)
    while true {
      let reply = await link.call("POST", "browser", timeout: 20)
      try Task.checkCancellation()
      if reply.isOK { break }
      if ContinuousClock.now > end { throw AssistantError(reply.problem) }
      report.turn.status = Words.connecting
      try await Task.sleep(for: .seconds(3))
    }
    report.turn.status = Words.thinking
  }

  /// Reads a turn's stream. False: it broke off before the turn was over.
  private func read(_ lines: AsyncLineSequence<URLSession.AsyncBytes>, _ report: Report) async throws -> Bool {
    do {
      for try await line in lines where line.hasPrefix("data:") {
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { return true }
        guard let part = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { continue }
        switch part["type"] as? String {
        case "error": throw AssistantError(Self.message(part["errorText"] as? String ?? ""))
        case "abort": return true
        default: report.turn.answer.read(part)
        }
      }
    } catch is URLError {
      try Task.checkCancellation()
    }
    return false
  }

  /// Takes the stream of a running turn again. The PC tells the turn from its start, or has it stored when it is over.
  private func followAgain(_ chat: String, _ report: Report) async throws {
    var end = ContinuousClock.now + Self.patience
    var pause = 2.0
    while ContinuousClock.now < end {
      report.turn.status = Words.reconnecting
      try await Task.sleep(for: .seconds(pause))
      pause = min(pause * 2, 15)
      guard let (code, lines) = try? await link.stream("GET", "agent/chat/\(chat)/stream") else { continue }
      if code == 204 {
        guard case .answer(let answer) = try await messages(of: chat).last?.content else { break }
        report.turn.answer = answer
        return
      }
      guard code == 200 else { continue }
      report.turn = Turn(asks: report.turn.asks)
      if try await read(lines, report) { return }
      end = ContinuousClock.now + Self.patience
      pause = 2
    }
    throw AssistantError(Words.lost)
  }

  private func problem(_ code: Int, _ lines: AsyncLineSequence<URLSession.AsyncBytes>) async throws -> String {
    var body = ""
    for try await line in lines { body += line }
    let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
    return SumoLink.Reply(code: code, json: json ?? [:]).problem
  }

  /// The words of an error, which may come as JSON.
  private static func message(_ text: String) -> String {
    let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    return (json?["error"] as? [String: Any])?["message"] as? String ?? text
  }

  // MARK: - The user's part

  private func watchAsks(_ chat: String, _ report: Report) async throws {
    while true {
      try await Task.sleep(for: .seconds(1.5))
      let reply = await link.call("GET", "agent/chat/\(chat)/consent")
      try Task.checkCancellation()
      guard reply.isOK, let pending = reply.json["pending"] as? [[String: Any]] else { continue }
      let asks = pending.compactMap { ask -> Ask? in
        guard let id = ask["id"] as? String, let words = ask["ask"] as? [String: Any] else { return nil }
        return Ask(
          id: id,
          title: words["title"] as? String ?? "",
          detail: words["detail"] as? String ?? "",
          canAllowTask: ask["taskWide"] as? Bool ?? false
        )
      }
      if asks.map(\.id) != report.turn.asks.map(\.id) { report.turn.asks = asks }
    }
  }

  func answer(_ ask: Ask, _ choice: Ask.Choice, in chat: String) async {
    _ = await link.call("POST", "agent/chat/\(chat)/consent/\(ask.id)", ["choice": choice.rawValue])
  }

  func stop(_ chat: String) async -> Bool {
    let stopping = Task {
      for _ in 0..<3 {
        let reply = await link.call("POST", "agent/chat/\(chat)/stop", [:], timeout: 15)
        // 404: the question never reached the PC.
        if reply.isOK || reply.code == 404 { return true }
        try? await Task.sleep(for: .seconds(2))
      }
      return false
    }
    self.stopping = stopping
    return await stopping.value
  }

  // MARK: - Stored chats

  func chats() async throws -> [ChatSummary] {
    let reply = await link.call("GET", "agent/conversations")
    guard let list = reply.json["conversations"] as? [[String: Any]] else { throw AssistantError(reply.problem) }
    return list.compactMap { chat in
      guard let id = chat["id"] as? String, chat["targetType"] as? String ?? "sumo" == "sumo" else { return nil }
      let title = (chat["title"] ?? chat["lastUserMessage"]) as? String ?? ""
      let time = chat["lastMessagedAt"] as? Double ?? 0
      return ChatSummary(
        id: id,
        title: title.trimmingCharacters(in: .whitespacesAndNewlines),
        date: Date(timeIntervalSince1970: time / 1000)
      )
    }
  }

  func messages(of chat: String) async throws -> [ChatMessage] {
    let reply = await link.call("GET", "agent/conversations/\(chat)")
    guard let stored = (reply.json["conversation"] as? [String: Any])?["messages"] as? [[String: Any]] else {
      throw AssistantError(reply.problem)
    }
    return stored.compactMap { message in
      let parts = message["parts"] as? [[String: Any]] ?? []
      if message["role"] as? String == "user" {
        let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        return text.isEmpty ? nil : ChatMessage(.question(text.joined(separator: "\n\n")))
      }
      let answer = Answer(stored: parts)
      return answer.isEmpty ? nil : ChatMessage(.answer(answer))
    }
  }

  func delete(_ chat: String) async -> Bool {
    await link.call("DELETE", "agent/conversations/\(chat)").isOK
  }
}
