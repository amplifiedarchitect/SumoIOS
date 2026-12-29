// Copyright 2026 Amplified Architect

import Foundation
import SumoLinkCore

/// SumoLink's server inside the app: it holds the connection to each PC and answers the app on 127.0.0.1.
@MainActor final class LinkServer {
  /// The address that Sync is built with, which is PC 0's. Another port serves when this one is taken.
  private nonisolated static let syncPort: Int32 = 47830
  private nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "SumoLink", directoryHint: .isDirectory)

  /// Gets the messages of a PC's agent for the browser: the connection, and its text or nil when it is over.
  static var receive: ((Int64, String?) -> Void)?

  private var started: Task<Void, any Error>?
  private var links: [Int: Task<URL, any Error>] = [:]
  private var starts = 0

  /// The PCs that this phone was paired with before. PC 0 keeps its files where a phone with one PC does.
  static func paired() -> [Int] {
    let others = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "pcs").path)) ?? []
    return ([0] + others.compactMap(Int.init))
      .filter { FileManager.default.fileExists(atPath: folder(of: $0).appending(path: "state.bin").path) }
      .sorted()
  }

  private nonisolated static func folder(of pc: Int) -> URL {
    pc == 0 ? folder : folder.appending(path: "pcs/\(pc)", directoryHint: .isDirectory)
  }

  /// The address of the routes to a PC, and the number of the start that it belongs to.
  func address(of pc: Int) async throws -> (url: URL, number: Int) {
    let number = starts
    let started = started ?? Task { try await Self.start() }
    self.started = started
    let link =
      links[pc]
      ?? Task {
        try await started.value
        return try await Self.open(pc)
      }
    links[pc] = link
    do {
      return (try await link.value, number)
    } catch {
      if number == starts {
        self.started = nil
        links[pc] = nil
      }
      throw error
    }
  }

  /// Starts again when iOS closed the server while Sumo was in the background. All links share it.
  func restart(_ number: Int) {
    guard number == starts else { return }
    starts += 1
    links = [:]
    started = Task {
      await Self.stop()
      try await Self.start()
    }
  }

  /// Ends the link to a PC and removes its files. PC 0's stay: Sync and the next pairing use them.
  func remove(_ pc: Int) async {
    guard pc != 0 else { return }
    links[pc] = nil
    await Self.close(pc)
  }

  @concurrent private static func start() async throws {
    var folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    try Keychain.key("SumoLink").withUnsafeBytes { key in
      folder.path.withCString { path in
        SumoLinkStart(
          UnsafeMutablePointer(mutating: path),
          UnsafeMutablePointer(mutating: key.bindMemory(to: UInt8.self).baseAddress)
        ) { connection, message in
          let text = message.map { String(cString: $0) }
          DispatchQueue.main.async { LinkServer.receive?(connection, text) }
        }
      }
    }
  }

  @concurrent private static func open(_ pc: Int) async throws -> URL {
    var problem: UnsafeMutablePointer<CChar>?
    let port = SumoLinkOpen(Int32(pc), pc == 0 ? syncPort : 0, &problem)
    guard port > 0 else {
      defer { free(problem) }
      throw AssistantError(problem.map { String(cString: $0) } ?? "SumoLink did not start")
    }
    let secret = try String(contentsOf: folder(of: pc).appending(path: "secret"), encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return URL(string: "http://127.0.0.1:\(port)/link/\(secret)/")!
  }

  @concurrent private static func close(_ pc: Int) async {
    SumoLinkClose(Int32(pc))
    try? FileManager.default.removeItem(at: folder(of: pc))
  }

  @concurrent private static func stop() async {
    SumoLinkStop()
  }

  static func send(_ message: String, to connection: Int64) {
    message.withCString { SumoLinkSend(connection, UnsafeMutablePointer(mutating: $0)) }
  }
}
