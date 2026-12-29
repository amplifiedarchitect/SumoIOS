// Copyright 2026 Amplified Architect

import XCTest

/// Uses Sumo in the simulator as a person does. `finger.py` puts one command after the other into a folder of the Mac,
/// and this answers each in the same folder.
final class Finger: XCTestCase {
  private struct Command: Decodable {
    let id: Int
    let act: String
    var on: String?
    var text: String?
    var seconds: Double?
  }

  private let folder = URL(filePath: ProcessInfo.processInfo.environment["FINGER"] ?? "/tmp/sumo-finger")
  private let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["APP"] ?? "com.sumo.browser")

  @MainActor func testCommands() throws {
    continueAfterFailure = true
    let commands = folder.appending(path: "command.json")
    var last = 0
    var idle = Date.now
    while Date.now.timeIntervalSince(idle) < 1200 {
      guard let data = try? Data(contentsOf: commands), let command = try? JSONDecoder().decode(Command.self, from: data),
        command.id > last
      else {
        RunLoop.current.run(until: .now + 0.1)
        continue
      }
      last = command.id
      let answer = answer(command)
      let reply = try JSONSerialization.data(withJSONObject: ["id": last, "answer": answer])
      try reply.write(to: folder.appending(path: "reply.json"), options: .atomic)
      if command.act == "quit" { return }
      idle = .now
    }
  }

  @MainActor private func answer(_ command: Command) -> String {
    let wait = command.seconds ?? 10
    switch command.act {
    case "launch":
      app.launch()
      return "ok"
    case "front":
      app.activate()
      return "ok"
    case "home":
      XCUIDevice.shared.press(.home)
      return "ok"
    case "tap":
      guard let found = find(command.on ?? "", wait) else { return "missing" }
      found.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
      return "ok"
    case "point":
      let at = (command.on ?? "").split(separator: ",").compactMap { Double($0) }
      app.coordinate(withNormalizedOffset: .init(dx: at[0], dy: at[1])).tap()
      return "ok"
    case "hold":
      let at = (command.on ?? "").split(separator: ",").compactMap { Double($0) }
      app.coordinate(withNormalizedOffset: .init(dx: at[0], dy: at[1])).press(forDuration: 1)
      return "ok"
    case "type":
      guard let found = find(command.on ?? "", wait) else { return "missing" }
      found.tap()
      found.typeText(command.text ?? "")
      return "ok"
    case "drag":
      let at = (command.on ?? "").split(separator: ",").compactMap { Double($0) }
      app.coordinate(withNormalizedOffset: .init(dx: at[0], dy: at[1])).press(
        forDuration: 0.05,
        thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: at[2], dy: at[3]))
      )
      return "ok"
    case "fold":
      guard let hinge = XCUIDevice.shared.hinge else { return "no hinge" }
      hinge.angle = (Double(command.on ?? "") ?? 0) * .pi / 180
      return "ok"
    case "see":
      return find(command.on ?? "", wait) == nil ? "missing" : "ok"
    case "words":
      return (try? app.snapshot()).map(words) ?? ""
    case "tree":
      return app.debugDescription
    case "quit":
      return "ok"
    default:
      return "unknown command"
    }
  }

  /// Everything on the screen that has a name, each name once.
  @MainActor private func words(_ screen: any XCUIElementSnapshot) -> String {
    var words: [String] = []
    var open = [screen]
    while let next = open.popLast() {
      let name = [next.label, next.value as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " = ")
      if !name.isEmpty, !words.contains(name) { words.append(name) }
      open += next.children.reversed()
    }
    return words.joined(separator: "\n")
  }

  /// A screen that changes while it is read is no failure.
  override func record(_ issue: XCTIssue) {}

  /// The element with that name, in Sumo or in a question of iOS over it.
  @MainActor private func find(_ name: String, _ seconds: Double) -> XCUIElement? {
    let end = Date.now + seconds
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let named = NSPredicate(format: "label == %@ OR identifier == %@ OR placeholderValue == %@", name, name, name)
    repeat {
      for place in [app, board] {
        let found = place.descendants(matching: .any).matching(named)
        for element in found.allElementsBoundByIndex.reversed() where element.isHittable { return element }
      }
      RunLoop.current.run(until: .now + 0.3)
    } while Date.now < end
    return nil
  }
}
