import Foundation
import Security
import SwiftUI

/// Talks to the online checker (server/checker.js), which watches the mailbox when Reup is closed.
@MainActor final class Online {
    static let shared = Online()
    private struct Config: Codable { var url: String; var key: String }
    struct Problem: Error { var text: String }

    private(set) var info: [String: Any] = [:]
    private var config: Config?
    private var last = ""
    private var acked: [String] = []
    private var sending: Task<Void, Never>?
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "reup.online", kSecAttrAccount as String: "checker"]

    private init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["REUP_TEST_PORT"] != nil { return }
        #endif
        var q = Self.query
        q[kSecReturnData as String] = true
        var o: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &o) == errSecSuccess, let d = o as? Data { config = try? JSONDecoder().decode(Config.self, from: d) }
    }

    var on: Bool { config != nil }
    var status: Any { on ? info.merging(["set": 1]) { a, _ in a } : NSNull() }
    static var address: String { (Bundle.main.infoDictionary?["ReupServer"] as? String) ?? "" }

    private func store(_ c: Config?) {
        SecItemDelete(Self.query as CFDictionary)
        config = c
        guard let c, let d = try? JSONEncoder().encode(c) else { return }
        var q = Self.query
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    private func call(_ c: Config, _ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard let u = URL(string: c.url + path) else { throw Problem(text: "Check the address") }
        var r = URLRequest(url: u, timeoutInterval: 45)
        r.httpMethod = "POST"
        r.setValue("Bearer " + c.key, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, a) = try await URLSession.shared.data(for: r)
        let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(text: o["err"] as? String ?? "The checker didn't answer") }
        return o
    }

    /// Hands the mailbox to the checker. It tests the login and the PushWard key before saying yes.
    func pair(address: String, pushKey: String, state: String?) async throws {
        guard let a = Mailbox.account else { throw Problem(text: "Connect your Depop email first") }
        var url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        guard let u = URL(string: url), u.scheme == "https", u.host != nil else { throw Problem(text: "The address starts with https://") }
        guard a.port == 993 else { throw Problem(text: "The online checker needs mail port 993") }
        var b = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess else { throw Problem(text: "Try again") }
        let c = Config(url: url, key: config?.url == url ? config!.key : b.map { String(format: "%02x", $0) }.joined())
        var body: [String: Any] = ["user": a.user, "pass": a.pass, "host": a.host, "port": 993, "pw": pushKey.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let s = slim(state) { body["state"] = s }
        _ = try await call(c, "/pair", body)
        store(c)
        last = ""
        info = ["on": true]
    }

    /// Only what the checker needs to word and time the alerts.
    private func slim(_ state: String?) -> String? {
        guard let state, let o = try? JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any] else { return nil }
        let keep = o.filter { ["items", "ev", "seen", "on", "em", "look"].contains($0.key) }
        return (try? JSONSerialization.data(withJSONObject: keep, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) }
    }

    func send(_ state: String?, now: Bool = false) {
        guard let c = config, let s = slim(state), s != last || !acked.isEmpty else { return }
        sending?.cancel()
        sending = Task {
            if !now { try? await Task.sleep(nanoseconds: 1_200_000_000) }
            if Task.isCancelled { return }
            let ids = acked
            guard let o = try? await call(c, "/state", ["state": s, "acked": ids]) else { return }
            last = s
            acked.removeAll { ids.contains($0) }
            info = o
            Engine.shared.sendStatus()
        }
    }

    func flush() async { await sending?.value }

    /// What happened while Reup was closed.
    func sync() async -> (events: [[String: Any]], acts: [[String: String]]) {
        guard let c = config else { return ([], []) }
        do {
            let o = try await call(c, "/sync", [:])
            info = o.filter { ["on", "ok", "err", "push"].contains($0.key) }
            return (o["events"] as? [[String: Any]] ?? [], (o["acts"] as? [[String: String]] ?? []).filter { !acked.contains($0["id"] ?? "") })
        } catch {
            info["on"] = false
            info["err"] = (error as? Problem)?.text ?? "Couldn't reach the checker"
            return ([], [])
        }
    }

    func handled(_ acts: [[String: String]]) { acked += acts.compactMap { $0["id"] } }

    func test(card: Any, note: Any, on: Bool, push: Bool) async -> String? {
        guard let c = config else { return nil }
        do { _ = try await call(c, "/test", ["card": card, "note": note, "on": on, "push": push]); return nil } catch { return (error as? Problem)?.text ?? "Couldn't reach the checker" }
    }

    func off() async throws {
        if let c = config { _ = try await call(c, "/off", [:]) }
        store(nil)
        info = [:]
    }
}

/// Native form, so the key never passes through the web page.
struct OnlineSetup: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = Online.address
    @State private var key = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Link("1. Get PushWard (free)", destination: URL(string: "https://apps.apple.com/us/app/pushward/id6759689999")!)
                    Text("2. Open it, sign in, and allow notifications and Live Activities.")
                    Text("3. In its settings, copy the integration key and paste it here.")
                    SecureField("hlk_...", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("PushWard is the app that shows the live cards, because iPhone doesn't let sideloaded apps receive them. Its free plan covers 250 live card updates and 500 notifications a month.") }
                Section("Checker address") {
                    TextField("https://", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                Section {
                    Button { start() } label: { HStack { Text(busy ? "Connecting..." : "Turn on"); Spacer(); if busy { ProgressView() } } }
                        .disabled(busy || key.isEmpty || address.isEmpty)
                } footer: { Text("Your email login, items and alert settings are stored in your own Cloudflare account so it can watch your inbox. It can only read. PushWard sees the text of each alert. Turning this off deletes everything from Cloudflare.") }
            }
            .navigationTitle("Online alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func start() {
        busy = true
        error = nil
        Task {
            do {
                try await Online.shared.pair(address: address, pushKey: key, state: Engine.shared.savedState)
                await Engine.shared.onlineChanged()
                dismiss()
            } catch { self.error = (error as? Online.Problem)?.text ?? "Couldn't reach the checker. Check the address." }
            busy = false
        }
    }
}
