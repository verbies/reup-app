import ActivityKit
import Foundation
import os

let reupLog = Logger(subsystem: "com.reup.app", category: "live")

/// The single Reup live card. iPhone ends any live card after 8 hours, so it is renewed whenever Reup or its Shortcut runs.
@MainActor enum Hub {
    private typealias A = Activity<HubAttributes>
    private static var current: A? { A.activities.first { $0.activityState == .active || $0.activityState == .stale } }

    /// Returns true when the card is really up.
    @discardableResult static func set(_ cards: [Card], _ look: Look, keep: Bool, alert: (String, String)? = nil) async -> Bool {
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled, was = current == nil ? "none" : "up"
        reupLog.notice("set cards=\(cards.count) keep=\(keep) alert=\(alert != nil) allowed=\(allowed) card=\(was, privacy: .public)")
        guard allowed else { return false }
        if cards.isEmpty && !keep {
            for a in A.activities { await a.end(nil, dismissalPolicy: .immediate) }
            return true
        }
        let s = HubAttributes.ContentState(cards: Array(cards.prefix(4)), look: look)
        let c = ActivityContent(state: s, staleDate: nil, relevanceScore: cards.isEmpty ? 10 : 100)
        if current == nil {
            do { _ = try A.request(attributes: HubAttributes(started: Date()), content: c) } catch {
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
    static func refresh(look: Look, on: Bool) async {
        guard on else { await set([], look, keep: false); return }
        let cards = current?.content.state.cards ?? []
        if let a = current, Date().timeIntervalSince(a.attributes.started) < 1800 { return }
        for a in A.activities { await a.end(nil, dismissalPolicy: .immediate) }
        await set(cards, look, keep: true)
    }

    static func remove(_ key: String) async {
        guard let a = current else { return }
        var s = a.content.state
        s.cards.removeAll { $0.id == key }
        if s.cards.isEmpty && Mailbox.account == nil { await a.end(nil, dismissalPolicy: .immediate) } else { await a.update(ActivityContent(state: s, staleDate: nil)) }
    }
}
