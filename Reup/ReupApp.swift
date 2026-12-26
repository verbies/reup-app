import AppIntents
import BackgroundTasks
import SwiftUI
import UserNotifications

@main
struct ReupApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var engine = Engine.shared

    var body: some Scene {
        WindowGroup {
            WebScreen()
                .ignoresSafeArea()
                .background(Color("LaunchBackground").ignoresSafeArea())
                .preferredColorScheme(.dark)
                .sheet(isPresented: $engine.showMailSetup) { MailSetup() }
                .sheet(isPresented: $engine.showOnline) { OnlineSetup() }
                .onOpenURL { engine.open($0) }
        }
        .onChange(of: phase) { _, p in
            if p == .active { engine.becameActive() }
            if p == .background { engine.wentAway() }
        }
        .backgroundTask(.appRefresh(Engine.refreshID)) {
            await Engine.shared.scheduleRefresh()
            await Engine.shared.checkMail()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        ReupHook.act = { act, key in await Engine.shared.lockScreenButton(act, key) }
        // Also when iPhone wakes Reup for a new live card.
        if Online.shared.on { Push.shared.begin() }
        return true
    }

    func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken t: Data) { Push.shared.got(t) }
    func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError e: Error) { Push.shared.failed(e) }
    // The silent push that proves everything fits together during setup.
    func application(_ app: UIApplication, didReceiveRemoteNotification i: [AnyHashable: Any]) async -> UIBackgroundFetchResult { .noData }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let i = r.notification.request.content.userInfo, key = i["key"] as? String ?? "", go = i["go"] as? String ?? ""
        await MainActor.run { Engine.shared.openCard(key, go) }
    }
}

/// Usable from Shortcuts, e.g. an automation that runs when a Depop email arrives.
struct CheckMailIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Check Depop email"
    static var description = IntentDescription("Looks for new Depop sales and offers and shows them on your Lock Screen.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = await Engine.shared.checkMail()
        if let e = Engine.shared.mailError { return .result(dialog: "\(e)") }
        return .result(dialog: n == 0 ? "Nothing new" : "\(n) new")
    }
}

/// For a Shortcuts automation that runs when the Depop app shows a notification. iPhone runs it with Reup closed, locked or not,
/// and lets it start a live card, so nothing has to stay awake and no push key is needed.
struct DepopAlertIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Show Depop alert"
    static var description = IntentDescription("Turns a notification from the Depop app into a Reup live notification. Use it in an automation that runs when Depop sends a notification.")

    @Parameter(title: "Title") var heading: String?
    @Parameter(title: "Body") var text: String?

    static var parameterSummary: some ParameterSummary { Summary("Show Depop alert \(\.$heading) \(\.$text)") }

    @MainActor func perform() async throws -> some IntentResult {
        await Engine.shared.depopAlert(heading ?? "", text ?? "")
        return .result()
    }
}

/// For the "Reup is closed" automation: says which shortcut to run, without showing anything.
struct NextStepIntent: AppIntent {
    static var title: LocalizedStringResource = "Get what to open"
    static var description = IntentDescription("Gives \"offer\", \"post\" or \"nothing\". Use it in an automation that runs when Reup is closed.")
    static var openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> { .result(value: Engine.shared.takeStep()) }
}

struct ReupShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DepopAlertIntent(), phrases: ["Show Depop alert with \(.applicationName)"], shortTitle: "Show Depop alert", systemImageName: "bell")
        AppShortcut(intent: CheckMailIntent(), phrases: ["Check Depop email with \(.applicationName)"], shortTitle: "Check Depop email", systemImageName: "envelope")
    }
}
