import XCTest

/// Walks through the real app in a simulator: permissions, inbox, icon change, and a Depop email that arrives while the phone is locked.
final class ReupUITests: XCTestCase {
    private func shot(_ n: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = n
        a.lifetime = .keepAlways
        add(a)
    }

    private func call(_ path: String) {
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:3143/\(path)")!) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
    }

    private func deliver() { call("deliver") }

    /// The simulator's Home and Lock buttons do nothing on the Duo, so another app goes in front instead.
    private func background(_ app: XCUIApplication, _ seconds: UInt32) {
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        sleep(seconds)
        print("SEE state of Reup: \(app.state.rawValue) (2 = asleep, 3 = awake in the background, 4 = on screen)")
    }

    private func pullDown(_ board: XCUIApplication) {
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0)).press(forDuration: 0.1, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9)))
        sleep(2)
    }

    private func press(_ app: XCUIApplication, _ label: String) {
        let e = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        if e.waitForExistence(timeout: 10) { e.tap() } else { XCTFail("Can't find \(label)") }
    }

    /// Prints what the Lock Screen or Home Screen shows, so the build log is proof on its own.
    private func see(_ board: XCUIApplication, _ when: String) {
        // One snapshot of the whole screen, so nothing can vanish halfway through reading it.
        let want = ["claude", "kai", "Got it", "repost", "Handled", "Watching", "Sold", "Offer", "Later", "Live Activit"]
        let lines = board.debugDescription.components(separatedBy: "\n").filter { l in l.contains("label: '") && want.contains { l.contains($0) } }
        let all = lines.prefix(14).map { l in String(l.trimmingCharacters(in: .whitespaces).split(separator: ",").first ?? "") + " " + String(l[l.range(of: "label: '")!.lowerBound...]).prefix(110) }
        print("SEE \(when): \(all.isEmpty ? "nothing" : all.joined(separator: " | "))")
    }

    func testReup() throws {
        continueAfterFailure = true
        let app = XCUIApplication(), board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchEnvironment["REUP_TEST_PORT"] = "3143"
        app.launch()
        let allow = board.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 40), "The app must ask to send notifications")
        allow.tap()
        // Checking by itself is on from the start, and that needs the location question.
        let loc = board.buttons["Allow While Using App"]
        if loc.waitForExistence(timeout: 25) { shot("1-location"); loc.tap() } else { XCTFail("No location question") }
        XCTAssertTrue(app.webViews.staticTexts["Reup"].firstMatch.waitForExistence(timeout: 30))
        sleep(3)
        call("just-installed,-Reup-in-background-for-40-seconds")
        background(app, 40)
        deliver()
        sleep(8)
        call("Reup-opened-again")
        app.activate()
        sleep(5)
        press(app, "Home")
        press(app, "Settings")
        sleep(2)
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'On. Works while'")).firstMatch.waitForExistence(timeout: 8), "Not checking by itself")
        shot("2-home")
        press(app, "Inbox")
        sleep(3)
        shot("3-inbox")
        press(app, "Show emails with pictures")
        press(app, "Depop")
        sleep(3)
        shot("3a-pictures")
        press(app, "Close")
        press(app, "Show emails with pictures")
        app.webViews.searchFields.firstMatch.tap()
        app.typeText("trending")
        sleep(3)
        shot("3b-search")
        app.typeText("\n")
        sleep(2)
        press(app, "Home")
        press(app, "Set up instant alerts")
        sleep(2)
        shot("3c-instant-setup")
        sleep(1)
        shot("4-settings")
        let push = app.webViews.switches.matching(NSPredicate(format: "label BEGINSWITH 'Regular notification'")).firstMatch
        if push.waitForExistence(timeout: 5) { push.tap() } else { XCTFail("No regular notification switch") }
        press(app, "Look")
        press(app, "Ocean")
        for a in [app, board] { let ok = a.alerts.buttons["OK"].firstMatch; if ok.waitForExistence(timeout: 9) { ok.tap() } }
        sleep(1)
        shot("5-look")
        call("instant-alerts-ON,-Reup-in-background-for-60-seconds")
        background(app, 60)
        shot("6-other-app")
        deliver()
        sleep(5)
        shot("7-other-app-sale")
        print("SEE state of Reup: \(app.state.rawValue)")
        pullDown(board)
        shot("8-lock-screen-sale")
        see(board, "live card, Reup in the background")
        let yes = board.buttons["Allow"].firstMatch
        if yes.exists { yes.tap(); sleep(2) }
        let b = board.buttons["Mark reposted"].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "No live card for the sale")
        XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "a bundle of gloves and Baggy carpenter jeans to @claude for $60")).firstMatch.exists, "Wrong wording")
        if b.exists {
            b.tap()
            sleep(4)
            call("tapped-Mark-reposted")
            shot("9-reposted")
            see(board, "after Mark reposted")
        }
        deliver()
        sleep(4)
        shot("10-offer")
        see(board, "4 seconds after the offer")
        XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "@claude offered $16")).firstMatch.exists, "No live card for the offer")
        call("Reup-opened")
        app.activate()
        sleep(4)
        shot("11-back-in-app")
        // The exact message the online checker sends must turn into a live card.
        var sample = ""
        let got = expectation(description: "sample")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:3143/sample")!) { d, _, _ in sample = d.map { String(decoding: $0, as: UTF8.self) } ?? ""; got.fulfill() }.resume()
        wait(for: [got], timeout: 10)
        app.terminate()
        app.launchEnvironment["REUP_TEST_PUSH"] = sample
        app.launch()
        sleep(8)
        pullDown(board)
        sleep(2)
        shot("12-push-card")
        see(board, "card made from the checker's push message")
        XCTAssertTrue(board.buttons["Handled"].firstMatch.exists, "The push message didn't become a card")
        // The Depop app's own notification: its words first, the amount once its email lands, then a message.
        app.terminate()
        app.launchEnvironment["REUP_TEST_PUSH"] = nil
        app.launchEnvironment["REUP_TEST_NOTICE"] = "@claude has sent you an offer 🔥|You have 24 hours to accept, counter or decline. Tap to see more.||kai|is this still available?||~You made a sale!|Tap to see what sold"
        func has(_ t: String) -> Bool { board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch.exists }
        app.launch()
        sleep(5)
        background(app, 14)
        pullDown(board)
        shot("13-depop-words")
        see(board, "after the Depop notification, before the email")
        XCTAssertTrue(has("@claude sent you an offer"), "Depop's words didn't become a card")
        XCTAssertFalse(has("🔥"), "Depop's emoji is showing")
        // Longer than the old version ever waited.
        sleep(12)
        deliver()
        sleep(4)
        shot("14-email-details")
        see(board, "4 seconds after the email")
        XCTAssertTrue(has("New message from @kai"), "The message didn't become a card")
        let done = board.buttons["Got it"].firstMatch
        if done.exists { done.tap(); sleep(3) } else { XCTFail("No button on the message card") }
        shot("15-offer-amount")
        see(board, "after closing the message")
        XCTAssertTrue(has("@claude offered $19"), "The amount didn't replace Depop's words")
        XCTAssertFalse(has("Team Depop"), "The sign-off is showing")
        // Reup is awake here, so it should wait for the real sale instead of showing Depop's words.
        sleep(12)
        XCTAssertFalse(has("You made a sale"), "Depop's words showed although Reup is checking by itself")
        deliver()
        sleep(5)
        shot("16-real-sale")
        see(board, "after the sale email")
        XCTAssertTrue(has("You just sold Dickies dark gray double knee"), "The sale card has the wrong title")
        XCTAssertTrue(has("$16.27"), "The sale card has the wrong price")
        XCTAssertFalse(has("drop-off"), "A button was read as the item")
    }
}
