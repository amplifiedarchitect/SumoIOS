// Copyright 2026 Amplified Architect

import Foundation
import Observation
import UIKit

/// The open chat. It stays while Sumo runs, whether its panel is open or not.
@MainActor @Observable public final class Chat {
  private static let modeKey = "sumo.assistant.mode"
  private static let tabsKey = "sumo.assistant.tabs"

  private(set) var id = newID()
  private(set) var messages: [ChatMessage] = []
  /// The running turn, nil when the assistant waits for the user.
  private(set) var turn: Turn?
  var mode = ChatMode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .auto {
    didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
  }

  /// The tab that the assistant works in.
  let place: Workplace
  /// Who answers now.
  @ObservationIgnored private let agent: @MainActor () -> any ChatAgent
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid

  init(place: Workplace, agent: @escaping @MainActor () -> any ChatAgent) {
    self.place = place
    self.agent = agent
    place.wasClosed = { [weak self] in self?.stop() }
  }

  private static func newID() -> String { UUID().uuidString.lowercased() }

  func send(_ question: String) {
    guard turn == nil else { return }
    messages.append(ChatMessage(.question(question)))
    turn = Turn()
    let chat = id
    let agent = agent()
    place.start(inFront: true, group: AssistantTabGroup(chat: chat, request: question))
    // iOS lets the turn go on for a while after the user leaves Sumo, then pauses it. The PC goes on by itself.
    background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.leaveBackground() }
    work = Task {
      do {
        for try await now in agent.send(question, in: chat, mode: mode) where !Task.isCancelled { turn = now }
        if !Task.isCancelled { end(with: turn?.answer.hasText == true ? nil : Words.done) }
      } catch {
        if !Task.isCancelled { end(with: Words.failed(error.localizedDescription)) }
      }
    }
  }

  private func end(with note: String?) {
    guard let turn else { return }
    if !turn.answer.isEmpty { messages.append(ChatMessage(.answer(turn.answer))) }
    if let note { messages.append(ChatMessage(.note(note))) }
    self.turn = nil
    if let tab = place.id { keep(tab) }
    place.finish()
    leaveBackground()
  }

  private func leaveBackground() {
    UIApplication.shared.endBackgroundTask(background)
    background = .invalid
  }

  /// Keeps which tab the chat works in, for when the user opens it again. Tabs that are gone are left out.
  private func keep(_ tab: UUID) {
    var tabs = Self.tabs.filter { place.isOpen($0.value) }
    tabs[id] = tab.uuidString
    UserDefaults.standard.set(tabs, forKey: Self.tabsKey)
  }

  private static var tabs: [String: String] {
    UserDefaults.standard.dictionary(forKey: tabsKey) as? [String: String] ?? [:]
  }

  func stop() {
    guard turn != nil else { return }
    end(with: Words.stopped)
    work?.cancel()
    Task { [agent = agent(), chat = id] in
      if await !agent.stop(chat), chat == id { messages.append(ChatMessage(.note(Words.notStopped))) }
    }
  }

  func answer(_ ask: Ask, _ choice: Ask.Choice) {
    turn?.asks.removeAll { $0.id == ask.id }
    Task { [agent = agent(), id] in await agent.answer(ask, choice, in: id) }
  }

  // MARK: - Other chats

  func startNew() {
    guard turn == nil else { return }
    id = Self.newID()
    messages = []
  }

  func list() async throws -> [ChatSummary] {
    try await agent().chats()
  }

  /// Opens a chat, and the tab that it worked in.
  func open(_ chat: ChatSummary) async throws {
    if chat.id != id {
      let stored = try await agent().messages(of: chat.id)
      guard turn == nil else { return }
      id = chat.id
      messages = stored
    }
    place.show(turn == nil ? Self.tabs[id] : nil)
  }

  func delete(_ chat: ChatSummary) async -> Bool {
    if chat.id == id { startNew() }
    return await agent().delete(chat.id)
  }
}
