import CoreLocation
import Foundation

/// Holds a line open to the mailbox, so the server tells Reup the moment an email arrives.
@MainActor final class Watcher {
    static let shared = Watcher()
    private(set) var connected = false
    private var task: Task<Void, Never>?
    private var line: IMAP?
    private var heard = Date.distantPast

    func start() {
        // A line that went quiet while Reup was asleep is probably dead.
        if task != nil, connected, Date().timeIntervalSince(heard) < 300 { return }
        restart()
    }

    func stop() {
        task?.cancel()
        line?.close()
        task = nil
        connected = false
    }

    func restart() {
        stop()
        guard Mailbox.account != nil else { task = nil; return }
        task = Task { await run() }
    }

    private func run() async {
        var wait = 2.0
        while !Task.isCancelled, let a = Mailbox.account {
            let c = IMAP(a)
            line = c
            do {
                let box = try await c.start()
                let idle = try await c.canIdle()
                c.stayOpen()
                await Engine.shared.took(try await Mailbox.fetch(c, box))
                wait = 2
                connected = true
                heard = Date()
                Engine.shared.sendStatus()
                while !Task.isCancelled {
                    let new: Bool
                    if idle { new = try await c.idle(240) } else {
                        try await Task.sleep(nanoseconds: 20_000_000_000)
                        new = try await c.noop()
                    }
                    heard = Date()
                    if new { await Engine.shared.took(try await Mailbox.fetch(c, box)) }
                }
            } catch {
                c.close()
                if Task.isCancelled { return }
                let was = connected
                connected = false
                // A dropped line is normal (Wi-Fi to 5G). Only complain when reconnecting fails.
                if !was { Engine.shared.failed(error) }
                Engine.shared.sendStatus()
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                // A refused password will not fix itself, so don't hammer the server.
                wait = (error as? Mailbox.Problem)?.text.contains("not accepted") == true ? 900 : min(wait * 2, 60)
            }
        }
    }
}

/// Stops iPhone from putting Reup to sleep in the background. iPhone only allows this for apps that use location,
/// so Reup asks for it but ignores every position it is given.
@MainActor final class Awake: NSObject, CLLocationManagerDelegate {
    static let shared = Awake()
    private let m = CLLocationManager()
    private var session: CLBackgroundActivitySession?
    private var wanted: Bool { get { UserDefaults.standard.bool(forKey: "instant") } set { UserDefaults.standard.set(newValue, forKey: "instant") } }

    private override init() {
        super.init()
        m.delegate = self
    }

    var state: String {
        if !wanted { return "off" }
        switch m.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return "on"
        case .denied, .restricted: return "denied"
        default: return "off"
        }
    }

    func set(_ on: Bool) {
        wanted = on
        if on, m.authorizationStatus == .notDetermined { m.requestWhenInUseAuthorization() }
        resume()
        Engine.shared.sendStatus()
    }

    /// Must run while Reup is on screen.
    func resume() {
        guard state == "on" else {
            m.stopUpdatingLocation()
            session?.invalidate()
            session = nil
            return
        }
        // Coarser settings than these let iPhone suspend the app again.
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        m.distanceFilter = kCLDistanceFilterNone
        m.pausesLocationUpdatesAutomatically = false
        m.allowsBackgroundLocationUpdates = true
        m.showsBackgroundLocationIndicator = true
        if session == nil { session = CLBackgroundActivitySession() }
        m.startUpdatingLocation()
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {}
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {}
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            Awake.shared.resume()
            Engine.shared.sendStatus()
        }
    }
}
