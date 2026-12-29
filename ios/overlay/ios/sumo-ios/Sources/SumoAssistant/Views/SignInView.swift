// Copyright 2026 Amplified Architect

import SwiftUI
import WebKit

/// A provider's own page: its sign-in, or where it gives out keys.
struct SignInPage: Identifiable {
  let id = UUID()
  let url: URL
  /// A code that the page asks for. Sumo types it in.
  var code: String?
  var isEnd: (URL) -> Bool = { _ in false }
  /// Turns the address that the page ends with into a sign-in.
  var finish: ((URL) async throws -> CloudAgents.SignIn)?
}

struct SignInView: View {
  let page: SignInPage
  let userAgent: String
  let done: (URL) -> Void

  @State private var site = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      WebPage(page: page, userAgent: userAgent, site: $site, done: done)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(site)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) { Button(Words.close) { dismiss() } }
          if let code = page.code {
            ToolbarItem(placement: .topBarTrailing) {
              Button(code, systemImage: "doc.on.doc") { UIPasteboard.general.string = code }.labelStyle(.titleAndIcon)
            }
          }
        }
    }
  }
}

private struct WebPage: UIViewRepresentable {
  let page: SignInPage
  let userAgent: String
  @Binding var site: String
  let done: (URL) -> Void

  func makeCoordinator() -> Guide { Guide(self) }

  func makeUIView(context: Context) -> WKWebView {
    let view = WKWebView()
    view.customUserAgent = userAgent
    view.navigationDelegate = context.coordinator
    view.load(URLRequest(url: page.url))
    return view
  }

  func updateUIView(_ view: WKWebView, context: Context) {
    context.coordinator.view = self
  }

  final class Guide: NSObject, WKNavigationDelegate {
    var view: WebPage

    init(_ view: WebPage) { self.view = view }

    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
      guard let url = action.request.url else { return .cancel }
      if view.page.isEnd(url) {
        view.done(url)
        return .cancel
      }
      // A link that wants a new window opens here.
      if action.targetFrame == nil { web.load(action.request) }
      return .allow
    }

    func webView(_ web: WKWebView, didCommit navigation: WKNavigation!) {
      view.site = web.url?.host() ?? ""
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
      guard let code = view.page.code, web.url?.host() == view.page.url.host(), web.url?.path() == view.page.url.path() else {
        return
      }
      let type = """
        const boxes = document.querySelectorAll('input[name^="user-code"]');
        if (boxes.length !== 1 && boxes.length !== code.length) return;
        boxes.forEach((box, i) => {
          box.value = boxes.length === 1 ? code : code[i];
          for (const type of ['input', 'change']) box.dispatchEvent(new Event(type, { bubbles: true }));
        });
        document.activeElement?.blur();
        """
      web.callAsyncJavaScript(type, arguments: ["code": code], in: nil, in: .defaultClient)
    }
  }
}
