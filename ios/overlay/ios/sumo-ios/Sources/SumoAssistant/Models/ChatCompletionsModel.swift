// Copyright 2026 Amplified Architect

import Foundation

/// The chat completions API, which most providers speak.
struct ChatCompletionsModel: LanguageModel {
  let room: Int? = 160_000
  let url: URL
  let headers: [String: String]
  let model: String

  func answer(
    system: String,
    messages: [ModelMessage],
    tools: [ToolSpec],
    hear: @escaping @MainActor @Sendable (String) -> Void
  ) async throws -> ModelMessage.Said {
    var body: JSONObject = [
      "model": model,
      "messages": [["role": "system", "content": system]] + messages.flatMap(written),
      "stream": true,
    ]
    if !tools.isEmpty {
      body["tools"] = tools.map { tool in
        [
          "type": "function",
          "function": ["name": tool.name, "description": tool.about, "parameters": JSON.object(tool.input)],
        ] as JSONObject
      }
    }

    var headers = headers
    // Copilot counts the user's question once, and not each step of its answer.
    if case .results = messages.last, headers["x-initiator"] != nil { headers["x-initiator"] = "agent" }

    var said = ModelMessage.Said()
    var original: JSONObject = ["role": "assistant"]
    var calls: [Int: JSONObject] = [:]
    var end = ""
    try await ModelAPI.stream(ModelAPI.request(url, headers: headers, body: body)) { event in
      guard let choice = (event["choices"] as? [JSONObject])?.first else { return }
      end = choice["finish_reason"] as? String ?? end
      guard let delta = choice["delta"] as? JSONObject else { return }
      if let text = delta["content"] as? String, !text.isEmpty {
        said.text += text
        await hear(text)
      }
      // Reasoning that a provider wants back with the next request.
      for name in ["reasoning_content", "reasoning"] {
        if let text = delta[name] as? String { original[name] = (original[name] as? String ?? "") + text }
      }
      if let details = delta["reasoning_details"] as? [Any] {
        original["reasoning_details"] = (original["reasoning_details"] as? [Any] ?? []) + details
      }
      for part in delta["tool_calls"] as? [JSONObject] ?? [] {
        let index = part["index"] as? Int ?? calls.count
        var call = calls[index] ?? ["type": "function"]
        var function = call["function"] as? JSONObject ?? ["name": "", "arguments": ""]
        let more = part["function"] as? JSONObject ?? [:]
        if let name = more["name"] as? String, !name.isEmpty { function["name"] = name }
        function["arguments"] = (function["arguments"] as? String ?? "") + (more["arguments"] as? String ?? "")
        call["function"] = function
        if let id = part["id"] as? String, !id.isEmpty { call["id"] = id }
        if let extra = part["extra_content"] { call["extra_content"] = extra }
        calls[index] = call
      }
    }
    switch end {
    case "": throw AssistantError(Words.cutOff)
    case "content_filter": throw AssistantError(Words.declined)
    case "length": throw AssistantError(Words.tooLong)
    default: break
    }

    let made = calls.sorted { $0.key < $1.key }.map { _, call in
      call.merging(["id": UUID().uuidString]) { own, _ in own }
    }
    original["content"] = said.text
    if !made.isEmpty { original["tool_calls"] = made }
    said.original = JSON.data(original)
    said.calls = made.map { call in
      let function = call["function"] as? JSONObject ?? [:]
      let input = function["arguments"] as? String ?? ""
      return ToolCall(
        id: call["id"] as? String ?? "",
        name: function["name"] as? String ?? "",
        input: input.isEmpty ? "{}" : input
      )
    }
    return said
  }

  private func written(_ message: ModelMessage) -> [JSONObject] {
    switch message {
    case .user(let text):
      return [["role": "user", "content": text]]
    case .model(let said):
      return [JSON.object(said.original)]
    case .results(let results):
      // A tool's answer is text only here: its picture follows as the user's.
      let answers: [JSONObject] = results.map { ["role": "tool", "tool_call_id": $0.call.id, "content": $0.text] }
      let pictures: [JSONObject] = results.compactMap(\.picture).map { picture in
        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(picture.base64EncodedString())"]]
      }
      return pictures.isEmpty ? answers : answers + [["role": "user", "content": pictures]]
    }
  }
}
