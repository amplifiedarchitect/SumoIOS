// Copyright 2026 Amplified Architect

import Foundation
import WebKit

/// Answers DevTools commands for this phone's tabs, so that Sumo's agent on the PC works here as it does in any other
/// browser. One of these serves one connection: messages come in as JSON text and answers and events go out the same.
@MainActor public final class DevTools {
  /// What a session controls: a tab, or a frame of another site inside it.
  @MainActor private final class Session {
    let id = UUID().uuidString
    let page: Page
    let frame: Int?
    var attachesFrames = false
    /// Presses and keys wait for the one before, as they would from a real hand.
    var lastInput: Task<Void, Never>?

    init(page: Page, frame: Int? = nil) {
      self.page = page
      self.frame = frame
    }

    var targetID: String {
      if let frame { return DevTools.frameID(frame) }
      return page.tab.id.uuidString
    }
  }

  private let pages: Pages
  private let place: Workplace
  private let send: (String) -> Void
  private var sessions: [String: Session] = [:]

  init(pages: Pages, place: Workplace, send: @escaping (String) -> Void) {
    self.pages = pages
    self.place = place
    self.send = send
    pages.listen(self) { [weak self] in self?.hear($0) }
  }

  public func close() {
    pages.stopListening(self)
    sessions.removeAll()
  }

  private nonisolated static func frameID(_ document: Int) -> String { "F\(document)" }

  // MARK: - Messages

  public func receive(_ text: String) {
    guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSONObject,
      let id = message["id"] as? Int, let method = message["method"] as? String
    else { return }
    let params = message["params"] as? JSONObject ?? [:]
    let sessionID = message["sessionId"] as? String
    let session = sessionID.flatMap { sessions[$0] }
    let before = method.hasPrefix("Input.") ? session?.lastInput : nil
    let work = Task {
      await before?.value
      var answer: String
      do {
        if sessionID != nil, session == nil { throw AssistantError("Session with given id not found.") }
        answer = #""result":"# + (try await self.answer(method, params, session))
      } catch {
        answer = #""error":"# + JSON.text(["code": -32000, "message": error.localizedDescription])
      }
      if let sessionID { answer += #","sessionId":"# + JSON.text(sessionID) }
      send(#"{"id":\#(id),\#(answer)}"#)
    }
    if method.hasPrefix("Input.") { session?.lastInput = work }
  }

  private func tell(_ session: Session?, _ method: String, _ params: JSONObject = [:]) {
    var event: JSONObject = ["method": method, "params": params]
    event["sessionId"] = session?.id
    send(JSON.text(event))
  }

  // MARK: - Commands

  private func answer(_ method: String, _ params: JSONObject, _ session: Session?) async throws -> String {
    if method.hasSuffix(".enable") || Self.accepted.contains(method) { return "{}" }
    if method.hasPrefix("Target.") || method == "Browser.getVersion" {
      return JSON.text(try browserAnswer(method, params, session))
    }
    guard let session else { throw AssistantError("'\(method)' wasn't found") }
    let page = session.page
    if method == "Runtime.evaluate", params["expression"] as? String == "document.visibilityState" {
      // The agent asks every tab this to find its own. No page is woken for it.
      let isHere = place.id == nil ? page.tab.isShown : place.id == page.tab.id
      return JSON.text(["result": ["type": "string", "value": isHere ? "visible" : "hidden"]])
    }
    if Self.isWork(method) { place.move(to: page.tab) } else { place.use(page.tab) }
    switch method {
    case "Page.navigate":
      guard let url = (params["url"] as? String).flatMap(URL.init(string:)) else {
        throw AssistantError("Cannot navigate to invalid URL")
      }
      page.tab.load(url)
      return JSON.text(["frameId": session.targetID])
    case "Page.reload":
      page.tab.reload()
      return "{}"
    case "Page.getFrameTree":
      return JSON.text(["frameTree": try await frameTree(session)])
    case "Page.createIsolatedWorld":
      return JSON.text(["executionContextId": try await document(params, session).id])
    case "Page.captureScreenshot":
      return JSON.text(["data": try await picture(params, session).base64EncodedString()])
    case "Page.printToPDF":
      guard let pdf = try await page.tab.pdf() else { throw AssistantError("Printing failed") }
      return JSON.text(["data": pdf.base64EncodedString()])
    case "Page.handleJavaScriptDialog":
      let accepted = params["accept"] as? Bool ?? false
      try pages.answerDialog(in: page, .init(accepted: accepted, text: params["promptText"] as? String))
      return "{}"
    case "Runtime.evaluate":
      return try await evaluate(params, session)
    case "Runtime.callFunctionOn":
      let declaration = "(\(params["functionDeclaration"] as? String ?? "")\n)"
      return try await page.answer(method, params, code: declaration, in: document(params, session))
    case "DOM.describeNode":
      return try await describe(params, session)
    case _ where method.hasPrefix("Input."):
      return try await page.input(method, params, in: document(params, session))
    default:
      return try await page.answer(method, params, in: document(params, session))
    }
  }

  private static func isWork(_ method: String) -> Bool {
    method.hasPrefix("Input.") || ["Page.navigate", "Page.reload", "Page.captureScreenshot"].contains(method)
  }

  /// Settings of a desktop browser that need nothing here.
  private static let accepted: Set<String> = [
    "Browser.setPermission", "Browser.resetPermissions", "Emulation.setFocusEmulationEnabled",
    "Runtime.runIfWaitingForDebugger",
  ]

  /// The document that a command is about: the one that made its ids, the frame it names, or the session's own.
  private func document(_ params: JSONObject, _ session: Session) async throws -> Page.Document {
    let page = session.page
    if let node = (params["backendNodeId"] ?? params["nodeId"]) as? Int { return try page.document(node >> 20) }
    if let object = params["objectId"] as? String, let id = object.split(separator: ".").first.flatMap({ Int($0) }) {
      return try page.document(id)
    }
    if let context = (params["contextId"] ?? params["executionContextId"]) as? Int { return try page.document(context) }
    if let frame = params["frameId"] as? String, frame != page.tab.id.uuidString {
      return try page.document(Int(frame.dropFirst()) ?? 0)
    }
    if let frame = session.frame { return try page.document(frame) }
    return try await page.mainDocument()
  }

  /// A value that is wanted whole is read among the page's own scripts; anything else, in the assistant's world.
  private func evaluate(_ params: JSONObject, _ session: Session) async throws -> String {
    let expression = params["expression"] as? String ?? ""
    let document = try await document(params, session)
    if params["returnByValue"] as? Bool == true, params["contextId"] == nil {
      let waits = params["awaitPromise"] as? Bool ?? false
      return try await session.page.evaluate(expression, waits: waits, in: document)
    }
    return try await session.page.answer("Runtime.evaluate", params, code: "() => (\(expression)\n)", in: document)
  }

  private func describe(_ params: JSONObject, _ session: Session) async throws -> String {
    let answer = try await session.page.answer("DOM.describeNode", params, in: document(params, session))
    var described = JSON.object(answer)
    guard var node = described["node"] as? JSONObject, let path = node["framePath"] as? [Int] else { return answer }
    let inside = await session.page.places().first { $0.place.path == path }
    node["frameId"] = inside.map { Self.frameID($0.document.id) }
    described["node"] = node
    return JSON.text(described)
  }

  private func frameTree(_ session: Session) async throws -> JSONObject {
    let root = try await document([:], session)
    let places = await session.page.places()
    guard let top = places.first(where: { $0.document.id == root.id })?.place else {
      throw AssistantError("The page is changing")
    }
    let reached = places.filter { $0.place.outermost == top.path }
    func node(_ document: Page.Document, _ place: Page.Place, parent: String?) -> JSONObject {
      let id = document.id == root.id ? session.targetID : Self.frameID(document.id)
      var frame: JSONObject = ["id": id, "loaderId": String(document.id), "url": document.url, "mimeType": "text/html"]
      frame["parentId"] = parent
      let children = reached.filter { $0.place.path.dropLast().elementsEqual(place.path) && $0.place.path != place.path }
      return ["frame": frame, "childFrames": children.map { node($0.document, $0.place, parent: id) }]
    }
    return node(root, top, parent: nil)
  }

  private func picture(_ params: JSONObject, _ session: Session) async throws -> Data {
    let tab = session.page.tab
    let metrics = JSON.object(
      try await session.page.answer("Page.getLayoutMetrics", [:], in: session.page.mainDocument())
    )
    let view = metrics["cssVisualViewport"] as? [String: Double] ?? [:]
    let clip = (params["clip"] as? JSONObject)?.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    let area = clip.map { CGRect(x: $0["x"] ?? 0, y: $0["y"] ?? 0, width: $0["width"] ?? 0, height: $0["height"] ?? 0) }
    let image: CGImage?
    if params["captureBeyondViewport"] as? Bool == true {
      image = try await tab.pdf().flatMap { Picture.draw(pdf: $0, area: area, scale: clip?["scale"] ?? 1) }
    } else {
      let zoom = view["scale"] ?? 1
      let shown = area.map {
        CGRect(
          x: ($0.minX - (view["pageX"] ?? 0)) * zoom, y: ($0.minY - (view["pageY"] ?? 0)) * zoom,
          width: $0.width * zoom, height: $0.height * zoom
        )
      }
      image = await tab.picture(of: shown)
    }
    let format = params["format"] as? String ?? "png"
    let quality = (params["quality"] as? NSNumber)?.doubleValue ?? 80
    guard let image, let data = Picture.encode(image, format: format, quality: quality / 100) else {
      throw AssistantError("Unable to capture screenshot")
    }
    return data
  }

  // MARK: - Tabs

  private func browserAnswer(_ method: String, _ params: JSONObject, _ session: Session?) throws -> JSONObject {
    let targetID = params["targetId"] as? String ?? session?.targetID ?? ""
    switch method {
    case "Browser.getVersion":
      let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
      return ["protocolVersion": "1.3", "product": "Sumo/\(version)", "userAgent": "", "jsVersion": "", "revision": ""]
    case "Target.getTargets":
      return ["targetInfos": pages.browser.tabs.map { info(of: $0) }]
    case "Target.getTargetInfo":
      return ["targetInfo": info(of: try pages.page(targetID).tab)]
    case "Target.createTarget":
      guard let url = URL(string: params["url"] as? String ?? "about:blank") else { throw AssistantError("Invalid URL") }
      return ["targetId": try place.open(url).id.uuidString]
    case "Target.activateTarget":
      place.move(to: try pages.page(targetID).tab)
      return [:]
    case "Target.closeTarget":
      place.close(try pages.page(targetID).tab)
      return ["success": true]
    case "Target.attachToTarget":
      let session = Session(page: try pages.page(targetID))
      sessions[session.id] = session
      return ["sessionId": session.id]
    case "Target.detachFromTarget":
      sessions[params["sessionId"] as? String ?? ""] = nil
      return [:]
    case "Target.setAutoAttach":
      guard let session, session.frame == nil else { return [:] }
      session.attachesFrames = params["autoAttach"] as? Bool ?? false
      if session.attachesFrames { Task { await attachFrames(of: session) } }
      return [:]
    default:
      throw AssistantError("'\(method)' wasn't found")
    }
  }

  private func info(of tab: any AssistantTab) -> JSONObject {
    let attached = sessions.values.contains { $0.page.tab.id == tab.id }
    return [
      "targetId": tab.id.uuidString, "type": "page", "title": tab.title, "url": tab.url?.absoluteString ?? "",
      "attached": attached,
    ]
  }

  /// Gives each frame of another site a session of its own, under the page's.
  private func attachFrames(of parent: Session) async {
    for (document, place) in await parent.page.places() where place.outermost == place.path && !place.path.isEmpty {
      let known = sessions.values.contains { $0.page === parent.page && $0.frame == document.id }
      guard !known, sessions[parent.id] != nil else { continue }
      let session = Session(page: parent.page, frame: document.id)
      sessions[session.id] = session
      let target: JSONObject = [
        "targetId": session.targetID, "type": "iframe", "title": "", "url": document.url, "attached": true,
      ]
      tell(parent, "Target.attachedToTarget", ["sessionId": session.id, "targetInfo": target, "waitingForDebugger": false])
    }
  }

  // MARK: - Events

  private func hear(_ event: PageEvent) {
    switch event {
    case .navigating(let page):
      tellPage(page) { ("Page.frameStartedNavigating", ["frameId": $0, "url": page.tab.url?.absoluteString ?? ""]) }
      tellPage(page) { ("Page.frameStartedLoading", ["frameId": $0]) }
    case .started(let page, let document) where document.frame.isMainFrame:
      tellPage(page) {
        ("Page.frameNavigated", ["frame": ["id": $0, "loaderId": String(document.id), "url": document.url], "type": "Navigation"])
      }
    case .started(let page, _):
      for session in sessions.values where session.page === page && session.attachesFrames {
        Task { await attachFrames(of: session) }
      }
    case .ready(let page, let document) where document.frame.isMainFrame:
      tellPage(page) { _ in ("Page.domContentEventFired", ["timestamp": Date().timeIntervalSince1970]) }
    case .ready:
      break
    case .left(let page, let document):
      drop { $0.page === page && $0.frame == document }
    case .stopped(let page):
      tellPage(page) { ("Page.frameStoppedLoading", ["frameId": $0]) }
    case .crashed(let page):
      tellPage(page) { _ in ("Inspector.targetCrashed", [:]) }
    case .dialogOpened(let page, let dialog):
      tellPage(page) { _ in
        (
          "Page.javascriptDialogOpening",
          [
            "url": page.tab.url?.absoluteString ?? "", "message": dialog.message, "type": dialog.kind.rawValue,
            "hasBrowserHandler": true, "defaultPrompt": dialog.defaultText ?? "",
          ]
        )
      }
    case .dialogClosed(let page, let accepted):
      tellPage(page) { _ in ("Page.javascriptDialogClosed", ["result": accepted, "userInput": ""]) }
    case .closed(let page):
      drop { $0.page === page }
    }
  }

  /// Tells an event to every session of a tab; `event` gets the id of the tab's own frame.
  private func tellPage(_ page: Page, _ event: (String) -> (String, JSONObject)) {
    for session in sessions.values where session.page === page && session.frame == nil {
      let (method, params) = event(session.targetID)
      tell(session, method, params)
    }
  }

  private func drop(_ isGone: (Session) -> Bool) {
    for session in sessions.values where isGone(session) {
      sessions[session.id] = nil
      tell(nil, "Target.detachedFromTarget", ["sessionId": session.id, "targetId": session.targetID])
    }
  }
}
