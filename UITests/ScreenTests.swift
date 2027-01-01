import XCTest

/// Walks through the app and keeps a picture of every screen.
final class ScreenTests: XCTestCase {
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }

    /// A source that sorts by genre only: the platforms come from the list in the app.
    func testPlatforms() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh"]; app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); app.buttons["Add your source"].tap()
        XCTAssertTrue(app.buttons["Playlist link"].waitForExistence(timeout: 60)); app.buttons["Playlist link"].tap()
        let link = app.textFields["Link to an M3U playlist"]
        XCTAssertTrue(link.waitForExistence(timeout: 60)); link.tap(); link.typeText("http://127.0.0.1:8099/shelves.m3u")
        app.buttons["Add source"].tap()
        XCTAssertTrue(app.tabBars.buttons["Movies"].waitForExistence(timeout: 60)); app.tabBars.buttons["Movies"].tap()
        let netflix = app.buttons["Netflix"]
        XCTAssertTrue(netflix.waitForExistence(timeout: 60)); XCTAssertTrue(app.buttons["Disney+"].exists); XCTAssertFalse(app.buttons["Hulu"].exists); shot("20 platforms")
        netflix.tap(); sleep(1); shot("21 netflix")
        func title(_ t: String) -> Bool { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch.exists }
        XCTAssertTrue(title("Bird Box")); XCTAssertFalse(title("Titanic")); XCTAssertFalse(title("Hocus Pocus 2"))
        app.buttons["EN | Comedy"].tap(); sleep(1); shot("22 netflix comedy"); XCTAssertTrue(title("Hubie Halloween")); XCTAssertFalse(title("Bird Box"))
        app.tabBars.buttons["Series"].tap(); XCTAssertTrue(app.buttons["Netflix"].waitForExistence(timeout: 60)); shot("23 series")
        app.buttons["Group: All series"].tap(); sleep(1); shot("24 groups"); app.buttons["Close"].firstMatch.tap()
    }

    /// Searching by who is in a film: nothing is called "tom", so his titles are shown at once.
    func testActorSearch() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh", "-people", "http://127.0.0.1:8099/people/"]; app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); app.buttons["Add your source"].tap()
        let server = app.textFields["Server address"]
        XCTAssertTrue(server.waitForExistence(timeout: 60)); server.tap(); server.typeText("http://127.0.0.1:8099")
        app.textFields["Username"].tap(); app.textFields["Username"].typeText("u"); app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText("p")
        app.buttons["Add source"].tap()
        let search = app.tabBars.buttons["Search"]
        XCTAssertTrue(search.waitForExistence(timeout: 60)); sleep(3)
        if app.buttons["Not Now"].exists { app.buttons["Not Now"].tap() } // the phone offers to keep the password
        search.tap(); let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 60)); field.tap(); field.typeText("tom")
        func seen(_ t: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch }
        XCTAssertTrue(seen("With Tom Reed").waitForExistence(timeout: 60)); XCTAssertTrue(seen("Film 3").waitForExistence(timeout: 30)); shot("70 actor")
        let other = seen("Tommy Lane"); XCTAssertTrue(other.exists); other.tap()
        XCTAssertTrue(seen("With Tommy Lane").waitForExistence(timeout: 30)); XCTAssertTrue(seen("Film 4").exists); XCTAssertFalse(seen("Film 3").exists); shot("71 other actor")
    }

    /// Our own cast button: there for a live channel and an .mkv film, comes with a touch, opens Apple's list of TVs.
    func testCast() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh"]; app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); app.buttons["Add your source"].tap()
        XCTAssertTrue(app.buttons["Playlist link"].waitForExistence(timeout: 60)); app.buttons["Playlist link"].tap()
        let link = app.textFields["Link to an M3U playlist"]
        XCTAssertTrue(link.waitForExistence(timeout: 60)); link.tap(); link.typeText("http://127.0.0.1:8099/cast.m3u")
        app.buttons["Add source"].tap()
        XCTAssertTrue(app.tabBars.buttons["Live"].waitForExistence(timeout: 60)); app.tabBars.buttons["Live"].tap()
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Village Cam'")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 60)); channel.tap()
        let cast = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Play on a TV' OR identifier == 'cast'")).firstMatch
        XCTAssertTrue(cast.waitForExistence(timeout: 60), "no cast button on a channel"); shot("30 cast live start")
        sleep(12); shot("31 cast live hidden"); app.tap(); sleep(1); shot("32 cast live touched")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(4); app.tap(); sleep(1); shot("33 cast wide"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        app.tap(); sleep(1); shot("34 before the list") // the button goes after 5 s, too quick for this test to press it
    }

    /// The guide with all channels side by side: there with Pro, offered without.
    func testGuide() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh"]; app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); app.buttons["Add your source"].tap()
        XCTAssertTrue(app.buttons["Playlist link"].waitForExistence(timeout: 60)); app.buttons["Playlist link"].tap()
        let link = app.textFields["Link to an M3U playlist"]
        XCTAssertTrue(link.waitForExistence(timeout: 60)); link.tap(); link.typeText("http://127.0.0.1:8099/guide.m3u")
        app.buttons["Add source"].tap()
        XCTAssertTrue(app.tabBars.buttons["Live"].waitForExistence(timeout: 60)); app.tabBars.buttons["Live"].tap()
        XCTAssertTrue(app.buttons["Guide"].waitForExistence(timeout: 60)); sleep(3); shot("50 list"); app.buttons["Guide"].tap()
        XCTAssertTrue(app.buttons["Restore purchase"].waitForExistence(timeout: 60)); shot("51 offer")
        // with Pro, and nothing else chosen
        app.terminate(); app.launchArguments = ["--pro"]; app.launch()
        XCTAssertTrue(app.tabBars.buttons["Live"].waitForExistence(timeout: 60)); app.tabBars.buttons["Live"].tap()
        let grid = app.collectionViews["guide grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 60)); sleep(5); shot("52 guide")
        grid.swipeUp(); sleep(2); shot("53 down"); grid.swipeLeft(); sleep(2); shot("54 later"); grid.swipeLeft(); sleep(2); shot("55 later still")
        app.buttons["Tomorrow"].firstMatch.tap(); sleep(2); shot("56 tomorrow"); app.buttons["Now"].firstMatch.tap(); sleep(2); shot("57 now")
        // one that is in sight, not half behind the hours at the top
        let show = grid.cells.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > grid.frame.minY + 60 && $0.frame.maxY < grid.frame.maxY }
        XCTAssertNotNil(show); show?.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Everything on'")).firstMatch.waitForExistence(timeout: 60)); sleep(1); shot("58 about")
        // From this page to the channel: the player has to come up, not only its sound.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Watch'")).firstMatch.tap()
        let cast = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Play on a TV' OR identifier == 'cast'")).firstMatch
        XCTAssertTrue(cast.waitForExistence(timeout: 60), "no player after the guide's page"); sleep(8); shot("58b player from the guide")
        app.tap(); let shut = app.buttons["Close"].firstMatch
        if shut.waitForExistence(timeout: 10) { shut.tap() } else { app.swipeDown(velocity: .fast) }; sleep(3)
        XCTAssertTrue(grid.waitForExistence(timeout: 60))
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("59 wide"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        app.buttons["Only with a guide"].tap(); sleep(3); shot("59b only with a guide"); app.buttons["Only with a guide"].tap(); sleep(2)
        app.buttons["List"].tap(); sleep(2); shot("60 list again"); XCTAssertFalse(grid.exists)
        let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS 'News Coast'")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 60)); channel.tap()
        let next = app.buttons["Next channel"]
        XCTAssertTrue(next.waitForExistence(timeout: 60)); sleep(8); app.tap(); sleep(1); shot("60b player"); if !next.isHittable { app.tap(); sleep(1) }; next.tap(); sleep(8); app.tap(); sleep(1); shot("60c next channel")
        XCTAssertTrue(app.buttons["Last channel"].exists); XCTAssertTrue(app.buttons["TVs without AirPlay"].exists)
        let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 10) { close.tap() } else { app.swipeDown(velocity: .fast) }; sleep(2)
        XCTAssertTrue(app.buttons["Refresh the list"].firstMatch.waitForExistence(timeout: 60)); app.buttons["Refresh the list"].firstMatch.tap(); shot("61 refreshing")
        XCTAssertTrue(app.buttons["Refresh the list"].firstMatch.waitForExistence(timeout: 60)); app.buttons["Settings"].firstMatch.tap()
        let buffer = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Buffer size'")).firstMatch
        XCTAssertTrue(buffer.waitForExistence(timeout: 60)); shot("62 settings"); buffer.tap(); sleep(1); shot("63 buffer"); app.buttons["Large"].firstMatch.tap(); sleep(1); shot("64 large")
        app.buttons["Show or hide groups"].firstMatch.tap(); sleep(2); shot("65 groups")
    }

    /// The free movies and episodes are used up.
    func testLimit() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh", "--free-used"]; app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); app.buttons["Add your source"].tap()
        XCTAssertTrue(app.buttons["Playlist link"].waitForExistence(timeout: 60)); app.buttons["Playlist link"].tap()
        let link = app.textFields["Link to an M3U playlist"]
        XCTAssertTrue(link.waitForExistence(timeout: 60)); link.tap(); link.typeText("http://127.0.0.1:8099/free.m3u")
        app.buttons["Add source"].tap()
        XCTAssertTrue(app.tabBars.buttons["Movies"].waitForExistence(timeout: 60)); app.tabBars.buttons["Movies"].tap()
        func tile(_ t: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch }
        XCTAssertTrue(tile("Snow Road").waitForExistence(timeout: 60)); tile("Snow Road").tap()
        XCTAssertTrue(app.buttons["Watch with Pro"].waitForExistence(timeout: 60)); sleep(1); shot("40 locked film"); app.buttons["Watch with Pro"].tap()
        XCTAssertTrue(app.buttons["Restore purchase"].waitForExistence(timeout: 60)); sleep(1); shot("41 offer"); app.buttons["Close"].firstMatch.tap()
        app.tabBars.buttons["Series"].tap(); XCTAssertTrue(tile("The Long Road").waitForExistence(timeout: 60)); tile("The Long Road").tap()
        XCTAssertTrue(app.buttons["Watch with Pro"].waitForExistence(timeout: 60)); sleep(1); shot("42 locked series")
        // with the free ones still there
        app.terminate(); app.launchArguments = []; app.launch()
        XCTAssertTrue(app.tabBars.buttons["Movies"].waitForExistence(timeout: 60)); app.tabBars.buttons["Movies"].tap()
        XCTAssertTrue(tile("Snow Road").waitForExistence(timeout: 60)); tile("Snow Road").tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 60)); sleep(1); shot("43 free left")
    }

    /// Pro on a phone that didn't buy it: sign in with the buyer's email, see the list, change it with a second code, leave.
    func testSignIn() throws {
        func get(_ path: String) throws -> String { try String(contentsOf: URL(string: "http://127.0.0.1:8789/" + path)!, encoding: .utf8) }
        let email = "buyer\(Int.random(in: 1...999_999))@example.com"
        _ = try get("buyer?email=" + email)
        let app = XCUIApplication()
        app.launchArguments = ["--fresh", "--signin", "http://127.0.0.1:8788"]; app.launch()
        XCTAssertTrue(app.buttons["Try it with free films"].waitForExistence(timeout: 60)); app.buttons["Try it with free films"].tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 60)); app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Get Sofalark Pro"].waitForExistence(timeout: 60)); app.buttons["Get Sofalark Pro"].tap()
        let start = app.buttons["Sign in to use Pro"]
        XCTAssertTrue(start.waitForExistence(timeout: 60)); if !start.isHittable { app.swipeUp() }; shot("30 offer"); start.tap()
        let field = app.textFields["Email"]
        XCTAssertTrue(field.waitForExistence(timeout: 60)); field.tap(); field.typeText(email); shot("31 email"); app.buttons["Send the code"].tap()
        let digits = app.textFields["6 digits"]
        XCTAssertTrue(digits.waitForExistence(timeout: 60)); shot("32 code"); digits.typeText("000000")
        XCTAssertTrue(app.staticTexts["That's not the code. Look for the newest email from Sofalark."].waitForExistence(timeout: 60)); shot("33 wrong")
        digits.tap(); digits.typeText(try get("code?email=" + email))
        // The buyer's own code: this phone may add people and remove phones.
        let row = app.buttons["Pro, on 3 of 5 devices"], friend = "f" + email
        XCTAssertTrue(row.waitForExistence(timeout: 60)); shot("34 on")
        app.buttons["Add additional screens"].tap()
        let plus = app.buttons["Increment"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 60)); plus.tap(); plus.tap(); XCTAssertTrue(app.buttons["Pay CA$15.00"].waitForExistence(timeout: 60)); sleep(1); shot("34b screens")
        for _ in 0..<5 { if plus.isEnabled { plus.tap() } }; XCTAssertTrue(app.buttons["Pay CA$25.00"].waitForExistence(timeout: 20), "no more than ten in all"); app.buttons["Close"].firstMatch.tap(); sleep(1)
        row.tap()
        XCTAssertTrue(app.buttons["Remove Living room"].waitForExistence(timeout: 60)); shot("35 devices")
        let add = app.buttons["Add someone"]; if !add.isHittable { app.swipeUp() }; add.tap()
        let their = app.textFields["Their email"]
        XCTAssertTrue(their.waitForExistence(timeout: 60)); their.tap(); their.typeText(friend); shot("36 add"); app.buttons["Add"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Send it"].waitForExistence(timeout: 60)); sleep(1); shot("37 let them know"); app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Hasn't signed in yet"].waitForExistence(timeout: 60)); shot("38 added")
        _ = try get("friend?email=" + friend)
        app.navigationBars.buttons.element(boundBy: 0).tap(); // 3 or 4: the friend may have been counted already
        let now = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'of 5 devices'")).firstMatch; XCTAssertTrue(now.waitForExistence(timeout: 60)); now.tap()
        XCTAssertTrue(app.buttons["Remove Sam's phone"].waitForExistence(timeout: 60)); shot("39 they are in")
        let stop = app.buttons["Stop sharing with \(friend)"]; if !stop.exists || !stop.isHittable { app.swipeUp() }; stop.tap()
        XCTAssertTrue(app.buttons["Stop sharing"].waitForExistence(timeout: 60)); app.buttons["Stop sharing"].firstMatch.tap(); sleep(4)
        XCTAssertFalse(app.buttons["Remove Sam's phone"].exists); shot("40 stopped")
        let out = app.buttons["Sign out"]; for _ in 0..<3 where !out.exists || !out.isHittable { app.swipeUp() }
        out.tap(); shot("41 leave"); app.sheets.buttons["Sign out"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Get Sofalark Pro"].waitForExistence(timeout: 60) || app.staticTexts["This phone is signed out, and Pro is off here."].exists); shot("42 out")

        // Somebody it is shared with
        let host = "h" + email, guest = "g" + email
        _ = try get("buyer?email=\(host)&adds=\(guest)")
        app.terminate(); app.launchArguments = ["--signin", "http://127.0.0.1:8788"]; app.launch()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 60)); app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Get Sofalark Pro"].waitForExistence(timeout: 60)); app.buttons["Get Sofalark Pro"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 60)); if !start.isHittable { app.swipeUp() }; start.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 60)); field.tap(); field.typeText(guest); app.buttons["Send the code"].tap()
        XCTAssertTrue(digits.waitForExistence(timeout: 60)); digits.tap(); digits.typeText(try get("code?email=" + guest))
        let shared = app.buttons["Pro, shared with you"]
        XCTAssertTrue(shared.waitForExistence(timeout: 60)); shot("43 shared"); shared.tap()
        XCTAssertTrue(app.buttons["Stop using their Pro"].waitForExistence(timeout: 60)); shot("44 guest"); XCTAssertFalse(app.buttons["Remove Living room"].exists); XCTAssertFalse(add.exists)
    }

    func testWalk() {
        let app = XCUIApplication()
        app.launchArguments = ["--fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["Add your source"].waitForExistence(timeout: 60)); shot("1 welcome")
        app.buttons["Add your source"].tap()
        XCTAssertTrue(app.textFields["Server address"].waitForExistence(timeout: 60)); shot("2 add source")
        app.buttons["Cancel"].tap()
        app.buttons["Try it with free films"].tap()
        XCTAssertTrue(app.tabBars.buttons["Movies"].waitForExistence(timeout: 60)); shot("3 home")
        app.tabBars.buttons["Movies"].tap()
        let film = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Big Buck Bunny'")).firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 60)); sleep(3); shot("4 movies")
        app.buttons["Group: All movies"].tap()
        let pin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pin '")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 60)); pin.tap(); sleep(1); shot("4b groups")
        app.buttons["Close"].firstMatch.tap(); sleep(1); shot("4c pinned")
        app.tabBars.buttons["Home"].tap(); sleep(2); shot("4d home pinned"); app.tabBars.buttons["Movies"].tap()
        XCTAssertTrue(film.waitForExistence(timeout: 60)); film.tap(); XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 60)); sleep(2); shot("5 movie")
        app.buttons["Play"].tap(); sleep(14); shot("5b playing")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(4); shot("5c playing wide"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        app.tap(); let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 10) { close.tap() } else { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(app.tabBars.buttons["Live"].waitForExistence(timeout: 60), "the player did not close"); sleep(1)
        app.tabBars.buttons["Live"].tap(); sleep(2); shot("6 live")
        app.tabBars.buttons["Search"].tap(); sleep(1); shot("7 search")
        app.buttons["Settings"].firstMatch.tap(); sleep(1); shot("8 settings")
        app.buttons["Get Sofalark Pro"].tap(); XCTAssertTrue(app.buttons["Restore purchase"].waitForExistence(timeout: 60)); shot("9 pro")

        // bought, but in use on five other devices
        app.terminate(); app.launchArguments = ["--five-others"]; app.launch()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 60)); app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["Pro isn't on for this device"]
        XCTAssertTrue(row.waitForExistence(timeout: 60)); row.tap() // Apple's test shop can take 20 s to answer on GitHub's Mac
        let old = app.buttons["Remove Old iPhone"]
        XCTAssertTrue(old.waitForExistence(timeout: 60)); XCTAssertFalse(app.staticTexts["This device"].exists); shot("10 devices full")
        old.tap(); XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 60)); shot("11 remove")
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["This device"].waitForExistence(timeout: 60)); XCTAssertFalse(old.exists); sleep(1); shot("12 devices on")
    }
}
