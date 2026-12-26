import ActivityKit
import Foundation
import os

let reupLog = Logger(subsystem: "com.reup.app", category: "live")

/// The single Reup live card. iPhone ends any live card after 8 hours, so it is renewed whenever Reup or its Shortcut runs.
@MainActor enum Hub {
    private typealias A = Activity<ReupCard>
    private static var mine: [A] { A.activities.filter { $0.attributes.key == "hub" } }
    private static var current: A? { mine.first { $0.activityState == .active || $0.activityState == .stale } }

    private static func ends(_ c: [Card]) -> Date? { c.compactMap { ($0.exp ?? 0) > 0 ? $0.exp : nil }.min().map { Date(timeIntervalSince1970: $0 / 1000) } }

    /// Returns true when the card is really up.
    @discardableResult static func set(_ cards: [Card], _ look: Look, keep: Bool, alert: (String, String)? = nil) async -> Bool {
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled, was = current == nil ? "none" : "up"
        reupLog.notice("set cards=\(cards.count) keep=\(keep) alert=\(alert != nil) allowed=\(allowed) card=\(was, privacy: .public)")
        guard allowed else { return false }
        if cards.isEmpty && !keep {
            for a in mine { await a.end(nil, dismissalPolicy: .immediate) }
            return true
        }
        let s = ReupCard.ContentState(cards: Array(cards.prefix(4)), look: look)
        let c = ActivityContent(state: s, staleDate: ends(cards), relevanceScore: cards.isEmpty ? 10 : 100)
        if current == nil {
            do { _ = try A.request(attributes: ReupCard(key: "hub", started: Date().timeIntervalSince1970), content: c) } catch {
                reupLog.error("start failed: \(String(describing: error), privacy: .public)")
                return false
            }
            if alert == nil { return true }
        }
        guard let a = current else { return false }
        if let alert {
            await a.update(c, alertConfiguration: AlertConfiguration(title: "\(alert.0)", body: "\(alert.1)", sound: .default))
        } else if a.content.state != s {
            await a.update(c)
        }
        reupLog.notice("now \(String(describing: a.activityState), privacy: .public) headline=\(a.content.state.cards.first?.headline ?? "-", privacy: .public)")
        return a.activityState == .active || a.activityState == .stale
    }

    /// Called when Reup comes to the front: swaps an ageing card for a new one with the same content.
    static func refresh(look: Look, on: Bool, keep: Bool) async {
        guard on else { await set([], look, keep: false); return }
        let cards = (current ?? mine.first)?.content.state.cards.filter { ($0.exp ?? 0) == 0 || $0.exp! > Date().timeIntervalSince1970 * 1000 } ?? []
        if let a = current, Date().timeIntervalSince1970 - (a.attributes.started ?? 0) < 1800 { return }
        for a in mine { await a.end(nil, dismissalPolicy: .immediate) }
        await set(cards, look, keep: keep)
    }

    /// With the waiting card hidden, a card that only holds opened offers can be told to vanish on time while Reup is asleep.
    static func leave(keep: Bool) async {
        guard !keep, let a = current, !a.content.state.cards.isEmpty, a.content.state.cards.allSatisfy({ ($0.exp ?? 0) > 0 }), let d = a.content.state.cards.compactMap(\.exp).max() else { return }
        await a.end(a.content, dismissalPolicy: .after(Date(timeIntervalSince1970: d / 1000)))
    }

    /// Puts one card in front of whatever is already up.
    static func add(_ c: Card, _ look: Look) async -> Bool {
        await set([c] + (current?.content.state.cards ?? []), look, keep: false, alert: (c.headline, c.left))
    }

    /// Rewrites one card in place, silently.
    static func change(_ c: Card) async {
        guard let a = current, let i = a.content.state.cards.firstIndex(where: { $0.id == c.id }) else { return }
        var s = a.content.state
        s.cards[i] = c
        await a.update(ActivityContent(state: s, staleDate: ends(s.cards), relevanceScore: 100))
    }

    static func remove(_ key: String, keep: Bool) async {
        guard let a = current else { return }
        var s = a.content.state
        s.cards.removeAll { $0.id == key }
        if s.cards.isEmpty && !keep { await a.end(nil, dismissalPolicy: .immediate) } else { await a.update(ActivityContent(state: s, staleDate: ends(s.cards))) }
    }
}
