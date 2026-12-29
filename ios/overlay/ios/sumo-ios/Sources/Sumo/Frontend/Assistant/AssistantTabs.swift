// Copyright 2026 Amplified Architect

import SumoAssistant
import UIKit
import UserAgent
import Web
import WebKit

extension Assistant {
  static let shared = Assistant(browser: AssistantTabs.shared)
}

/// The tabs of all windows as the assistant uses them, without the private ones.
@MainActor final class AssistantTabs: NSObject, AssistantBrowser {
  static let shared = AssistantTabs()

  private struct NoWindow: LocalizedError {
    let errorDescription: String? = "Sumo has no window open."
  }

  private var known: [AssistantTabAdapter] = []
  /// The window that new tabs open in: the one where the assistant was used last.
  weak var window: BrowserViewController?

  var tabs: [any AssistantTab] {
    var managers: [TabManager] = []
    for case let manager? in known.map(\.window?.tabManager) where !managers.contains(where: { $0 === manager }) {
      managers.append(manager)
    }
    return managers.flatMap(\.allTabs).compactMap { tab in known.first { $0.id == tab.id } }
  }

  func adapter(for tab: some TabState) -> AssistantTabAdapter? {
    known.first { $0.id == tab.id }
  }

  var userAgent: String { UserAgent.mobile }

  func add(_ tab: some TabState, of window: BrowserViewController) {
    guard !tab.isPrivate else { return }
    if self.window == nil { self.window = window }
    // iOS may drop a window in the background and make it again, with the same tabs.
    for old in known where old.tab == nil || old.id == tab.id { forget(old) }
    let adapter = AssistantTabAdapter(tab: tab, window: window)
    known.append(adapter)
    tab.addObserver(adapter)
    listen(to: tab)
  }

  func remove(_ tab: some TabState) {
    guard let adapter = adapter(for: tab) else { return }
    tab.removeObserver(adapter)
    forget(adapter)
  }

  private func forget(_ adapter: AssistantTabAdapter) {
    known.removeAll { $0 === adapter }
    Assistant.shared.pages.closed(adapter)
  }

  func open(_ url: URL, inFront: Bool) throws -> any AssistantTab {
    guard let manager = (window ?? known.first?.window)?.tabManager else { throw NoWindow() }
    let tab = manager.addTab(URLRequest(url: url), isPrivate: false)
    if inFront { manager.bringForward(tab) }
    guard let adapter = adapter(for: tab) else { throw NoWindow() }
    return adapter
  }

  func follow(_ link: URL) {
    guard let window else { return }
    window.openURLInNewTab(link, isPrivate: window.privateBrowsingManager.isPrivateBrowsing, isPrivileged: false)
  }

  func show(_ tab: any AssistantTab) {
    guard let adapter = tab as? AssistantTabAdapter, let tab = adapter.tab else { return }
    adapter.window?.tabManager.bringForward(tab)
  }

  func close(_ tab: any AssistantTab) {
    guard let adapter = tab as? AssistantTabAdapter, let tab = adapter.tab else { return }
    adapter.window?.tabManager.removeTab(tab)
  }

  func group(_ tab: any AssistantTab, in group: AssistantTabGroup) -> Bool {
    guard let adapter = tab as? AssistantTabAdapter, let tab = adapter.tab, let manager = adapter.window?.tabManager,
      manager.canGroupTabsForCurrentMode
    else { return false }
    if manager.tabGroup(for: tab) != nil { return true }
    if let known = manager.tabGroups.first(where: { $0.id == group.id }) {
      manager.addTabs([tab], to: known)
    } else {
      manager.createTabGroup(id: group.id, title: group.title, adding: [tab])
    }
    return true
  }

  /// Hears the assistant's script in the pages of a tab.
  fileprivate func listen(to tab: some TabState) {
    guard let controller = tab.configuration?.userContentController else { return }
    controller.removeScriptMessageHandler(forName: PageScript.handlerName, contentWorld: PageScript.world)
    controller.add(self, contentWorld: PageScript.world, name: PageScript.handlerName)
  }
}

extension TabManager {
  /// Brings a tab to the front, unless the user browses in private: nothing takes them out of that.
  fileprivate func bringForward(_ tab: some TabState) {
    if !privateBrowsingManager.isPrivateBrowsing { selectTab(tab) }
  }
}

extension AssistantTabs: WKScriptMessageHandler {
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let page = message.webView,
      let adapter = known.first(where: { $0.tab?.isUnderlyingWebView(page) ?? false })
    else { return }
    Assistant.shared.pages.received(message, from: adapter)
  }
}

/// One tab of the browser for the assistant.
@MainActor final class AssistantTabAdapter: AssistantTab {
  nonisolated let id: UUID
  fileprivate(set) weak var tab: (any TabState)?
  fileprivate(set) weak var window: BrowserViewController?

  init(tab: some TabState, window: BrowserViewController) {
    id = tab.id
    self.tab = tab
    self.window = window
  }

  var title: String { tab?.displayTitle ?? "" }

  var url: URL? {
    guard let url = tab?.visibleURL else { return nil }
    return url.isNewTabURL ? URL(string: "chrome://newtab/") : url
  }

  var isShown: Bool { tab?.isVisible ?? false }
  var isAtWork: Bool {
    get { tab?.worksWhenHidden ?? false }
    set {
      guard let tab, tab.worksWhenHidden != newValue else { return }
      tab.worksWhenHidden = newValue
      guard !tab.isVisible else { return }
      if newValue { window?.keepAtWork(tab) } else { tab.view.removeFromSuperview() }
    }
  }
  var isAwake: Bool { tab?.isWebViewCreated ?? false }

  func wake() {
    guard let tab, !tab.isWebViewCreated else { return }
    tab.createWebView()
    window?.tabManager.restoreTab(tab)
  }

  func load(_ url: URL) {
    wake()
    tab?.loadRequest(URLRequest(url: url))
  }

  func reload() {
    tab?.reload()
  }

  func run(
    _ body: String,
    arguments: [String: Any],
    in frame: WKFrameInfo?,
    world: WKContentWorld
  ) async throws -> Any? {
    try await tab?.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: world)
  }

  func picture(of area: CGRect?) async -> CGImage? {
    guard let tab else { return nil }
    return await withCheckedContinuation { continuation in
      var waiting: CheckedContinuation<CGImage?, Never>? = continuation
      tab.takeSnapshot(rect: area ?? .null) { image in
        waiting?.resume(returning: image?.cgImage)
        waiting = nil
      }
    }
  }

  func pdf() async throws -> Data? {
    try await tab?.createPDF(rect: .null)
  }
}

extension AssistantTabAdapter: TabObserver {
  func tabWasShown(_ tab: some TabState) {
    Assistant.shared.pages.changedPlace(of: self)
  }

  func tabWasHidden(_ tab: some TabState) {
    Assistant.shared.pages.changedPlace(of: self)
  }

  func tabDidCreateWebView(_ tab: some TabState) {
    AssistantTabs.shared.listen(to: tab)
  }

  func tabDidStartNavigation(_ tab: some TabState) {
    Assistant.shared.pages.navigationStarted(in: self)
  }

  func tabDidStopLoading(_ tab: some TabState) {
    Assistant.shared.pages.loadingStopped(in: self)
  }

  func tabRenderProcessDidTerminate(_ tab: some TabState) {
    Assistant.shared.pages.crashed(self)
  }
}
