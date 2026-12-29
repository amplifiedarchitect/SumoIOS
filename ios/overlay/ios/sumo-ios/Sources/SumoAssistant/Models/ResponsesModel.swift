// Copyright 2026 Amplified Architect

import Foundation

/// OpenAI's Responses API, with a key or with a person's own ChatGPT plan. OpenAI stores nothing.
struct ResponsesModel: LanguageModel {
  let room: Int? = 400_000
  /// On a ChatGPT plan an app's tools come in a group with its name.
  private static let group = "sumo"

  let url: URL
  let headers: [String: String]
  let model: String
  let usesPlan: Bool

  func answer(
    system: String,
    messages: [ModelMessage],
    tools: [ToolSpec],
    hear: @escaping @MainActor @Sendable (String) -> Void
  ) async throws -> ModelMessage.Said {
    let functions: [JSONObject] = tools.map {
      ["type": "function", "name": $0.name, "description": $0.about, "parameters": JSON.object($0.input)]
    }
    let body: JSONObject = [
      "model": model,
      "instructions": system,
      "input": messages.flatMap(written),
      "tools": usesPlan && !functions.isEmpty
        ? [["type": "namespace", "name": Self.group, "description": "The person's browser.", "tools": functions]]
        : functions,
      "include": ["reasoning.encrypted_content"],
      "stream": true,
      "store": false,
    ]

    var said = ModelMessage.Said()
    var items: [JSONObject] = []
    var isWhole = false
    try await ModelAPI.stream(ModelAPI.request(url, headers: headers, body: body)) { event in
      switch event["type"] as? String {
      case "response.output_text.delta":
        let text = event["delta"] as? String ?? ""
        said.text += text
        await hear(text)
      case "response.output_item.done":
        if let item = event["item"] as? JSONObject { items.append(item) }
      case "response.completed":
        isWhole = true
      case "response.incomplete":
        let details = (event["response"] as? JSONObject)?["incomplete_details"] as? JSONObject
        throw AssistantError(details?["reason"] as? String == "content_filter" ? Words.declined : Words.tooLong)
      case "response.failed":
        let error = (event["response"] as? JSONObject)?["error"] as? JSONObject
        throw AssistantError(error?["message"] as? String ?? Words.noAnswer)
      case "error":
        throw AssistantError(event["message"] as? String ?? Words.noAnswer)
      default:
        break
      }
    }
    guard isWhole else { throw AssistantError(Words.cutOff) }
    // Nothing is stored, so an item's id would point at nothing.
    items = items.map { $0.filter { $0.key != "id" && $0.key != "status" } }
    said.original = JSON.data(["items": items])
    said.calls = items.filter { $0["type"] as? String == "function_call" }.map {
      ToolCall(
        id: $0["call_id"] as? String ?? "",
        name: $0["name"] as? String ?? "",
        input: $0["arguments"] as? String ?? "{}"
      )
    }
    return said
  }

  private func written(_ message: ModelMessage) -> [JSONObject] {
    switch message {
    case .user(let text):
      return [["role": "user", "content": text]]
    case .model(let said):
      return JSON.object(said.original)["items"] as? [JSONObject] ?? []
    case .results(let results):
      return results.map { result in
        var output: [JSONObject] = [["type": "input_text", "text": result.text]]
        if let picture = result.picture {
          output.append(["type": "input_image", "image_url": "data:image/jpeg;base64,\(picture.base64EncodedString())"])
        }
        return ["type": "function_call_output", "call_id": result.call.id, "output": output]
      }
    }
  }
}
