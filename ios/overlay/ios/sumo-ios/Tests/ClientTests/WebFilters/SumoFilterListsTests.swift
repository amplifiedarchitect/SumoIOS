// Copyright 2026 Amplified Architect

import CryptoKit
import XCTest

@testable import Sumo

final class SumoFilterListsTests: XCTestCase {
  private let key = Curve25519.Signing.PrivateKey()
  private let folderURL = URL.temporaryDirectory.appending(path: UUID().uuidString)

  override func setUp() async throws {
    let bundledURL = folderURL.appending(path: "bundled")
    try FileManager.default.createDirectory(at: bundledURL, withIntermediateDirectories: true)
    try Data("bundled".utf8).write(to: bundledURL.appending(path: "sumo_scriptlets.txt"))
  }

  override func tearDown() async throws {
    Feed.files = [:]
    try FileManager.default.removeItem(at: folderURL)
  }

  func testTakesANewerSignedSet() async throws {
    let lists = makeLists(publicKey: key.publicKey)
    try publish(version: "20260102000000", rules: "||ads.example^")
    let update = try await lists.update()
    XCTAssertEqual(update?.version, "20260102000000")
    let current = await lists.current
    XCTAssertEqual(try String(contentsOf: current.rulesURL, encoding: .utf8), "||ads.example^")

    let again = try await lists.update()
    XCTAssertNil(again)

    try publish(version: "20260103000000", rules: "||more.example^")
    _ = try await lists.update()
    let sets = try FileManager.default.contentsOfDirectory(atPath: folderURL.appending(path: "sets").path())
    XCTAssertEqual(sets, ["20260103000000"])
  }

  func testRefusesASetThatIsNotSumos() async throws {
    try publish(version: "20260102000000", rules: "||ads.example^")
    let otherKey = Curve25519.Signing.PrivateKey().publicKey
    await assertRefused(makeLists(publicKey: otherKey))
  }

  func testRefusesAChangedList() async throws {
    try publish(version: "20260102000000", rules: "||ads.example^")
    Feed.files["sumo_scriptlets.txt.gz"] = gzip("@@||ads.example^")
    await assertRefused(makeLists(publicKey: key.publicKey))
  }

  func testABuildWithoutTheKeyKeepsItsLists() async throws {
    try publish(version: "20260102000000", rules: "||ads.example^")
    let update = try await makeLists(publicKey: nil).update()
    XCTAssertNil(update)
  }

  private func assertRefused(_ lists: SumoFilterLists) async {
    do {
      _ = try await lists.update()
      XCTFail("Took a set that it can't trust")
    } catch {
      let version = await lists.current.version
      XCTAssertEqual(version, "1.0")
    }
  }

  private func makeLists(publicKey: Curve25519.Signing.PublicKey?) -> SumoFilterLists {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Feed.self]
    return SumoFilterLists(
      bundled: .init(version: "1.0", folderURL: folderURL.appending(path: "bundled")),
      setsURL: folderURL.appending(path: "sets"),
      publicKey: publicKey?.rawRepresentation.base64EncodedString(),
      session: URLSession(configuration: configuration)
    )
  }

  private func publish(version: String, rules: String) throws {
    let contents = ["sumo_scriptlets.txt": rules, "sumo_resources.json": "[]"]
    var lists: [[String: Any]] = []
    for (name, text) in contents {
      let packed = gzip(text)
      Feed.files[name + ".gz"] = packed
      lists.append([
        "name": name, "size": text.utf8.count, "sha256": sha256(Data(text.utf8)),
        "gz_size": packed.count, "gz_sha256": sha256(packed),
      ])
    }
    let manifest = try JSONSerialization.data(withJSONObject: ["version": version, "lists": lists])
    Feed.files["manifest.json"] = manifest
    Feed.files["manifest.json.sig"] = try Data(
      key.signature(for: manifest).base64EncodedString().utf8
    )
  }

  private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// A gzip file with an empty checksum, which the feed's SHA-256 makes redundant
  private func gzip(_ text: String) -> Data {
    let deflated = try! (Data(text.utf8) as NSData).compressed(using: .zlib) as Data
    return Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]) + deflated + Data(count: 8)
  }
}

private final class Feed: URLProtocol {
  nonisolated(unsafe) static var files: [String: Data] = [:]

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    let file = Self.files[url.lastPathComponent]
    let response = HTTPURLResponse(
      url: url,
      statusCode: file == nil ? 404 : 200,
      httpVersion: nil,
      headerFields: nil
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: file ?? Data())
    client?.urlProtocolDidFinishLoading(self)
  }
}
