// Copyright 2026 Amplified Architect

import CryptoKit
import Foundation
import Preferences
import Shared
import os.log

/// Sumo's Shields lists: the set that ships in the app until Sumo's signed feed has a newer one.
actor SumoFilterLists {
  static let shared = SumoFilterLists()

  struct ListSet: Sendable {
    let version: String
    let folderURL: URL

    /// Every rule: network, cosmetic and scriptlet
    var rulesURL: URL { folderURL.appending(path: "sumo_scriptlets.txt") }
    /// The code of the scriptlets and redirects that the rules name
    var resourcesURL: URL { folderURL.appending(path: "sumo_resources.json") }

    var resourcesInfo: GroupedAdBlockEngine.ResourcesInfo {
      .init(localFileURL: resourcesURL, version: version)
    }
  }

  struct Manifest: Decodable {
    struct List: Decodable {
      let name: String
      let size: Int
      let sha256: String
      let gzSize: Int
      let gzSha256: String
    }

    let version: String
    let lists: [List]
  }

  enum UpdateError: Error {
    case badResponse, badSignature, badList(String)
  }

  private let bundled: ListSet
  /// Holds each downloaded set in a folder named by its version
  private let setsURL: URL
  /// Verifies the feed's manifest. A build without it keeps the lists in the app.
  private let publicKey: Curve25519.Signing.PublicKey?
  private let feedURL = URL(string: "https://amplifiedarchitect.com/sumo/filters/")!
  private let session: URLSession
  private var updates: Task<Void, Never>?

  init(
    bundled: ListSet = .init(
      version: AppInfo.appVersion,
      folderURL: Bundle.module.resourceURL!.appending(path: "ShieldsLists")
    ),
    setsURL: URL = .cachesDirectory.appending(path: "ShieldsLists"),
    publicKey: String? = Bundle.main.infoDictionary?["SumoUpdatePublicKey"] as? String,
    session: URLSession = URLSession(configuration: .ephemeral)
  ) {
    self.bundled = bundled
    self.setsURL = setsURL
    self.publicKey = publicKey.flatMap { Data(base64Encoded: $0) }
      .flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
    self.session = session
  }

  /// The newest complete set
  var current: ListSet {
    let versions = (try? FileManager.default.contentsOfDirectory(atPath: setsURL.path())) ?? []
    let newest = versions.max { $0.compare($1, options: .numeric) == .orderedAscending }
    guard let newest else { return bundled }
    return ListSet(version: newest, folderURL: setsURL.appending(path: newest))
  }

  /// Look for a newer set a minute after the start, then once a day.
  func startUpdating(onUpdate: @escaping @Sendable (ListSet) async -> Void) {
    guard updates == nil, publicKey != nil else { return }
    updates = Task(priority: .low) {
      try? await Task.sleep(for: .seconds(60))
      while !Task.isCancelled {
        let lastCheck = Preferences.Shields.lastFilterListsCheck
        if lastCheck.value.map({ Date.now.timeIntervalSince($0) >= 1.days }) ?? true {
          do {
            if let update = try await update() {
              await onUpdate(update)
            }
            lastCheck.value = .now
          } catch {
            ContentBlockerManager.log.error("Failed to update Sumo's lists: \(error)")
          }
        }
        try? await Task.sleep(for: .seconds(1.hours))
      }
    }
  }

  /// Download the feed's set if it is newer than the current one.
  /// - Returns: The new set, or nil if there is none
  func update() async throws -> ListSet? {
    guard let publicKey else { return nil }
    let current = current
    let manifestData = try await fetch("manifest.json", replacing: current)
    let signature = try await fetch("manifest.json.sig", replacing: current)
    guard
      let signature = Data(base64Encoded: signature, options: .ignoreUnknownCharacters),
      publicKey.isValidSignature(signature, for: manifestData)
    else { throw UpdateError.badSignature }

    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let manifest = try decoder.decode(Manifest.self, from: manifestData)
    guard manifest.version.compare(current.version, options: .numeric) == .orderedDescending
    else { return nil }

    let fileManager = FileManager.default
    let download = ListSet(
      version: manifest.version,
      folderURL: .temporaryDirectory.appending(path: UUID().uuidString)
    )
    try fileManager.createDirectory(at: download.folderURL, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: download.folderURL) }
    for fileURL in [download.rulesURL, download.resourcesURL] {
      let name = fileURL.lastPathComponent
      guard let list = manifest.lists.first(where: { $0.name == name }) else {
        throw UpdateError.badList(name)
      }
      let packed = try await fetch(name + ".gz", replacing: current)
      guard packed.count == list.gzSize, packed.sha256 == list.gzSha256,
        let unpacked = packed.gunzipped, unpacked.count == list.size, unpacked.sha256 == list.sha256
      else { throw UpdateError.badList(name) }
      try unpacked.write(to: fileURL)
    }

    let update = ListSet(
      version: manifest.version,
      folderURL: setsURL.appending(path: manifest.version)
    )
    try fileManager.createDirectory(at: setsURL, withIntermediateDirectories: true)
    try fileManager.moveItem(at: download.folderURL, to: update.folderURL)
    if current.version != bundled.version {
      try? fileManager.removeItem(at: current.folderURL)
    }
    return update
  }

  /// Fetch a file of the feed. On mobile data it waits until the current set is five days old.
  private func fetch(_ name: String, replacing current: ListSet) async throws -> Data {
    let made = try current.rulesURL.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    var request = URLRequest(url: feedURL.appending(path: name))
    request.allowsExpensiveNetworkAccess = made.map { Date.now.timeIntervalSince($0) > 5.days } ?? true
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.badResponse }
    return data
  }
}

extension Data {
  fileprivate var sha256: String {
    SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
  }

  /// The contents of a gzip file whose header has no optional fields, as in Sumo's feed
  fileprivate var gunzipped: Data? {
    let headerSize = 10
    let trailerSize = 8
    guard starts(with: [0x1f, 0x8b, 8, 0]), count > headerSize + trailerSize else { return nil }
    let deflated = Data(dropFirst(headerSize).dropLast(trailerSize)) as NSData
    return try? deflated.decompressed(using: .zlib) as Data
  }
}
