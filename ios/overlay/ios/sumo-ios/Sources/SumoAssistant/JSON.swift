// Copyright 2026 Amplified Architect

import Foundation

typealias JSONObject = [String: Any]

enum JSON {
  static func object(_ text: String) -> JSONObject { object(Data(text.utf8)) }

  static func object(_ data: Data) -> JSONObject {
    (try? JSONSerialization.jsonObject(with: data)) as? JSONObject ?? [:]
  }

  static func data(_ value: Any) -> Data {
    let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
    return (try? JSONSerialization.data(withJSONObject: value, options: options)) ?? Data()
  }

  static func text(_ value: Any) -> String { String(decoding: data(value), as: UTF8.self) }
}
