// Copyright 2026 Amplified Architect

import Foundation
import WebKit

/// The script that every page of the browser gets, in a world that the page itself cannot see.
public enum PageScript {
  public static let handlerName = "sumoPage"
  public static let world = WKContentWorld.world(name: "SumoAssistant")

  @MainActor public static let userScript = WKUserScript(
    source: source,
    injectionTime: .atDocumentStart,
    forMainFrameOnly: false,
    in: world
  )

  /// The files in one scope: only `sumoPage` is left behind, and a page that has it already keeps it.
  static let source: String = {
    let files = ["nodes", "tree", "input", "page"].map { name in
      guard let url = Bundle.module.url(forResource: name, withExtension: "js"),
        let text = try? String(contentsOf: url, encoding: .utf8)
      else {
        preconditionFailure("\(name).js is not in the app")
      }
      return text
    }
    return "if (!globalThis.sumoPage) (() => {\n\(files.joined(separator: "\n"))\n})();"
  }()

  /// What the script tells about its document.
  struct Report {
    enum Event: String {
      case started, ready, left, returned
    }

    let event: Event
    let document: Int
    let url: String

    init?(_ body: Any) {
      guard let body = body as? [String: Any],
        let event = (body["event"] as? String).flatMap(Event.init),
        let document = body["documentId"] as? Int,
        let url = body["url"] as? String
      else { return nil }
      self.event = event
      self.document = document
      self.url = url
    }
  }
}
