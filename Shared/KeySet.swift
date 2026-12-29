import Foundation
import Security

/// Everything the Reup keyboard remembers. The same text is used in the keyboard's own storage, on the clipboard and in saved files.
struct KeySet: Codable {
    struct Item: Codable, Equatable {
        var id = UUID().uuidString
        var name = ""
        /// Exactly what was pasted, line breaks and all.
        var text = ""
    }

    var app = "reup-keys"
    /// When it last changed, in milliseconds. The newest copy wins.
    var at = 0.0
    /// "keys" when the keyboard wrote it, "app" when Reup did.
    var by = "keys"
    /// "look" when only the colors and shapes are meant, not the items.
    var only = ""
    var items: [Item] = []
    var theme = "midnight"
    var pat = "grid"
    var go = 24.0
    var style = "tag"
    var hl = 50.0
    var peek = true
    var tall = false
    var buzz = true

    init() {}

    /// Missing or odd values fall back, so an older or edited file still loads.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        app = try c.decode(String.self, forKey: .app)
        guard app == "reup-keys" else { throw DecodingError.dataCorruptedError(forKey: .app, in: c, debugDescription: "Not a Reup keyboard file") }
        func get<T: Decodable>(_ k: CodingKeys, _ or: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? or }
        at = get(.at, 0.0)
        by = get(.by, "app")
        only = get(.only, "")
        items = get(.items, [])
        theme = get(.theme, "midnight")
        pat = get(.pat, "grid")
        go = min(max(get(.go, 24.0), 0), 60)
        style = get(.style, "tag")
        hl = min(max(get(.hl, 50.0), 0), 100)
        peek = get(.peek, true)
        tall = get(.tall, false)
        buzz = get(.buzz, true)
    }

    static func read(_ s: String?) -> KeySet? {
        guard let s, s.contains("reup-keys") else { return nil }
        return try? JSONDecoder().decode(KeySet.self, from: Data(s.utf8))
    }

    var json: String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Takes over the colors and shapes of another copy.
    mutating func wear(_ o: KeySet) {
        theme = o.theme
        pat = o.pat
        go = o.go
        style = o.style
        hl = o.hl
    }
}

/// Some certificates let Reup and its keyboard share a Keychain entry. When this one does, the two stay in step by themselves.
/// When it doesn't, reading simply finds nothing, and the clipboard or a file does the job.
enum KeyVault {
    private static var q: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "reup.keys", kSecAttrAccount as String: "set"] }

    static func read() -> KeySet? {
        var a = q
        a[kSecReturnData as String] = true
        var o: CFTypeRef?
        guard SecItemCopyMatching(a as CFDictionary, &o) == errSecSuccess, let d = o as? Data else { return nil }
        return KeySet.read(String(decoding: d, as: UTF8.self))
    }

    static func write(_ s: KeySet) {
        let v: [String: Any] = [kSecValueData as String: Data(s.json.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(q as CFDictionary, v as CFDictionary) == errSecItemNotFound { SecItemAdd(q.merging(v) { $1 } as CFDictionary, nil) }
    }
}
