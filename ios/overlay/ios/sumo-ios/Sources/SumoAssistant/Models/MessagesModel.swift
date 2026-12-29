// Copyright 2026 Amplified Architect

import Foundation

/// Anthropic's Messages API.
struct MessagesModel: LanguageModel {
  let room: Int? = nil
  /// Models that may decline a request, which another one can then answer.
  private static let declining: Set = [
    "claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-6",
    "claude-sonnet-5-5",
  ]

  let url: URL
  let headers: [String: String]
  let model: String

  func answer(
    system: String,
    messages: [ModelMessage],
    tools: [ToolSpec],
    hear: @escaping @MainActor @Sendable (String) -> Void
  ) async throws -> ModelMessage.Said {
    var headers = headers
    var body: JSONObject = [
      "model": model,
      "max_tokens": 16000,
      "system": system,
      "messages": messages.map(written),
      "tools": tools.map {
        ["name": $0.name, "description": $0.about, "input_schema": JSON.object($0.input)] as JSONObject
      },
      // The start of a long task is read from the cache, at a tenth of the price.
      "cache_control": ["type": "ephemeral"],
      "stream": true,
    ]
    if Self.declining.contains(model) {
      body["fallbacks"] = "default"
      headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
    }

    var said = ModelMessage.Said()
    var blocks: [JSONObject] = []
    var input = ""
    var stop = ""
    try await ModelAPI.stream(ModelAPI.request(url, headers: headers, body: body)) { event in
      switch event["type"] as? String {
      case "content_block_start":
        blocks.append(event["content_block"] as? JSONObject ?? [:])
        input = ""
      case "content_block_delta":
        guard let delta = event["delta"] as? JSONObject, var block = blocks.last else { return }
        for (kind, field) in [("text_delta", "text"), ("thinking_delta", "thinking"), ("signature_delta", "signature")]
        where delta["type"] as? String == kind {
          block[field] = (block[field] as? String ?? "") + (delta[field] as? String ?? "")
        }
        blocks[blocks.count - 1] = block
        input += delta["partial_json"] as? String ?? ""
        if let text = delta["text"] as? String {
          said.text += text
          await hear(text)
        }
      case "content_block_stop":
        if blocks.last?["type"] as? String == "tool_use" { blocks[blocks.count - 1]["input"] = JSON.object(input) }
      case "message_delta":
        stop = (event["delta"] as? JSONObject)?["stop_reason"] as? String ?? stop
      default:
        break
      }
    }
    switch stop {
    case "": throw AssistantError(Words.cutOff)
    case "refusal": throw AssistantError(Words.declined)
    case "max_tokens", "model_context_window_exceeded": throw AssistantError(Words.tooLong)
    default: break
    }
    said.original = JSON.data(["content": blocks])
    said.calls = blocks.filter { $0["type"] as? String == "tool_use" }.map {
      ToolCall(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", input: JSON.text($0["input"] ?? [:]))
    }
    return said
  }

  private func written(_ message: ModelMessage) -> JSONObject {
    switch message {
    case .user(let text):
      return ["role": "user", "content": text]
    case .model(let said):
      return ["role": "assistant", "content": JSON.object(said.original)["content"] ?? []]
    case .results(let results):
      let answers: [JSONObject] = results.map { result in
        var content: [JSONObject] = [["type": "text", "text": result.text]]
        if let picture = result.picture {
          let source = ["type": "base64", "media_type": "image/jpeg", "data": picture.base64EncodedString()]
          content.append(["type": "image", "source": source])
        }
        return ["type": "tool_result", "tool_use_id": result.call.id, "content": content, "is_error": result.failed]
      }
      return ["role": "user", "content": answers]
    }
  }
}
