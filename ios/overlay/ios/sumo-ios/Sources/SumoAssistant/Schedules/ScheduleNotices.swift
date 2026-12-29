// Copyright 2026 Amplified Architect

import BackgroundTasks
import UserNotifications

/// The notifications about scheduled tasks, and looking for the PC's finished ones while Sumo is closed.
enum ScheduleNotices {
  /// The PC's finished tasks, which take an answer. Every notification about a task has a name that starts like this.
  private static let category = "sumo.schedules"
  private static let refreshTask = "\(Bundle.main.bundleIdentifier ?? "").schedules"

  /// Where it is kept which runs of a PC the user was told about.
  private static func shownKey(_ pc: Int) -> String { "sumo.schedules.shown\(pc == 0 ? "" : ".\(pc)")" }

  static func forget(_ pc: Int) { UserDefaults.standard.removeObject(forKey: shownKey(pc)) }

  @MainActor static func show(_ tasks: [ScheduledTask], of pc: Int) async {
    let shownKey = shownKey(pc)
    let waiting = tasks.filter { $0.notifies && $0.isWaiting }
    let before = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Date] ?? [:]
    var shown: [String: Date] = [:]
    for task in waiting {
      guard let run = task.lastRun else { continue }
      shown[run.id] = before[run.id]
      if let last = before[run.id], run.remindAt.map({ last >= $0 || $0 > .now }) ?? true { continue }
      guard await post(identifier(run.id), Words.taskDone(task.name), run.summary, in: category) else { return }
      shown[run.id] = .now
    }
    UserDefaults.standard.set(shown, forKey: shownKey)
  }

  /// Tells how a task of this phone went.
  static func show(_ task: PhoneTask, _ answer: String) async {
    await post("\(phoneTask(task)).done", Words.taskDone(task.name), answer)
  }

  /// Tells at the time of a daily task of this phone that it is due.
  static func plan(_ task: PhoneTask) async {
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [phoneTask(task)])
    guard task.isOn, task.timing.kind == .daily else { return }
    let time = Calendar.current.dateComponents([.hour, .minute], from: task.timing.time)
    await post(phoneTask(task), Words.taskDue(task.name), Words.taskDueHint, daily: time)
  }

  static func remove(_ task: PhoneTask) {
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [phoneTask(task)])
  }

  private static func phoneTask(_ task: PhoneTask) -> String { "\(category).phone.\(task.id)" }

  /// False: the user wants no notifications.
  @discardableResult private static func post(
    _ name: String, _ title: String, _ words: String, in category: String = "", daily time: DateComponents? = nil
  ) async -> Bool {
    let center = UNUserNotificationCenter.current()
    guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else { return false }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = words
    content.sound = .default
    content.categoryIdentifier = category
    let trigger = time.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: true) }
    try? await center.add(UNNotificationRequest(identifier: name, content: content, trigger: trigger))
    return true
  }

  static func remove(_ run: String) {
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier(run)])
  }

  private static func identifier(_ run: String) -> String { "\(category).\(run)" }

  /// To be called before the app has finished launching.
  @MainActor static func setUp(_ schedules: Schedules) {
    let choices = [(ScheduledTask.Choice.approved, Words.approve), (.seen, Words.seen)]
    let actions = choices.map { UNNotificationAction(identifier: $0.rawValue, title: $1) }
    UNUserNotificationCenter.current().setNotificationCategories([
      UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [])
    ])
    BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTask, using: .main) { task in
      MainActor.assumeIsolated {
        plan()
        let work = Task {
          await schedules.refresh()
          task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
      }
    }
  }

  /// Asks iOS for a look at the tasks while Sumo is closed. iOS picks the time.
  static func plan() {
    let request = BGAppRefreshTaskRequest(identifier: refreshTask)
    request.earliestBeginDate = .now + 15 * 60
    try? BGTaskScheduler.shared.submit(request)
  }

  /// How to show a notification while Sumo is in front. A task that is due then runs by itself.
  static func presentation(of notice: UNNotification) -> UNNotificationPresentationOptions {
    notice.request.identifier.hasPrefix(category) && notice.request.trigger == nil ? [.banner, .list, .sound] : []
  }

  /// Takes the user's answer to one of these notifications. False: it is not one of them.
  @MainActor static func take(_ response: UNNotificationResponse, _ schedules: Schedules) async -> Bool {
    let request = response.notification.request
    guard request.identifier.hasPrefix(category) else { return false }
    if let choice = ScheduledTask.Choice(rawValue: response.actionIdentifier) {
      await schedules.answer(String(request.identifier.dropFirst(category.count + 1)), choice)
    }
    return true
  }
}
