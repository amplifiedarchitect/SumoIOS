// Copyright 2026 Amplified Architect

import Foundation
import Observation

/// The tab that the assistant works in. The user may look at any other tab meanwhile: the assistant stays in its own,
/// and a tab that it opens or changes to comes to the front only for a user who is watching.
@MainActor @Observable final class Workplace {
  /// The tab of this run, or of the last one.
  private(set) var id: UUID?

  @ObservationIgnored private let pages: Pages
  @ObservationIgnored private var isBusy = false
  @ObservationIgnored private var used: [UUID: any AssistantTab] = [:]
  @ObservationIgnored private var opened: Set<UUID> = []
  @ObservationIgnored private var group: AssistantTabGroup?
  /// Tabs that were put in a group. That happens once: the user may take one out.
  @ObservationIgnored private var grouped: Set<UUID> = []
  /// Called when the user closes the tab.
  @ObservationIgnored var wasClosed: () -> Void = {}

  init(pages: Pages) {
    self.pages = pages
    pages.listen(self) { [weak self] event in
      guard let self, case .closed(let page) = event, page.tab.id == id else { return }
      id = nil
      wasClosed()
    }
  }

  var tab: (any AssistantTab)? { pages.browser.tabs.first { $0.id == id } }
  var isWatched: Bool { id.map(pages.inFront.contains) ?? false }
  /// Whether the user has gone to another tab.
  var isLeft: Bool { id != nil && !isWatched }

  /// Starts a run, in the tab that the user has in front or in one of its own. The tabs that it works in form `group`.
  func start(inFront: Bool, group: AssistantTabGroup? = nil) {
    id = nil
    opened = []
    self.group = group
    isBusy = true
    if inFront, let tab = pages.browser.tabs.first(where: \.isShown) { enter(tab) }
  }

  func finish() {
    isBusy = false
    used.values.forEach { $0.isAtWork = false }
    used = [:]
  }

  /// Closes the tabs that the run opened, except one that the user looks at.
  func clear() {
    for tab in pages.browser.tabs where opened.contains(tab.id) && !tab.isShown { close(tab) }
  }

  /// Keeps a page going that is not in front, until the run ends.
  func use(_ tab: any AssistantTab) {
    guard isBusy, used[tab.id] == nil else { return }
    used[tab.id] = tab
    tab.isAtWork = true
  }

  /// Works in `tab` from now on.
  func move(to tab: any AssistantTab) {
    gather(tab)
    enter(tab)
  }

  private func gather(_ tab: any AssistantTab) {
    guard isBusy, let group, !grouped.contains(tab.id), pages.browser.group(tab, in: group) else { return }
    grouped.insert(tab.id)
  }

  private func enter(_ tab: any AssistantTab) {
    use(tab)
    guard tab.id != id else { return }
    let isWatched = isWatched
    id = tab.id
    if isWatched { pages.browser.show(tab) }
  }

  func open(_ url: URL) throws -> any AssistantTab {
    let tab = try pages.browser.open(url, inFront: isWatched)
    opened.insert(tab.id)
    id = tab.id
    use(tab)
    gather(tab)
    return tab
  }

  func close(_ tab: any AssistantTab) {
    let isWatched = isWatched
    used[tab.id] = nil
    guard tab.id == id else { return pages.browser.close(tab) }
    id = nil
    pages.browser.close(tab)
    if isWatched, let next = pages.browser.tabs.first(where: \.isShown) { enter(next) }
  }

  func isOpen(_ tab: String) -> Bool { pages.browser.tabs.contains { $0.id.uuidString == tab } }

  /// Takes the user to the tab, or to that of an earlier run.
  func show(_ earlier: String? = nil) {
    if let earlier { id = UUID(uuidString: earlier) }
    if let tab { pages.browser.show(tab) }
  }
}
