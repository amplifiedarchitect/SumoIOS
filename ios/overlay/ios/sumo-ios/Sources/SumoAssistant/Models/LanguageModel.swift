// Copyright 2026 Amplified Architect

import Foundation

/// One message of a chat with a model. What a model said is kept as it came: many want their own words back unchanged.
enum ModelMessage: Codable, Sendable {
  case user(String)
  case model(Said)
  case results([ToolResult])

  /// About how many characters a model has to read for it.
  var length: Int {
    switch self {
    case .user(let text): text.count
    case .model(let said): max(said.text.count, said.original.count)
    case .results(let results): results.reduce(0) { $0 + $1.text.count + ($1.picture == nil ? 0 : 4_000) }
    }
  }

  struct Said: Codable, Sendable {
    var text = ""
    var calls: [ToolCall] = []
    /// The message in the provider's own form, as JSON.
    var original = Data()

    var isEmpty: Bool { text.isEmpty && calls.isEmpty }
  }
}

struct ToolCall: Codable, Sendable {
  let id: String
  let name: String
  /// The input as JSON text.
  let input: String

  var fields: JSONObject { JSON.object(input) }
}

struct ToolResult: Codable, Sendable {
  let call: ToolCall
  var text: String
  /// A JPEG.
  var picture: Data?
  var failed = false
}

struct ToolSpec: Sendable {
  let name: String
  let about: String
  /// JSON Schema of the input, as JSON text.
  let input: String
}

/// A model of some provider. `hear` gets the words as they come.
protocol LanguageModel: Sendable {
  /// How many characters of a chat fit; nil for a model that reads very long ones and wants them unchanged.
  var room: Int? { get }

  func answer(
    system: String,
    messages: [ModelMessage],
    tools: [ToolSpec],
    hear: @escaping @MainActor @Sendable (String) -> Void
  ) async throws -> ModelMessage.Said
}

/// Requests to a provider.
enum ModelAPI {
  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 300
    configuration.timeoutIntervalForResource = 1800
    return URLSession(configuration: configuration)
  }()

  static func request(_ url: URL, headers: [String: String], body: JSONObject? = nil) -> URLRequest {
    var request = URLRequest(url: url)
    if let body {
      request.httpMethod = "POST"
      request.httpBody = JSON.data(body)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    return request
  }

  static func call(_ request: URLRequest) async throws -> JSONObject {
    let (data, response) = try await session.data(for: request)
    try check(response, data)
    return JSON.object(data)
  }

  /// Runs `take` with each event of a stream, tried again when the provider is busy.
  static func stream(_ request: URLRequest, _ take: (JSONObject) async throws -> Void) async throws {
    var pause = 2.0
    while true {
      let (bytes, response) = try await session.bytes(for: request)
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      if [429, 500, 502, 503, 529].contains(code), pause <= 8 {
        try await Task.sleep(for: .seconds(pause))
        pause *= 2
        continue
      }
      if code != 200 {
        var body = Data()
        for try await byte in bytes { body.append(byte) }
        try check(response, body)
      }
      for try await line in bytes.lines where line.hasPrefix("data:") {
        let event = JSON.object(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
        if let problem = problem(event) { throw AssistantError(problem) }
        if !event.isEmpty { try await take(event) }
      }
      return
    }
  }

  private static func check(_ response: URLResponse, _ body: Data) throws {
    guard let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300 ~= code) else { return }
    let answer = JSON.object(body)
    throw AssistantError(problem(answer) ?? answer["message"] as? String ?? Words.refused(code))
  }

  private static func problem(_ answer: JSONObject) -> String? {
    if let error = answer["error"] as? String { return answer["error_description"] as? String ?? error }
    return (answer["error"] as? JSONObject)?["message"] as? String
  }
}
