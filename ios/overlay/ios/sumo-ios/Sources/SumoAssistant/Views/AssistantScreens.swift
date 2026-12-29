// Copyright 2026 Amplified Architect

import SwiftUI
import UIKit

extension Assistant {
  /// The picture on the assistant's button.
  public nonisolated static var buttonImage: UIImage? { UIImage(named: "Wrestler", in: .module, with: nil) }
  public nonisolated static var name: String { Words.assistant }

  /// Whether another app's link holds a pairing code.
  public nonisolated static func isPairingLink(_ url: URL) -> Bool { url.absoluteString.hasPrefix(SumoLink.codePrefix) }

  /// SumoLink's page in Settings, asking about the pairing code that a link brought.
  public func linkPage(offering code: URL? = nil) -> UIViewController {
    page(LinkPage(assistant: self, offered: code?.absoluteString))
  }

  public func schedulesPage() -> UIViewController {
    page(SchedulesPage(assistant: self))
  }

  /// The assistant in Settings: the PCs and the cloud agents.
  public func settingsPage() -> UIViewController {
    page(AgentsPage(assistant: self))
  }

  /// A page over the browser, which goes when the user follows a link in it.
  private func page(_ content: some View) -> UIViewController {
    let page = UIHostingController(rootView: AnyView(EmptyView()))
    page.rootView = AnyView(content.environment(\.openURL, opening { [weak page] in page?.dismiss(animated: true) }))
    return page
  }

  /// Links open in Sumo, whatever the phone's default browser is.
  func opening(_ done: @escaping () -> Void = {}) -> OpenURLAction {
    OpenURLAction { [pages] link in
      guard ["http", "https"].contains(link.scheme?.lowercased()) else { return .systemAction }
      pages.browser.follow(link)
      done()
      return .handled
    }
  }
}

/// The assistant's panel over the lower part of the browser. The page above it stays in use.
public final class AssistantPanelController: UIHostingController<AnyView> {
  /// The browser's page, without the bars around it.
  private let page: UILayoutGuide
  private var place: [NSLayoutConstraint] = []

  public init(
    assistant: Assistant,
    page: UILayoutGuide,
    openSettings: @escaping () -> Void,
    openLink: @escaping () -> Void,
    close: @escaping () -> Void
  ) {
    self.page = page
    super.init(rootView: AnyView(EmptyView()))
    rootView = AnyView(
      AssistantPanel(
        assistant: assistant,
        resize: { [weak self] in self?.resize(to: $0) },
        openSettings: openSettings,
        openLink: openLink,
        close: close
      )
    )
    view.backgroundColor = .clear
    safeAreaRegions = .container
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  public override func didMove(toParent parent: UIViewController?) {
    super.didMove(toParent: parent)
    guard let around = parent?.view, place.isEmpty else { return }
    view.translatesAutoresizingMaskIntoConstraints = false
    around.keyboardLayoutGuide.usesBottomSafeArea = false
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: around.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: around.trailingAnchor),
      view.topAnchor.constraint(greaterThanOrEqualTo: around.safeAreaLayoutGuide.topAnchor),
    ])
    resize(to: .half)
  }

  /// Small, the panel leaves the browser's bars free: the user may do other things while the assistant works.
  private func resize(to size: AssistantPanel.Size) {
    guard let around = parent?.view else { return }
    let height =
      switch size {
      case .small: view.heightAnchor.constraint(equalToConstant: 76)
      case .half: view.heightAnchor.constraint(equalTo: around.heightAnchor, multiplier: 0.55)
      case .full: view.heightAnchor.constraint(equalTo: around.heightAnchor)
      }
    // Above what the content asks for, below the edge of the screen.
    height.priority = .init(999)
    let end = size == .small ? page.bottomAnchor : around.keyboardLayoutGuide.topAnchor
    NSLayoutConstraint.deactivate(place)
    place = [height, view.bottomAnchor.constraint(equalTo: end)]
    NSLayoutConstraint.activate(place)
    if around.window != nil {
      UIView.animate(withDuration: 0.25) { around.layoutIfNeeded() }
    }
  }
}
