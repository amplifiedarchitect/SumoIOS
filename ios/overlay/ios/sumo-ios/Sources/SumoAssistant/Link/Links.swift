// Copyright 2026 Amplified Architect

import Foundation
import Observation

/// A PC that this phone is linked to: its name here, its agent and its scheduled tasks.
@MainActor @Observable final class PC: Identifiable {
  nonisolated let id: Int
  let link: SumoLink
  let agent: PCAgent
  let tasks: PCTasks
  var name: String { didSet { Self.names[String(id)] = name } }

  init(_ link: SumoLink) {
    id = link.pc
    self.link = link
    agent = PCAgent(link: link)
    tasks = PCTasks(link: link)
    name = Self.names[String(link.pc)] ?? Self.name(of: link.pc)
  }

  private static var names: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: "sumo.link.names") as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: "sumo.link.names") }
  }

  /// The name of a PC that the user has given none.
  static func name(of pc: Int) -> String { pc == 0 ? Words.myPC : Words.myPC(pc + 1) }

  /// Another PC may take this one's place, with nothing of it left.
  fileprivate func forget() {
    Self.names[String(id)] = nil
    tasks.forget()
  }
}

/// This phone's links to its PCs. Each has a connection of its own, so all can answer at the same time. The chats use one.
@MainActor @Observable public final class Links {
  private static let pickKey = "sumo.link.pc"

  private(set) var all: [PC]
  /// The link that the next pairing uses, in the lowest free place: PC 0 has the address that Sync is built with.
  private(set) var next: SumoLink
  /// What the page of the links has to say.
  private(set) var note = ""
  private var picked = UserDefaults.standard.integer(forKey: pickKey) {
    didSet { UserDefaults.standard.set(picked, forKey: Self.pickKey) }
  }

  public enum SyncResult {
    case joined, otherChain, chainDeleted, failed
  }

  /// Puts this phone into the PC's sync chain, given its words.
  @ObservationIgnored public var joinSync: ((String) async -> SyncResult)?

  @ObservationIgnored private let server: LinkServer
  @ObservationIgnored private var browsers: [Int64: DevTools] = [:]

  init(pages: Pages, place: Workplace) {
    let server = LinkServer()
    let paired = LinkServer.paired()
    self.server = server
    all = paired.map { PC(SumoLink(pc: $0, server: server, isPaired: true)) }
    next = SumoLink(pc: Self.free(paired), server: server, isPaired: false)
    LinkServer.receive = { [weak self] connection, message in
      guard let self else { return }
      guard let message else {
        browsers.removeValue(forKey: connection)?.close()
        return
      }
      let browser = browsers[connection] ?? DevTools(pages: pages, place: place) { LinkServer.send($0, to: connection) }
      browsers[connection] = browser
      browser.receive(message)
    }
  }

  private static func free(_ taken: [Int]) -> Int { (0...).first { !taken.contains($0) }! }

  /// The PC that the chats and new tasks use, nil when this phone has none.
  var current: PC? { all.first { $0.id == picked } ?? all.first }

  func pick(_ pc: PC) { picked = pc.id }

  func wake() async {
    for pc in all { await pc.link.wake() }
    let gone = all.filter { !$0.link.isPaired }
    if !gone.isEmpty {
      gone.forEach { $0.forget() }
      all.removeAll { !$0.link.isPaired }
    }
    makeRoom()
  }

  private func makeRoom() {
    let place = Self.free(all.map(\.id))
    guard next.isPaired || (next.pc != place && next.state == .unpaired) else { return }
    next = SumoLink(pc: place, server: server, isPaired: false)
  }

  // MARK: - Another PC

  /// Pairs with the text of a PC's QR code. It gives the PC, nil when the pairing failed.
  @discardableResult func add(_ payload: String) async -> PC? { await add { await $0.pair(payload) } }

  /// Pairs with the code that a PC shows for typing.
  @discardableResult func add(typed code: String) async -> PC? { await add { await $0.pair(typed: code) } }

  private func add(_ pairing: @MainActor (SumoLink) async -> String?) async -> PC? {
    note = ""
    let link = next
    guard let words = await pairing(link) else { return nil }
    let pc = PC(link)
    all = (all + [pc]).sorted { $0.id < $1.id }
    makeRoom()
    // Sync runs with one PC: every PC keeps a chain's data for itself.
    if pc.id == 0, !words.isEmpty { Task { await sync(words, with: link) } }
    Task { await link.check() }
    return pc
  }

  private func sync(_ words: String, with link: SumoLink) async {
    switch await joinSync?(words) {
    case .otherChain: link.say(Words.otherChain)
    case .chainDeleted: link.say(Words.chainDeleted)
    case .failed: link.say(Words.syncFailed)
    case .joined, nil: break
    }
  }

  /// Ends the link to a PC.
  func disconnect(_ pc: PC) async {
    await pc.link.unpair()
    guard !pc.link.isPaired else { return }
    all.removeAll { $0 === pc }
    pc.forget()
    note = Words.disconnected
    await server.remove(pc.id)
    makeRoom()
  }
}
