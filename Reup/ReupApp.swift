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
        return true
    }

    // While Reup is open the page shows its own card, so only file the alert in Notification Center.
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        n.request.identifier.hasPrefix("test") ? [.banner, .list, .sound] : [.list, .sound]
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let key = r.notification.request.content.userInfo["key"] as? String ?? ""
        await MainActor.run { Engine.shared.openCard(key) }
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

struct ReupShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckMailIntent(), phrases: ["Check Depop email with \(.applicationName)"], shortTitle: "Check Depop email", systemImageName: "envelope")
    }
}
