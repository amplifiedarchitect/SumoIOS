// Copyright 2026 Amplified Architect

import Foundation
import Observation
import WebKit

/// What happens to the browser's pages.
@MainActor enum PageEvent {
  case navigating(Page)
  case started(Page, Page.Document)
  case ready(Page, Page.Document)
  case left(Page, Int)
  case stopped(Page)
  case crashed(Page)
  case dialogOpened(Page, Dialog)
  case dialogClosed(Page, accepted: Bool)
  case closed(Page)
}

/// A question that a page's script asks in a window of the browser.
public struct Dialog: Sendable {
  public enum Kind: String, Sendable {
    case alert, confirm, prompt
  }

  public struct Answer: Sendable {
    public var accepted: Bool
    public var text: String?

    public init(accepted: Bool, text: String? = nil) {
      self.accepted = accepted
      self.text = text
    }
  }

  public let kind: Kind
  public let message: String
  public let defaultText: String?

  public init(kind: Kind, message: String, defaultText: String? = nil) {
    self.kind = kind
    self.message = message
    self.defaultText = defaultText
  }
}

/// The pages of all tabs. The browser reports here what its tabs do; the agent, on the phone or on the PC, works on
/// the pages through it.
@MainActor @Observable public final class Pages {
  /// The tabs that the user has in front, one a window.
  private(set) var inFront: Set<UUID> = []

  @ObservationIgnored let browser: any AssistantBrowser
  @ObservationIgnored private var pages: [UUID: Page] = [:]
  @ObservationIgnored private var listeners: [ObjectIdentifier: (PageEvent) -> Void] = [:]
  @ObservationIgnored private var dialogs: [UUID: (Dialog.Answer) -> Void] = [:]

  public init(browser: any AssistantBrowser) {
    self.browser = browser
  }

  func page(of tab: any AssistantTab) -> Page {
    if let page = pages[tab.id] { return page }
    let page = Page(tab: tab)
    pages[tab.id] = page
    return page
  }

  func page(_ tabID: String) throws -> Page {
    guard let tab = browser.tabs.first(where: { $0.id.uuidString == tabID }) else {
      throw AssistantError("No target with given id found")
    }
    return page(of: tab)
  }

  func listen(_ listener: AnyObject, _ hear: @escaping (PageEvent) -> Void) {
    listeners[ObjectIdentifier(listener)] = hear
  }

  func stopListening(_ listener: AnyObject) {
    listeners[ObjectIdentifier(listener)] = nil
  }

  private func tell(_ event: PageEvent) {
    listeners.values.forEach { $0(event) }
  }

  // MARK: - From the browser

  public func received(_ message: WKScriptMessage, from tab: any AssistantTab) {
    guard let report = PageScript.Report(message.body) else { return }
    let page = page(of: tab)
    let document = Page.Document(id: report.document, frame: message.frameInfo, url: report.url)
    switch report.event {
    case .started:
      page.started(document)
      tell(.started(page, document))
    case .returned:
      page.returned(document)
      tell(.started(page, document))
      tell(.ready(page, document))
    case .ready:
      tell(.ready(page, document))
    case .left:
      page.left(report.document)
      tell(.left(page, report.document))
    }
  }

  public func changedPlace(of tab: any AssistantTab) {
    if tab.isShown { inFront.insert(tab.id) } else { inFront.remove(tab.id) }
  }

  public func navigationStarted(in tab: any AssistantTab) {
    tell(.navigating(page(of: tab)))
  }

  public func loadingStopped(in tab: any AssistantTab) {
    tell(.stopped(page(of: tab)))
  }

  public func crashed(_ tab: any AssistantTab) {
    let page = page(of: tab)
    page.forgetAll()
    tell(.crashed(page))
  }

  public func closed(_ tab: any AssistantTab) {
    let page = page(of: tab)
    pages[tab.id] = nil
    inFront.remove(tab.id)
    tell(.closed(page))
  }

  /// Shows a page's question to the user and to the agent; the first to answer closes it for the other.
  public func ask(
    _ dialog: Dialog,
    in tab: any AssistantTab,
    showing show: (@escaping (Dialog.Answer) -> Void) -> Void,
    dismiss: () -> Void
  ) async -> Dialog.Answer {
    let page = page(of: tab)
    let answer = await withCheckedContinuation { continuation in
      dialogs[tab.id] = { [weak self] answer in
        guard self?.dialogs.removeValue(forKey: tab.id) != nil else { return }
        continuation.resume(returning: answer)
      }
      show { [weak self] answer in self?.dialogs[tab.id]?(answer) }
      tell(.dialogOpened(page, dialog))
    }
    dismiss()
    tell(.dialogClosed(page, accepted: answer.accepted))
    return answer
  }

  func answerDialog(in page: Page, _ answer: Dialog.Answer) throws {
    guard let close = dialogs[page.tab.id] else { throw AssistantError("No dialog is showing") }
    close(answer)
  }
}
