// Copyright 2026 Amplified Architect

import SwiftUI

/// An icon or a short text with nothing around it, also when iOS shows button shapes.
public struct BareButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  public init() {}

  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(.rect)
      .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.5 : 1)
  }
}

extension ButtonStyle where Self == BareButtonStyle {
  public static var bare: Self { .init() }
}
