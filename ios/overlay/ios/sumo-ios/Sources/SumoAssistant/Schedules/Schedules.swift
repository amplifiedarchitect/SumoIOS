// Copyright 2026 Amplified Architect

import Foundation
import Observation
import UserNotifications

/// When a task runs.
struct Timing: Codable, Equatable {
  enum Kind: String, Codable {
    case daily, hourly, minutes
  }

  var kind = Kind.daily
  /// The hour and minute of a daily task.
  var time = Calendar.current.date(from: DateComponents(hour: 9)) ?? .now
  var interval = 1

  init() {}

  init(_ fields: [String: Any]) {
    kind = Kind(rawValue: fields["scheduleType"] as? String ?? "") ?? .daily
    let parts = (fields["scheduleTime"] as? String ?? "").split(separator: ":").compactMap { Int($0) }
    if parts.count == 2, let set = Calendar.current.date(from: DateComponents(hour: parts[0], minute: parts[1])) { time = set }
    interval = fields["scheduleInterval"] as? Int ?? 1
  }

  var fields: [String: String] {
    var fields = ["scheduleType": kind.rawValue]
    if kind == .daily {
      let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
      fields["scheduleTime"] = String(format: "%02d:%02d", parts.hour ?? 9, parts.minute ?? 0)
    } else {
      fields["scheduleInterval"] = String(interval)
    }
    return fields
  }

  func next(after date: Date) -> Date {
    switch kind {
    case .daily:
      let time = Calendar.current.dateComponents([.hour, .minute], from: time)
      return Calendar.current.nextDate(after: date, matching: time, matchingPolicy: .nextTime) ?? date + 86_400
    case .hourly: return date + Double(interval) * 3600
    case .minutes: return date + Double(interval) * 60
    }
  }

  var words: String {
    switch kind {
    case .daily: Words.daily(time.formatted(date: .omitted, time: .shortened))
    case .hourly: Words.everyHours(interval)
    case .minutes: Words.everyMinutes(interval)
    }
  }
}

struct ScheduledTask: Identifiable {
  enum Choice: String {
    case approved, seen
  }

  struct Run {
    let id: String
    let summary: String
    let isReady: Bool
    let choice: Choice?
    let remindAt: Date?
  }

  let id: String
  let name: String
  let query: String
  let timing: Timing
  let isOn: Bool
  /// Whether this phone tells the user when it is done.
  let notifies: Bool
  let lastRun: Run?

  init?(_ fields: [String: Any]) {
    guard let id = fields["id"] as? String else { return nil }
    self.id = id
    name = fields["name"] as? String ?? ""
    query = fields["query"] as? String ?? ""
    timing = Timing(fields)
    isOn = fields["enabled"] as? Bool ?? true
    let notify = fields["notify"] as? [String: Any]
    notifies = notify?["enabled"] as? Bool == true && ["phone", "both"].contains(notify?["channel"] as? String)
    lastRun = (fields["lastRun"] as? [String: Any]).flatMap { run in
      guard let id = run["runId"] as? String else { return nil }
      let answer = run["answer"] as? [String: Any]
      return Run(
        id: id, summary: MarkdownText.plain(run["summary"] as? String ?? ""), isReady: run["ready"] as? Bool ?? false,
        choice: (answer?["choice"] as? String).flatMap(Choice.init), remindAt: (run["remindAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
      )
    }
  }

  var isWaiting: Bool { lastRun.map { $0.isReady && $0.choice == nil } ?? false }
}

/// A task, or a change of one, that this phone asked for. It runs once the user has confirmed it on the PC.
struct ProposedTask: Identifiable {
  enum State: String {
    case waiting, confirmed, declined
  }

  let id: String
  let name: String
  let timing: Timing
  let state: State

  init?(_ fields: [String: Any]) {
    guard let id = fields["id"] as? String, let state = State(rawValue: fields["status"] as? String ?? "") else { return nil }
    self.id = id
    self.state = state
    name = fields["name"] as? String ?? ""
    timing = Timing(fields)
  }
}

/// One PC's scheduled tasks as this phone may see and answer them.
@MainActor @Observable final class PCTasks {
  private(set) var tasks: [ScheduledTask] = []
  private(set) var proposals: [ProposedTask] = []
  private(set) var note = ""

  @ObservationIgnored private let link: SumoLink

  init(link: SumoLink) {
    self.link = link
  }

  /// Reads the tasks, and tells the user about the ones that are done.
  func refresh() async {
    await link.wake()
    guard link.isPaired else { return }
    let reply = await link.call("GET", "agent/schedules/inbox")
    guard !Task.isCancelled else { return }
    note = reply.isOK ? "" : reply.problem
    guard reply.isOK else { return }
    tasks = (reply.json["tasks"] as? [[String: Any]] ?? []).compactMap(ScheduledTask.init)
    proposals = (reply.json["proposals"] as? [[String: Any]] ?? []).compactMap(ProposedTask.init)
    await ScheduleNotices.show(tasks, of: link.pc)
  }

  /// The PC is gone from this phone.
  func forget() { ScheduleNotices.forget(link.pc) }

  func has(_ run: String) -> Bool { tasks.contains { $0.lastRun?.id == run } }

  /// Asks the PC for a new task, or for a change of `task`.
  func propose(_ name: String, _ query: String, _ timing: Timing, changing task: ScheduledTask?) async -> Bool {
    var body = timing.fields.merging(["name": name, "query": query]) { $1 }
    body["jobId"] = task?.id
    let reply = await link.call("POST", "agent/schedules/proposals", body)
    if reply.isOK { await refresh() } else { note = reply.problem }
    return reply.isOK
  }

  func answer(_ run: String, _ choice: ScheduledTask.Choice) async {
    ScheduleNotices.remove(run)
    _ = await link.call("POST", "agent/schedules/runs/\(run)/answer", ["choice": choice.rawValue])
    await refresh()
  }
}

/// The scheduled tasks of every PC, and the notifications about them.
@MainActor public final class Schedules {
  private let links: Links

  init(links: Links) {
    self.links = links
  }

  /// Reads the tasks, and tells the user about the ones that are done.
  func refresh() async { await ask(links.all) { await $0.refresh() } }

  private func ask(_ pcs: [PC], _ work: @escaping @MainActor (PCTasks) async -> Void) async {
    await withDiscardingTaskGroup { group in
      for pc in pcs { group.addTask { await work(pc.tasks) } }
    }
  }

  /// Asks iOS for a look from time to time while Sumo is closed.
  func planLooks() {
    if !links.all.isEmpty { ScheduleNotices.plan() }
  }

  /// To be called before the app has finished launching.
  public func setUpNotices() { ScheduleNotices.setUp(self) }

  /// How to show a notification while Sumo is in front.
  public func presentation(of notice: UNNotification) -> UNNotificationPresentationOptions {
    ScheduleNotices.presentation(of: notice)
  }

  /// Takes the user's answer to a notification about a task. False: it is about something else.
  public func take(_ response: UNNotificationResponse) async -> Bool { await ScheduleNotices.take(response, self) }

  /// Tells the PC that did the run what the user says to it. Until the tasks are read, any PC may be the one.
  func answer(_ run: String, _ choice: ScheduledTask.Choice) async {
    let known = links.all.filter { $0.tasks.has(run) }
    await ask(known.isEmpty ? links.all : known) { await $0.answer(run, choice) }
  }
}
