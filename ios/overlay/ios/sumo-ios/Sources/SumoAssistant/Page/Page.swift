// Copyright 2026 Amplified Architect

import Foundation
import WebKit

/// The page in one tab: its documents (its own and those of its frames), each with our script inside.
@MainActor final class Page {
  /// One document. Its number is part of every id that its script gives out.
  struct Document {
    let id: Int
    let frame: WKFrameInfo
    let url: String
  }

  /// Where a document is in the tab: the position of each frame on the way down to it.
  struct Place: Decodable {
    let path: [Int]
    /// The place of the outermost page of the same site around it, itself when there is none.
    let outermost: [Int]
  }

  let tab: any AssistantTab
  private(set) var main: Document?
  private var documents: [Int: Document] = [:]
  private var waiting: [CheckedContinuation<Document, any Error>] = []

  init(tab: any AssistantTab) {
    self.tab = tab
  }

  // MARK: - Documents

  func started(_ document: Document) {
    if document.frame.isMainFrame {
      documents.removeAll()
      main = document
      waiting.forEach { $0.resume(returning: document) }
      waiting.removeAll()
    }
    documents[document.id] = document
  }

  func returned(_ document: Document) {
    if document.frame.isMainFrame { main = document }
    documents[document.id] = document
  }

  func left(_ document: Int) {
    documents[document] = nil
    if main?.id == document { main = nil }
  }

  func forgetAll() {
    documents.removeAll()
    main = nil
  }

  func document(_ id: Int) throws -> Document {
    guard let document = documents[id] else { throw AssistantError("No node with given id found") }
    return document
  }

  /// The page itself. One that was open before the script came along gets it now.
  func mainDocument() async throws -> Document {
    if let main { return main }
    if !tab.isAwake { tab.wake() }
    Task {
      _ = try? await tab.run(PageScript.source, arguments: [:], in: nil, world: PageScript.world)
      try? await Task.sleep(for: .seconds(10))
      waiting.forEach { $0.resume(throwing: AssistantError("The page has no document yet")) }
      waiting.removeAll()
    }
    return try await withCheckedThrowingContinuation { waiting.append($0) }
  }

  /// Every document with its place, the page itself first.
  func places() async -> [(document: Document, place: Place)] {
    await withTaskGroup(of: (Document, Place)?.self) { group in
      for document in documents.values {
        group.addTask { @MainActor in
          guard let json = try? await self.run("return sumoPage.place()", in: document),
            let place = try? JSONDecoder().decode(Place.self, from: Data(json.utf8))
          else { return nil }
          return (document, place)
        }
      }
      var found: [(Document, Place)] = []
      for await each in group { if let each { found.append(each) } }
      return found.sorted { $0.1.path.lexicographicallyPrecedes($1.1.path) }
    }
  }

  // MARK: - Commands

  /// Has the script of a document answer one command. `code` is the function that the command runs.
  func answer(
    _ method: String,
    _ params: [String: Any],
    code: String = "null",
    in document: Document
  ) async throws -> String {
    try await run(
      "return await sumoPage.answer(method, params, \(code))",
      arguments: ["method": method, "params": params],
      in: document
    )
  }

  /// Sends a press or a key to a document, and on into the frame of another site when that is what it hits.
  func input(_ method: String, _ params: [String: Any], in document: Document) async throws -> String {
    let answer = JSON.object(try await answer(method, params, in: document))
    guard let elsewhere = answer["elsewhere"] as? JSONObject, let path = elsewhere["framePath"] as? [Int],
      let inside = await places().first(where: { $0.place.path == path })
    else { return "{}" }
    var there = params
    there["x"] = elsewhere["x"]
    there["y"] = elsewhere["y"]
    return try await input(method, there, in: inside.document)
  }

  /// Runs an expression among the page's own scripts and answers with its value as DevTools describes it.
  func evaluate(_ expression: String, waits: Bool, in document: Document) async throws -> String {
    try await run(
      """
      try {
        let value = (\(expression)
        );
        if (waits) value = await value;
        return JSON.stringify({ result: { type: value === null ? 'object' : typeof value, value } });
      } catch (error) {
        const exception = { type: 'object', subtype: 'error', description: String(error) };
        return JSON.stringify({ result: exception, exceptionDetails: { exceptionId: 1, text: 'Uncaught', lineNumber: 0, columnNumber: 0, exception } });
      }
      """,
      arguments: ["waits": waits],
      in: document,
      world: .page
    )
  }

  private func run(
    _ body: String,
    arguments: [String: Any] = [:],
    in document: Document,
    world: WKContentWorld = PageScript.world
  ) async throws -> String {
    do {
      let answer = try await tab.run(body, arguments: arguments, in: document.frame, world: world)
      return answer as? String ?? "{}"
    } catch let error as WKError {
      let message = error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
      throw AssistantError(message.replacingOccurrences(of: "Error: ", with: "", options: .anchored))
    }
  }
}
