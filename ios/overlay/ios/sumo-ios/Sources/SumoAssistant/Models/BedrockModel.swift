// Copyright 2026 Amplified Architect

import CryptoKit
import Foundation

/// Amazon Bedrock's Converse API, with the user's own AWS key.
struct BedrockModel: LanguageModel {
  let room: Int? = nil
  struct Key: Sendable {
    let id: String
    let secret: String
    let session: String
  }

  let region: String
  let model: String
  let key: Key

  func answer(
    system: String,
    messages: [ModelMessage],
    tools: [ToolSpec],
    hear: @escaping @MainActor @Sendable (String) -> Void
  ) async throws -> ModelMessage.Said {
    var body: JSONObject = ["system": [["text": system]], "messages": turns(messages)]
    if !tools.isEmpty {
      let specs: [JSONObject] = tools.map { tool in
        let input: JSONObject = ["json": JSON.object(tool.input)]
        return ["toolSpec": ["name": tool.name, "description": tool.about, "inputSchema": input] as JSONObject]
      }
      body["toolConfig"] = ["tools": specs]
    }
    let answer = try await ModelAPI.call(signed(body))
    let message = (answer["output"] as? JSONObject)?["message"] as? JSONObject ?? [:]
    let content = message["content"] as? [JSONObject] ?? []
    guard !content.isEmpty else { throw AssistantError(Words.noAnswer) }
    let text = content.compactMap { $0["text"] as? String }.joined()
    if !text.isEmpty { await hear(text) }
    return ModelMessage.Said(
      text: text,
      calls: content.compactMap { $0["toolUse"] as? JSONObject }.map {
        ToolCall(
          id: $0["toolUseId"] as? String ?? "",
          name: $0["name"] as? String ?? "",
          input: JSON.text($0["input"] ?? [:])
        )
      },
      original: JSON.data(message)
    )
  }

  /// The chat with the two sides taking turns, as Bedrock wants it: a stopped answer leaves two messages of the user.
  private func turns(_ messages: [ModelMessage]) -> [JSONObject] {
    messages.map(written).reduce(into: []) { turns, next in
      if let last = turns.last, last["role"] as? String == next["role"] as? String {
        turns[turns.count - 1]["content"] = (last["content"] as? [Any] ?? []) + (next["content"] as? [Any] ?? [])
      } else {
        turns.append(next)
      }
    }
  }

  private func written(_ message: ModelMessage) -> JSONObject {
    switch message {
    case .user(let text):
      return ["role": "user", "content": [["text": text]]]
    case .model(let said):
      return JSON.object(said.original)
    case .results(let results):
      let answers: [JSONObject] = results.map { result in
        var content: [JSONObject] = [["text": result.text]]
        if let picture = result.picture {
          let source = ["bytes": picture.base64EncodedString()]
          content.append(["image": ["format": "jpeg", "source": source] as JSONObject])
        }
        let status = result.failed ? "error" : "success"
        return ["toolResult": ["toolUseId": result.call.id, "content": content, "status": status] as JSONObject]
      }
      return ["role": "user", "content": answers]
    }
  }

  // MARK: - AWS signature, version 4

  func signed(_ body: JSONObject) throws -> URLRequest {
    let host = "bedrock-runtime.\(region).amazonaws.com"
    let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    guard let name = model.addingPercentEncoding(withAllowedCharacters: plain),
      let url = URL(string: "https://\(host)/model/\(name)/converse")
    else { throw AssistantError(Words.badAddress) }

    let now = Date.now.formatted(
      .verbatim(
        "\(year: .padded(4))\(month: .twoDigits)\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)Z",
        locale: .init(identifier: "en_US_POSIX"),
        timeZone: .gmt,
        calendar: .init(identifier: .gregorian)
      )
    )
    let day = String(now.prefix(8))
    let data = JSON.data(body)
    var headers = ["content-type": "application/json", "host": host, "x-amz-date": now]
    if !key.session.isEmpty { headers["x-amz-security-token"] = key.session }
    let names = headers.keys.sorted()
    let signedNames = names.joined(separator: ";")
    // The path is encoded once more for the signature.
    let path = "/model/\(name.replacing("%", with: "%25"))/converse"
    let asked =
      ["POST", path, ""] + names.map { "\($0):\(headers[$0] ?? "")" } + ["", signedNames, hex(SHA256.hash(data: data))]
    let scope = "\(day)/\(region)/bedrock/aws4_request"
    let toSign = ["AWS4-HMAC-SHA256", now, scope, hex(SHA256.hash(data: Data(asked.joined(separator: "\n").utf8)))]

    let signing = [day, region, "bedrock", "aws4_request"].reduce(Data("AWS4\(key.secret)".utf8)) { mac($1, with: $0) }
    let signature = mac(toSign.joined(separator: "\n"), with: signing).map { String(format: "%02x", $0) }.joined()
    headers["Authorization"] =
      "AWS4-HMAC-SHA256 Credential=\(key.id)/\(scope), SignedHeaders=\(signedNames), Signature=\(signature)"
    headers["host"] = nil
    var request = ModelAPI.request(url, headers: headers)
    request.httpMethod = "POST"
    request.httpBody = data
    return request
  }

  private func mac(_ text: String, with key: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)))
  }

  private func hex(_ digest: SHA256.Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
  }
}
