// Copyright 2026 Amplified Architect

import AVFoundation
import DesignSystem
import SwiftUI

extension SumoLink {
  /// How the link stands, in a line.
  var words: String {
    switch state {
    case .unpaired: Words.linkSummary
    case .pairing: Words.pairing
    case .checking: Words.checking
    case .connected: Words.connected
    case .unreachable: Words.unreachable
    case .asComputer: Words.asComputer
    case .disconnecting: Words.disconnecting
    }
  }
}

extension Links {
  /// Keeps what the page shows of the PCs up to date while it is open.
  func watch() async {
    while !Task.isCancelled {
      for pc in all { await pc.link.look() }
      try? await Task.sleep(for: .seconds(5))
    }
  }
}

/// SumoLink in Settings: the PCs that this phone is paired with, and pairing another one.
struct LinkPage: View {
  let assistant: Assistant
  /// The text of a pairing link that another app opened. The user confirms it first.
  @State var offered: String?

  @State private var isScanning = false
  @State private var isTyping = false
  @State private var needsCamera = false
  @State private var code = ""

  private var links: Links { assistant.links }

  var body: some View {
    List {
      if !links.all.isEmpty {
        Section {
          ForEach(links.all) { pc in
            NavigationLink { PCPage(assistant: assistant, pc: pc) } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(pc.name)
                Text(pc.link.words).font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      Section {
        if links.next.state == .pairing {
          HStack(spacing: 12) {
            ProgressView()
            Text(Words.pairing)
          }
        } else {
          Button(Words.scan, systemImage: "qrcode.viewfinder") {
            Task {
              needsCamera = await !AVCaptureDevice.requestAccess(for: .video)
              isScanning = !needsCamera
            }
          }
          Button(Words.enterCode, systemImage: "keyboard") { isTyping = true }
        }
      } header: {
        if !links.all.isEmpty { Text(Words.addPC) }
      } footer: {
        VStack(alignment: .leading, spacing: 8) {
          if !links.next.note.isEmpty { Text(links.next.note).foregroundStyle(.primary) }
          if !links.note.isEmpty { Text(links.note).foregroundStyle(.primary) }
          if needsCamera { Text(Words.cameraNeeded).foregroundStyle(.primary) }
          Text(Words.linkHelp)
          if let first = links.all.first, first.id == 0 { Text(Words.syncStays(first.name)) }
        }
        .font(.footnote)
      }
    }
    .navigationTitle(Words.link)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      await links.wake()
      await links.watch()
    }
    .sheet(isPresented: $isScanning) {
      ScanView { found in
        isScanning = false
        Task { await assistant.add(scanned: found) }
      }
    }
    .alert(Words.enterCode, isPresented: $isTyping) {
      TextField(Words.enterCode, text: $code)
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
      Button(Words.cancel, role: .cancel) {}
      Button(Words.confirmPair) {
        let typed = code.trimmingCharacters(in: .whitespaces)
        code = ""
        if !typed.isEmpty { Task { await assistant.add(typed: typed) } }
      }
    } message: {
      Text(Words.codeHelp)
    }
    .alert(Words.confirmTitle, isPresented: .init { offered != nil } set: { if !$0 { offered = nil } }, presenting: offered) {
      payload in
      Button(Words.cancel, role: .cancel) {}
      Button(Words.confirmPair) { Task { await assistant.add(scanned: payload) } }
    } message: { _ in
      Text(links.next.pc == 0 ? Words.confirmBody : Words.confirmAnother)
    }
  }
}

/// One PC: its name on this phone, whether it answers, and ending the link.
struct PCPage: View {
  let assistant: Assistant
  @Bindable var pc: PC

  @Environment(\.dismiss) private var dismiss

  private var link: SumoLink { pc.link }

  var body: some View {
    Form {
      Section {
        HStack {
          TextField(Words.agentName, text: $pc.name)
          if !pc.name.isEmpty {
            Button(Words.clear, systemImage: "xmark.circle.fill") { pc.name = "" }
              .labelStyle(.iconOnly)
              .buttonStyle(.plain)
              .foregroundStyle(.tertiary)
          }
        }
      }
      Section {
        switch link.state {
        case .checking, .disconnecting, .pairing, .unpaired:
          HStack(spacing: 12) {
            ProgressView()
            Text(link.words)
          }
        case .connected: Label(Words.connected, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .asComputer: Text(Words.asComputer)
        case .unreachable(let last):
          VStack(alignment: .leading, spacing: 4) {
            Text(Words.unreachable)
            if let last {
              Text(Words.lastReached(last.formatted(.relative(presentation: .named))))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          }
        }
        Button(Words.checkNow) { Task { await link.check() } }.disabled(link.state == .checking)
      } footer: {
        if !link.note.isEmpty { Text(link.note).foregroundStyle(.primary) }
      }
      Section {
        Button(Words.disconnect, role: .destructive) {
          Task {
            await assistant.disconnect(pc)
            if !link.isPaired { dismiss() }
          }
        }
        // A running turn keeps the PC that it began with.
        .disabled(link.state == .disconnecting || (assistant.isPicked(pc) && assistant.chat.turn != nil))
      }
    }
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(pc.name)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      await link.wake()
      await link.check()
    }
    .task { await assistant.links.watch() }
    .onDisappear {
      if link.isPaired, pc.name.trimmingCharacters(in: .whitespaces).isEmpty { pc.name = PC.name(of: pc.id) }
    }
  }
}
