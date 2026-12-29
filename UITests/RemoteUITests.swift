import XCTest

/// Needs Tools/fake_devices.py running. Pass its address with TEST_RUNNER_FAKE_HOST, and its PORT_SHIFT with TEST_RUNNER_FAKE_SHIFT.
@MainActor
final class RemoteUITests: XCTestCase {
    private let host = ProcessInfo.processInfo.environment["FAKE_HOST"] ?? "127.0.0.1"
    private let shift = Int(ProcessInfo.processInfo.environment["FAKE_SHIFT"] ?? "") ?? 0
    private var devices: [String] {
        ["-address.denon", "\(host):\(9023 + shift)", "-address.audioflow", "\(host):\(9080 + shift)", "-address.wiim", "\(host):\(9443 + shift)"]
    }
    private var search: [String] { ["-wiimQueuePort", "\(9444 + shift)", "-pretendYouTube", "http://\(host):\(9445 + shift)", "-youtubeKey", "test"] }

    private func flip(_ s: XCUIElement) {
        wait(s, "enabled == true")
        // A switch with its label in the same row is only the last part of that row.
        s.coordinate(withNormalizedOffset: CGVector(dx: s.frame.width > 100 ? 0.93 : 0.8, dy: 0.5)).tap()
    }

    private func commands() async throws -> [String] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(9099 + shift)/log")!)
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

    func testRooms() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices
        app.launch()

        let earlier = try await commands().count
        // Opens on Music, which is the first tab, with Settings at the top left.
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        let music = app.tabBars.buttons["Music"], zonesTab = app.tabBars.buttons["Zones"], detailsTab = app.tabBars.buttons["Details"]
        XCTAssertTrue(music.isSelected)
        XCTAssertLessThan(music.frame.midX, zonesTab.frame.midX)
        XCTAssertLessThan(app.buttons["Settings"].frame.midX, app.frame.width / 4)
        // Play turns the Living room on.
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        zonesTab.tap()
        for device in ["Denon", "Speakers", "WiiM"] {
            XCTAssertTrue(app.descendants(matching: .any)["\(device), connected"].firstMatch.waitForExistence(timeout: 10), device)
        }

        // One card: five switches, one volume and one source.
        let tv = app.buttons["TV"], living = app.buttons["Living room"], alfresco = app.buttons["Alfresco"]
        let garage = app.buttons["Garage"], rumpus = app.buttons["Rumpus"], level = app.staticTexts["level"]
        wait(living, "value == 'On'", 12)
        wait(level, "label == '40'", 12)
        XCTAssertEqual(tv.value as? String, "Off")
        XCTAssertEqual(app.switches.count, 0)
        XCTAssertEqual(app.sliders.count, 1)
        XCTAssertLessThan(tv.frame.maxY, living.frame.minY)
        XCTAssertEqual(rumpus.frame.minX, living.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(rumpus.frame.minY, living.frame.minY)
        XCTAssertEqual(garage.frame.minX, alfresco.frame.minX, accuracy: 1)
        XCTAssertEqual(garage.frame.minY, rumpus.frame.minY, accuracy: 1)
        // The last one off switches the amp off.
        living.tap()
        wait(living, "value == 'Off'")
        wait(level, "label == 'Off'", 12)
        snap("1-off")
        // Two quick taps both count, and each button switches its own output.
        living.tap()
        rumpus.tap()
        wait(level, "label == '40'", 12)
        wait(rumpus, "value == 'On'")
        XCTAssertEqual(garage.value as? String, "Off")
        wait(app.buttons["Volume up"], "enabled == true", 12)
        rumpus.tap()
        wait(rumpus, "value == 'Off'")
        XCTAssertEqual(living.value as? String, "On")
        wait(app.buttons["Volume up"], "enabled == true", 12)
        app.buttons["Volume up"].tap()
        wait(level, "label == '41'")
        snap("2-on")

        // Turning rooms on doesn't start music. Turning the last one off stops it, and leaves the TV alone.
        music.tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 3))
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        zonesTab.tap()
        // The TV joins the rooms, on their source and volume.
        let ready = app.buttons["Volume up"]
        tv.tap()
        wait(tv, "value == 'On'", 12)
        wait(ready, "enabled == true", 12)
        XCTAssertEqual(level.label, "41")
        // On another source it's separate, and the card controls only the rooms.
        detailsTab.tap()
        app.buttons["detailsSource1"].tap()
        app.buttons["TV Audio"].tap()
        wait(app.buttons["detailsSource1"], "label CONTAINS 'TV Audio'", 12)
        zonesTab.tap()
        wait(tv, "value == 'On · TV Audio'", 12)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'CBL/SAT'")).firstMatch.exists, "The card doesn't name sources for the volume")
        app.buttons["Volume up"].tap()
        wait(level, "label == '42'")
        snap("3-split")
        // Tapping it then brings it back to the music instead of turning it off.
        tv.tap()
        snap("k-switching")
        wait(tv, "value == 'On'", 12)
        wait(ready, "enabled == true", 12)
        XCTAssertEqual(level.label, "42")
        // Tapping it again puts it back on its own source and volume.
        tv.tap()
        wait(tv, "value == 'On · TV Audio'", 12)
        wait(app.buttons["Volume up"], "enabled == true", 12)
        XCTAssertEqual(tv.value as? String, "On · TV Audio")
        living.tap()
        wait(living, "value == 'Off'")
        wait(app.buttons["Volume up"], "enabled == true", 12)
        XCTAssertTrue((tv.value as? String)?.hasPrefix("On ·") == true, "On, but not with the music")
        XCTAssertEqual(level.label, "41", "The TV has its own volume back")

        // Details: what each device reports, with controls that change one thing only.
        detailsTab.tap()
        let zone2 = app.switches["Amp Zone 2 power"], outputB = app.switches["Output B"]
        XCTAssertTrue(zone2.waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Amp Zone 1 power"].value as? String, "1")
        XCTAssertEqual(zone2.value as? String, "0")
        XCTAssertEqual(app.staticTexts["detailsVolume1"].label, "41")
        snap("e-details")
        app.swipeUp() // The subwoofer's card pushes Zone 2 down.
        flip(zone2)
        wait(zone2, "value == '1'", 12)
        app.buttons["Amp Zone 2 volume up"].tap()
        wait(app.staticTexts["detailsVolume2"], "label == '43'")
        XCTAssertEqual(app.staticTexts["detailsVolume1"].label, "41", "Fine tuning one zone leaves the other")
        app.buttons["detailsSource2"].tap()
        app.buttons["Game"].tap()
        wait(app.buttons["detailsSource2"], "label CONTAINS 'Game'")
        snap("h-details-tuned")
        zonesTab.tap()
        XCTAssertTrue(app.staticTexts["Amp on, no rooms selected"].waitForExistence(timeout: 5))
        XCTAssertEqual(living.value as? String, "Off")
        XCTAssertEqual(level.label, "41", "No rooms, so it controls the TV")
        snap("f-no-rooms")
        detailsTab.tap()
        app.swipeUp()
        flip(outputB)
        wait(outputB, "value == '1'")
        zonesTab.tap()
        wait(alfresco, "value == 'On'")
        XCTAssertFalse(app.staticTexts["Amp on, no rooms selected"].exists)
        wait(level, "label == '43'")
        alfresco.tap()
        wait(alfresco, "value == 'Off'")
        tv.tap()
        wait(level, "label == 'Off'", 12)

        let sent = Array(try await commands().dropFirst(earlier))
        XCTAssertEqual(sent.first { $0.hasPrefix("audioflow") }, "audioflow /zones 1 0 0 0")
        XCTAssertTrue(sent.contains("denon Z2ON") && sent.contains("denon Z241") && sent.contains("denon Z2OFF") && sent.contains("audioflow /zones/2 1"))
        XCTAssertEqual(sent.filter { $0.hasPrefix("denon ZM") }, ["denon ZMON", "denon ZMOFF"], "Only the TV button switches the TV")
        XCTAssertEqual(sent.filter { $0.hasPrefix("denon MV") }, ["denon MV41", "denon MV42", "denon MV41"], "Matched each time it joins, put back each time it leaves")
    }

    func testMusicAndTV() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices
        app.launch()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        let music = app.tabBars.buttons["Music"], zonesTab = app.tabBars.buttons["Zones"]
        let level = app.staticTexts["level"], title = app.staticTexts["trackTitle"], tv = app.buttons["TV"], detailsTab = app.tabBars.buttons["Details"]
        XCTAssertTrue(app.buttons["Dinner"].waitForExistence(timeout: 5))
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

        // The preset turned the Living room on.
        wait(level, "label == '40'", 12)
        // Sources are chosen on Details. Rooms can't play TV Audio or HEOS Music.
        let source1 = app.buttons["detailsSource1"], source2 = app.buttons["detailsSource2"]
        func choose(_ name: String, _ source: XCUIElement) {
            wait(source, "enabled == true", 12)
            source.tap()
            // Not the pickers themselves, which show the same names.
            app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'detailsSource'", name)).firstMatch.tap()
            wait(source, "label CONTAINS '\(name)'", 12)
        }
        detailsTab.tap()
        wait(source2, "enabled == true AND label CONTAINS 'CBL/SAT'", 12)
        source2.tap()
        XCTAssertTrue(app.buttons["Blu-ray"].waitForExistence(timeout: 3))
        snap("4-room-sources")
        XCTAssertFalse(app.buttons["HEOS Music"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'TV Audio' AND identifier != 'detailsSource1'")).count, 0)
        app.buttons["Game"].tap()
        wait(source2, "label CONTAINS 'Game'", 12)
        zonesTab.tap()

        // The TV joins on whatever the rooms are playing.
        let ready = app.buttons["Volume up"]
        tv.tap()
        wait(tv, "value == 'On · Game'", 12)
        wait(ready, "enabled == true", 12)
        XCTAssertEqual(level.label, "40")
        snap("7-both")
        detailsTab.tap()
        choose("CBL/SAT", source2)
        choose("CBL/SAT", source1)
        zonesTab.tap()
        wait(tv, "value == 'On'")
        ready.tap()
        wait(level, "label == '41'")
        snap("9-music-on-tv")
        app.buttons["Mute"].tap()
        wait(level, "label == 'Muted'")
        app.buttons["Mute"].tap()
        wait(level, "label == '41'")
        detailsTab.tap()
        choose("HEOS Music", source1)
        zonesTab.tap()
        wait(tv, "value == 'On · HEOS Music'")

        // Coming back to the app opens Music too.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8) || app.state == .runningBackgroundSuspended)
        app.activate()
        wait(music, "selected == true")

        // Leave the pretend devices off for the next test.
        zonesTab.tap()
        app.buttons["Living room"].tap()
        tv.tap()
        wait(level, "label == 'Off'", 12)
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Connected"].firstMatch.waitForExistence(timeout: 5))
        snap("5-settings")

        let sent = try await commands()
        let seeks = sent.compactMap { $0.hasPrefix("wiim setPlayerCmd:seek:") ? Int($0.split(separator: ":").last!) : nil }
        XCTAssertEqual(seeks.count, 1, "Only the final position is sent")
        XCTAssertEqual(Double(seeks.first ?? 0), 100, accuracy: 25)
        XCTAssertTrue(sent.contains("wiim setPlayerCmd:loopmode:2") && sent.contains("wiim MCUKeyShortClick:2") && sent.contains("audioflow /zones 1 0 0 0"))
        XCTAssertEqual(sent.filter { $0.hasPrefix("denon ") && !$0.hasPrefix("denon Z2") },
                       ["denon ZMON", "denon MV40", "denon SIGAME", "denon SISAT/CBL", "denon MV41", "denon MUON", "denon MUOFF", "denon SINET", "denon ZMOFF"])
        XCTAssertTrue(["denon Z2SAT/CBL", "denon Z241", "denon Z2MUON", "denon Z2MUOFF"].allSatisfy(sent.contains), "The rooms follow")
    }

    /// Named to run last, because it leaves the pretend WiiM playing.
    func testZFindAndPlay() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices + search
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
        XCTAssertEqual(after.last { $0.hasPrefix("denon Z2O") }, "denon Z2ON", "Choosing a song turns the rooms on")
        app.tabBars.buttons["Details"].tap()
        wait(app.buttons["detailsSource2"], "label CONTAINS 'CBL/SAT'")
    }

    func testSubwoofer() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices + ["-pretendSub", "YES", "-pretendEmptyPreset", "3"]
        app.launch()
        app.tabBars.buttons["Details"].tap()
        let level = app.staticTexts["subVolume"], movie = app.buttons["MOVIE preset"], music = app.buttons["MUSIC preset"]
        wait(level, "label == '-16 dB'")
        wait(music, "value == 'Selected'")
        XCTAssertLessThan(level.frame.midY, app.buttons["detailsSource1"].frame.midY, "Above the amp")
        XCTAssertFalse(app.buttons["CUSTOM preset"].isEnabled)
        XCTAssertEqual(app.buttons["CUSTOM preset"].value as? String, "Empty")
        XCTAssertTrue(app.buttons["Open SVS app"].exists)
        snap("l-sub")
        app.buttons["Subwoofer volume up"].tap()
        wait(level, "label == '-15 dB'")
        app.buttons["Subwoofer volume down"].tap()
        wait(level, "label == '-16 dB'")
        // The slider stops at the maximum.
        app.sliders["Subwoofer volume"].adjust(toNormalizedSliderPosition: 1)
        wait(level, "label == '-10 dB'")
        wait(app.buttons["Subwoofer volume up"], "enabled == false")
        app.buttons["Subwoofer volume down"].tap()
        wait(level, "label == '-11 dB'")
        movie.tap()
        wait(movie, "value == 'Selected'")
        wait(level, "label == '-10 dB'")
        XCTAssertNotEqual(music.value as? String, "Selected")
        XCTAssertFalse(app.staticTexts["subMessage"].exists)
        snap("m-sub-movie")
        // Holding a preset saves the volume to it, without loading it or reordering the cards.
        app.buttons["Subwoofer volume down"].tap()
        app.buttons["Subwoofer volume down"].tap()
        wait(level, "label == '-12 dB'")
        movie.press(forDuration: 1)
        XCTAssertTrue(app.alerts["Save -12 dB to MOVIE?"].waitForExistence(timeout: 3))
        snap("q-sub-save")
        app.alerts.buttons["Save"].tap()
        wait(movie, "value == 'Selected'")
        XCTAssertFalse(app.navigationBars["Reorder Cards"].exists)
        XCTAssertEqual(level.label, "-12 dB")
        // Not over a preset with a different sound.
        music.press(forDuration: 1)
        XCTAssertTrue(app.staticTexts["subMessage"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        music.tap()
        wait(music, "value == 'Selected'")
        wait(level, "label == '-10 dB'")
        movie.tap()
        wait(movie, "value == 'Selected'")
        wait(level, "label == '-12 dB'")
        app.buttons["Subwoofer volume up"].tap()
        app.buttons["Subwoofer volume up"].tap()
        wait(level, "label == '-10 dB'")
        XCTAssertTrue(app.descendants(matching: .any)["Subwoofer connected"].firstMatch.exists)
        app.tabBars.buttons["Zones"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["SVS, connected"].firstMatch.waitForExistence(timeout: 5))
        snap("r-svs-status")
        // Music lets go of the sub, and coming back connects again.
        app.tabBars.buttons["Music"].tap()
        app.tabBars.buttons["Details"].tap()
        wait(movie, "value == 'Selected'")
        // The maximum can be changed.
        app.buttons["Settings"].tap()
        let maximum = app.steppers["Subwoofer: -10 dB"]
        for _ in 0..<4 where !maximum.isHittable { app.swipeUp() }
        maximum.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.steppers["Subwoofer: -9 dB"].waitForExistence(timeout: 3))
        snap("n-sub-maximum")
        app.buttons["Done"].tap()
        app.buttons["Subwoofer volume up"].tap()
        wait(level, "label == '-9 dB'")

        // Holding a control doesn't start reordering, but holding the card does.
        let slider = app.sliders["Subwoofer volume"], reordering = app.navigationBars["Reorder Cards"]
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        thumb.press(forDuration: 1.2)
        XCTAssertFalse(reordering.waitForExistence(timeout: 1))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1.2)
        XCTAssertFalse(reordering.waitForExistence(timeout: 1))
        app.buttons["Subwoofer volume down"].press(forDuration: 1.2)
        XCTAssertFalse(reordering.waitForExistence(timeout: 1))
        // A slider still works after being held for a moment.
        thumb.press(forDuration: 1.2, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)))
        XCTAssertFalse(reordering.waitForExistence(timeout: 1))
        let now = Int(level.label.replacingOccurrences(of: " dB", with: "")) ?? 0
        XCTAssertLessThan(now, -20, "Dragged down after a hold")
        let subTitle = app.staticTexts["Subwoofer"], ampTitle = app.staticTexts["Amp Zone 1: TV"]
        subTitle.press(forDuration: 1)
        XCTAssertTrue(app.navigationBars["Reorder Cards"].waitForExistence(timeout: 3))
        snap("o-reorder")
        let from = subTitle.frame, to = ampTitle.frame
        let origin = app.coordinate(withNormalizedOffset: .zero), handleX = app.frame.width - 44
        origin.withOffset(CGVector(dx: handleX, dy: from.midY))
            .press(forDuration: 0.7, thenDragTo: origin.withOffset(CGVector(dx: handleX, dy: to.midY + 20)), withVelocity: .slow, thenHoldForDuration: 0.7)
        app.buttons["Done"].tap()
        XCTAssertTrue(level.waitForExistence(timeout: 3))
        XCTAssertLessThan(ampTitle.frame.minY, subTitle.frame.minY)
        // The order is remembered.
        app.terminate()
        app.launch()
        app.tabBars.buttons["Details"].tap()
        XCTAssertTrue(level.waitForExistence(timeout: 5))
        XCTAssertLessThan(ampTitle.frame.minY, subTitle.frame.minY)
        snap("p-reordered")
    }

    /// Also runs late, because it changes what the pretend WiiM is doing.
    func testZLeaveSearchBox() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices + search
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

    /// The simulator has no volume buttons, so the app pretends one is pressed.
    func testZVolumeButton() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = devices
        app.launch()
        app.tabBars.buttons["Zones"].tap()
        let living = app.buttons["Living room"], level = app.staticTexts["level"]
        XCTAssertTrue(living.waitForExistence(timeout: 10))
        wait(app.buttons["Mute"], "exists == true")
        try await Task.sleep(for: .seconds(1))
        if living.value as? String == "Off" { living.tap() }
        wait(living, "value == 'On'", 12)
        wait(app.buttons["Volume up"], "enabled == true", 12)
        let before = try XCTUnwrap(Int(level.label))
        app.terminate()

        app.launchArguments = devices + ["-pretendVolumePress", "YES"]
        app.launch()
        let pill = app.descendants(matching: .any)["volumePill"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 12))
        snap("m-volume-pill")
        wait(pill, "exists == false")
        app.tabBars.buttons["Zones"].tap()
        wait(level, "label == '\(before + 1)'")
        XCTAssertEqual(app.sliders.count, 1, "The hidden system volume isn't announced")
        let sent = try await commands()
        XCTAssertEqual(sent.last { $0.hasPrefix("denon Z2") }, "denon Z2\(before + 1)")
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

        // Details says a device can't be reached instead of showing values.
        app.tabBars.buttons["Details"].tap()
        XCTAssertTrue(app.staticTexts["Can't be reached on the network"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.switches.count, 0)
        let signal = app.buttons["Not connected"]
        XCTAssertTrue(signal.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["subVolume"].exists)
        snap("g-unreachable")
        signal.tap()
        XCTAssertTrue(app.staticTexts["Can't find the subwoofer. It may be asleep, out of Bluetooth range, or connected to the SVS app."].waitForExistence(timeout: 3))
        app.alerts.buttons["OK"].tap()
    }
}
