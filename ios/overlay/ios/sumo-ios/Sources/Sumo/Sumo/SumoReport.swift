// Copyright 2026 Amplified Architect

import Shared
import UIKit

/// Where bug reports go: a new issue on Sumo's GitHub page, which the person sees and sends.
enum SumoReport {
  private static let newIssue = URL(
    string: "https://github.com/amplifiedarchitect/SumoBrowser/issues/new"
  )!

  /// Says where the report goes, then opens it. Signed out, GitHub shows only its sign-in page.
  static func ask(
    from viewController: UIViewController,
    brokenHost: String? = nil,
    open: @escaping (URL) -> Void
  ) {
    let alert = UIAlertController(
      title: Strings.sumoReportTitle,
      message: Strings.sumoReportWhere,
      preferredStyle: .alert
    )
    alert.addAction(.init(title: Strings.cancelButtonTitle, style: .cancel))
    alert.addAction(
      .init(title: Strings.sumoReportOpen, style: .default) { _ in
        open(url(brokenHost: brokenHost))
      }
    )
    viewController.present(alert, animated: true)
  }

  /// A new issue with the versions filled in. A broken site is named by its host only: issues are
  /// public, and the rest of an address can be private.
  static func url(brokenHost: String?) -> URL {
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let device = UIDevice.current
    let subject = brokenHost == nil ? "the problem" : "the problem with this site"
    return newIssue.appending(queryItems: [
      .init(name: "title", value: brokenHost.map { "Broken site: \($0)" } ?? ""),
      .init(
        name: "body",
        value: """
          Describe \(subject):


          Steps to reproduce:
          1.

          Sumo \(version), \(device.systemName) \(device.systemVersion), \(device.modelName)
          """
      ),
    ])
  }
}
