// Copyright 2026 Amplified Architect

// A browser without a window for tests on a Mac: the assistant's own code around real WebKit pages. DevTools messages
// come in on stdin, one a line, and answers and events go out on stdout. The first argument is the folder of the page
// script, the second the folder of the test pages.

import AppKit
import WebKit

extension Foundation.Bundle {
  static let module = Bundle(path: CommandLine.arguments[1])!
}

/// Serves test://HOST/NAME from the folder: NAME.html, and index.html for "/".
final class Files: NSObject, WKURLSchemeHandler {
  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    let url = task.request.url!
    let name = url.path.count > 1 ? url.path : "/index"
    let body = (try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2] + name + ".html"))) ?? Data("Not here".utf8)
    let headers = [
      "Content-Type": "text/html",
      "Content-Security-Policy": "script-src 'unsafe-inline'; require-trusted-types-for 'script'",
    ]
    task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!)
    task.didReceive(body)
    task.didFinish()
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor final class Tab: NSObject, AssistantTab, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  let id = UUID()
  let web: WKWebView
  unowned let browser: Browser

  init(browser: Browser) {
    self.browser = browser
    let configuration = WKWebViewConfiguration()
    configuration.setURLSchemeHandler(Files(), forURLScheme: "test")
    configuration.userContentController.addUserScript(PageScript.userScript)
    web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
    super.init()
    configuration.userContentController.add(self, contentWorld: PageScript.world, name: PageScript.handlerName)
    web.navigationDelegate = self
    web.uiDelegate = self
  }

  var title: String { web.title ?? "" }
  var url: URL? { web.url }
  var isShown: Bool { browser.shown === self }
  let isAwake = true
  var isAtWork = false

  func wake() {}
  func load(_ url: URL) { web.load(URLRequest(url: url)) }
  func reload() { web.reload() }

  func run(_ body: String, arguments: [String: Any], in frame: WKFrameInfo?, world: WKContentWorld) async throws -> Any? {
    try await web.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: world)
  }

  func picture(of area: CGRect?) async -> CGImage? {
    let wanted = WKSnapshotConfiguration()
    if let area { wanted.rect = area }
    return try? await web.takeSnapshot(configuration: wanted).cgImage(forProposedRect: nil, context: nil, hints: nil)
  }

  func pdf() async throws -> Data? { try await web.pdf() }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    browser.pages.received(message, from: self)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    browser.pages.navigationStarted(in: self)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    browser.pages.loadingStopped(in: self)
  }

  func webView(
    _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo
  ) async -> Bool {
    await browser.pages.ask(.init(kind: .confirm, message: message), in: self, showing: { _ in }, dismiss: {}).accepted
  }
}

@MainActor final class Browser: AssistantBrowser {
  private(set) var tabs: [any AssistantTab] = []
  let userAgent = "test"
  private(set) weak var shown: Tab?
  lazy var pages = Pages(browser: self)

  func follow(_ link: URL) {}
  func open(_ url: URL, inFront: Bool) -> any AssistantTab {
    let tab = Tab(browser: self)
    tabs.append(tab)
    if inFront || shown == nil { show(tab) }
    tab.load(url)
    return tab
  }

  func show(_ tab: any AssistantTab) {
    let before = shown
    shown = tab as? Tab
    if let before { pages.changedPlace(of: before) }
    pages.changedPlace(of: tab)
  }

  func close(_ tab: any AssistantTab) {
    tabs.removeAll { $0 === tab }
    pages.closed(tab)
  }

  /// Said as an event: which tab joined which group.
  func group(_ tab: any AssistantTab, in group: AssistantTabGroup) -> Bool {
    let number = tabs.firstIndex { $0 === tab } ?? -1
    print(#"{"method":"grouped","params":{"tab":\#(number),"title":"\#(group.title)"}}"#)
    fflush(stdout)
    return true
  }
}

@main struct Host {
  @MainActor static func main() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let browser = Browser()
    let place = Workplace(pages: browser.pages)
    let devTools = DevTools(pages: browser.pages, place: place) { message in
      FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
    Thread.detachNewThread {
      while let line = readLine() {
        DispatchQueue.main.async {
          guard !line.hasPrefix("{") else { return devTools.receive(line) }
          // What the user of this browser does: "start" and "ask WORDS" ask the assistant for something, "show N" goes to a tab.
          if line == "start" { place.start(inFront: true) }
          if line.hasPrefix("ask ") {
            place.start(inFront: true, group: AssistantTabGroup(chat: UUID().uuidString, request: String(line.dropFirst(4))))
          }
          if line.hasPrefix("show "), let number = Int(line.dropFirst(5)) { browser.show(browser.tabs[number]) }
          let front = browser.tabs.firstIndex(where: \.isShown) ?? -1
          print(#"{"method":"front","params":{"tab":\#(front)}}"#)
          fflush(stdout)
        }
      }
      exit(0)
    }
    NSApplication.shared.run()
  }
}
