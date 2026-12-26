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
    @Published var showOnline = false
    weak var web: WebController?
    private(set) var mailError: String?
    private var busy = false
    private var notif = "ask"
    private var acts: [[String: String]] = []
    private var openLater: String?
    private var icon: String?
    private var launched = Date()
    /// Until the checker has told Reup about new sales, the page can't know which live cards belong there.
    private var caughtUp = false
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
        applyIcon()
        #if DEBUG
        if let j = ProcessInfo.processInfo.environment["REUP_TEST_PUSH"] { Cards.trial(j) }
        if let j = ProcessInfo.processInfo.environment["REUP_TEST_NOTICE"] { Task { try? await Task.sleep(for: .seconds(14)); await depopAlert("Depop", j) } }
        #endif
        Task {
            await askForNotifications(onlyIfNew: true)
            Push.shared.begin()
            if !Online.shared.on { await Hub.refresh(look: currentLook, on: liveOn && Mailbox.account != nil, keep: keepIdle) }
            sendStatus()
            await catchUp()
            web?.tell(["t": "front", "on": true])
        }
        checkStep()
        Awake.shared.resume()
        Watcher.shared.start()
        if Date().timeIntervalSince(lastUpdateCheck) > 300 {
            lastUpdateCheck = Date()
            Task { if await Pages.update(), Date().timeIntervalSince(launched) < 20 { web?.load() } }
        }
    }

    func wentAway() {
        launched = .distantPast
        caughtUp = false
        web?.tell(["t": "front", "on": false])
        if Online.shared.on {
            // The checker takes over. Give it the latest list, then let iPhone put Reup to sleep.
            Watcher.shared.stop()
            let bg = UIApplication.shared.beginBackgroundTask()
            Online.shared.send(savedState, now: true)
            Task {
                await Online.shared.flush()
                UIApplication.shared.endBackgroundTask(bg)
            }
        } else {
            Task { await Hub.leave(keep: keepIdle) }
            scheduleRefresh()
        }
    }

    func scheduleRefresh() {
        guard Mailbox.account != nil, !Online.shared.on else { return }
        let r = BGAppRefreshTaskRequest(identifier: Engine.refreshID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    func mailboxChanged() {
        mailError = nil
        log = []
        sendStatus()
        Watcher.shared.restart()
        if !Online.shared.on { Task { await Hub.refresh(look: currentLook, on: liveOn && Mailbox.account != nil, keep: keepIdle) } }
    }

    /// Online alerts were just switched on or off.
    func onlineChanged() async {
        if Online.shared.on {
            Awake.shared.set(false)
            await Hub.set([], currentLook, keep: false)
        } else {
            await Cards.sync([], currentLook)
            await Hub.refresh(look: currentLook, on: liveOn && Mailbox.account != nil, keep: keepIdle)
        }
        sendStatus()
    }

    /// A live card just appeared. If you are looking at Reup, let the page have its say about it.
    func cardArrived() { if UIApplication.shared.applicationState == .active { web?.tell(["t": "front", "on": true]) } }

    /// Brings in what the checker found and which buttons you pressed while Reup was closed.
    private func catchUp() async {
        guard Online.shared.on else { return }
        guard let found = await Online.shared.sync() else { sendStatus(); return }
        caughtUp = true
        let have = Set(pending.compactMap { $0["uid"] as? String })
        pending += found.filter { !have.contains($0["uid"] as? String ?? "") }
        sendPending()
        sendActs()
        sendStatus()
    }

    private func sendActs() {
        guard !acts.isEmpty else { return }
        if web?.tell(["t": "acts", "acts": acts]) == true {
            acts = []
            store.removeObject(forKey: "acts")
        } else { store.set(acts, forKey: "acts") }
    }

    // MARK: saved settings

    private var saved: [String: Any] { savedState.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:] }
    private var liveOn: Bool { (saved["on"] as? [String: Any])?["la"] as? Int ?? 1 != 0 }
    /// Whether the quiet "Watching" card stays up between sales.
    private var keepIdle: Bool { Mailbox.account != nil && (saved["on"] as? [String: Any])?["idle"] as? Int ?? 1 != 0 && !hasAutomation }
    /// The Depop automation can start a live card by itself, so nothing needs to wait on the Lock Screen.
    private var hasAutomation: Bool { store.double(forKey: "noticeAt") > 0 }
    private var currentLook: Look { saved["look"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look() }

    // MARK: page messages

    private struct Note: Decodable { var id: String; var title: String; var body: String }

    func fromPage(_ t: String, _ b: [String: Any]) {
        func str(_ k: String) -> String { b[k] as? String ?? "" }
        switch t {
        case "ready":
            sendStatus()
            sendPending()
            sendActs()
            web?.tell(["t": "front", "on": UIApplication.shared.applicationState == .active])
            if let k = openLater { openLater = nil; openCard(k, "") }
        case "state":
            if !str("s").isEmpty { try? str("s").write(to: file("state.json"), atomically: true, encoding: .utf8) }
            if pending.isEmpty { Online.shared.send(str("s")) }
        case "ack":
            let done = Set(b["uids"] as? [String] ?? [])
            pending = pending.filter { !done.contains($0["uid"] as? String ?? "") }
            if pending.isEmpty { Online.shared.send(savedState) }
        case "live":
            // Wait until the page has taken in everything found in the background.
            guard pending.isEmpty, acts.isEmpty else { return }
            if Online.shared.on {
                guard caughtUp else { return }
                let on = b["on"] as? Bool ?? true
                Task { await Cards.sync(on ? decode(str("cards")) ?? [] : [], decode(str("look")) ?? Look()) }
                return
            }
            let note: Note? = decode(str("alert")), push = b["push"] as? Bool ?? true, on = b["on"] as? Bool ?? true
            Task { await show(decode(str("cards")) ?? [], decode(str("look")) ?? Look(), note.map { [$0] } ?? [], push: push, on: on) }
        case "test":
            let cards: [Card] = decode(str("cards")) ?? [], look: Look = decode(str("look")) ?? Look(), note: Note? = decode(str("alert")), push = b["push"] as? Bool ?? true, on = b["on"] as? Bool ?? true
            if Online.shared.on {
                func obj(_ s: String) -> Any { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) ?? [String: Any]() }
                let c = (obj(str("cards")) as? [Any])?.first ?? [String: Any](), n = obj(str("alert"))
                Task { if let e = await Online.shared.test(card: c, note: n, on: on, push: push) { web?.tell(["t": "say", "s": e]) } }
                return
            }
            let bg = UIApplication.shared.beginBackgroundTask()
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await show(cards, look, note.map { [$0] } ?? [], push: push, on: on)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                UIApplication.shared.endBackgroundTask(bg)
            }
        case "askNotif": Task { await askForNotifications(onlyIfNew: false); sendStatus() }
        case "instant": Awake.shared.set(b["on"] as? Bool ?? false)
        case "icon":
            icon = str("name")
            applyIcon()
        case "mailSetup": showMailSetup = true
        case "online": showOnline = true
        case "onlineOff":
            Task {
                do { try await Online.shared.off(); await onlineChanged() } catch { web?.tell(["t": "say", "s": "Couldn't reach the checker, so it's still on. Try again."]) }
            }
        case "mailOff":
            if Online.shared.on { web?.tell(["t": "say", "s": "Turn off online alerts first"]); return }
            Mailbox.forget()
            Awake.shared.set(false)
            mailboxChanged()
        case "mailCheck": Task { await checkMail() }
        case "inbox": inbox(str("q"), b["before"] as? Int)
        case "mailOpen": if let u = b["uid"] as? Int { openMail(u) }
        case "copy": UIPasteboard.general.string = str("s")
        case "export": web?.saveFile(str("name"), str("s"))
        case "import": web?.pickFile()
        case "go": go(str("k"), test: b["test"] as? Bool ?? false)
        default: break
        }
    }

    private func decode<T: Decodable>(_ s: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(s.utf8)) }

    func sendStatus() {
        var m: [String: Any] = ["t": "status", "notif": notif, "live": ActivityAuthorizationInfo().areActivitiesEnabled, "log": log, "instant": Awake.shared.state, "watching": Watcher.shared.connected, "online": Online.shared.status, "push": Push.shared.ready, "auto": store.bool(forKey: "autoWorks"), "notice": store.double(forKey: "noticeAt"), "mail": NSNull()]
        if let a = Mailbox.account {
            m["mail"] = ["on": 1, "user": a.user, "last": store.double(forKey: "mailChecked"), "err": mailError ?? "", "busy": busy ? 1 : 0] as [String: Any]
        }
        web?.tell(m)
    }

    private func sendPending() {
        let p = pending
        if !p.isEmpty { web?.tell(["t": "mail", "events": p]) }
    }

    // MARK: opening Depop

    func openOutside(_ u: URL) {
        guard u.scheme == "shortcuts" else { return }
        UIApplication.shared.open(u)
    }

    /// Straight into the Depop app. iPhone only accepts these links if the app is installed, so Safari never opens.
    func go(_ k: String, test: Bool = false) {
        let l = (saved["links"] as? [String: Any])?[k] as? [String: Any] ?? [:]
        let name = (l["s"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        var cut = URLComponents(string: "shortcuts://run-shortcut")!
        cut.queryItems = [URLQueryItem(name: "name", value: name)]
        if l["m"] as? String == "cut" {
            // iPhone always shows the Shortcuts app when another app starts a shortcut. An automation doesn't:
            // Reup notes what to open, steps aside, and the "Reup is closed" automation runs the shortcut unseen.
            if test || store.bool(forKey: "autoWorks") { stepAside(k); return }
            if !name.isEmpty, let c = cut.url { UIApplication.shared.open(c); return }
        }
        let home = k == "make" ? "https://www.depop.com/products/create/" : "https://www.depop.com/messages/"
        var u = URL(string: home)!
        if let x = URL(string: (l["u"] as? String ?? "").trimmingCharacters(in: .whitespaces)), x.scheme == "https", let h = x.host, h == "depop.com" || h.hasSuffix(".depop.com") { u = x }
        Task {
            // Coming from the Lock Screen, wait until Reup is really in front or iPhone ignores the request.
            for _ in 0..<20 where UIApplication.shared.applicationState != .active { try? await Task.sleep(nanoseconds: 100_000_000) }
            if await UIApplication.shared.open(u, options: [.universalLinksOnly: true]) { return }
            if await UIApplication.shared.open(URL(string: "depop://")!) { return }
            web?.tell(["t": "nolink"])
        }
    }

    private func stepAside(_ k: String) {
        store.set(k == "make" ? "post" : "offer", forKey: "step")
        store.set(Date().timeIntervalSince1970, forKey: "stepAt")
        Task {
            for _ in 0..<20 where UIApplication.shared.applicationState != .active { try? await Task.sleep(nanoseconds: 100_000_000) }
            UIApplication.shared.perform(Selector(("suspend")))
        }
    }

    /// Asked by the automation. Leaving Reup yourself gives "nothing", so the automation stops there.
    func takeStep() -> String {
        guard let s = store.string(forKey: "step"), Date().timeIntervalSince1970 - store.double(forKey: "stepAt") < 12 else { return "nothing" }
        store.removeObject(forKey: "step")
        store.set(true, forKey: "autoWorks")
        return s
    }

    /// Back in Reup with the note still there: the automation isn't set up, so use the old way next time.
    private func checkStep() {
        guard store.string(forKey: "step") != nil, Date().timeIntervalSince1970 - store.double(forKey: "stepAt") > 1.5 else { return }
        store.removeObject(forKey: "step")
        store.set(false, forKey: "autoWorks")
        web?.tell(["t": "say", "s": "The automation didn't run. Check the steps in Settings > Links."])
    }

    func open(_ u: URL) {
        guard u.scheme == "reup" else { return }
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems
        openCard(q?.first { $0.name == "k" }?.value ?? "", q?.first { $0.name == "t" }?.value ?? "")
    }

    func openCard(_ key: String, _ to: String) {
        if key.isEmpty || key.hasPrefix("mtest") { return }
        if to == "msg" || to == "make" { go(to); return }
        if web?.tell(["t": "open", "key": key]) != true { openLater = key }
    }

    // MARK: inbox

    private var finding: Task<Void, Never>?

    /// Senders and subjects answer in a moment. Looking inside every email can take a while, so that follows as a second answer.
    private func inbox(_ q: String, _ before: Int?) {
        guard let a = Mailbox.account else { return }
        finding?.cancel()
        finding = Task {
            var m: [String: Any] = ["t": "inbox", "q": q, "add": before != nil, "deep": !q.isEmpty]
            func rows(_ r: [Mailbox.Row]) -> [[String: Any]] { r.map { ["uid": $0.uid, "head": $0.head, "read": $0.read] } }
            do {
                let r = try await Mailbox.list(a, q, inside: false, before: before)
                m["rows"] = rows(r.rows)
                m["more"] = r.more
            } catch {
                m["err"] = (error as? Mailbox.Problem)?.text ?? "Couldn't reach the mail server"
                m["deep"] = false
            }
            if Task.isCancelled { return }
            web?.tell(m)
            guard !q.isEmpty, m["err"] == nil else { return }
            let r = try? await Mailbox.list(a, q, inside: true, before: before)
            if Task.isCancelled { return }
            web?.tell(["t": "inbox", "q": q, "add": true, "deep": false, "part": r == nil, "rows": rows(r?.rows ?? []), "more": m["more"] ?? false])
        }
    }

    private func openMail(_ uid: Int) {
        guard let a = Mailbox.account else { return }
        Task {
            do { web?.tell(["t": "mailBody", "uid": uid, "raw": try await Mailbox.open(a, uid)]) } catch {
                web?.tell(["t": "mailBody", "uid": uid, "err": (error as? Mailbox.Problem)?.text ?? "Couldn't reach the mail server"])
            }
        }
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

    private func post(_ n: Note, _ go: String) {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        c.sound = .default
        c.interruptionLevel = .active
        c.userInfo = ["key": n.id, "go": go]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: c, trigger: nil))
    }

    /// Live card first. The ordinary notification follows if it is switched on, or as a backup when no live card could be shown.
    private func show(_ cards: [Card], _ look: Look, _ notes: [Note], push: Bool, on: Bool) async {
        // These already come by push.
        guard !Online.shared.on else { return }
        let alert = notes.last.map { ($0.title, $0.body) }
        // The Depop app's own words may be up already.
        if var c = stand, on {
            if notes.isEmpty {
                // Nothing new, so they stay. Once you open Reup they leave after 5 minutes, like offers do.
                let now = Date().timeIntervalSince1970 * 1000
                if (c.exp ?? 0) == 0, UIApplication.shared.applicationState == .active { c.exp = now + 300_000; stand = c }
                if (c.exp ?? 0) == 0 || c.exp! > now { await Hub.set([c] + cards, look, keep: keepIdle); return }
            }
            stand = nil
            // Its email was read: swap in the real details without a second sound.
            if !notes.isEmpty, await Hub.set(cards, look, keep: keepIdle) { return }
        }
        let shown = await Hub.set(on ? cards : [], look, keep: on && keepIdle, alert: on ? alert : nil)
        for n in notes where push || (on && !shown) {
            let c = cards.first { $0.id == n.id }
            post(n, c?.kind == "offer" ? "msg" : c?.act == "repost" ? "make" : "")
        }
    }

    /// A button on the Lock Screen card.
    func lockScreenButton(_ act: String, _ key: String) async {
        if stand?.id == key { stand = nil }
        await Hub.remove(key, keep: keepIdle)
        await Cards.end(key)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key])
        let a = ["act": act, "key": key]
        // The page may be gone or not have seen this sale yet, so hand it over after any waiting mail.
        sendPending()
        if web?.tell(["t": "acts", "acts": [a]]) != true { acts.append(a); store.set(acts, forKey: "acts") }
    }

    // MARK: mail

    private struct Found: Decodable {
        var notes: [Note]
        var cards: [Card]
        var push: Bool
        var la: Bool
    }

    /// A one-off check: the button, a Shortcut, or iPhone's own background refresh.
    @discardableResult func checkMail() async -> Int {
        guard !busy, let a = Mailbox.account else { return 0 }
        busy = true
        sendStatus()
        defer { busy = false; sendStatus() }
        do { return await took(try await Mailbox.fetch(a)) } catch {
            failed(error)
            return 0
        }
    }

    private var foundAt = Date.distantPast
    /// The card with Depop's own words. It stays until its email is read, you open Reup, or you tap its button.
    private var stand: Card? {
        get { store.string(forKey: "stand").flatMap { decode($0) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }, forKey: "stand") }
    }

    private struct Notice: Decodable {
        var kind: String
        var wait: Bool
        var card: Card?
    }

    /// The Depop app just showed a notification. Its email has the item and price but can lag, so show Depop's words now and the details when they land.
    /// iPhone gives this about 30 seconds.
    func depopAlert(_ title: String, _ body: String) async {
        store.set(Date().timeIntervalSince1970 * 1000, forKey: "noticeAt")
        let end = Date().addingTimeInterval(20)
        guard let js = JSContext(), let src = try? String(contentsOf: Pages.dir.appendingPathComponent("core.js"), encoding: .utf8) else { return }
        js.evaluateScript(src)
        guard let out = js.objectForKeyedSubscript("Reup")?.invokeMethod("notice", withArguments: [savedState ?? "", title, body])?.toString(), let n: Notice = decode(out) else { return }
        log.insert(["s": title.isEmpty && body.isEmpty ? "Depop notification (no text passed on)" : "\(title) \(body)", "r": n.kind.isEmpty ? "skip" : n.kind, "n": "Depop app notification"], at: 0)
        reupLog.notice("depop alert kind=\(n.kind, privacy: .public) wait=\(n.wait)")
        // The email can also win the race.
        if Date().timeIntervalSince(foundAt) < 90 { return }
        let start = foundAt
        await checkMail()
        guard foundAt == start, n.wait else { return }
        if let c = n.card {
            stand = c
            if !(await Hub.add(c, currentLook)) {
                stand = nil
                post(Note(id: c.id, title: c.headline, body: c.left), c.kind == "offer" ? "msg" : "")
            }
        }
        while Mailbox.account != nil, foundAt == start, Date() < end {
            try? await Task.sleep(for: .seconds(3))
            await checkMail()
        }
        reupLog.notice("depop alert email=\(self.foundAt != start)")
    }

    func failed(_ e: Error) { mailError = (e as? Mailbox.Problem)?.text ?? "Couldn't reach the mail server" }

    /// Works out what new emails mean and tells you about them.
    @discardableResult func took(_ r: Mailbox.Result) async -> Int {
        mailError = nil
        store.set(Date().timeIntervalSince1970 * 1000, forKey: "mailChecked")
        let fresh = r.mails.filter { !Mailbox.seen($0, r.validity) }
        let now = Date().timeIntervalSince1970 * 1000
        guard !fresh.isEmpty else { if r.mails.isEmpty { Mailbox.remember(r) }; return 0 }
        let mails = fresh.map { ["uid": $0.uid, "raw": $0.raw, "old": $0.old, "now": now] as [String: Any] }
        func text(_ o: Any) -> String { (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
        guard let js = JSContext(), let src = try? String(contentsOf: Pages.dir.appendingPathComponent("core.js"), encoding: .utf8) else { return 0 }
        js.evaluateScript(src)
        guard let out = js.objectForKeyedSubscript("Reup")?.invokeMethod("background", withArguments: [savedState ?? "", text(pending), text(mails), text(acts)])?.toString(),
              js.exception == nil, let o = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            mailError = "Couldn't read the emails"
            return 0
        }
        let events = o["events"] as? [[String: Any]] ?? []
        pending += events
        if !events.isEmpty { foundAt = Date() }
        log = Array(((o["log"] as? [[String: Any]] ?? []).reversed() + log).prefix(20))
        Mailbox.remember(r)
        if !events.isEmpty, let f: Found = decode(out) {
            if f.notes.isEmpty { stand = nil }
            await show(f.cards, currentLook, f.notes, push: f.push, on: f.la)
        }
        sendPending()
        sendStatus()
        web?.tell(["t": "newmail"])
        return events.count
    }
}
