// Copyright 2026 Amplified Architect

import SnapKit
import UIKit

/// A window behind the browser's own for the pages the assistant works in while another tab is in front.
/// Outside of a window a page stands still. In this one it runs, and it never takes the keyboard from the user.
final class BackWindow: UIWindow {
  override var canBecomeKey: Bool { false }

  init(behind window: UIWindow, scene: UIWindowScene) {
    super.init(windowScene: scene)
    windowLevel = window.windowLevel - 1
    rootViewController = UIViewController()
    accessibilityElementsHidden = true
    isHidden = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// Takes a page in, at the place on the screen that `area` has.
  func hold(_ page: UIView, at area: UIView) {
    guard let host = rootViewController?.view else { return }
    let place = area.convert(area.bounds, to: nil)
    host.addSubview(page)
    page.snp.remakeConstraints {
      $0.edges.equalToSuperview().inset(
        UIEdgeInsets(
          top: place.minY,
          left: place.minX,
          bottom: host.bounds.maxY - place.maxY,
          right: host.bounds.maxX - place.maxX
        )
      )
    }
  }
}
