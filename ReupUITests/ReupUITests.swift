import XCTest

/// Walks through the real app in a simulator: permission prompt, email check, Live Activity, icon change.
final class ReupUITests: XCTestCase {
    private func shot(_ n: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = n
        a.lifetime = .keepAlways
        add(a)
    }

    func testReup() throws {
        let app = XCUIApplication(), board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchEnvironment["REUP_TEST_PORT"] = "3143"
        app.launch()
        let allow = board.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 30), "The app must ask to send notifications")
        shot("1-permission")
        allow.tap()
        XCTAssertTrue(app.webViews.staticTexts["Reup"].firstMatch.waitForExistence(timeout: 30))
        sleep(6)
        shot("2-home")
        app.webViews.buttons["Settings"].firstMatch.tap()
        sleep(2)
        shot("3-settings")
        app.webViews.buttons["Look"].firstMatch.tap()
        sleep(1)
        app.webViews.buttons["Ocean"].firstMatch.tap()
        sleep(2)
        shot("4-icon")
        for b in ["OK"] where board.buttons[b].waitForExistence(timeout: 4) { board.buttons[b].tap() }
        if app.alerts.buttons["OK"].exists { app.alerts.buttons["OK"].tap() }
        sleep(1)
        shot("5-look")
        XCUIDevice.shared.press(.home)
        sleep(3)
        shot("6-home-screen")
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(4)
        shot("7-lock-screen")
        let b = board.buttons["Mark reposted"].firstMatch
        if b.waitForExistence(timeout: 5) {
            b.tap()
            sleep(3)
            shot("8-reposted")
        } else { XCTFail("No Live Activity on the Lock Screen") }
    }
}
