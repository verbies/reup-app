import ActivityKit
import AppIntents
import SwiftUI

/// One sale or offer. Written by core.js so its wording can change without a new IPA.
struct Card: Codable, Hashable {
    var id: String
    var kind: String
    var headline: String
    var art: String
    var count: Int
    var left: String
    var right: String
    var pct: Int
    var act: String
    /// When an offer leaves the card, in milliseconds. 0 means it stays.
    var exp: Double?
}

struct Look: Codable, Hashable {
    var bg = "#070b16", card = "#0f1526", ink = "#f4f7ff", mute = "#97a3bd", ac = "#5b9dff"
    var btn = "#2b68d6", on = "#ffffff", ok = "#66d16f", warn = "#ffb938", of = "#b98cff"
    var grid = 24
    var icon = "plum-purple"
    var glass = false
}

/// The one Reup live card. It stays up quietly and turns into a sale or an offer when one arrives,
/// because iPhone lets an app update a live card in the background but not start one.
struct HubAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var cards: [Card]
        var look: Look
    }
    var started: Date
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
