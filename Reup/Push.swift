import ActivityKit
import Foundation
import UIKit
import UserNotifications

/// Apple push: this phone's two addresses (one for ordinary alerts, one for starting live cards) and what the signing certificate allows.
@MainActor final class Push {
    static let shared = Push()
    private(set) var alert = ""
    private(set) var start = ""
    private(set) var problem = ""
    let team: String
    let sandbox: Bool
    private let allowed: Bool?
    private var started = false

    private init() {
        // Sideloaded apps carry their signing profile inside.
        var p: [String: Any] = [:]
        if let u = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: u),
           let a = d.range(of: Data("<?xml".utf8)), let b = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex) {
            p = (try? PropertyListSerialization.propertyList(from: d[a.lowerBound..<b.upperBound], format: nil)) as? [String: Any] ?? [:]
        }
        let e = p["Entitlements"] as? [String: Any], env = e?["aps-environment"] as? String
        team = (p["TeamIdentifier"] as? [String])?.first ?? ""
        sandbox = env == "development"
        allowed = p.isEmpty ? nil : env != nil
    }

    var ready: Bool { !alert.isEmpty && !start.isEmpty }
    var tokens: [String: String] { ["alert": alert, "start": start] }

    /// One plain line about whether pushes can work with this signing.
    var state: (ok: Bool, text: String) {
        if ready { return (true, "Works. Apple gave this phone its push addresses.") }
        if allowed == false { return (false, "The certificate Reup was signed with doesn't include push notifications.") }
        if !problem.isEmpty { return (false, problem) }
        if !alert.isEmpty { return (false, ActivityAuthorizationInfo().areActivitiesEnabled ? "Waiting for the live card address. This can take a minute." : "Turn on Live Activities for Reup in iPhone Settings.") }
        return (false, "Waiting for Apple. Check that notifications are allowed.")
    }

    func begin() {
        UIApplication.shared.registerForRemoteNotifications()
        guard !started else { return }
        started = true
        Task {
            for await t in Activity<ReupCard>.pushToStartTokenUpdates {
                start = t.map { String(format: "%02x", $0) }.joined()
                changed()
            }
        }
        // A card just arrived by push. iPhone allows only a few at once, so let the oldest go.
        Task {
            for await a in Activity<ReupCard>.activityUpdates {
                Cards.born[a.attributes.key] = Date()
                await Cards.trim()
                Engine.shared.cardArrived()
            }
        }
    }

    func got(_ t: Data) {
        problem = ""
        alert = t.map { String(format: "%02x", $0) }.joined()
        changed()
    }

    func failed(_ e: Error) {
        let n = e as NSError
        problem = n.code == 3000 || n.localizedDescription.contains("aps-environment") ? "Reup was signed without the push permission. Sign it again with a certificate and profile that include push notifications." : "Apple said no: \(n.localizedDescription)"
        Engine.shared.objectWillChange.send()
        Engine.shared.sendStatus()
    }

    private func changed() {
        Engine.shared.objectWillChange.send()
        Online.shared.send(Engine.shared.savedState, now: true)
        Engine.shared.sendStatus()
    }
}

/// Live cards started by push, one per sale or offer. Everything after the start happens here on the phone.
@MainActor enum Cards {
    private typealias A = Activity<ReupCard>
    private static var all: [A] { A.activities.filter { $0.attributes.key != "hub" } }
    /// When cards arrived. The push can beat Reup's own mailbox by a moment, so a brand new card is left alone.
    static var born: [String: Date] = [:]
    private static func up(_ a: A) -> Bool { a.activityState == .active || a.activityState == .stale }

    /// Makes the cards on screen match what is still open in Reup.
    static func sync(_ want: [Card], _ look: Look) async {
        for a in all {
            guard let c = want.first(where: { $0.id == a.attributes.key }) else {
                if Date().timeIntervalSince(born[a.attributes.key] ?? .distantPast) > 30 { await a.end(nil, dismissalPolicy: .immediate) }
                continue
            }
            guard up(a) else { continue }
            let s = ReupCard.ContentState(cards: [c], look: look)
            if let e = c.exp, e > 0 {
                // You have seen this offer: iPhone removes it at that time by itself, even if Reup is closed.
                await a.end(.init(state: s, staleDate: nil), dismissalPolicy: .after(Date(timeIntervalSince1970: e / 1000)))
            } else if a.content.state != s {
                await a.update(.init(state: s, staleDate: nil))
            }
        }
    }

    static func end(_ key: String) async { for a in all where a.attributes.key == key { await a.end(nil, dismissalPolicy: .immediate) } }

    static func trim() async {
        let l = all.filter(up)
        guard l.count > 4 else { return }
        // Newest first; uid numbers grow over time.
        for a in l.sorted(by: { $0.attributes.key.compare($1.attributes.key, options: .numeric) == .orderedDescending }).dropFirst(4) { await a.end(nil, dismissalPolicy: .immediate) }
    }

    #if DEBUG
    /// Starts a card from the exact message the checker sends, to prove iPhone can read it.
    static func trial(_ json: String) {
        do {
            let o = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], aps = o?["aps"] as? [String: Any] ?? [:]
            func part<T: Decodable>(_ k: String) throws -> T { try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: aps[k] ?? [:])) }
            let at: ReupCard = try part("attributes"), st: ReupCard.ContentState = try part("content-state")
            guard aps["attributes-type"] as? String == String(describing: ReupCard.self) else { reupLog.error("trial: wrong type name"); return }
            _ = try A.request(attributes: at, content: .init(state: st, staleDate: nil))
            reupLog.notice("trial card=\(at.key, privacy: .public) headline=\(st.cards.first?.headline ?? "-", privacy: .public)")
        } catch { reupLog.error("trial failed: \(String(describing: error), privacy: .public)") }
    }
    #endif
}
