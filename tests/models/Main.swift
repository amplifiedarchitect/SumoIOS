// Copyright 2026 Amplified Architect

import CoreGraphics
import CoreText
import Foundation
import ImageIO

extension Bundle {
  static var module: Bundle { .main }
}

/// The phone agent's ways to talk to cloud services, each against a server that speaks them: a tool call, its result, a
/// picture and a failed step, then the answer. Usage: models ADDRESS MODEL
@main struct Main {
  static let system = "You answer with the tool `look`, never from memory. Answer in one short sentence."
  static let tools = [
    ToolSpec(
      name: "look",
      about: "Looks at a shelf and tells what is on it.",
      input: #"{"type":"object","properties":{"shelf":{"type":"integer","description":"1 to 9"}},"required":["shelf"]}"#
    )
  ]

  static func main() async {
    let address = CommandLine.arguments[1], name = CommandLine.arguments[2]
    let models: [(String, any LanguageModel)] = [
      ("chat completions", ChatCompletionsModel(url: URL(string: "\(address)/chat/completions")!, headers: [:], model: name)),
      ("responses", ResponsesModel(url: URL(string: "\(address)/responses")!, headers: [:], model: name, usesPlan: false)),
      ("messages", MessagesModel(url: URL(string: "\(address)/messages")!, headers: ["anthropic-version": "2023-06-01"], model: name)),
    ]
    var failed = 0
    for (api, model) in models {
      do {
        let words = try await chat(with: model)
        let isRight = words.contains("7431") && words.contains("58") && words.localizedCaseInsensitiveContains("empty")
        print(isRight ? "ok   " : "FAIL ", api, "|", words.replacingOccurrences(of: "\n", with: " "))
        if !isRight { failed += 1 }
      } catch {
        print("FAIL ", api, "|", error.localizedDescription)
        failed += 1
      }
    }
    // For tests/models/check.py, which signs the same request with Amazon's own code.
    let key = BedrockModel.Key(id: "AKIDEXAMPLE", secret: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY", session: "session/token+1=")
    let bedrock = BedrockModel(region: "us-east-1", model: "us.anthropic.claude-opus-4-8-v1:0", key: key)
    if let request = try? bedrock.signed(["messages": [["role": "user", "content": [["text": "Grüße"]]]]]) {
      let signed: JSONObject = [
        "url": request.url?.absoluteString ?? "", "headers": request.allHTTPHeaderFields ?? [:],
        "body": String(decoding: request.httpBody ?? Data(), as: UTF8.self),
      ]
      print("SIGNED", JSON.text(signed))
    }
    exit(failed == 0 ? 0 : 1)
  }

  /// Three questions in one chat; gives the three answers.
  static func chat(with model: any LanguageModel) async throws -> String {
    var messages: [ModelMessage] = []
    var answers: [String] = []
    for question in ["Which code is on shelf 3?", "Which number is in the picture on shelf 5?", "What is on shelf 8?"] {
      messages.append(.user(question))
      while true {
        let heard = Heard()
        let said = try await model.answer(system: system, messages: messages, tools: tools) { heard.words += $0 }
        messages.append(.model(said))
        guard await heard.words == said.text else { throw AssistantError("the words that came are not the words of the message") }
        if said.calls.isEmpty {
          answers.append(said.text)
          break
        }
        messages.append(.results(said.calls.map(look)))
      }
      guard messages.count < 20 else { throw AssistantError("no end") }
    }
    return answers.joined(separator: " / ")
  }

  static func look(_ call: ToolCall) -> ToolResult {
    switch call.fields["shelf"] as? Int {
    case 3: ToolResult(call: call, text: "The code is 7431.")
    case 5: ToolResult(call: call, text: "A picture.", picture: picture("58"))
    default: ToolResult(call: call, text: "This shelf is empty.", failed: true)
    }
  }

  @MainActor final class Heard {
    nonisolated init() {}
    var words = ""
  }

  static func picture(_ text: String) -> Data {
    let context = CGContext(
      data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
    let font = CTFontCreateWithName("Helvetica" as CFString, 120, nil)
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    )
    context.textPosition = CGPoint(x: 80, y: 55)
    CTLineDraw(line, context)
    let data = NSMutableData()
    let file = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    CGImageDestinationFinalize(file)
    return data as Data
  }
}
