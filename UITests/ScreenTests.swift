import XCTest

/// Walks through the app and keeps a picture of every screen.
final class ScreenTests: XCTestCase {
    func testWalk() {
        let app = XCUIApplication()
        app.launch()
        func shot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); shot("1 welcome")
        app.buttons["Add your source"].tap()
        XCTAssertTrue(app.textFields["Server address"].waitForExistence(timeout: 10)); shot("2 add source")
        app.buttons["Cancel"].tap()
        app.buttons["Try it with free films"].tap()
        XCTAssertTrue(app.tabBars.buttons["Movies"].waitForExistence(timeout: 20)); shot("3 home")
        app.tabBars.buttons["Movies"].tap()
        let film = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Big Buck Bunny'")).firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 20)); sleep(3); shot("4 movies")
        film.tap(); XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10)); sleep(2); shot("5 movie")
        app.buttons["Play"].tap(); sleep(14); shot("5b playing")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(4); shot("5c playing wide"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        app.tap(); let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 5) { close.tap() } else { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(app.tabBars.buttons["Live"].waitForExistence(timeout: 10), "the player did not close"); sleep(1)
        app.tabBars.buttons["Live"].tap(); sleep(2); shot("6 live")
        app.tabBars.buttons["Search"].tap(); sleep(1); shot("7 search")
        app.buttons["Settings"].firstMatch.tap(); sleep(1); shot("8 settings")
        app.buttons["Get Sofalark Pro"].tap(); XCTAssertTrue(app.buttons["Restore purchase"].waitForExistence(timeout: 10)); shot("9 pro")
    }
}
