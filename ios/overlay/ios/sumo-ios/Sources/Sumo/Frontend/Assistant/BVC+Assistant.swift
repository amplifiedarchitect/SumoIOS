// Copyright 2026 Amplified Architect

import SumoAssistant
import UIKit
import UserNotifications
import Web

extension BrowserViewController {
  /// To be called before the app has finished launching.
  public static func setUpAssistantNotices() {
    Assistant.shared.schedules.setUpNotices()
  }

  func setUpAssistant() {
    Assistant.shared.links.joinSync = { [weak self] in await self?.joinSync($0) ?? .failed }
    wakeAssistant()
  }

  func wakeAssistant() {
    Task { await Assistant.shared.wake() }
  }

  /// Opens the assistant's panel, or closes it.
  func toggleAssistant() {
    if let panel = children.first(where: { $0 is AssistantPanelController }) {
      panel.willMove(toParent: nil)
      UIView.animate(withDuration: 0.2) {
        panel.view.transform = .init(translationX: 0, y: panel.view.bounds.height)
      } completion: { _ in
        panel.view.removeFromSuperview()
        panel.removeFromParent()
      }
      return
    }
    AssistantTabs.shared.window = self
    let panel = AssistantPanelController(
      assistant: .shared,
      page: pageOverlayLayoutGuide,
      openSettings: { [weak self] in self?.presentAssistantSettings() },
      openLink: { [weak self] in self?.presentLinkPage() },
      close: { [weak self] in self?.toggleAssistant() }
    )
    addChild(panel)
    view.addSubview(panel.view)
    panel.didMove(toParent: self)
    view.layoutIfNeeded()
    panel.view.transform = .init(translationX: 0, y: panel.view.bounds.height)
    UIView.animate(withDuration: 0.25) { panel.view.transform = .identity }
  }

  /// Keeps the page of a hidden tab running for the assistant.
  func keepAtWork(_ tab: some TabState) {
    guard let window = view.window, let scene = window.windowScene else { return }
    let back = backWindow ?? BackWindow(behind: window, scene: scene)
    backWindow = back
    back.hold(tab.view, at: webViewContainer)
  }

  /// SumoLink's page, asking about the pairing code that a link brought.
  func presentLinkPage(offering code: URL? = nil) {
    presentAssistantPage(Assistant.shared.linkPage(offering: code))
  }

  /// Notifications about tasks show while Sumo is in front, others stay quiet.
  func presentation(of notice: UNNotification) -> UNNotificationPresentationOptions {
    Assistant.shared.schedules.presentation(of: notice)
  }

  /// Takes the answer to a notification about a scheduled task. A tap on it opens the tasks; its buttons need no page.
  func takeTaskNotice(_ response: UNNotificationResponse) async {
    guard await Assistant.shared.schedules.take(response), response.actionIdentifier == UNNotificationDefaultActionIdentifier
    else { return }
    presentAssistantPage(Assistant.shared.schedulesPage())
  }

  private func presentAssistantSettings() {
    presentAssistantPage(Assistant.shared.settingsPage())
  }

  private func presentAssistantPage(_ page: UIViewController) {
    page.navigationItem.rightBarButtonItem = .init(
      systemItem: .done,
      primaryAction: .init { [weak page] _ in page?.dismiss(animated: true) }
    )
    (presentedViewController ?? self).present(UINavigationController(rootViewController: page), animated: true)
  }

  private func joinSync(_ words: String) async -> Links.SyncResult {
    let sync = profileController.syncAPI
    if sync.isInSyncGroup {
      return sync.getSyncCode() == words ? .joined : .otherChain
    }
    return await withCheckedContinuation { continuation in
      var waiting: CheckedContinuation<Links.SyncResult, Never>? = continuation
      func finish(_ result: Links.SyncResult) {
        waiting?.resume(returning: result)
        waiting = nil
      }
      sync.setDidJoinSyncChain { finish($0 ? .joined : .chainDeleted) }
      if !sync.joinSyncGroup(codeWords: words, syncProfileService: profileController.syncProfileService) {
        finish(.failed)
      }
    }
  }
}
