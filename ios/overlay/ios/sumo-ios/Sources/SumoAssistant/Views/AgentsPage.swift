// Copyright 2026 Amplified Architect

import DesignSystem
import SwiftUI

/// The assistant in Settings: the PCs over SumoLink, the user's cloud agents and the providers of new ones.
struct AgentsPage: View {
  let assistant: Assistant

  private var agents: CloudAgents { assistant.agents }
  private var links: Links { assistant.links }

  var body: some View {
    List {
      LinkSection(assistant: assistant)
      if assistant.isConnected {
        Section {
          ForEach(links.all) { pc in
            choice(pc.name, pc.link.state == .connected ? Words.myPCHint : pc.link.words, isPicked: assistant.isPicked(pc)) {
              assistant.pick(pc)
            } page: {
              PCPage(assistant: assistant, pc: pc)
            }
          }
          ForEach(agents.all) { agent in
            choice(agent.name, agent.model, isPicked: agents.current?.id == agent.id) {
              assistant.pick(agent)
            } page: {
              if let provider = CloudProvider.of(agent.provider) {
                AgentPage(assistant: assistant, provider: provider, agent: agent)
              }
            }
          }
          NavigationLink { AddAgentPage(assistant: assistant) } label: { Label(Words.addAgent, systemImage: "plus") }
        } header: {
          Text(Words.yourAgents)
        } footer: {
          Text(Words.yourAgentsHelp)
        }
        Section {
          NavigationLink {
            SchedulesPage(assistant: assistant)
          } label: {
            SettingRow("calendar.badge.clock", Words.schedules, Words.schedulesSummary)
          }
        }
      }
      ProvidersSection(assistant: assistant)
    }
    .navigationTitle(Words.assistant)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      await links.wake()
      await links.watch()
    }
  }

  private func choice(
    _ name: String, _ detail: String, isPicked: Bool, pick: @escaping () -> Void, @ViewBuilder page: () -> some View
  ) -> some View {
    HStack {
      Button(action: pick) {
        SettingRow(isPicked ? "checkmark.circle.fill" : "circle", name, detail)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .disabled(assistant.chat.turn != nil)
      NavigationLink(Words.edit, destination: page).fixedSize()
    }
  }
}

/// What a new agent can be: another PC, or one of a cloud provider.
private struct AddAgentPage: View {
  let assistant: Assistant

  var body: some View {
    List {
      LinkSection(assistant: assistant)
      ProvidersSection(assistant: assistant)
    }
    .navigationTitle(Words.addAgent)
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct LinkSection: View {
  let assistant: Assistant

  private var summary: String {
    let links = assistant.links
    if links.next.state == .pairing { return Words.pairing }
    return links.all.count > 1 ? Words.pcs(links.all.count) : links.all.first?.link.words ?? Words.linkSummary
  }

  var body: some View {
    Section {
      NavigationLink {
        LinkPage(assistant: assistant)
      } label: {
        SettingRow("desktopcomputer", Words.link, summary)
      }
    }
  }
}

private struct ProvidersSection: View {
  let assistant: Assistant

  var body: some View {
    Section {
      ForEach(CloudProvider.all) { provider in
        NavigationLink(provider.name) { AgentPage(assistant: assistant, provider: provider, agent: CloudAgent(provider)) }
      }
    } header: {
      Text(Words.cloud)
    } footer: {
      Text(Words.cloudAbout)
    }
  }
}

private struct SettingRow: View {
  let symbol: String
  let title: String
  let summary: String

  init(_ symbol: String, _ title: String, _ summary: String) {
    self.symbol = symbol
    self.title = title
    self.summary = summary
  }

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: symbol).foregroundStyle(Color.sumo).frame(width: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(summary).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}
