import XCTest

/// Walks through the real app in a simulator: permissions, inbox, icon change, and a Depop email that arrives while the phone is locked.
final class ReupUITests: XCTestCase {
    private func shot(_ n: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = n
        a.lifetime = .keepAlways
        add(a)
    }

    private func deliver() {
        let done = expectation(description: "email sent")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:3143/deliver")!) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
    }

    private func press(_ app: XCUIApplication, _ label: String) {
        let e = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        if e.waitForExistence(timeout: 10) { e.tap() } else { XCTFail("Can't find \(label)") }
    }

    func testReup() throws {
        continueAfterFailure = true
        let app = XCUIApplication(), board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchEnvironment["REUP_TEST_PORT"] = "3143"
        app.launch()
        let allow = board.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 40), "The app must ask to send notifications")
        allow.tap()
        XCTAssertTrue(app.webViews.staticTexts["Reup"].firstMatch.waitForExistence(timeout: 30))
        sleep(3)
        press(app, "Turn on instant alerts")
        let loc = board.buttons["Allow While Using App"]
        if loc.waitForExistence(timeout: 10) { shot("1-location"); loc.tap() } else { XCTFail("No location question") }
        sleep(3)
        shot("2-home")
        press(app, "Inbox")
        sleep(3)
        shot("3-inbox")
        press(app, "Settings")
        sleep(1)
        shot("4-settings")
        press(app, "Look")
        press(app, "Ocean")
        for a in [app, board] { let ok = a.alerts.buttons["OK"].firstMatch; if ok.waitForExistence(timeout: 4) { ok.tap() } }
        sleep(1)
        shot("5-look")
        XCUIDevice.shared.press(.home)
        sleep(2)
        shot("6-home-screen")
        // Longer than the half minute iPhone gives ordinary apps before putting them to sleep.
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(50)
        deliver()
        sleep(6)
        shot("7-locked-sale")
        XCUIDevice.shared.press(.home)
        sleep(2)
        shot("8-lock-screen")
        let b = board.buttons["Mark reposted"].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "No live card for the sale")
        XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "a bundle of gloves and jeans to @claude")).firstMatch.exists, "Wrong wording")
        if b.exists { b.tap(); sleep(3); shot("9-reposted") }
        deliver()
        sleep(6)
        shot("10-offer")
        XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "@claude offered $16")).firstMatch.exists, "No live card for the offer")
        app.activate()
        sleep(4)
        shot("11-back-in-app")
    }
}
