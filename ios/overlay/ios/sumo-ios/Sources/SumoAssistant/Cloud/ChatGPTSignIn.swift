// Copyright 2026 Amplified Architect

import CryptoKit
import Foundation

/// Signing in with ChatGPT, so that the assistant runs on the person's own plan. OpenAI gives each copy of Sumo an id
/// of its own at its first sign-in.
struct ChatGPTSignIn: Sendable {
  static let provider = "chatgpt-pro"

  private static let accounts = "https://auth.openai.com/api/accounts"
  private static let resource = "https://api.openai.com/v1"
  private static let firstClient = "dynamic_agent_client"
  private static let planScope = "chatgpt.tokens.use.direct"
  private static let callback = "http://127.0.0.1:1455/auth/callback"

  private let verifier = random()
  private let state = random()
  private let nonce = random()
  let page: URL

  init(host: String) {
    var page = URLComponents(string: "\(Self.accounts)/authorize")!
    let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    page.queryItems = [
      "response_type": "code", "client_id": Self.firstClient, "redirect_uri": Self.callback, "state": state,
      "scope": "openid profile email offline_access resource.invoke \(Self.planScope)", "nonce": nonce,
      "code_challenge": challenge, "code_challenge_method": "S256", "resource": Self.resource,
      "ext_agent_host_id": host, "agent_name_hint": "Sumo",
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    self.page = page.url!
  }

  private static func random() -> String {
    base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
  }

  private static func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }

  /// Whether the sign-in page has come to its end with this address.
  func isEnd(_ url: URL) -> Bool { url.absoluteString.hasPrefix(Self.callback) }

  /// Turns the address at the end into a sign-in.
  func finish(_ url: URL) async throws -> CloudAgents.SignIn {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    let answer = Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    if let problem = answer["error_description"] ?? answer["error"] { throw AssistantError(problem) }
    guard answer["state"] == state, let code = answer["code"], let client = answer["client_id"], client != Self.firstClient
    else { throw AssistantError(Words.signInMixedUp) }

    let tokens = try await Self.ask([
      "grant_type": "authorization_code", "client_id": client, "code": code, "redirect_uri": Self.callback,
      "code_verifier": verifier, "resource": Self.resource,
    ])
    // The token comes straight from OpenAI over TLS; what is left to check is that it is for this sign-in.
    let claims = Self.claims(tokens["id_token"] as? String ?? "")
    guard claims["nonce"] as? String == nonce, claims["iss"] as? String == "https://auth.openai.com",
      claims["aud"] as? String == client || (claims["aud"] as? [String])?.contains(client) == true
    else { throw AssistantError(Words.signInMixedUp) }
    if let scope = tokens["scope"] as? String, !scope.split(separator: " ").contains(Substring(Self.planScope)) {
      throw AssistantError(Words.planRefused)
    }
    return try Self.signIn(tokens, client: client, refresh: "")
  }

  static func renew(_ signIn: CloudAgents.SignIn) async throws -> CloudAgents.SignIn {
    let tokens = try await ask([
      "grant_type": "refresh_token", "client_id": signIn.client, "refresh_token": signIn.refresh, "resource": resource,
    ])
    return try Self.signIn(tokens, client: signIn.client, refresh: signIn.refresh)
  }

  private static func signIn(_ tokens: JSONObject, client: String, refresh: String) throws -> CloudAgents.SignIn {
    guard let token = tokens["access_token"] as? String else { throw AssistantError(Words.noAnswer) }
    let seconds = tokens["expires_in"] as? TimeInterval ?? 3600
    return .init(
      token: token, refresh: tokens["refresh_token"] as? String ?? refresh, ends: .now + seconds, client: client
    )
  }

  private static func ask(_ fields: [String: String]) async throws -> JSONObject {
    var form = URLComponents()
    form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
    var request = ModelAPI.request(
      URL(string: "\(accounts)/oauth/token")!, headers: ["Content-Type": "application/x-www-form-urlencoded"]
    )
    request.httpMethod = "POST"
    request.httpBody = Data((form.percentEncodedQuery ?? "").replacing("+", with: "%2B").utf8)
    return try await ModelAPI.call(request)
  }

  private static func claims(_ token: String) -> JSONObject {
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return [:] }
    var body = parts[1].replacing("-", with: "+").replacing("_", with: "/")
    body += String(repeating: "=", count: (4 - body.count % 4) % 4)
    return Data(base64Encoded: String(body)).map(JSON.object) ?? [:]
  }
}
