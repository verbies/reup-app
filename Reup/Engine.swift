import ActivityKit
import BackgroundTasks
import JavaScriptCore
import SwiftUI
import UserNotifications

/// Connects the page, the mailbox, notifications and Live Activities.
@MainActor final class Engine: ObservableObject {
    static let shared = Engine()
    nonisolated static let refreshID = "com.reup.app.mail"
    nonisolated static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reup", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    @Published var showMailSetup = false
    weak var web: WebController?
    private(set) var mailError: String?
    private var busy = false
    private var notif = "ask"
    private var acts: [[String: String]] = []
    private var openLater: String?
    private var icon: String?
    private var timer: Timer?
    private var launched = Date()
    private var lastUpdateCheck = Date.distantPast
    private let store = UserDefaults.standard

    private init() { acts = store.array(forKey: "acts") as? [[String: String]] ?? [] }

    // MARK: saved files

    private func file(_ n: String) -> URL { Engine.folder.appendingPathComponent(n) }
    var savedState: String? { try? String(contentsOf: file("state.json"), encoding: .utf8) }
    private var pending: [[String: Any]] {
        get { (try? Data(contentsOf: file("pending.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? [] }
        set { try? JSONSerialization.data(withJSONObject: newValue).write(to: file("pending.json"), options: .atomic) }
    }
    private var log: [[String: Any]] {
        get { (try? Data(contentsOf: file("log.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? [] }
        set { try? JSONSerialization.data(withJSONObject: newValue).write(to: file("log.json"), options: .atomic) }
    }

    // MARK: app life

    func becameActive() {
        LiveCards.endTests()
        applyIcon()
        Task {
            await askForNotifications(onlyIfNew: true)
            sendStatus()
            await checkMail()
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in await Engine.shared.checkMail() } }
        if Date().timeIntervalSince(lastUpdateCheck) > 300 {
            lastUpdateCheck = Date()
            Task { if await Pages.update(), Date().timeIntervalSince(launched) < 20 { web?.load() } }
        }
    }

    func wentAway() {
        timer?.invalidate()
        launched = .distantPast
        scheduleRefresh()
    }

    func scheduleRefresh() {
        guard Mailbox.account != nil else { return }
        let r = BGAppRefreshTaskRequest(identifier: Engine.refreshID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    // MARK: page messages

    func fromPage(_ t: String, _ b: [String: Any]) {
        func str(_ k: String) -> String { b[k] as? String ?? "" }
        switch t {
        case "ready":
            sendStatus()
            sendPending()
            if !acts.isEmpty, web?.tell(["t": "acts", "acts": acts]) == true { acts = []; store.removeObject(forKey: "acts") }
            if let k = openLater { openLater = nil; openCard(k) }
        case "state":
            if !str("s").isEmpty { try? str("s").write(to: file("state.json"), atomically: true, encoding: .utf8) }
        case "ack":
            let done = Set(b["uids"] as? [String] ?? [])
            pending = pending.filter { !done.contains($0["uid"] as? String ?? "") }
        case "live":
            // Wait until the page has taken in everything found in the background.
            guard pending.isEmpty, acts.isEmpty else { return }
            LiveCards.sync(cards: decode(str("cards")) ?? [], done: decode(str("done")) ?? [], look: decode(str("look")) ?? Look())
        case "notify":
            post(id: str("id"), title: str("title"), body: str("body"))
        case "test":
            post(id: "test", title: "Offer $9: Cuban link bracelet", body: "This is a test. Listed at $12, 25% off", after: 5)
            LiveCards.test(look: decode(str("look")) ?? Look())
        case "askNotif":
            Task { await askForNotifications(onlyIfNew: false); sendStatus() }
        case "icon":
            icon = str("name")
            applyIcon()
        case "mailSetup": showMailSetup = true
        case "mailOff":
            Mailbox.forget()
            mailError = nil
            log = []
            sendStatus()
        case "mailCheck": Task { await checkMail() }
        case "open": if let u = URL(string: str("url")) { openShortcut(u) }
        default: break
        }
    }

    private func decode<T: Decodable>(_ s: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(s.utf8)) }

    func sendStatus() {
        var m: [String: Any] = ["t": "status", "notif": notif, "live": ActivityAuthorizationInfo().areActivitiesEnabled, "log": log, "mail": NSNull()]
        if let a = Mailbox.account {
            m["mail"] = ["on": 1, "user": a.user, "last": store.double(forKey: "mailChecked"), "err": mailError ?? "", "busy": busy ? 1 : 0] as [String: Any]
        }
        web?.tell(m)
    }

    private func sendPending() {
        let p = pending
        if !p.isEmpty { web?.tell(["t": "mail", "events": p]) }
    }

    func openShortcut(_ u: URL) {
        guard u.scheme == "shortcuts" else { return }
        UIApplication.shared.open(u)
    }

    func open(_ u: URL) {
        guard u.scheme == "reup" else { return }
        openCard(URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "k" }?.value ?? "")
    }

    func openCard(_ key: String) {
        if key.isEmpty || key.hasPrefix("test") { return }
        if web?.tell(["t": "open", "key": key]) != true { openLater = key }
    }

    // MARK: icon

    private func applyIcon() {
        guard let icon, UIApplication.shared.applicationState == .active, UIApplication.shared.supportsAlternateIcons,
              icon.range(of: "^[a-z]+-[a-z]+$", options: .regularExpression) != nil else { return }
        let n = icon == "plum-purple" ? nil : "Icon-" + icon
        if UIApplication.shared.alternateIconName != n { UIApplication.shared.setAlternateIconName(n) { e in if let e { print("icon", e) } } }
    }

    // MARK: notifications

    func askForNotifications(onlyIfNew: Bool) async {
        let c = UNUserNotificationCenter.current()
        var s = await c.notificationSettings().authorizationStatus
        if s == .notDetermined {
            _ = try? await c.requestAuthorization(options: [.alert, .sound, .badge])
            s = await c.notificationSettings().authorizationStatus
        } else if s == .denied, !onlyIfNew, let u = URL(string: UIApplication.openNotificationSettingsURLString) {
            await UIApplication.shared.open(u)
        }
        notif = s == .notDetermined ? "ask" : s == .denied ? "denied" : "granted"
    }

    private func post(id: String, title: String, body: String, after: Double = 0) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.interruptionLevel = .active
        c.userInfo = ["key": id]
        let t = after > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: after, repeats: false) : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: t))
    }

    /// A button on the Lock Screen card.
    func lockScreenButton(_ act: String, _ key: String) async {
        await LiveCards.finish(key, reposted: act == "repost")
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key])
        let a = ["act": act, "key": key]
        // The page may be gone or not have seen this sale yet, so hand it over after any waiting mail.
        sendPending()
        if web?.tell(["t": "acts", "acts": [a]]) != true { acts.append(a); store.set(acts, forKey: "acts") }
    }

    // MARK: mail

    private struct Found: Decodable {
        struct Note: Decodable { var id: String; var title: String; var body: String }
        var notes: [Note]
        var cards: [Card]
    }

    @discardableResult func checkMail() async -> Int {
        guard !busy, let a = Mailbox.account else { return 0 }
        busy = true
        defer { busy = false; sendStatus() }
        do {
            let r = try await Mailbox.fetch(a)
            mailError = nil
            store.set(Date().timeIntervalSince1970 * 1000, forKey: "mailChecked")
            guard !r.mails.isEmpty else { Mailbox.remember(r); return 0 }
            let now = Date().timeIntervalSince1970 * 1000
            let mails = r.mails.map { ["uid": $0.uid, "raw": $0.raw, "old": $0.old, "now": now] as [String: Any] }
            guard let js = JSContext(), let src = try? String(contentsOf: Pages.dir.appendingPathComponent("core.js"), encoding: .utf8),
                  let md = try? JSONSerialization.data(withJSONObject: mails), let pd = try? JSONSerialization.data(withJSONObject: pending) else { return 0 }
            js.evaluateScript(src)
            guard let out = js.objectForKeyedSubscript("Reup")?.invokeMethod("background", withArguments: [savedState ?? "", String(decoding: pd, as: UTF8.self), String(decoding: md, as: UTF8.self)])?.toString(),
                  js.exception == nil, let o = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
                mailError = "Couldn't read the emails"
                return 0
            }
            let events = o["events"] as? [[String: Any]] ?? []
            pending += events
            log = Array(((o["log"] as? [[String: Any]] ?? []).reversed() + log).prefix(20))
            Mailbox.remember(r)
            if let f: Found = decode(out) {
                for n in f.notes { post(id: n.id, title: n.title, body: n.body) }
                let s = savedState.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let look: Look = (s?["look"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look()
                if ((s?["on"] as? [String: Any])?["la"] as? Int ?? 1) != 0 { LiveCards.add(Array(f.cards.suffix(3)), look: look) }
            }
            sendPending()
            return events.count
        } catch {
            mailError = (error as? Mailbox.Problem)?.text ?? "Couldn't reach the mail server"
            return 0
        }
    }
}

/// Starts, updates and ends the Lock Screen cards.
@MainActor enum LiveCards {
    private typealias A = Activity<ReupAttributes>
    /// Cards already shown once. If you swipe one away it stays away.
    private static var shown: [String] {
        get { UserDefaults.standard.stringArray(forKey: "shownCards") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "shownCards") }
    }

    private static func running() -> [A] { A.activities.filter { $0.activityState == .active || $0.activityState == .stale } }

    static func add(_ cards: [Card], look: Look) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        for c in cards where !shown.contains(c.id) {
            do {
                _ = try A.request(attributes: ReupAttributes(key: c.id), content: .init(state: .init(card: c, look: look), staleDate: nil))
                shown.append(c.id)
            } catch { print("live activity", error) }
        }
    }

    static func sync(cards: [Card], done: [Card], look: Look) {
        for a in running() where !a.attributes.key.hasPrefix("test") {
            let k = a.attributes.key
            if let c = cards.first(where: { $0.id == k }) {
                let s = ReupAttributes.ContentState(card: c, look: look)
                if a.content.state != s { Task { await a.update(.init(state: s, staleDate: nil)) } }
            } else if let c = done.first(where: { $0.id == k }) {
                Task { await a.end(.init(state: .init(card: c, look: look), staleDate: nil), dismissalPolicy: .after(Date() + 60)) }
            } else {
                Task { await a.end(nil, dismissalPolicy: .immediate) }
            }
        }
        add(cards, look: look)
    }

    static func finish(_ key: String, reposted: Bool) async {
        for a in running() where a.attributes.key == key {
            if reposted {
                var s = a.content.state
                s.card.kind = "live"; s.card.status = "Complete"; s.card.left = "Step 3/3: live again"; s.card.right = "100%"
                s.card.seg = 3; s.card.on = 3; s.card.now = 0
                await a.end(.init(state: s, staleDate: nil), dismissalPolicy: .after(Date() + 60))
            } else {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    static func test(look: Look) {
        let k = "test-\(Int(Date().timeIntervalSince1970))"
        add([Card(id: k, kind: "offer", title: "Cuban link bracelet", art: "bracelet", item: 0, status: "Offer $9", left: "Test, listed $12", right: "25% off", seg: 0, on: 0, now: 0, pct: 75)], look: look)
    }

    static func endTests() {
        for a in running() where a.attributes.key.hasPrefix("test") { Task { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}
