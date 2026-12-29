// Copyright 2026 Amplified Architect

import Foundation
import Observation
import UIKit

/// This phone's link to Sumo on one PC: pairing, how the PC answers, and the calls that go through it.
@MainActor @Observable final class SumoLink {
  enum State: Equatable {
    case unpaired
    case pairing
    case checking
    case connected
    case unreachable(last: Date?)
    /// The PC answers, but it took this phone for a computer, which may not use the assistant here.
    case asComputer
    case disconnecting
  }

  /// An answer of the link or, through it, of the PC. Code 0: the link itself did not answer.
  struct Reply {
    let code: Int
    let json: [String: Any]

    var isOK: Bool { 200..<300 ~= code }
    var isUnreached: Bool { code == 0 || 502...504 ~= code }
    /// What the other side says went wrong.
    var said: String? { json["error"] as? String ?? (json["error"] as? [String: Any])?["message"] as? String }
    /// What went wrong, for the user.
    var problem: String { isUnreached ? Words.noPC : said ?? Words.pcError(code) }
  }

  nonisolated static let codePrefix = "sumo-link://pair?"
  /// How long a PC may take to answer once Tor is up, and how long Tor may take, before the page says that it does not
  /// answer. The question goes on after that. A PC that was just paired takes longer.
  private static let patience = (pc: Duration.seconds(20), newPC: Duration.seconds(60), tor: Duration.seconds(60))

  /// The PC's number on this phone.
  let pc: Int
  private(set) var isPaired: Bool
  private(set) var state: State {
    didSet {
      switch state {
      case .connected: answers = true
      case .unpaired, .unreachable, .asComputer: answers = false
      default: break
      }
    }
  }
  /// Whether the PC answered when it was asked last.
  private(set) var answers = false
  /// What went wrong last, for the page of the link.
  private(set) var note = ""

  @ObservationIgnored private let server: LinkServer
  @ObservationIgnored private var isAsking = false
  @ObservationIgnored private var isKnown = false
  /// Just paired: it gets more time until then.
  @ObservationIgnored private var newUntil = ContinuousClock.now
  @ObservationIgnored private var waiting: Task<Void, Never>?
  @ObservationIgnored private let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.timeoutIntervalForResource = .infinity
    return URLSession(configuration: configuration)
  }()

  init(pc: Int, server: LinkServer, isPaired: Bool) {
    self.pc = pc
    self.server = server
    self.isPaired = isPaired
    state = isPaired ? .checking : .unpaired
  }

  // MARK: - The server

  /// Starts the link of a paired phone, and starts it again when iOS closed it while Sumo was in the background.
  func wake() async {
    guard isPaired else { return }
    var status = await call("GET", "status", timeout: 5)
    guard !Task.isCancelled else { return }
    if !status.isOK, let number = try? await server.address(of: pc).number {
      server.restart(number)
      status = await call("GET", "status", timeout: 5)
    }
    if status.isOK { setPaired(status.json["paired"] as? Bool ?? false) }
  }

  /// Waits until Tor is up, when a link that has just started is asked for something of the PC.
  private func waitForTor() async throws {
    let end = ContinuousClock.now + .seconds(120)
    while ContinuousClock.now < end {
      let status = await call("GET", "status", timeout: 5)
      guard status.isOK, status.json["paired"] as? Bool == true, status.json["tor_progress"] as? Int ?? 100 < 100 else { return }
      try await Task.sleep(for: .seconds(1))
    }
  }

  /// Does `work` with the address of a route, once more after a restart when the server is gone.
  private func reach<T>(_ route: String, _ work: (URL) async throws -> T) async throws -> T {
    if route.hasPrefix("agent/") { try await waitForTor() }
    let (url, number) = try await server.address(of: pc)
    do {
      return try await work(url.appending(path: route))
    } catch let error as URLError where error.code == .cannotConnectToHost {
      server.restart(number)
      return try await work(server.address(of: pc).url.appending(path: route))
    }
  }

  private func request(_ method: String, _ url: URL, _ body: [String: Any]?, _ timeout: TimeInterval) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = method
    if let body {
      request.httpBody = try? JSONSerialization.data(withJSONObject: body)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  func call(_ method: String, _ route: String, _ body: [String: Any]? = nil, timeout: TimeInterval = 30) async -> Reply {
    do {
      return try await reach(route) { url in
        let (data, response) = try await session.data(for: request(method, url, body, timeout))
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return Reply(code: (response as? HTTPURLResponse)?.statusCode ?? 0, json: json ?? [:])
      }
    } catch {
      return Reply(code: 0, json: [:])
    }
  }

  /// Opens a stream of lines. It fails when nothing comes for ten minutes.
  func stream(
    _ method: String,
    _ route: String,
    _ body: [String: Any]? = nil
  ) async throws -> (code: Int, lines: AsyncLineSequence<URLSession.AsyncBytes>) {
    try await reach(route) { url in
      var request = request(method, url, body, 600)
      request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
      let (bytes, response) = try await session.bytes(for: request)
      return ((response as? HTTPURLResponse)?.statusCode ?? 0, bytes.lines)
    }
  }

  // MARK: - Pairing

  private func setPaired(_ paired: Bool) {
    isPaired = paired
    if !paired {
      state = .unpaired
    } else if state == .unpaired || state == .pairing {
      state = .checking
    }
  }

  /// Pairs with the text of the PC's QR code. It gives the words of the PC's sync chain, nil when the pairing failed.
  func pair(_ payload: String) async -> String? {
    guard state == .unpaired else { return nil }
    note = ""
    state = .pairing
    return await finishPairing(payload)
  }

  /// Pairs with the code that the PC shows for typing.
  func pair(typed code: String) async -> String? {
    guard state == .unpaired else { return nil }
    note = ""
    state = .pairing
    let found = await call("POST", "code", ["code": code], timeout: 300)
    guard found.isOK, let payload = found.json["payload"] as? String else { return failPairing(found) }
    return await finishPairing(payload)
  }

  private func finishPairing(_ payload: String) async -> String? {
    guard payload.hasPrefix(Self.codePrefix) else {
      note = Words.notACode
      state = .unpaired
      return nil
    }
    let paired = await call("POST", "pair", ["payload": payload, "name": UIDevice.current.name], timeout: 300)
    guard paired.isOK else { return failPairing(paired) }
    newUntil = .now + Self.patience.newPC
    setPaired(true)
    return (paired.json["seed"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func failPairing(_ reply: Reply) -> String? {
    note = Words.linkError(reply.said ?? reply.problem)
    state = .unpaired
    return nil
  }

  func say(_ note: String) { self.note = note }

  func unpair() async {
    waiting?.cancel()
    state = .disconnecting
    let reply = await call("POST", "unpair", [:])
    guard reply.isOK else {
      note = reply.problem
      return state = .unreachable(last: nil)
    }
    setPaired(false)
  }

  // MARK: - Whether the PC answers

  private var mayAsk: Bool { isPaired && state != .pairing && state != .disconnecting }

  /// Asks the PC whether it is there. `quietly`: nobody waits for the answer, so nothing on the screen shows it.
  func check(quietly: Bool = false) async {
    guard mayAsk else { return }
    if !quietly { state = .checking }
    if state == .checking { giveUpLater() }
    guard !isAsking else { return }
    isAsking = true
    // It goes on when the page that asked is closed.
    await Task {
      await take(call("POST", "check", [:], timeout: 150))
      isAsking = false
    }.value
  }

  /// What the link knows of the PC now, without asking it.
  func look() async {
    guard mayAsk, state != .asComputer else { return }
    let reply = await call("GET", "status", timeout: 5)
    guard reply.isOK else { return }
    if reply.json["reachable"] as? Bool == true {
      await take(reply)
    } else if state == .connected {
      Task { await check() }  // One lost answer: it gets its time again.
    }
  }

  private func take(_ reply: Reply) async {
    guard mayAsk else { return }
    guard reply.isOK, reply.json["reachable"] as? Bool == true else {
      waiting?.cancel()
      state = .unreachable(last: Self.last(reply))
      return
    }
    if !isKnown {
      // The PC tells a phone from a computer by the code that it was paired with.
      let chats = await call("GET", "agent/conversations")
      guard mayAsk else { return }
      isKnown = !chats.isUnreached
      if chats.code == 403, chats.said?.contains("linked computer") == true {
        isKnown = false
        waiting?.cancel()
        state = .asComputer
        return
      }
    }
    waiting?.cancel()
    state = .connected
  }

  /// Says that the PC does not answer after a while. The answer still counts when it comes.
  private func giveUpLater() {
    waiting?.cancel()
    waiting = Task {
      var end = ContinuousClock.now + Self.patience.tor
      var isTorUp = false
      while .now < end {
        let wasTorUp = isTorUp
        isTorUp = await call("GET", "status", timeout: 5).json["tor_progress"] as? Int == 100
        if isTorUp, !wasTorUp { end = max(.now + Self.patience.pc, newUntil) }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, state == .checking else { return }
      }
      let status = await call("GET", "status", timeout: 5)
      guard !Task.isCancelled, state == .checking else { return }
      state = .unreachable(last: Self.last(status))
    }
  }

  private static func last(_ reply: Reply) -> Date? {
    let last = reply.json["last_ok"] as? TimeInterval ?? 0
    return last > 0 ? Date(timeIntervalSince1970: last) : nil
  }
}
