import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct WebScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebController { WebController() }
    func updateUIViewController(_ c: WebController, context: Context) {}
}

final class WebController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIDocumentPickerDelegate {
    private var web: WKWebView!
    private var ready = false

    override func loadView() {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.dataDetectorTypes = []
        c.userContentController.add(Weak(self), name: "reup")
        if let s = Engine.shared.savedState {
            c.userContentController.addUserScript(WKUserScript(source: "window.__reup=\(s);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: .zero, configuration: c)
        web.isOpaque = false
        web.backgroundColor = UIColor(named: "LaunchBackground")
        web.scrollView.backgroundColor = web.backgroundColor
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = self
        web.uiDelegate = self
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Engine.shared.web = self
        load()
    }

    func load() {
        ready = false
        web.loadFileURL(Pages.dir.appendingPathComponent("index.html"), allowingReadAccessTo: Pages.dir)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        sendInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sendInsets()
    }

    private func sendInsets() {
        guard ready else { return }
        let i = view.safeAreaInsets
        web.evaluateJavaScript("window.reupInsets&&reupInsets(\(i.top),\(i.right),\(i.bottom),\(i.left))")
    }

    // MARK: backup files

    func saveFile(_ name: String, _ text: String) {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
        guard (try? text.write(to: u, atomically: true, encoding: .utf8)) != nil else { return }
        present(UIDocumentPickerViewController(forExporting: [u], asCopy: true), animated: true)
    }

    func pickFile() {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: true)
        p.delegate = self
        present(p, animated: true)
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first, let d = try? Data(contentsOf: u), d.count < 5_000_000, let s = String(data: d, encoding: .utf8) else { return }
        tell(["t": "import", "s": s])
    }

    /// Hands a message to the page. Returns false if the page is not up yet.
    @discardableResult func tell(_ m: [String: Any]) -> Bool {
        guard ready, let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { return false }
        web.evaluateJavaScript("window.reupNative&&reupNative(\(s))")
        return true
    }

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.request.url?.isFileURL == true, let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
        if t == "ready" {
            ready = true
            sendInsets()
        }
        Engine.shared.fromPage(t, b)
    }

    // Only Reup's own files load here. Shortcuts links go to the Shortcuts app; everything else is ignored.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url else { return .cancel }
        if u.isFileURL { return a.targetFrame == nil ? .cancel : .allow }
        // The frame that shows an email with its pictures. Its links open outside, and only when tapped.
        if a.targetFrame?.isMainFrame == false, u.scheme == "about" { return .allow }
        if a.navigationType == .linkActivated, u.scheme == "https" { await UIApplication.shared.open(u); return .cancel }
        Engine.shared.openOutside(u)
        return .cancel
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { Engine.shared.openOutside(u) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { load() }
}

private final class Weak: NSObject, WKScriptMessageHandler {
    weak var to: WebController?
    init(_ t: WebController) { to = t }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(u, didReceive: m) }
}

/// The page's files. Starts from the copy inside the app and picks up newer deploys of the site.
enum Pages {
    static let site = URL(string: "https://verbies.github.io/reup-app/")!
    static let nativeLevel = 4
    static let dir: URL = {
        let d = Engine.folder.appendingPathComponent("www", isDirectory: true)
        let stamp = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + (Bundle.main.bundlePath)
        let have = FileManager.default.fileExists(atPath: d.appendingPathComponent("index.html").path)
        if !have || UserDefaults.standard.string(forKey: "wwwStamp") != stamp {
            try? FileManager.default.removeItem(at: d)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            for f in ["index.html", "core.js", "icons"] {
                if let s = Bundle.main.resourceURL?.appendingPathComponent(f) { try? FileManager.default.copyItem(at: s, to: d.appendingPathComponent(f)) }
            }
            UserDefaults.standard.set(stamp, forKey: "wwwStamp")
        }
        return d
    }()

    private static func meta(_ n: String, _ s: String) -> Int {
        guard let r = s.range(of: "<meta name=\"\(n)\" content=\"") else { return 0 }
        return Int(s[r.upperBound...].prefix { $0.isNumber }) ?? 0
    }

    private static func get(_ f: String, _ v: Int) async throws -> Data {
        var r = URLRequest(url: URL(string: "\(site)\(f)?v=\(v)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.httpShouldHandleCookies = false
        let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return d
    }

    /// True when a newer deploy was saved.
    static func update() async -> Bool {
        let file = dir.appendingPathComponent("index.html")
        guard let old = try? String(contentsOf: file, encoding: .utf8),
              let d = try? await get("index.html", Int(Date().timeIntervalSince1970)), let new = String(data: d, encoding: .utf8) else { return false }
        let v = meta("reup-build", new)
        guard new.contains("</html>"), v > meta("reup-build", old), meta("reup-native", new) <= nativeLevel,
              let core = try? await get("core.js", v), String(data: core, encoding: .utf8)?.contains("var Reup=") == true else { return false }
        do {
            try core.write(to: dir.appendingPathComponent("core.js"), options: .atomic)
            try d.write(to: file, options: .atomic)
            return true
        } catch { return false }
    }
}
