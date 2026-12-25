import ActivityKit
import AppIntents
import SwiftUI

/// One sale, offer or low-stock card. Written by core.js so its wording can change without a new IPA.
struct Card: Codable, Hashable {
    var id: String
    var kind: String
    var title: String
    var art: String
    var item: Int
    var status: String
    var left: String
    var right: String
    var seg: Int
    var on: Int
    var now: Int
    var pct: Int
}

struct Look: Codable, Hashable {
    var bg = "#070b16", card = "#0f1526", ink = "#f4f7ff", mute = "#97a3bd", ac = "#5b9dff"
    var btn = "#2b68d6", on = "#ffffff", ok = "#66d16f", warn = "#ffb938", of = "#b98cff"
    var grid = 24
    var icon = "plum-purple"
    var glass = false
}

struct ReupAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var card: Card
        var look: Look
    }
    var key: String
}

/// Filled in by the app when it launches. The widget never runs it.
enum ReupHook {
    @MainActor static var act: ((_ act: String, _ key: String) async -> Void)?
}

/// The buttons on the Lock Screen card. Runs inside the app, without opening it.
struct ReupButtonIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Update a Reup card"
    static var isDiscoverable = false

    @Parameter(title: "Action") var act: String
    @Parameter(title: "Card") var key: String

    init() {}
    init(act: String, key: String) {
        self.act = act
        self.key = key
    }

    @MainActor func perform() async throws -> some IntentResult {
        await ReupHook.act?(act, key)
        return .result()
    }
}

extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        let v = UInt64(h, radix: 16) ?? 0
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}
