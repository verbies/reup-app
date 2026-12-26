import Foundation
import Security
import SwiftUI
import UniformTypeIdentifiers

/// Talks to the online checker (server/checker.js), which watches the mailbox when Reup is closed.
@MainActor final class Online {
    static let shared = Online()
    private struct Config: Codable { var url: String; var key: String }
    struct Problem: Error { var text: String }

    private(set) var info: [String: Any] = [:]
    private var config: Config?
    private var last = ""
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

    /// Hands the mailbox to the checker. It tests the mail login and sends this phone a silent push before saying yes.
    func pair(address: String, p8: String, keyID: String, team: String, state: String?) async throws {
        guard let a = Mailbox.account else { throw Problem(text: "Connect your Depop email first") }
        var url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        guard let u = URL(string: url), u.scheme == "https", u.host != nil else { throw Problem(text: "The address starts with https://") }
        guard a.port == 993 else { throw Problem(text: "The online checker needs mail port 993") }
        var b = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess else { throw Problem(text: "Try again") }
        let c = Config(url: url, key: config?.url == url ? config!.key : b.map { String(format: "%02x", $0) }.joined())
        var body: [String: Any] = ["user": a.user, "pass": a.pass, "host": a.host, "port": 993, "p8": p8, "kid": keyID, "team": team,
                                   "topic": Bundle.main.bundleIdentifier ?? "", "sandbox": Push.shared.sandbox, "tokens": Push.shared.tokens]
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
        let t = Push.shared.tokens
        guard let c = config, let s = slim(state), s + t.values.sorted().joined() != last else { return }
        sending?.cancel()
        sending = Task {
            if !now { try? await Task.sleep(nanoseconds: 1_200_000_000) }
            if Task.isCancelled { return }
            guard let o = try? await call(c, "/state", ["state": s, "tokens": t]) else { return }
            last = s + t.values.sorted().joined()
            info = o
            Engine.shared.sendStatus()
        }
    }

    func flush() async { await sending?.value }

    /// What happened while Reup was closed. Nil if the checker couldn't be reached.
    func sync() async -> [[String: Any]]? {
        guard let c = config else { return nil }
        do {
            let o = try await call(c, "/sync", [:])
            info = o.filter { ["on", "ok", "err", "push"].contains($0.key) }
            return o["events"] as? [[String: Any]] ?? []
        } catch {
            info["on"] = false
            info["err"] = (error as? Problem)?.text ?? "Couldn't reach the checker"
            return nil
        }
    }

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
    @ObservedObject private var engine = Engine.shared
    @State private var address = Online.address
    @State private var p8 = ""
    @State private var file = ""
    @State private var keyID = ""
    @State private var team = Push.shared.team
    @State private var picking = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let push = Push.shared.state
        NavigationStack {
            Form {
                Section("Your certificate") {
                    Label { Text(push.text) } icon: { Image(systemName: push.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(push.ok ? .green : .orange) }
                    if !Push.shared.team.isEmpty { LabeledContent("Signed by team", value: Push.shared.team).textSelection(.enabled) }
                    LabeledContent("App ID", value: Bundle.main.bundleIdentifier ?? "").textSelection(.enabled)
                }
                Section {
                    Button(file.isEmpty ? "Choose the .p8 file" : file) { picking = true }
                    TextField("Key ID", text: $keyID).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Team ID", text: $team).textInputAutocapitalization(.characters).autocorrectionDisabled()
                } header: { Text("Apple push key") } footer: { Text("The certificate lets Reup receive pushes. This key lets your checker send them. The certificate's owner makes it at developer.apple.com: Certificates, Keys, +, turn on Apple Push Notifications service for Sandbox & Production, download the .p8. If you bought the certificate, ask the seller for it.") }
                Section("Checker address") {
                    TextField("https://", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                Section {
                    Button { start() } label: { HStack { Text(busy ? "Checking..." : "Turn on"); Spacer(); if busy { ProgressView() } } }
                        .disabled(busy || p8.isEmpty || keyID.isEmpty || team.isEmpty || address.isEmpty || Push.shared.alert.isEmpty)
                } footer: { Text("Your email login, items, alert settings and push key are stored in your own Cloudflare account so it can watch your inbox. It can only read. Turning this off deletes all of it.") }
            }
            .navigationTitle("Online alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .item]) { pick($0) }
            .onAppear { Push.shared.begin() }
        }
    }

    private func pick(_ r: Result<URL, Error>) {
        guard case .success(let u) = r else { return }
        let open = u.startAccessingSecurityScopedResource()
        defer { if open { u.stopAccessingSecurityScopedResource() } }
        guard let s = try? String(contentsOf: u, encoding: .utf8), s.count < 2000, s.contains("BEGIN PRIVATE KEY") else {
            error = "That isn't an Apple push key. Its name looks like AuthKey_ABC123DEFG.p8. A .p12 or .mobileprovision file is the certificate, not the key."
            return
        }
        error = nil
        p8 = s
        file = u.lastPathComponent
        if let m = file.range(of: "[A-Z0-9]{10}(?=[^A-Z0-9]*\\.p8$)", options: .regularExpression) { keyID = String(file[m]) }
    }

    private func start() {
        busy = true
        error = nil
        Task {
            do {
                try await Online.shared.pair(address: address, p8: p8, keyID: keyID.trimmingCharacters(in: .whitespaces), team: team.trimmingCharacters(in: .whitespaces), state: Engine.shared.savedState)
                await Engine.shared.onlineChanged()
                dismiss()
            } catch { self.error = (error as? Online.Problem)?.text ?? "Couldn't reach the checker. Check the address." }
            busy = false
        }
    }
}
