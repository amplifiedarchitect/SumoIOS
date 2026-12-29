// Copyright 2026 Amplified Architect

import DesignSystem
import SwiftUI

/// The assistant over the page: the chat, its history and the text box.
struct AssistantPanel: View {
  enum Size: CaseIterable {
    case small, half, full
  }

  let assistant: Assistant
  let resize: (Size) -> Void
  let openSettings: () -> Void
  let openLink: () -> Void
  let close: () -> Void

  @State private var size = Size.half
  @State private var showsHistory = false
  @State private var draft = ""
  @FocusState private var isWriting: Bool

  private var chat: Chat { assistant.chat }

  var body: some View {
    VStack(spacing: 0) {
      handle
      if size == .small {
        workLine
      } else {
        header
        Divider()
        content
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .clipShape(.rect(topLeadingRadius: 16, topTrailingRadius: 16))
    .background {
      // On to the edge of the screen, past the home bar and behind the keyboard's corners.
      UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16)
        .fill(Color(.systemBackground))
        .shadow(color: .black.opacity(0.18), radius: 10, y: -2)
        .padding(.bottom, size == .small ? 0 : -400)
    }
    .onChange(of: size) { resize(size) }
    .onChange(of: isWriting) { if isWriting, size == .small { size = .half } }
    .onChange(of: needsUser) { if needsUser, size == .small { size = .half } }
    .environment(\.openURL, assistant.opening(uncoverPage))
  }

  /// The page of a link in the answer opens behind the panel.
  private func uncoverPage() {
    isWriting = false
    size = .half
  }

  /// The assistant is done or asks something, and the user looks at its tab.
  private var needsUser: Bool { chat.turn?.asks.isEmpty != true && !chat.place.isLeft }

  private var handle: some View {
    Capsule()
      .fill(Color(.systemGray3))
      .frame(width: 36, height: 5)
      .frame(maxWidth: .infinity, minHeight: 18)
      .contentShape(.rect)
      .gesture(
        DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { drag in
          let sizes = Size.allCases.filter { $0 != .small || !needsUser }
          guard let now = sizes.firstIndex(of: size) else { return }
          let next = now + (drag.translation.height < 0 ? 1 : -1)
          if sizes.indices.contains(next) {
            size = sizes[next]
          } else if next < 0 {
            close()
          }
        }
      )
      .accessibilityHidden(true)
  }

  // MARK: - The header

  private var header: some View {
    HStack(spacing: 0) {
      Image("Wrestler", bundle: .module)
        .resizable()
        .frame(width: 24, height: 24)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(Words.assistant)
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.leading, 8)
      modeMenu.padding(.leading, 12)
      Spacer(minLength: 4)
      button("gearshape", Words.settings, openSettings)
      if assistant.isConnected {
        button("clock.arrow.circlepath", Words.history) { showsHistory.toggle() }
        button("square.and.pencil", Words.newChat) {
          chat.startNew()
          showsHistory = false
        }
        .disabled(chat.turn != nil)
      }
      button("xmark", Words.close, close)
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }

  private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).frame(width: 40, height: 44)
    }
    .buttonStyle(.bare)
    .accessibilityLabel(name)
  }

  private var modeMenu: some View {
    Menu {
      ForEach(ChatMode.allCases, id: \.self) { mode in
        Toggle(isOn: Binding { chat.mode == mode } set: { _ in chat.mode = mode }) {
          Text(mode.name)
          Text(mode.hint)
        }
      }
    } label: {
      HStack(spacing: 3) {
        Text(chat.mode.shortName)
        Image(systemName: "chevron.down").imageScale(.small)
      }
      .font(.subheadline)
      .fixedSize()
      .frame(height: 44)
    }
    .menuStyle(.button)
    .buttonStyle(.bare)
    .disabled(chat.turn != nil)
    .accessibilityLabel(Words.mode(chat.mode.name))
  }

  // MARK: - The rest

  @ViewBuilder private var content: some View {
    if !assistant.isConnected {
      ConnectView(openLink: openLink, openAgents: openSettings)
    } else if showsHistory {
      HistoryView(chat: chat) { showsHistory = false }
    } else {
      ChatView(chat: chat)
      if !assistant.agents.all.isEmpty || assistant.links.all.count > 1 { AgentMenu(assistant: assistant) }
      textBox
    }
  }

  private var textBox: some View {
    HStack(alignment: .bottom, spacing: 8) {
      TextField(Words.hint, text: $draft, axis: .vertical)
        .lineLimit(1...5)
        .focused($isWriting)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
      if chat.turn == nil {
        roundButton("arrow.up", Words.send, .sumo, send)
          .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      } else {
        roundButton("stop.fill", Words.stop, .red, chat.stop)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }

  private func roundButton(
    _ symbol: String,
    _ name: String,
    _ color: Color,
    _ action: @escaping () -> Void
  ) -> some View {
    Button(name, systemImage: symbol, action: action)
      .labelStyle(.iconOnly)
      .font(.body.weight(.semibold))
      .buttonStyle(.borderedProminent)
      .buttonBorderShape(.circle)
      .tint(color)
  }

  /// Sends the text. The panel gets out of the way: the user watches the page while the assistant works.
  private func send() {
    chat.send(draft.trimmingCharacters(in: .whitespacesAndNewlines))
    draft = ""
    isWriting = false
    size = .small
  }

  /// What the assistant is doing, in one line above the browser's bars. A tap opens the chat, in the tab it works in.
  private var workLine: some View {
    HStack(spacing: 12) {
      if let turn = chat.turn {
        if let ask = turn.asks.first {
          Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.sumo)
          lineText(ask.title)
        } else {
          ProgressView()
          lineText(turn.answer.newest ?? turn.status)
        }
        roundButton("stop.fill", Words.stop, .red, chat.stop)
      } else {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sumo)
        lineText(Words.doneElsewhere)
        button("xmark", Words.close, close)
      }
    }
    .padding(.horizontal, 16)
    .contentShape(.rect)
    .onTapGesture {
      chat.place.show()
      size = .half
    }
  }

  private func lineText(_ text: String) -> some View {
    Text(text)
      .font(.subheadline)
      .lineLimit(2)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Who answers, when there is a choice.
private struct AgentMenu: View {
  let assistant: Assistant

  private enum Choice: Hashable {
    case pc(Int)
    case agent(UUID)
  }

  private var picked: Binding<Choice?> {
    .init {
      assistant.agents.current.map { .agent($0.id) } ?? assistant.links.current.map { .pc($0.id) }
    } set: { choice in
      switch choice {
      case .pc(let id): if let pc = assistant.links.all.first(where: { $0.id == id }) { assistant.pick(pc) }
      case .agent(let id): if let agent = assistant.agents.all.first(where: { $0.id == id }) { assistant.pick(agent) }
      case nil: break
      }
    }
  }

  var body: some View {
    Menu {
      Picker(Words.agent, selection: picked) {
        ForEach(assistant.links.all) { Text($0.name).tag(Choice?.some(.pc($0.id))) }
        ForEach(assistant.agents.all) { Text($0.name).tag(Choice?.some(.agent($0.id))) }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    } label: {
      HStack(spacing: 3) {
        Text(assistant.agents.current?.name ?? assistant.links.current?.name ?? Words.myPC).lineLimit(1)
        Image(systemName: "chevron.down").imageScale(.small)
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
    .menuStyle(.button)
    .buttonStyle(.bare)
    .disabled(assistant.chat.turn != nil)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 26)
    .padding(.top, 6)
  }
}

/// What the panel shows before there is an assistant.
private struct ConnectView: View {
  let openLink: () -> Void
  let openAgents: () -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(Words.notConnected).foregroundStyle(.secondary)
        card("desktopcomputer", Words.link, Words.linkSummary, open: openLink)
        card("cloud", Words.cloud, Words.cloudSummary, open: openAgents)
      }
      .padding(16)
    }
  }

  private func card(_ symbol: String, _ title: String, _ summary: String, open: @escaping () -> Void) -> some View {
    Button(action: open) {
      HStack(spacing: 14) {
        Image(systemName: symbol).font(.title2).foregroundStyle(Color.sumo).frame(width: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.headline)
          Text(summary).font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
      }
      .padding(16)
      .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
    }
    .buttonStyle(.plain)
  }
}
