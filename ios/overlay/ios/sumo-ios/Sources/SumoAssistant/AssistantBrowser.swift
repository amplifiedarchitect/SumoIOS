// Copyright 2026 Amplified Architect

import CoreGraphics
import Foundation
import WebKit

/// One tab of the browser, as the assistant uses it.
@MainActor public protocol AssistantTab: AnyObject {
  nonisolated var id: UUID { get }
  var title: String { get }
  var url: URL? { get }
  /// Whether the user has this tab in front.
  var isShown: Bool { get }
  /// Whether the page goes on working while another tab is in front.
  var isAtWork: Bool { get set }
  /// Whether the tab holds a page now; a tab from an earlier session has none until it is needed.
  var isAwake: Bool { get }

  func wake()
  func load(_ url: URL)
  func reload()
  func run(
    _ body: String,
    arguments: [String: Any],
    in frame: WKFrameInfo?,
    world: WKContentWorld
  ) async throws -> Any?
  /// A picture of the part of the page on the screen, or of `area` inside it.
  func picture(of area: CGRect?) async -> CGImage?
  /// The whole page on one long sheet.
  func pdf() async throws -> Data?
}

/// The browser that the assistant works in. Private tabs are never part of it.
@MainActor public protocol AssistantBrowser: AnyObject {
  var tabs: [any AssistantTab] { get }
  /// The name that Sumo gives itself on websites.
  var userAgent: String { get }
  /// Fails when Sumo has no window.
  func open(_ url: URL, inFront: Bool) throws -> any AssistantTab
  /// Opens a link that the user tapped in an answer.
  func follow(_ link: URL)
  func show(_ tab: any AssistantTab)
  func close(_ tab: any AssistantTab)
  /// Puts a tab in a group, made when it is not there. A tab in another group stays in it. False when tabs can't be grouped now.
  func group(_ tab: any AssistantTab, in group: AssistantTabGroup) -> Bool
}

/// The group of the tabs that a chat works in.
public struct AssistantTabGroup {
  public let id: UUID
  public let title: String

  /// Named as on the PC: "sumo/" and the first words of the request.
  init?(chat: String, request: String) {
    guard let id = UUID(uuidString: chat) else { return nil }
    self.id = id
    let words = request.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(5).joined(separator: "-")
    title = "sumo/" + (words.isEmpty ? "task" : String(words.prefix(40)))
  }
}

/// What went wrong, in words for the agent.
struct AssistantError: LocalizedError {
  let errorDescription: String?

  init(_ message: String) {
    errorDescription = message
  }
}
