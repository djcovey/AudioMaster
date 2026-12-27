import XCTest

/// Needs Tools/fake_devices.py running. Pass its address with TEST_RUNNER_FAKE_HOST.
@MainActor
final class RemoteUITests: XCTestCase {
    private func commands() async throws -> [String] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:9099/log")!)
        return try JSONDecoder().decode([String].self, from: data)
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func wait(_ element: XCUIElement, _ format: String, _ seconds: TimeInterval = 8) {
        let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: seconds), .completed, "\(element) \(format)")
    }

    func testWholeRemote() async throws {
        continueAfterFailure = false
        let host = ProcessInfo.processInfo.environment["FAKE_HOST"] ?? "127.0.0.1"
        let app = XCUIApplication()
        app.launchArguments = ["-address.denon", "\(host):9023", "-address.audioflow", "\(host):9080", "-address.wiim", "\(host):9443"]
        app.launch()

        // Opens on Music, which is the first tab, with Settings at the top left.
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        let music = app.tabBars.buttons["Music"], zonesTab = app.tabBars.buttons["Zones"]
        XCTAssertTrue(music.isSelected)
        XCTAssertLessThan(music.frame.midX, zonesTab.frame.midX)
        XCTAssertLessThan(app.buttons["Settings"].frame.midX, app.frame.width / 4)
        // Play turns the Ceiling Zone on.
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        zonesTab.tap()

        for device in ["Denon", "Speakers", "WiiM"] {
            XCTAssertTrue(app.descendants(matching: .any)["\(device), connected"].firstMatch.waitForExistence(timeout: 10), device)
        }
        let living = app.buttons["Living room"], alfresco = app.buttons["Alfresco"]
        let level = app.staticTexts["level2"], title = app.staticTexts["trackTitle"]
        XCTAssertEqual(living.value as? String, "On")
        let tvSwitch = app.switches["TV Zone power"], ceilingSwitch = app.switches["Ceiling Zone power"]
        func flip(_ s: XCUIElement) {
            wait(s, "enabled == true")
            s.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        }
        wait(level, "label == '40'", 12)
        XCTAssertFalse(app.buttons["All On"].exists || app.buttons["All Off"].exists)
        flip(ceilingSwitch)
        wait(level, "label == 'Off'", 12)
        let garage = app.buttons["Garage"], rumpus = app.buttons["Rumpus"]
        XCTAssertEqual(rumpus.frame.minX, living.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(rumpus.frame.minY, living.frame.minY)
        XCTAssertEqual(garage.frame.minX, alfresco.frame.minX, accuracy: 1)
        XCTAssertEqual(garage.frame.minY, rumpus.frame.minY, accuracy: 1)
        // Moved buttons still switch their own outputs.
        rumpus.tap()
        wait(rumpus, "value == 'On'")
        XCTAssertEqual(garage.value as? String, "Off")
        rumpus.tap()
        wait(rumpus, "value == 'Off'")
        snap("1-start")

        flip(ceilingSwitch)
        wait(level, "label == '40'", 12)
        wait(ceilingSwitch, "enabled == true")
        app.buttons["Ceiling Zone volume up"].tap()
        wait(level, "label == '41'")
        alfresco.tap()
        wait(alfresco, "value == 'On'")
        snap("2-on")

        app.tabBars.buttons["Music"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 3), "The zone switch must not start music")
        XCTAssertTrue(app.buttons["Dinner"].isHittable, "Presets should be visible without scrolling")
        XCTAssertTrue(app.buttons["Browse in WiiM Home"].isHittable)
        app.buttons["Next"].tap()
        let shuffle = app.buttons["Shuffle"], again = app.buttons["Repeat"]
        shuffle.tap()
        wait(shuffle, "value == 'On'")
        again.tap()
        wait(again, "value == 'All'")
        XCTAssertEqual(shuffle.value as? String, "On")
        shuffle.tap()
        wait(shuffle, "value == 'Off'")
        again.tap()
        wait(again, "value == 'One'")
        wait(title, "label == 'Second Song'")
        let bar = app.sliders["Song position"], elapsed = app.staticTexts["elapsed"]
        XCTAssertEqual(app.staticTexts["duration"].label, "3:20")
        XCTAssertTrue(elapsed.label.hasPrefix("0:3") || elapsed.label.hasPrefix("0:4"), elapsed.label)
        XCTAssertGreaterThan(bar.frame.minY, app.buttons["Pause"].exists ? app.buttons["Pause"].frame.maxY : app.buttons["Play"].frame.maxY)
        XCTAssertLessThan(bar.frame.maxY, app.buttons["Browse in WiiM Home"].frame.minY)
        bar.adjust(toNormalizedSliderPosition: 0.5)
        wait(elapsed, "label BEGINSWITH '1:'")
        app.buttons["Dinner"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        snap("3-music")
        app.tabBars.buttons["Zones"].tap()

        app.buttons["source2"].tap()
        snap("4-sources")
        XCTAssertTrue(app.buttons["Blu-ray"].waitForExistence(timeout: 3))
        // The only match is Zone 1's current source, not an entry in this menu.
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'TV Audio' AND identifier != 'source1'")).count, 0)
        XCTAssertFalse(app.buttons["HEOS Music"].exists)
        app.buttons["Game"].tap()
        wait(app.buttons["source2"], "label CONTAINS 'Game'")

        // Zone 1: on, WiiM source, volume, then left on while Zone 2 is switched off.
        let tvLevel = app.staticTexts["level1"]
        XCTAssertLessThan(tvLevel.frame.minY, level.frame.minY, "TV Zone starts above Ceiling Zone")
        XCTAssertEqual(app.buttons["source1"].frame.minX, app.buttons["source2"].frame.minX, accuracy: 0.5)
        XCTAssertEqual(tvLevel.label, "Off")
        XCTAssertEqual(tvSwitch.frame.minX, ceilingSwitch.frame.minX, accuracy: 0.5)
        flip(tvSwitch)
        wait(tvLevel, "label == '48'", 12)
        wait(tvSwitch, "enabled == true")
        app.buttons["source1"].tap()
        XCTAssertTrue(app.buttons["HEOS Music"].waitForExistence(timeout: 3))
        snap("6-zone1-sources")
        app.buttons["CBL/SAT"].tap()
        wait(app.buttons["source1"], "label CONTAINS 'CBL/SAT'")
        app.buttons["TV Zone volume up"].tap()
        wait(tvLevel, "label == '49'")
        snap("7-zone1")
        // The widest header: a long source name while muted.
        app.buttons["source1"].tap()
        app.buttons["HEOS Music"].tap()
        wait(app.buttons["source1"], "label CONTAINS 'HEOS Music'")
        app.buttons["TV Zone mute"].tap()
        wait(tvLevel, "label == 'Muted'")
        snap("8-widest")
        app.buttons["TV Zone mute"].tap()
        wait(tvLevel, "label == '49'")

        flip(ceilingSwitch)
        wait(level, "label == 'Off'", 12)
        XCTAssertEqual(tvLevel.label, "49", "Switching Zone 2 must leave Zone 1 alone")
        XCTAssertEqual(living.value as? String, "On")
        XCTAssertEqual(alfresco.value as? String, "On")

        // Hold a card, drag Ceiling Zone above TV Zone, and check it's remembered after a restart.
        app.staticTexts["TV Zone"].press(forDuration: 1)
        let handles = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Reorder'  AND label CONTAINS 'Zone'"))
        XCTAssertTrue(handles.firstMatch.waitForExistence(timeout: 3))
        snap("9-reorder")
        let from = app.staticTexts["Ceiling Zone"].frame, to = app.staticTexts["TV Zone"].frame
        let origin = app.coordinate(withNormalizedOffset: .zero), handleX = app.frame.width - 44
        origin.withOffset(CGVector(dx: handleX, dy: from.midY))
            .press(forDuration: 0.5, thenDragTo: origin.withOffset(CGVector(dx: handleX, dy: to.midY - 12)))
        app.buttons["Done"].tap()
        XCTAssertTrue(level.waitForExistence(timeout: 3))
        XCTAssertLessThan(level.frame.minY, tvLevel.frame.minY)
        app.terminate()
        app.launch()
        zonesTab.tap()
        XCTAssertTrue(level.waitForExistence(timeout: 5))
        XCTAssertLessThan(level.frame.minY, tvLevel.frame.minY)
        snap("a-reordered")

        // Coming back to the app opens Music too.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8) || app.state == .runningBackgroundSuspended)
        app.activate()
        wait(music, "selected == true")

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Connected"].firstMatch.waitForExistence(timeout: 5))
        snap("5-settings")

        let sent = try await commands()
        let seeks = sent.compactMap { $0.hasPrefix("wiim setPlayerCmd:seek:") ? Int($0.split(separator: ":").last!) : nil }
        XCTAssertEqual(seeks.count, 1, "Only the final position is sent")
        XCTAssertEqual(Double(seeks.first ?? 0), 100, accuracy: 25)
        XCTAssertTrue(sent.contains("denon Z2ON") && sent.contains("denon Z241") && sent.contains("denon Z2OFF"))
        XCTAssertTrue(sent.contains("wiim setPlayerCmd:loopmode:2") && sent.contains("audioflow /zones/4 1") && sent.contains("audioflow /zones/2 1") && sent.contains("wiim MCUKeyShortClick:2"))
        XCTAssertFalse(sent.contains { $0.hasPrefix("audioflow /zones ") })
        XCTAssertEqual(sent.filter { $0 == "wiim setPlayerCmd:pause" }.count, 1, "Only the Pause button pauses")
        XCTAssertEqual(sent.filter { $0.hasPrefix("denon ") && !$0.hasPrefix("denon Z2") }, ["denon ZMON", "denon SISAT/CBL", "denon MV49", "denon SINET", "denon MUON", "denon MUOFF"])
    }

    /// Named to run last, because it leaves the pretend WiiM playing.
    func testZFindAndPlay() async throws {
        continueAfterFailure = false
        let host = ProcessInfo.processInfo.environment["FAKE_HOST"] ?? "127.0.0.1"
        let app = XCUIApplication()
        app.launchArguments = ["-address.denon", "\(host):9023", "-address.audioflow", "\(host):9080", "-address.wiim", "\(host):9443",
                               "-wiimQueuePort", "9444", "-pretendYouTube", "http://\(host):9445", "-youtubeKey", "test"]
        app.launch()
        app.tabBars.buttons["Music"].tap()
        let title = app.staticTexts["trackTitle"], field = app.textFields["Song, artist or playlist"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("numb linkin park\n")
        let close = app.buttons["Close matches"], first = app.buttons["Play Numb, Linkin Park"]
        func searchAgain() {
            field.tap()
            field.typeText("\n")
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            wait(first, "enabled == true", 12)
        }
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        wait(first, "enabled == true")
        XCTAssertEqual(app.state, .runningForeground, "Must not leave the app")
        let before = try await commands()
        XCTAssertTrue(before.contains("search numb%20linkin%20park"))
        XCTAssertFalse(before.contains { $0.hasPrefix("queue") }, "Searching must not play anything")
        XCTAssertNotEqual(before.last { $0.hasPrefix("denon Z2O") }, "denon Z2ON", "Searching must not turn a zone on")
        snap("d-found")

        // Choosing one plays it and closes the list.
        app.buttons["Play Don't Stay, Linkin Park"].tap()
        wait(title, "label == 'Playing TLvid2'", 12)
        wait(close, "exists == false")
        searchAgain()
        app.buttons["Play songs like Numb"].tap()
        wait(title, "label == 'Playing RDAMVMvid0'", 12)
        wait(close, "exists == false")

        // Tapping a button outside closes the list and still works the button.
        searchAgain()
        app.buttons["Pause"].tap()
        wait(close, "exists == false")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))

        // So do tapping plain background and leaving the tab.
        searchAgain()
        title.tap()
        wait(close, "exists == false")
        searchAgain()
        app.tabBars.buttons["Zones"].tap()
        app.tabBars.buttons["Music"].tap()
        wait(close, "exists == false")
        let after = try await commands()
        XCTAssertEqual(after.filter { $0.hasPrefix("queue") }, ["queue TLvid2", "queue RDAMVMvid0"])
        XCTAssertEqual(after.last { $0.hasPrefix("denon Z2O") }, "denon Z2ON", "Choosing a song turns the Ceiling Zone on")
        app.tabBars.buttons["Zones"].tap()
        wait(app.buttons["source2"], "label CONTAINS 'CBL/SAT'")
    }

    /// Also runs late, because it changes what the pretend WiiM is doing.
    func testZLeaveSearchBox() async throws {
        continueAfterFailure = false
        let host = ProcessInfo.processInfo.environment["FAKE_HOST"] ?? "127.0.0.1"
        let app = XCUIApplication()
        app.launchArguments = ["-address.denon", "\(host):9023", "-address.audioflow", "\(host):9080", "-address.wiim", "\(host):9443",
                               "-wiimQueuePort", "9444", "-pretendYouTube", "http://\(host):9445", "-youtubeKey", "test"]
        app.launch()
        app.tabBars.buttons["Music"].tap()
        let title = app.staticTexts["trackTitle"], field = app.textFields["Song, artist or playlist"]
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 10))
        let before = try await commands().filter { $0.hasPrefix("search") }.count

        field.tap()
        wait(field, "hasKeyboardFocus == true")
        field.typeText("numb")
        // A second tap in the box keeps it active.
        field.tap()
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true)
        title.tap()
        wait(field, "hasKeyboardFocus == false")
        XCTAssertEqual(field.value as? String, "numb", "What was typed is kept")

        // Empty background beside the artwork.
        field.tap()
        wait(field, "hasKeyboardFocus == true")
        app.coordinate(withNormalizedOffset: .init(dx: 0.06, dy: 0.3)).tap()
        wait(field, "hasKeyboardFocus == false")

        // Scrolling.
        field.tap()
        wait(field, "hasKeyboardFocus == true")
        app.coordinate(withNormalizedOffset: .init(dx: 0.06, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.06, dy: 0.25)))
        wait(field, "hasKeyboardFocus == false")

        XCTAssertFalse(app.buttons["Close matches"].exists)
        let after = try await commands().filter { $0.hasPrefix("search") }.count
        XCTAssertEqual(after, before, "Leaving the box must not search")
    }

    func testFindMusic() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-address.denon", "127.0.0.1:1", "-address.audioflow", "127.0.0.1:1", "-address.wiim", "127.0.0.1:1"]
        app.launch()
        app.tabBars.buttons["Music"].tap()

        // Voice: accept both permission questions, then check it recovers when there is no microphone, as here.
        app.buttons["Search by voice"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 1...2 {
            let allow = springboard.buttons["Allow"]
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
        XCTAssertTrue(app.staticTexts["Couldn't start listening. Try again, or type instead."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Search by voice"].exists)
        XCTAssertEqual(app.state, .runningForeground)

        // Typing: the simulator has neither WiiM Home nor the App Store, so check the words are handed over.
        let field = app.textFields["Song, artist or playlist"]
        field.tap()
        field.typeText("Better Than Ezra & friends\n")
        app.activate()
        XCTAssertTrue(app.staticTexts["Copied “Better Than Ezra & friends”. Paste it into the search in WiiM Home."].waitForExistence(timeout: 5))
        snap("c-search")
    }
}
