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
        if let j = ProcessInfo.processInfo.environment["REUP_TEST_NOTICE"] { Task {
            await Cards.sync([], currentLook)
            try? await Task.sleep(for: .seconds(14))
            for one in j.components(separatedBy: "||") {
                let hold = one.hasPrefix("~"), p = one.replacingOccurrences(of: "~", with: "").components(separatedBy: "|"), w = MailWait()
                if hold { try? await Task.sleep(for: .seconds(12)) }
                w.warm()
                let n = await depopAlert(p[0], p.last ?? "", mayHold: hold)
                _ = await waitForMail(n, w, seconds: 45)
                await reveal(n)
                await gaveUp(n)
                w.close()
            }
        } }
        #endif
        Task {
            await askForNotifications(onlyIfNew: true)
            Awake.shared.askIfNew()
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
        Awake.shared.askIfNew()
        Awake.shared.resume()
        if !Online.shared.on { Task { await Hub.refresh(look: currentLook, on: liveOn && Mailbox.account != nil, keep: keepIdle) } }
    }

    /// Online alerts were just switched on or off.
    func onlineChanged() async {
        if Online.shared.on {
            Awake.shared.resume()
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
            Awake.shared.resume()
            mailboxChanged()
        case "mailCheck": Task { await checkMail() }
        case "inbox": inbox(str("q"), b["before"] as? Int)
        case "mailOpen": if let u = b["uid"] as? Int { openMail(u) }
        case "copy": UIPasteboard.general.string = str("s")
        case "keysRead":
            // The clipboard only when you ask, because iPhone may show a paste question for it.
            let clip = b["clip"] as? Bool ?? false
            let k = clip ? KeySet.read(UIPasteboard.general.string) : KeyVault.read()
            web?.tell(["t": "keys", "s": k?.only == "" ? k!.json : "", "clip": clip, "sync": k?.by == "keys" && !clip])
        case "keysWrite":
            if let k = KeySet.read(str("s")) { KeyVault.write(k) }
            UIPasteboard.general.string = str("s")
        case "keysSettings": if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        case "export": web?.saveFile(str("name"), str("s"))
        case "import": web?.pickFile()
        case "go": go(str("k"), test: b["test"] as? Bool ?? false)
        default: break
        }
    }

    private func decode<T: Decodable>(_ s: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(s.utf8)) }

    func sendStatus() {
        var m: [String: Any] = ["t": "status", "notif": notif, "live": ActivityAuthorizationInfo().areActivitiesEnabled, "log": log, "instant": Awake.shared.state, "watching": Watcher.shared.connected, "online": Online.shared.status, "push": Push.shared.ready, "auto": store.bool(forKey: "pingWorks"), "notice": store.double(forKey: "noticeAt"), "hist": store.array(forKey: "hist") ?? [], "mail": NSNull()]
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
            // iPhone always shows the Shortcuts app when another app starts a shortcut. An automation doesn't.
            // Best: a quiet notification from Reup starts it while Reup stays on screen.
            if test || store.bool(forKey: "pingWorks") { ping(k, test: test); return }
            // Older setup: Reup notes what to open, steps aside, and the "Reup is closed" automation runs the shortcut.
            if store.bool(forKey: "autoWorks") { stepAside(k); return }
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

    nonisolated static let pingID = "reup.step."
    private var pinging = false
    /// Whether the quiet notification needs a banner before iPhone hands it to the automation. Found out by Test.
    private(set) var pingBanner: Bool { get { store.bool(forKey: "pingBanner") } set { store.set(newValue, forKey: "pingBanner") } }

    /// Starts your automation with a notification. It worked if another app takes over the screen.
    private func ping(_ k: String, test: Bool) {
        guard !pinging else { return }
        pinging = true
        Task {
            defer { pinging = false }
            for _ in 0..<20 where UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
            guard await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized else {
                web?.tell(["t": "say", "s": "Allow notifications for Reup first. The automation listens for one."])
                return
            }
            // Test tries it silently, then with a banner in case iPhone ignores silent ones while Reup is open.
            for banner in test ? [false, true] : [pingBanner] {
                pingBanner = banner
                let c = UNMutableNotificationContent(), id = Self.pingID + UUID().uuidString, t = Date()
                c.title = k == "make" ? "Open sell page" : "Open my offers"
                c.body = "Starts your shortcut"
                c.interruptionLevel = banner ? .active : .passive
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
                var left = false
                while !left, Date().timeIntervalSince(t) < 6 {
                    try? await Task.sleep(for: .milliseconds(100))
                    left = UIApplication.shared.applicationState == .background
                }
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
                reupLog.notice("ping banner=\(banner) worked=\(left) after \(Date().timeIntervalSince(t), format: .fixed(precision: 1)) s")
                store.set(left, forKey: "pingWorks")
                if left { sendStatus(); return }
            }
            sendStatus()
            web?.tell(["t": "say", "s": "The automation didn't run. Check the steps in Settings > Links."])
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
    private func show(_ cards: [Card], _ look: Look, _ notes: [Note], push: Bool, on: Bool, quiet: Bool = false) async {
        // These already come by push.
        guard !Online.shared.on else { return }
        let alert = notes.last.map { ($0.title, $0.body) }
        let all = on ? mixed(cards) : []
        // Depop's own notification already made a sound for these. Swap in the real details without a second one.
        if quiet, on, await Hub.set(all, look, keep: keepIdle) { return }
        let shown = await Hub.set(all, look, keep: on && keepIdle, alert: on ? alert : nil)
        for n in notes where push || (on && !shown) {
            let c = cards.first { $0.id == n.id }
            post(n, c?.kind == "offer" ? "msg" : c?.act == "repost" ? "make" : "")
        }
    }

    /// A button on the Lock Screen card.
    func lockScreenButton(_ act: String, _ key: String) async {
        if let i = stands.firstIndex(where: { $0.card.id == key }) {
            // Its email may still come. Remember that this one is dealt with.
            if stands[i].mail { stands[i].done = true } else { stands.remove(at: i) }
            await Hub.remove(key, keep: keepIdle)
            return
        }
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

    private var brain: (JSContext, Date)?
    /// The page's reading rules, kept ready between uses.
    private func core() -> JSContext? {
        let u = Pages.dir.appendingPathComponent("core.js"), d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date ?? .distantPast
        if let (c, t) = brain, t == d { c.exception = nil; return c }
        guard let c = JSContext(), let src = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        c.evaluateScript(src)
        brain = (c, d)
        return c
    }

    // MARK: Depop's own notifications

    /// A card made from a Depop notification. A sale or offer is swapped for the full version once its email is read.
    /// Messages and feedback have no such email, so they stay until you deal with them or have opened Reup.
    private struct Stand: Codable {
        var card: Card
        var by: String
        var at: Double
        var mail: Bool
        var done = false
        /// Not shown yet, because Reup is awake and expects to have the real details in a moment.
        var held = false
    }
    private var stands: [Stand] {
        get { store.string(forKey: "stands").flatMap { decode($0) } ?? [] }
        set { store.set((try? JSONEncoder().encode(Array(newValue.suffix(12)))).map { String(decoding: $0, as: UTF8.self) }, forKey: "stands") }
    }
    /// Sales and offers just read from email, in case Depop's notification comes second.
    private var recent: [(kind: String, by: String, at: Date)] = []

    private struct Notice: Decodable {
        var kind: String
        var by: String
        var mail: Bool
        var card: Card?
    }
    struct Waiting { var id: String?; var mail: Bool; var since: Date }

    private static func same(_ a: String, _ b: String) -> Bool { a.isEmpty || b.isEmpty || a.lowercased() == b.lowercased() }

    /// Depop's cards and the email ones together, newest first.
    private func mixed(_ cards: [Card]) -> [Card] {
        let now = Date().timeIntervalSince1970 * 1000, front = UIApplication.shared.applicationState == .active
        let clears = (saved["on"] as? [String: Any])?["offx"] as? Int ?? 1 != 0
        var l = stands.filter { now - $0.at < 86_400_000 && ($0.card.exp ?? 0 == 0 || $0.card.exp! > now) }
        // Once you have opened Reup they leave after 5 minutes, like offers do.
        if front, clears { for i in l.indices where l[i].card.exp ?? 0 == 0 { l[i].card.exp = now + 300_000 } }
        stands = l
        return (l.filter { !$0.done && !$0.held }.map(\.card) + cards).sorted { ($0.ts ?? 0) > ($1.ts ?? 0) }
    }

    /// The Depop app just showed a notification. Its words go up at once; nothing waits for the mail server.
    func depopAlert(_ title: String, _ body: String, mayHold: Bool = true) async -> Waiting {
        let t0 = Date()
        store.set(t0.timeIntervalSince1970 * 1000, forKey: "noticeAt")
        guard let js = core() else { return Waiting(id: nil, mail: true, since: t0) }
        guard let out = js.objectForKeyedSubscript("Reup")?.invokeMethod("notice", withArguments: [savedState ?? "", title, body])?.toString(), let n: Notice = decode(out) else { return Waiting(id: nil, mail: true, since: t0) }
        log = Array(([["s": title.isEmpty && body.isEmpty ? "Depop notification (no text passed on)" : "\(title) \(body)", "r": n.kind.isEmpty ? "skip" : n.kind, "n": "Notification from the Depop app"]] + log).prefix(20))
        reupLog.notice("depop alert kind=\(n.kind, privacy: .public) mail=\(n.mail)")
        sendStatus()
        // The email can win the race.
        if n.mail, let i = recent.firstIndex(where: { $0.kind == n.kind && Self.same($0.by, n.by) && Date().timeIntervalSince($0.at) < 120 }) {
            recent.remove(at: i)
            return Waiting(id: nil, mail: false, since: t0)
        }
        guard var c = n.card else { return Waiting(id: nil, mail: n.mail && Mailbox.account != nil, since: t0) }
        if n.mail, Mailbox.account == nil { c.left = "Tap to open Depop" }
        if !n.mail {
            // Emails become events in the page. Messages and feedback don't, so remember them for the list of past notifications.
            let h: [String: Any] = ["ts": t0.timeIntervalSince1970 * 1000, "kind": c.kind, "t": c.headline, "s": c.left.hasPrefix("Tap to") ? "" : c.left]
            store.set(Array(([h] + (store.array(forKey: "hist") as? [[String: Any]] ?? [])).prefix(40)), forKey: "hist")
            sendStatus()
        }
        let hold = mayHold && n.mail && Awake.shared.checking
        stands.append(Stand(card: c, by: n.by, at: t0.timeIntervalSince1970 * 1000, mail: n.mail, held: hold))
        if hold {
            reupLog.notice("depop alert held, Reup is checking by itself")
            return Waiting(id: c.id, mail: true, since: t0)
        }
        if !(await Hub.add(c, currentLook)) { post(Note(id: c.id, title: c.headline, body: c.left), c.kind == "offer" || c.kind == "msg" ? "msg" : "") }
        reupLog.notice("depop alert shown after \(Date().timeIntervalSince(t0), format: .fixed(precision: 2)) s")
        return Waiting(id: c.id, mail: n.mail && Mailbox.account != nil, since: t0)
    }

    /// Reup was awake but the email still isn't in, so show Depop's words after all.
    func reveal(_ w: Waiting) async {
        guard let id = w.id, let i = stands.firstIndex(where: { $0.card.id == id && $0.held }) else { return }
        stands[i].held = false
        let c = stands[i].card
        if !(await Hub.add(c, currentLook)) { post(Note(id: c.id, title: c.headline, body: c.left), c.kind == "offer" ? "msg" : "") }
    }

    private func open(_ w: Waiting) -> Bool { w.id.map { id in stands.contains { $0.card.id == id } } ?? w.mail }

    /// Holds the mailbox open until the email behind a card is read. True when there is nothing left to wait for.
    func waitForMail(_ w: Waiting, _ m: MailWait, seconds: Double, tick: ((Double) -> Void)? = nil) async -> Bool {
        guard w.mail else { return true }
        let start = Date()
        while open(w), let a = Mailbox.account {
            let gone = Date().timeIntervalSince(start)
            // A notification Reup didn't recognise gets one good look, no more.
            if gone >= seconds || w.id == nil && gone > 8 { return w.id == nil }
            tick?(gone)
            await m.step(a, min(Date().timeIntervalSince(w.since) < 90 ? 2 : 5, max(1, seconds - gone)))
        }
        return true
    }

    /// The email still isn't here. The next check picks it up; until then don't promise more.
    func gaveUp(_ w: Waiting) async {
        guard let id = w.id, w.mail, let i = stands.firstIndex(where: { $0.card.id == id }), !stands[i].done else { return }
        stands[i].card.left = "Tap to open Depop"
        await Hub.change(stands[i].card)
    }

    /// Pairs emails with the Depop cards that announced them. Returns the ones you already dealt with, and whether all were announced.
    private func settle(_ events: [[String: Any]]) -> (done: Set<String>, all: Bool, since: Double?) {
        var done = Set<String>(), met = Set<String>(), all = !events.isEmpty, since: Double?
        for e in events {
            let mail = (e["uid"] as? String ?? "").components(separatedBy: ".")[0]
            guard met.insert(mail).inserted else { continue }
            let kind = e["k"] as? String == "offer" ? "offer" : "sale", by = e["by"] as? String ?? ""
            if let i = stands.firstIndex(where: { $0.mail && $0.card.kind == kind && Self.same($0.by, by) }) {
                if stands[i].done, kind == "offer" { done.insert("m" + mail) }
                since = stands[i].at
                // Nothing was shown for it yet, so this one still needs its sound.
                if stands[i].held { all = false }
                stands.remove(at: i)
            } else {
                all = false
                recent = recent.filter { Date().timeIntervalSince($0.at) < 120 } + [(kind, by, Date())]
            }
        }
        return (done, all, since)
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
        guard let js = core() else { return 0 }
        guard let out = js.objectForKeyedSubscript("Reup")?.invokeMethod("background", withArguments: [savedState ?? "", text(pending), text(mails), text(acts)])?.toString(),
              js.exception == nil, let o = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            mailError = "Couldn't read the emails"
            return 0
        }
        let events = o["events"] as? [[String: Any]] ?? []
        pending += events
        let paired = settle(events)
        var lines = o["log"] as? [[String: Any]] ?? []
        // Shows where the time went: Depop sending it, the mail server taking it in, or Reup reading it.
        if let t = paired.since, !lines.isEmpty {
            let i = lines.count - 1, got = lines[i]["rc"] as? Double ?? 0
            let there = got > 0 ? "Reached your inbox \(max(0, Int((got - t) / 1000))) s after Depop's notification, read \(max(0, Int((now - got) / 1000))) s later" : "Read \(Int((now - t) / 1000)) s after Depop's notification"
            lines[i]["n"] = "\(lines[i]["n"] as? String ?? ""). \(there)"
            reupLog.notice("email details after \((now - t) / 1000, format: .fixed(precision: 1)) s")
        }
        log = Array((lines.reversed() + log).prefix(20))
        Mailbox.remember(r)
        if !events.isEmpty, let f: Found = decode(out) {
            for k in paired.done { acts.append(["act": "done", "key": k]) }
            if !paired.done.isEmpty { store.set(acts, forKey: "acts") }
            await show(f.cards.filter { !paired.done.contains($0.id) }, currentLook, f.notes.filter { !paired.done.contains($0.id) }, push: f.push, on: f.la, quiet: paired.all)
        }
        sendPending()
        sendStatus()
        web?.tell(["t": "newmail"])
        return events.count
    }
}
