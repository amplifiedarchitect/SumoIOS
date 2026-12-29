// Copyright 2026 Amplified Architect

import DesignSystem
import SwiftUI

/// One cloud agent: its key or sign-in, its model and its name.
struct AgentPage: View {
  let assistant: Assistant
  let provider: CloudProvider
  @State var agent: CloudAgent

  @State private var models: [String] = []
  @State private var note = ""
  @State private var isBusy = false
  @State private var isAsking = false
  @State private var isRemoving = false
  @State private var signIn: SignInPage?
  @FocusState private var isWritingAddress: Bool
  @Environment(\.dismiss) private var dismiss

  private var agents: CloudAgents { assistant.agents }
  private var isSaved: Bool { agents.all.contains { $0.id == agent.id } }
  /// A running turn keeps the agent that it began with.
  private var isInUse: Bool { assistant.chat.turn != nil }

  /// Who gets the pages: the provider, or the address of the user's own server.
  private var receiver: String {
    provider.access == .server ? URL(string: agent.address)?.host() ?? agent.address : provider.name
  }

  private var isReady: Bool {
    let access =
      switch provider.access {
      case .key: !agent.key.isEmpty
      case .signIn: agents.isSignedIn(provider.id)
      case .aws: !agent.awsKey.isEmpty && !agent.awsSecret.isEmpty && !agent.region.isEmpty
      case .azure: !agent.key.isEmpty && !(agent.resource.isEmpty && agent.address.isEmpty)
      case .server: URL(string: agent.address)?.host() != nil
      }
    return access && !agent.model.isEmpty && !agent.name.isEmpty
  }

  var body: some View {
    Form {
      Section { access } footer: { if !note.isEmpty { Text(note).foregroundStyle(.primary) } }
      Section {
        field(Words.model, $agent.model)
        if !models.isEmpty {
          Picker(Words.models, selection: $agent.model) {
            if !models.contains(agent.model) { Text(agent.model).tag(agent.model) }
            ForEach(models, id: \.self) { Text($0).tag($0) }
          }
          .pickerStyle(.navigationLink)
        }
        TextField(Words.agentName, text: $agent.name)
        if provider.access == .server { Toggle(Words.readsPictures, isOn: $agent.readsPictures) }
      }
      Section {
        Button(isBusy ? Words.testing : Words.test) { test() }.disabled(!isReady || isBusy)
        if isSaved { Button(Words.remove, role: .destructive) { isRemoving = true }.disabled(isInUse) }
      }
    }
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(provider.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { Button(Words.save) { isAsking = true }.disabled(!isReady || isInUse) }
    .task(id: "\(agent.key)\(isWritingAddress)\(agents.isSignedIn(provider.id))") { await list() }
    .sheet(item: $signIn) { page in
      SignInView(page: page, userAgent: assistant.pages.browser.userAgent) { finish(page, $0) }
    }
    .alert(Words.shareTitle(receiver), isPresented: $isAsking) {
      Button(Words.cancel, role: .cancel) {}
      Button(Words.shareAllow) { save() }
    } message: {
      Text(Words.shareBody(receiver))
    }
    .alert(Words.removeAgent(agent.name), isPresented: $isRemoving) {
      Button(Words.cancel, role: .cancel) {}
      Button(Words.remove, role: .destructive) { remove() }
    }
  }

  // MARK: - The key or sign-in

  @ViewBuilder private var access: some View {
    switch provider.access {
    case .signIn:
      if agents.isSignedIn(provider.id) {
        Label(Words.signedIn, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        Button(Words.signOut, role: .destructive) { attempt { try agents.keep(nil, for: provider.id) } }
      } else {
        Button(Words.signIn(provider.name)) { startSignIn() }.disabled(isBusy)
      }
    case .key:
      secret(Words.key, $agent.key)
    case .server:
      field(Words.address, $agent.address).focused($isWritingAddress)
      secret(Words.keyIfNeeded, $agent.key)
    case .azure:
      Group {
        field(Words.resource, $agent.resource)
        field(Words.addressInstead, $agent.address)
      }
      .focused($isWritingAddress)
      secret(Words.key, $agent.key)
    case .aws:
      field(Words.awsKey, $agent.awsKey)
      secret(Words.awsSecret, $agent.awsSecret)
      secret(Words.awsSession, $agent.awsSession)
      field(Words.region, $agent.region)
    }
    if let page = URL(string: provider.keyPage), !provider.keyPage.isEmpty {
      Button(Words.getKey) { signIn = SignInPage(url: page) }
    }
  }

  private func field(_ name: String, _ text: Binding<String>) -> some View {
    TextField(name, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
  }

  private func secret(_ name: String, _ text: Binding<String>) -> some View {
    SecureField(name, text: text).textContentType(.init(rawValue: ""))
  }

  // MARK: - Signing in

  private func startSignIn() {
    note = ""
    guard provider.id == CopilotSignIn.provider else {
      let start = ChatGPTSignIn(host: agents.host)
      signIn = SignInPage(url: start.page, isEnd: start.isEnd) { try await start.finish($0) }
      return
    }
    isBusy = true
    Task {
      defer { isBusy = false }
      do {
        let start = try await CopilotSignIn.start()
        note = Words.code(start.code)
        signIn = SignInPage(url: start.page, code: start.code)
        let done = try await start.finish()
        try agents.keep(done, for: provider.id)
        note = ""
      } catch {
        note = error.localizedDescription
      }
      signIn = nil
    }
  }

  private func finish(_ page: SignInPage, _ end: URL) {
    signIn = nil
    guard let finish = page.finish else { return }
    Task {
      do {
        try agents.keep(try await finish(end), for: provider.id)
      } catch {
        note = error.localizedDescription
      }
    }
  }

  // MARK: - The model

  private func list() async {
    guard provider.access != .aws, !agent.key.isEmpty || agents.isSignedIn(provider.id) || provider.access == .server else {
      return models = []
    }
    // The user may still be typing the key. It goes to no address that is not complete.
    try? await Task.sleep(for: .seconds(0.6))
    guard !Task.isCancelled, !isWritingAddress else { return }
    models = (try? await agents.models(for: agent)) ?? []
    if agent.model.isEmpty || (provider.access == .signIn && !models.contains(agent.model)) {
      let small = provider.modelOfSmallPlans
      agent.model = models.contains(small) ? small : models.first ?? agent.model
    }
  }

  private func test() {
    isBusy = true
    note = ""
    Task {
      defer { isBusy = false }
      do {
        try await agents.test(agent)
        note = Words.works
      } catch {
        note = error.localizedDescription
      }
    }
  }

  private func save() {
    attempt {
      try agents.save(agent)
      assistant.chat.startNew()
      dismiss()
    }
  }

  private func remove() {
    attempt {
      assistant.phoneTasks.stop()
      try agents.remove(agent)
      Task { await ChatStore().deleteAll(of: agent.id) }
      assistant.chat.startNew()
      dismiss()
    }
  }

  private func attempt(_ work: () throws -> Void) {
    do { try work() } catch { note = error.localizedDescription }
  }
}
