// Copyright 2026 Amplified Architect

import DesignSystem
import Observation
import SumoAssistant
import UIKit

/// The toolbar's assistant button: blue while the assistant can work, like the other buttons while it can't.
final class AssistantButton: ToolbarButton {
  override var primaryTintColor: UIColor? {
    get { Assistant.shared.isReady ? UIColor(sumoSystemName: .iconInteractive) : super.primaryTintColor }
    set { super.primaryTintColor = newValue }
  }

  override init() {
    super.init()
    follow()
  }

  private func follow() {
    withObservationTracking {
      _ = Assistant.shared.isReady
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in self?.follow() }
    }
    super.primaryTintColor = super.primaryTintColor
  }
}
