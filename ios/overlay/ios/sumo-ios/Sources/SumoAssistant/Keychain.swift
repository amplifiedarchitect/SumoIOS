// Copyright 2026 Amplified Architect

import Foundation
import Security

/// Sumo's own secrets in this phone's Keychain. They never leave the phone, and no backup has them.
enum Keychain {
  static func read(_ name: String) throws -> Data? {
    var found: CFTypeRef?
    let status = SecItemCopyMatching(item(name, [kSecReturnData: true]), &found)
    guard status != errSecItemNotFound else { return nil }
    try check(status)
    return found as? Data
  }

  static func write(_ data: Data, as name: String) throws {
    let status = SecItemUpdate(item(name), [kSecValueData: data] as CFDictionary)
    guard status == errSecItemNotFound else { return try check(status) }
    let access = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    try check(SecItemAdd(item(name, [kSecValueData: data, kSecAttrAccessible: access]), nil))
  }

  /// The key with that name, made when it is asked for the first time.
  static func key(_ name: String) throws -> Data {
    if let key = try read(name), key.count == 32 { return key }
    var key = Data(count: 32)
    try check(key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) })
    try write(key, as: name)
    return key
  }

  private static func item(_ name: String, _ more: [CFString: Any] = [:]) -> CFDictionary {
    let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Sumo", kSecAttrAccount: name]
    return item.merging(more) { $1 } as CFDictionary
  }

  private static func check(_ status: OSStatus) throws {
    guard status != errSecSuccess else { return }
    throw AssistantError(SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)")
  }
}
