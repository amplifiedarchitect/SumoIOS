// Copyright 2026 Amplified Architect

import Foundation
import Network
import Observation

/// The connected cloud assistants with their keys and sign-ins, all in the Keychain, and which one answers.
@MainActor @Observable public final class CloudAgents {
  struct SignIn: Codable, Sendable {
    var token: String
    var refresh = ""
    var ends = Date.distantFuture
    var client = ""
  }

  /// A field added later has to be optional: what is stored lacks it.
  private struct Kept: Codable {
    var agents: [CloudAgent] = []
    var signIns: [String: SignIn] = [:]
    /// Who this phone's Sumo is for ChatGPT, over all sign-ins.
    var host = "urn:uuid:\(UUID().uuidString.lowercased())"
  }

  private static let place = "cloud agents"
  private static let pickKey = "sumo.assistant.agent"

  private var kept = Kept()
  /// Whether what is stored was read. Nothing is written over it before.
  @ObservationIgnored private var isLoaded = false
  /// The agent that the user picked; nil is the PC.
  private var picked: UUID?
  @ObservationIgnored var hasPC: () -> Bool = { false }
  @ObservationIgnored private var renewing: Task<SignIn, any Error>?

  init() {
    picked = UserDefaults.standard.string(forKey: Self.pickKey).flatMap(UUID.init)
    try? load()
  }

  /// Reads what is stored, once. It fails while the Keychain is locked: until the phone's first unlock after a start.
  func load() throws {
    guard !isLoaded else { return }
    if let data = try Keychain.read(Self.place) { kept = (try? JSONDecoder().decode(Kept.self, from: data)) ?? kept }
    isLoaded = true
  }

  var all: [CloudAgent] { kept.agents }
  var host: String { kept.host }
  /// The cloud agent that answers; nil is the PC.
  var current: CloudAgent? { all.first { $0.id == picked } ?? (hasPC() ? nil : all.first) }

  /// The cloud agent for this phone's own tasks, also when the PC answers in the chats.
  var forTasks: CloudAgent? { current ?? all.first }

  func pick(_ id: UUID?) {
    picked = id
    UserDefaults.standard.set(id?.uuidString, forKey: Self.pickKey)
  }

  func save(_ agent: CloudAgent) throws {
    try load()
    if let index = kept.agents.firstIndex(where: { $0.id == agent.id }) {
      kept.agents[index] = agent
    } else {
      kept.agents.append(agent)
    }
    try store()
    pick(agent.id)
  }

  /// Removes it, and a sign-in that no other agent uses.
  func remove(_ agent: CloudAgent) throws {
    try load()
    kept.agents.removeAll { $0.id == agent.id }
    if !all.contains(where: { $0.provider == agent.provider }) { kept.signIns[agent.provider] = nil }
    try store()
    if picked == agent.id { pick(nil) }
  }

  private func store() throws {
    try Keychain.write(JSONEncoder().encode(kept), as: Self.place)
  }

  // MARK: - Sign-ins

  func isSignedIn(_ provider: String) -> Bool { kept.signIns[provider] != nil }

  func keep(_ signIn: SignIn?, for provider: String) throws {
    try load()
    kept.signIns[provider] = signIn
    try store()
  }

  /// The token of a sign-in, renewed when it is about to end.
  private func token(_ provider: String) async throws -> String {
    guard let signIn = kept.signIns[provider] else { throw AssistantError(Words.signInFirst) }
    guard signIn.ends < .now + 120 else { return signIn.token }
    let task = renewing ?? Task { try await ChatGPTSignIn.renew(signIn) }
    renewing = task
    defer { renewing = nil }
    let fresh = try await task.value
    try keep(fresh, for: provider)
    return fresh.token
  }

  // MARK: - Models

  private func headers(_ agent: CloudAgent) async throws -> [String: String] {
    switch agent.provider {
    case "chatgpt-pro": return ["Authorization": "Bearer \(try await token(agent.provider))"]
    case "github-copilot":
      return [
        "Authorization": "Bearer \(try await token(agent.provider))",
        "Openai-Intent": "conversation-edits", "x-initiator": "user", "Copilot-Vision-Request": "true",
      ]
    case "anthropic": return ["x-api-key": agent.key, "anthropic-version": "2023-06-01"]
    case "azure": return ["api-key": agent.key]
    default: return agent.key.isEmpty ? [:] : ["Authorization": "Bearer \(agent.key)"]
    }
  }

  private func address(_ agent: CloudAgent) throws -> URL {
    var address = agent.address.trimmingCharacters(in: .whitespaces)
    if agent.provider == "azure", address.isEmpty { address = "https://\(agent.resource).openai.azure.com/openai/v1" }
    guard let url = URL(string: address), url.host() != nil, url.scheme == "https" || url.isAtHome else {
      throw AssistantError(Words.badAddress)
    }
    return url
  }

  func model(of agent: CloudAgent) async throws -> any LanguageModel {
    guard let provider = CloudProvider.of(agent.provider) else { throw AssistantError(Words.noAgent) }
    if provider.api == .bedrock {
      let key = BedrockModel.Key(id: agent.awsKey, secret: agent.awsSecret, session: agent.awsSession)
      return BedrockModel(region: agent.region, model: agent.model, key: key)
    }
    let headers = try await headers(agent)
    let url = try address(agent)
    switch provider.api {
    case .messages:
      return MessagesModel(url: url.appending(path: "messages"), headers: headers, model: agent.model)
    case .responses:
      let usesPlan = provider.access == .signIn
      return ResponsesModel(url: url.appending(path: "responses"), headers: headers, model: agent.model, usesPlan: usesPlan)
    default:
      return ChatCompletionsModel(url: url.appending(path: "chat/completions"), headers: headers, model: agent.model)
    }
  }

  /// The names of the models that an agent's key or sign-in can use.
  func models(for agent: CloudAgent) async throws -> [String] {
    guard agent.provider != "bedrock" else { return [] }
    let url = try address(agent).appending(path: "models")
    let answer = try await ModelAPI.call(ModelAPI.request(url, headers: headers(agent)))
    if let plan = answer["models"] as? [JSONObject] {
      return plan.filter { $0["visibility"] as? String == "list" }.compactMap { $0["slug"] as? String }
    }
    let list = answer["data"] as? [JSONObject] ?? []
    let usable = agent.provider == "github-copilot" ? list.filter(Self.canChat) : list
    return usable.compactMap { ($0["id"] as? String)?.replacing(#/^models\//#, with: "") }.sorted()
  }

  /// Whether a Copilot model takes tools over the chat API.
  private static func canChat(_ model: JSONObject) -> Bool {
    let supports = (model["capabilities"] as? JSONObject)?["supports"] as? JSONObject
    let ways = model["supported_endpoints"] as? [String] ?? []
    let isOff = (model["policy"] as? JSONObject)?["state"] as? String == "disabled"
    return supports?["tool_calls"] as? Bool == true && !isOff && (ways.isEmpty || ways.contains("/chat/completions"))
  }

  /// Asks the model for a word. It throws what went wrong.
  func test(_ agent: CloudAgent) async throws {
    let said = try await model(of: agent).answer(
      system: "Answer with one word.", messages: [.user("Say OK.")], tools: []
    ) { _ in }
    if said.text.isEmpty { throw AssistantError(Words.noAnswer) }
  }
}

extension URL {
  /// Whether it is a plain address on the user's own network, where few servers have a certificate.
  fileprivate var isAtHome: Bool {
    guard scheme == "http", let host = host() else { return false }
    if let address = IPv4Address(host) {
      let part = Array(address.rawValue)
      return switch part[0] {
      case 10, 127: true
      case 100: 64..<128 ~= part[1]
      case 169: part[1] == 254
      case 172: 16..<32 ~= part[1]
      case 192: part[1] == 168
      default: false
      }
    }
    if let address = IPv6Address(host) { return address.isLoopback || address.isLinkLocal || address.isUniqueLocal }
    return !host.contains(".") || host.hasSuffix(".local")
  }
}
