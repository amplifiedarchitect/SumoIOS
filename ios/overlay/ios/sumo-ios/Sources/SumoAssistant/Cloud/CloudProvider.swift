// Copyright 2026 Amplified Architect

import Foundation

/// A company whose models an assistant on this phone can use.
struct CloudProvider: Identifiable, Sendable {
  enum API: Sendable {
    case completions, responses, messages, bedrock
  }

  enum Access: Sendable {
    case key, signIn, aws, azure
    /// The user's own server, which may want a key.
    case server
  }

  let id: String
  let name: String
  let api: API
  let access: Access
  var address = ""
  var model = ""
  /// The model for a plan that does not have `model`.
  var modelOfSmallPlans = ""
  var keyPage = ""

  static let all: [CloudProvider] = [
    .init(id: "chatgpt-pro", name: "ChatGPT", api: .responses, access: .signIn, address: "https://api.openai.com/v1"),
    .init(
      id: "github-copilot", name: "GitHub Copilot", api: .completions, access: .signIn,
      address: "https://api.githubcopilot.com", model: "gpt-5-mini", modelOfSmallPlans: "gpt-4o"
    ),
    .init(
      id: "anthropic", name: "Anthropic", api: .messages, access: .key, address: "https://api.anthropic.com/v1",
      model: "claude-opus-5-6", keyPage: "https://console.anthropic.com/settings/keys"
    ),
    .init(
      id: "openai", name: "OpenAI", api: .responses, access: .key, address: "https://api.openai.com/v1", model: "gpt-5",
      keyPage: "https://platform.openai.com/api-keys"
    ),
    .init(
      id: "google", name: "Gemini", api: .completions, access: .key,
      address: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.5-flash",
      keyPage: "https://aistudio.google.com/app/apikey"
    ),
    .init(
      id: "openrouter", name: "OpenRouter", api: .completions, access: .key, address: "https://openrouter.ai/api/v1",
      model: "anthropic/claude-sonnet-4.5", keyPage: "https://openrouter.ai/keys"
    ),
    .init(
      id: "moonshot", name: "Moonshot AI", api: .completions, access: .key, address: "https://api.moonshot.ai/v1",
      model: "kimi-k2.5", keyPage: "https://platform.moonshot.ai/console/api-keys"
    ),
    .init(id: "azure", name: "Azure", api: .completions, access: .azure, keyPage: "https://portal.azure.com"),
    .init(id: "bedrock", name: "AWS Bedrock", api: .bedrock, access: .aws, model: "anthropic.claude-sonnet-4-6"),
    .init(id: "openai-compatible", name: "OpenAI Compatible", api: .completions, access: .server),
  ]

  static func of(_ id: String) -> CloudProvider? { all.first { $0.id == id } }
}

/// An assistant that the user connected: a provider's model with the user's key or sign-in.
struct CloudAgent: Codable, Identifiable, Sendable {
  var id = UUID()
  let provider: String
  var name: String
  var model: String
  var address = ""
  var key = ""
  var resource = ""
  var region = ""
  var awsKey = ""
  var awsSecret = ""
  var awsSession = ""
  var readsPictures = true

  init(_ provider: CloudProvider) {
    self.provider = provider.id
    name = provider.name
    model = provider.model
    address = provider.address
  }
}
