// Copyright 2026 Amplified Architect

import Foundation
import Observation

/// A task that the assistant does on this phone at its time. A field added later has to be optional: older files lack it.
struct PhoneTask: Codable, Identifiable {
  struct Run: Codable {
    let date: Date
    /// The chat with the answer.
    let chat: String
    var failure: String?
  }

  var id = UUID()
  var name = ""
  var query = ""
  var timing = Timing()
  var isOn = true
  var lastRun: Run?
  /// When it is due next.
  var next = Date.distantFuture
}

/// The tasks that run on this phone. iOS lets no app work at a time of its own choice: a task runs at its time while
/// Sumo is open, and otherwise a notification says that it is due and it runs when Sumo opens.
@MainActor @Observable final class PhoneTasks {
  private(set) var all: [PhoneTask] = []
  private(set) var running: UUID?

  @ObservationIgnored private let agent: any ChatAgent
  @ObservationIgnored private let place: Workplace
  @ObservationIgnored private let isFree: () -> Bool
  @ObservationIgnored private var watch: Task<Void, Never>?
  @ObservationIgnored private var work: Task<Void, Never>?
  private let file = URL.applicationSupportDirectory.appending(path: "SumoAssistant/tasks.json")

  /// `isFree` says whether the browser is free for a task: the user's own chat goes first.
  init(agent: any ChatAgent, place: Workplace, isFree: @escaping () -> Bool) {
    self.agent = agent
    self.place = place
    self.isFree = isFree
    all = (try? JSONDecoder().decode([PhoneTask].self, from: Data(contentsOf: file))) ?? []
    place.wasClosed = { [weak self] in self?.stop() }
  }

  func save(_ task: PhoneTask) {
    var task = task
    task.next = task.timing.next(after: .now)
    if let index = all.firstIndex(where: { $0.id == task.id }) { all[index] = task } else { all.append(task) }
    keep(task)
    if !task.isOn, running == task.id { stop() }
    start()
  }

  func remove(_ task: PhoneTask) {
    if running == task.id { stop() }
    all.removeAll { $0.id == task.id }
    ScheduleNotices.remove(task)
    write()
  }

  /// Runs what is due, and goes on doing so while Sumo is open.
  func start() {
    guard watch == nil, !all.isEmpty else { return }
    watch = Task {
      while !Task.isCancelled {
        if isFree(), let due = all.first(where: { $0.isOn && $0.next <= .now }) { await run(due) }
        try? await Task.sleep(for: .seconds(20))
      }
    }
  }

  func run(_ task: PhoneTask) async {
    guard running == nil else { return }
    running = task.id
    let work = Task { await finish(task) }
    self.work = work
    await work.value
    running = nil
  }

  /// Ends the task that runs.
  func stop() { work?.cancel() }

  private func finish(_ task: PhoneTask) async {
    let chat = UUID().uuidString.lowercased()
    // Written down first: a task that the end of Sumo cuts off is not done twice, and says what happened.
    change(task.id) {
      $0.lastRun = .init(date: .now, chat: chat, failure: Words.interrupted)
      $0.next = $0.timing.next(after: .now)
    }
    place.start(inFront: false)
    var failure: String?
    var words = ""
    do {
      for try await turn in agent.send(task.query, in: chat, mode: .auto) { words = turn.answer.lastText }
    } catch {
      failure = error.localizedDescription
    }
    if Task.isCancelled { failure = Words.stopped }
    place.finish()
    place.clear()

    change(task.id) {
      $0.lastRun = .init(date: .now, chat: chat, failure: failure)
      $0.next = $0.timing.next(after: .now)
    }
    // Only the newest answer is kept.
    if let last = task.lastRun { _ = await agent.delete(last.chat) }
    if !Task.isCancelled { await ScheduleNotices.show(task, failure ?? MarkdownText.plain(words)) }
  }

  /// Changes a task that may be gone by now.
  private func change(_ id: UUID, _ change: (inout PhoneTask) -> Void) {
    guard let index = all.firstIndex(where: { $0.id == id }) else { return }
    change(&all[index])
    keep(all[index])
  }

  /// Writes the tasks down and sets the notification of `task` for its next time.
  private func keep(_ task: PhoneTask) {
    write()
    Task { await ScheduleNotices.plan(task) }
  }

  private func write() {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(all).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}
