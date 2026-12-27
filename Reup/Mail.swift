import Foundation
import Network
import Security
import SwiftUI

/// Read-only mailbox access. The only commands ever sent are LOGIN, CAPABILITY, EXAMINE (opens the inbox read only),
/// UID SEARCH, UID FETCH with BODY.PEEK (does not mark as read), IDLE and NOOP (both just wait for news).
enum Mailbox {
    struct Account: Codable { var user: String; var host: String; var port: UInt16 = 993; var pass = "" }
    struct Mail { var uid: String; var raw: String; var old: Bool }
    struct Result { var mails: [Mail]; var validity: String; var last: Int }
    struct Problem: Error { var text: String }

    private static let d = UserDefaults.standard
    private static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "reup.mail", kSecAttrAccount as String: "inbox"] }

    static var account: Account? {
        #if DEBUG
        let e = ProcessInfo.processInfo.environment
        if let p = e["REUP_TEST_PORT"], let n = UInt16(p) { return Account(user: "test@example.com", host: "127.0.0.1", port: n, pass: "pa\"ss") }
        #endif
        var q = query
        q[kSecReturnData as String] = true
        var o: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &o) == errSecSuccess, let x = o as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: x)
    }

    static func save(_ a: Account) throws {
        let x = try JSONEncoder().encode(a)
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = x
        // Readable in the background after the first unlock, never synced or backed up to another device.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let r = SecItemAdd(q as CFDictionary, nil)
        if r != errSecSuccess { throw Problem(text: "Couldn't save to the Keychain (\(r))") }
        d.removeObject(forKey: "mailValidity")
        d.removeObject(forKey: "mailLast")
    }

    static func forget() {
        SecItemDelete(query as CFDictionary)
        for k in ["mailValidity", "mailLast", "mailChecked"] { d.removeObject(forKey: k) }
    }

    /// True once a message has been handled, so two checks at the same time can't alert twice.
    static func seen(_ m: Mail, _ validity: String) -> Bool {
        guard !m.old, d.string(forKey: "mailValidity") == validity, let n = Int(m.uid.split(separator: "-").last ?? "") else { return false }
        return n <= d.integer(forKey: "mailLast")
    }

    struct Row { var uid: Int; var head: String; var read: Bool }

    /// One page of the inbox, newest first.
    static func list(_ a: Account, _ q: String, inside: Bool, before: Int?) async throws -> (rows: [Row], more: Bool) {
        let c = IMAP(a)
        defer { c.close() }
        try await c.start()
        if inside { c.allow(120) }
        var find = "ALL"
        if !q.isEmpty { let x = try c.quote(q); find = (q.allSatisfy(\.isASCII) ? "" : "CHARSET UTF-8 ") + (inside ? "BODY \(x)" : "OR FROM \(x) SUBJECT \(x)") }
        let ids = try await c.search(find).sorted(by: >).filter { before == nil || $0 < before! }
        let page = Array(ids.prefix(40))
        return (page.isEmpty ? [] : try await c.heads(page), ids.count > page.count)
    }

    static func open(_ a: Account, _ uid: Int) async throws -> String {
        let c = IMAP(a)
        defer { c.close() }
        try await c.start()
        guard let m = try await c.message(uid) else { throw Problem(text: "That email is no longer in the inbox") }
        return m
    }

    static func remember(_ r: Result) {
        d.set(r.validity, forKey: "mailValidity")
        d.set(r.last, forKey: "mailLast")
    }

    static func test(_ a: Account) async throws {
        let c = IMAP(a)
        defer { c.close() }
        try await c.start()
    }

    private static func ahead(_ known: Int) -> String { "UID \(known + 1):* FROM \"depop\"" }
    /// What to look for straight after login, so the answer comes back in the same trip.
    static var aheadNow: String? { d.string(forKey: "mailValidity") == nil ? nil : ahead(d.integer(forKey: "mailLast")) }

    static func fetch(_ a: Account) async throws -> Result {
        let c = IMAP(a)
        defer { c.close() }
        let box = try await c.start()
        return try await fetch(c, box)
    }

    static func fetch(_ c: IMAP, _ box: (validity: String, next: Int)) async throws -> Result {
        let known = d.string(forKey: "mailValidity") == box.validity ? d.integer(forKey: "mailLast") : -1
        var ids: [Int]
        if known >= 0, let early = c.takeAhead() { ids = early.sorted() } else { ids = try await c.search(known < 0 ? "FROM \"depop\"" : ahead(known)).sorted() }
        // First connection: show the latest few in the log, but don't replay old sales.
        if known < 0 { ids = Array(ids.suffix(8)) } else { ids = Array(ids.filter { $0 > known }.prefix(25)) }
        var out: [Mail] = []
        for i in ids { if let raw = try await c.message(i) { out.append(Mail(uid: "\(box.validity)-\(i)", raw: raw, old: known < 0)) } }
        let last = known < 0 ? max(box.next - 1, ids.last ?? 0, 0) : max(known, ids.last ?? 0)
        return Result(mails: out, validity: box.validity, last: last)
    }
}

/// One line to the mailbox, held open while an email is on its way. Logging in again for every look costs seconds each time.
@MainActor final class MailWait {
    private var line: IMAP?
    private var box = (validity: "", next: 0)
    private var idle = true
    private var opening: Task<(IMAP, (validity: String, next: Int)), Error>?

    /// Starts connecting right away, while the card is still being made.
    func warm() {
        guard line == nil, opening == nil, let a = Mailbox.account else { return }
        opening = Task {
            let c = IMAP(a)
            do { return (c, try await c.start(limit: 10, ahead: Mailbox.aheadNow)) } catch { c.close(); throw error }
        }
    }

    /// Looks for new mail, then waits up to this long for the server to say one arrived.
    func step(_ a: Mailbox.Account, _ seconds: Double) async {
        do {
            if line == nil {
                warm()
                guard let o = opening else { return }
                opening = nil
                let (c, b) = try await o.value
                line = c
                box = b
                c.allow(600)
                await Engine.shared.took(try await Mailbox.fetch(c, box))
                idle = try await c.canIdle()
                return
            }
            guard let c = line else { return }
            if idle { _ = try await c.idle(seconds) } else { try await Task.sleep(for: .seconds(2)) }
            // Looks even without a nudge, because some servers announce new mail late.
            await Engine.shared.took(try await Mailbox.fetch(c, box))
        } catch {
            close()
            Engine.shared.failed(error)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func close() {
        line?.close()
        line = nil
        if let o = opening { opening = nil; Task { (try? await o.value)?.0.close() } }
    }
}

final class IMAP: @unchecked Sendable {
    private let a: Mailbox.Account
    private let conn: NWConnection
    private var buf = Data()
    private var n = 0
    private var guardTask: Task<Void, Never>?
    /// Set when the server mentions a new email, even in the middle of another command.
    private var news = false

    init(_ a: Mailbox.Account) {
        self.a = a
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        var p = NWParameters(tls: .init(), tcp: tcp)
        #if DEBUG
        if a.host == "127.0.0.1" { p = .tcp }
        #endif
        conn = NWConnection(host: NWEndpoint.Host(a.host), port: NWEndpoint.Port(rawValue: a.port) ?? 993, using: p)
    }

    func close() {
        guardTask?.cancel()
        conn.stateUpdateHandler = nil
        conn.cancel()
    }

    @discardableResult func start(limit: Double = 25, ahead: String? = nil) async throws -> (validity: String, next: Int) {
        let c = conn
        guardTask = Task { try? await Task.sleep(nanoseconds: UInt64(limit * 1e9)); if !Task.isCancelled { c.cancel() } }
        c.start(queue: .global(qos: .userInitiated))
        guard try await line().text.hasPrefix("* OK") else { throw Mailbox.Problem(text: "That server isn't a mailbox server") }
        // Sent together instead of one by one. Each separate question costs a full trip to the server and back.
        let login = try await send("LOGIN \(try quote(a.user)) \(try quote(a.pass))"), examine = try await send("EXAMINE INBOX")
        var look: String?
        if let ahead { look = try await send("UID SEARCH \(ahead)") }
        do { _ = try await answer(login) } catch let e as Refused {
            throw Mailbox.Problem(text: e.text.uppercased().contains("UNAVAILABLE") ? "The mail server is busy" : "Email or password not accepted")
        }
        let r = try await answer(examine).map(\.text).joined(separator: "\n")
        if let look { early = Self.ids(try await answer(look)); news = false }
        func num(_ k: String) -> String { r.range(of: "\(k) ").map { String(r[$0.upperBound...].prefix { $0.isNumber }) } ?? "" }
        return (num("UIDVALIDITY"), Int(num("UIDNEXT")) ?? 0)
    }

    private var early: [Int]?
    func takeAhead() -> [Int]? { defer { early = nil }; return early }

    /// Gives a slow command more time than the usual 25 seconds.
    func allow(_ seconds: Double) {
        guardTask?.cancel()
        let c = conn
        guardTask = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if !Task.isCancelled { c.cancel() } }
    }

    /// Keeps the line open after login. Ordinary checks are cut off after 25 seconds instead.
    func stayOpen() {
        guardTask?.cancel()
        conn.viabilityUpdateHandler = { [conn] ok in if !ok { conn.cancel() } }
    }

    func canIdle() async throws -> Bool { try await run("CAPABILITY").contains { $0.text.uppercased().contains(" IDLE") } }

    func noop() async throws -> Bool { _ = try await run("NOOP"); return news }

    private static func isNew(_ t: String) -> Bool { t.range(of: "^\\* [0-9]+ EXISTS", options: [.regularExpression, .caseInsensitive]) != nil }

    /// Waits until the server says a new email arrived (true) or the time is up (false).
    func idle(_ seconds: Double) async throws -> Bool {
        if news { return true }
        n += 1
        let tag = "R\(n)", end = Once()
        conn.send(content: Data("\(tag) IDLE\r\n".utf8), completion: .contentProcessed { _ in })
        let c = conn
        let stop: @Sendable () -> Void = { if end.first() { c.send(content: Data("DONE\r\n".utf8), completion: .contentProcessed { _ in }) } }
        let clock = Task {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            stop()
            // No answer means the line is dead.
            try await Task.sleep(nanoseconds: 15_000_000_000)
            c.cancel()
        }
        defer { clock.cancel() }
        var new = false
        while true {
            let l = try await line()
            if Self.isNew(l.text) { new = true; stop() }
            if l.text.hasPrefix(tag + " ") {
                if l.text.uppercased().hasPrefix(tag + " OK") { return new }
                throw Refused(text: l.text)
            }
            if l.text.uppercased().hasPrefix("* BYE") { throw Mailbox.Problem(text: "The mail server closed the connection") }
        }
    }

    func heads(_ ids: [Int]) async throws -> [Mailbox.Row] {
        let r = try await run("UID FETCH \(ids.map(String.init).joined(separator: ",")) (UID FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])")
        return r.compactMap { l in
            guard let d = l.literal, let u = l.text.range(of: "UID [0-9]+", options: .regularExpression), let n = Int(l.text[u].dropFirst(4)) else { return nil }
            return Mailbox.Row(uid: n, head: String(data: d, encoding: .isoLatin1) ?? "", read: l.text.contains("\\Seen"))
        }.sorted { $0.uid > $1.uid }
    }

    func search(_ q: String) async throws -> [Int] {
        news = false
        return Self.ids(try await run("UID SEARCH \(q)"))
    }

    private static func ids(_ l: [Line]) -> [Int] { l.filter { $0.text.uppercased().hasPrefix("* SEARCH") }.flatMap { $0.text.split(separator: " ").compactMap { Int($0) } } }

    func message(_ uid: Int) async throws -> String? {
        // The words come first and shipping labels after, so stop as soon as the words are complete.
        var all = Data()
        let step = 100_000
        while all.count < 600_000 {
            guard let d = try await run("UID FETCH \(uid) (BODY.PEEK[]<\(all.count).\(step)>)").compactMap(\.literal).first else { break }
            all.append(d)
            if d.count < step || all.range(of: Data("</html>".utf8)) != nil { break }
        }
        return all.isEmpty ? nil : String(data: all, encoding: .isoLatin1) ?? ""
    }

    private struct Refused: Error { var text: String }
    private struct Line { var text: String; var literal: Data? }

    func quote(_ s: String) throws -> String {
        guard !s.contains(where: { $0.isNewline || $0 == "\0" }) else { throw Mailbox.Problem(text: "Remove line breaks from the email or password") }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func run(_ cmd: String) async throws -> [Line] { try await answer(try await send(cmd)) }

    private func send(_ cmd: String) async throws -> String {
        n += 1
        let tag = "R\(n)"
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            conn.send(content: Data("\(tag) \(cmd)\r\n".utf8), completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
        }
        return tag
    }

    private func answer(_ tag: String) async throws -> [Line] {
        var out: [Line] = []
        while true {
            let l = try await line()
            if l.text.hasPrefix(tag + " ") {
                if l.text.uppercased().hasPrefix(tag + " OK") { return out }
                throw Refused(text: l.text)
            }
            out.append(l)
        }
    }

    /// One server line, including any {n} literal inside it.
    private func line() async throws -> Line {
        var text = "", literal: Data?
        while true {
            while buf.range(of: Data([13, 10])) == nil { try await more() }
            let r = buf.range(of: Data([13, 10]))!
            let s = String(decoding: buf[buf.startIndex..<r.lowerBound], as: UTF8.self)
            buf.removeSubrange(buf.startIndex..<r.upperBound)
            text += s
            guard s.hasSuffix("}"), let o = s.lastIndex(of: "{"), let size = Int(s[s.index(after: o)...].dropLast()), size >= 0, size < 5_000_000 else {
                if Self.isNew(text) { news = true }
                return Line(text: text, literal: literal)
            }
            while buf.count < size { try await more() }
            literal = Data(buf.prefix(size))
            buf.removeFirst(size)
        }
    }

    private func more() async throws {
        let d: Data = try await withCheckedThrowingContinuation { k in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, done, e in
                if let d, !d.isEmpty { k.resume(returning: d) } else { k.resume(throwing: e ?? Mailbox.Problem(text: done ? "The mail server closed the connection" : "Couldn't reach the mail server")) }
            }
        }
        buf.append(d)
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func first() -> Bool { lock.lock(); defer { lock.unlock() }; if used { return false }; used = true; return true }
}

/// Native form, so the password never passes through the web page.
struct MailSetup: View {
    @Environment(\.dismiss) private var dismiss
    @State private var user = Mailbox.account?.user ?? ""
    @State private var pass = ""
    @State private var host = Mailbox.account?.host ?? "mail.cock.li"
    @State private var port = "\(Mailbox.account?.port ?? 993)"
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $user).keyboardType(.emailAddress).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $pass).textContentType(.password)
                } footer: { Text("Read only. Reup looks for emails from Depop and can't send, delete or mark anything. The password is saved in this iPhone's Keychain and only sent to your mail server. Gmail and iCloud need an app password.") }
                Section("Mail server (IMAP)") {
                    TextField("Server", text: $host).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Port", text: $port).keyboardType(.numberPad)
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                Section {
                    Button { connect() } label: { HStack { Text(busy ? "Connecting..." : "Connect"); Spacer(); if busy { ProgressView() } } }
                        .disabled(busy || user.isEmpty || pass.isEmpty || host.isEmpty)
                }
            }
            .navigationTitle("Depop email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: user) { _, u in
                if u.hasSuffix("@gmail.com") { host = "imap.gmail.com" } else if u.hasSuffix("@icloud.com") || u.hasSuffix("@me.com") { host = "imap.mail.me.com" }
            }
        }
    }

    private func connect() {
        busy = true
        error = nil
        let a = Mailbox.Account(user: user.trimmingCharacters(in: .whitespaces), host: host.trimmingCharacters(in: .whitespaces), port: UInt16(port) ?? 993, pass: pass)
        Task {
            do {
                try await Mailbox.test(a)
                try Mailbox.save(a)
                Engine.shared.mailboxChanged()
                dismiss()
            } catch { self.error = (error as? Mailbox.Problem)?.text ?? "Couldn't reach \(a.host). Check the server name." }
            busy = false
        }
    }
}
