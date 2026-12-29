// Copyright 2026 Amplified Architect

import Foundation

/// Signing in with GitHub, for Copilot: the user enters a code on GitHub's page and this waits for it.
struct CopilotSignIn: Sendable {
  static let provider = "github-copilot"

  private static let client = "Ov23liuATl7LEZWhoXFb"

  let page: URL
  let code: String
  private let device: String
  private let pause: Double
  private let end: Date

  static func start() async throws -> CopilotSignIn {
    let answer = try await ask("login/device/code", ["scope": "read:user"])
    guard let code = answer["user_code"] as? String, let device = answer["device_code"] as? String,
      let page = (answer["verification_uri"] as? String).flatMap(URL.init)
    else { throw AssistantError(Words.noAnswer) }
    return CopilotSignIn(
      page: page, code: code, device: device, pause: answer["interval"] as? Double ?? 5,
      end: .now + (answer["expires_in"] as? Double ?? 900)
    )
  }

  func finish() async throws -> CloudAgents.SignIn {
    var pause = pause
    while Date.now < end {
      try await Task.sleep(for: .seconds(pause + 1))
      let answer = try await Self.ask(
        "login/oauth/access_token",
        ["device_code": device, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]
      )
      if let token = answer["access_token"] as? String { return .init(token: token) }
      switch answer["error"] as? String {
      case "authorization_pending": continue
      case "slow_down": pause = answer["interval"] as? Double ?? pause + 5
      case let problem: throw AssistantError(answer["error_description"] as? String ?? problem ?? Words.noAnswer)
      }
    }
    throw AssistantError(Words.codeEnded)
  }

  private static func ask(_ path: String, _ fields: JSONObject) async throws -> JSONObject {
    let body = fields.merging(["client_id": client]) { $1 }
    return try await ModelAPI.call(
      ModelAPI.request(URL(string: "https://github.com/\(path)")!, headers: ["Accept": "application/json"], body: body)
    )
  }
}
