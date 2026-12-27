import XCTest

extension OrbitUITests {
    func testDuoLibraryRailAfterRefolding() async throws {
        #if targetEnvironment(simulator) && compiler(>=6.4)
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires a folding iPhone simulator.")
        }
        try open(extra: ["-orbit-folder-gallery", "-orbit-board-fixture"])
        let folder = app.buttons["folder.Macs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 7))
        func checkControls() {
            let settings = app.buttons["Settings"].firstMatch
            let add = app.buttons["addToolbar"]
            XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(add.isHittable)
            XCTAssertGreaterThan(settings.frame.midX, app.windows.firstMatch.frame.width * 0.8)
            XCTAssertEqual(settings.frame.midX, add.frame.midX, accuracy: 4)
            XCTAssertLessThan(settings.frame.midY, add.frame.midY)
        }
        if hinge.angle < 0.05 {
            checkControls()
            hinge.angle = .pi / 2
            try await Task.sleep(for: .milliseconds(1800))
            hinge.angle = .pi
            try await Task.sleep(for: .milliseconds(1800))
        }
        let menu = app.buttons["Show Sidebar"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(menu.frame.midX, app.buttons["addToolbar"].frame.midX, accuracy: 4)
        snapshot("Library inside")
        hinge.angle = 0
        try await Task.sleep(for: .milliseconds(1800))
        XCTAssertEqual(hinge.angle, 0, accuracy: 0.05)
        snapshot("Library refolded")
        checkControls()
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 5))
        snapshot("Settings on cover")
        #else
        throw XCTSkip("Requires a folding iPhone simulator.")
        #endif
    }

    func testRouteSelectionStaysWithItsMac() throws {
        try open(gallery: true)
        let studio = app.buttons["connection.Mac Studio"]
        XCTAssertTrue(studio.waitForExistence(timeout: 6))
        studio.tap()
        let local = app.buttons["route.Local"]
        XCTAssertTrue(local.waitForExistence(timeout: 4))
        local.tap()
        XCTAssertTrue(local.isSelected)
        let tail = app.buttons["route.Tailscale"]
        tail.tap()
        XCTAssertTrue(tail.isSelected)
        XCTAssertFalse(local.isSelected)
        app.buttons["Back to devices"].tap()
        app.buttons["connection.MacBook Pro"].tap()
        let automatic = app.buttons["route.Automatic"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 4))
        XCTAssertTrue(automatic.isSelected)
        snapshot("MacBook")
        app.buttons["connect.SSH"].tap()
        XCTAssertTrue(app.staticTexts["SSH password"].waitForExistence(timeout: 5))
        snapshot("Sign in")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(studio.waitForExistence(timeout: 5))
    }

    func testConnectionsScrolling() throws {
        try open(extra: ["-orbit-scroll-gallery"])
        let first = app.buttons["connection.Mac mini"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        let window = app.windows.firstMatch
        func scroll(_ from: CGFloat, _ to: CGFloat) {
            let start = window.coordinate(withNormalizedOffset: .init(dx: 0.57, dy: from))
            let end = window.coordinate(withNormalizedOffset: .init(dx: 0.57, dy: to))
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
        }
        let top = first.frame
        let heading = app.staticTexts["Connections"].firstMatch
        XCTAssertTrue(heading.exists)
        let titleRect = heading.frame
        func checkPinnedHeading() {
            XCTAssertTrue(heading.isHittable)
            XCTAssertEqual(titleRect.minY, heading.frame.minY, accuracy: 1)
            XCTAssertEqual(titleRect.minX, heading.frame.minX, accuracy: 1)
        }
        XCTAssertLessThan(titleRect.maxY, top.minY)
        snapshot("Connections Top")
        scroll(0.65, 0.59)
        snapshot("Connections Edge")
        checkPinnedHeading()
        XCTAssertLessThan(first.frame.minY, top.minY)
        scroll(0.65, 0.52)
        snapshot("Connections Partial")
        checkPinnedHeading()
        scroll(0.72, 0.23)
        snapshot("Connections Scrolled")
        checkPinnedHeading()
        XCTAssertTrue(app.buttons["layout"].isHittable)
        scroll(0.24, 0.8)
        checkPinnedHeading()
        scroll(0.28, 0.7)
        XCTAssertTrue(first.isHittable)
        // Wait for the system's rubber-band animation before measuring.
        _ = first.wait(for: \.frame, toEqual: top, timeout: 3)
        snapshot("Connections Return")
        XCTAssertEqual(top.minY, first.frame.minY, accuracy: 1)
        XCTAssertEqual(titleRect.minY, heading.frame.minY, accuracy: 1)
    }

    func testGalleryAndConnectionOptions() throws {
        try open(gallery: true)
        XCTAssertTrue(app.buttons["connection.Mac Studio"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["connection.Office iMac"].exists)
        snapshot("Gallery")
        app.buttons["connection.Mac Studio"].tap()
        XCTAssertTrue(app.buttons["route.Tailscale"].waitForExistence(timeout: 3))
        app.buttons["route.Local"].tap()
        XCTAssertTrue(app.buttons["route.Local"].isSelected)
        snapshot("Connection Sheet")
        app.buttons["Back to devices"].tap()
        app.buttons["layout"].tap()
        app.buttons["List"].tap()
        XCTAssertTrue(app.staticTexts["studio-0.ts.example"].waitForExistence(timeout: 4))
        snapshot("List")
        app.buttons["Mac options"].firstMatch.tap()
        app.buttons["Change preview"].tap()
        XCTAssertTrue(app.buttons["preview.Iris"].waitForExistence(timeout: 3))
        snapshot("Previews")
        app.buttons["preview.Iris"].tap()
        XCTAssertTrue(app.buttons["connection.Mac Studio"].waitForExistence(timeout: 3))
    }

    func testTapActionAndSearch() throws {
        try open(gallery: true)
        XCTAssertTrue(app.buttons["tapAction"].waitForExistence(timeout: 6))
        app.buttons["tapAction"].tap()
        app.buttons["SSH"].tap()
        app.buttons["connection.Mac Studio"].tap()
        XCTAssertTrue(app.staticTexts["SSH password"].waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["connection.Mac Studio"].waitForExistence(timeout: 4))
        navigate(to: "Search")
        let search = app.textFields["macSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("studio-2.ts.example")
        XCTAssertTrue(app.buttons["connection.Office iMac"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["connection.Mac mini"].exists)
        snapshot("Search")
    }

    func testDualAddressEditor() throws {
        try open()
        XCTAssertTrue(app.buttons["add"].waitForExistence(timeout: 6))
        snapshot("Welcome")
        app.buttons["add"].tap()
        XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 3))
        snapshot("Add Mac")
        for (field, text) in [("Name", "Studio"), ("Username", "demo"), ("Local", "192.168.1.24"), ("Tailscale", "100.83.32.24")] {
            let box = app.textFields[field]
            box.tap()
            box.typeText(text)
        }
        app.buttons["save"].tap()
        XCTAssertTrue(app.buttons["connection.Studio"].waitForExistence(timeout: 4))
        snapshot("Saved Mac")
        app.buttons["Mac options"].tap()
        app.buttons["Edit Mac"].tap()
        XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 4))
        if !app.textFields["Tailscale"].exists {
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset:.init(dx:0.45,dy:0.74)).press(forDuration:0.15,
                thenDragTo: window.coordinate(withNormalizedOffset:.init(dx:0.45,dy:0.42)))
        }
        XCTAssertTrue(app.textFields["Tailscale"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields["Tailscale"].value as? String, "100.83.32.24")
        XCTAssertEqual(app.textFields["Local"].value as? String, "192.168.1.24")
    }

    func testNearbyKeepsSavedDevicesSelectable() throws {
        try open(gallery: true, extra: ["-orbit-nearby-examples"])
        XCTAssertTrue(app.buttons["addToolbar"].waitForExistence(timeout: 6))
        app.buttons["addToolbar"].tap()
        app.buttons["newConnection"].tap()
        app.buttons["browseNearby"].tap()
        let new = app.staticTexts["New devices"]
        let saved = app.staticTexts["Already added"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(new.exists)
        XCTAssertLessThan(new.frame.minY, saved.frame.minY)
        snapshot("Nearby groups")
        let known = app.buttons.containing(.staticText, identifier: "studio-0.example").firstMatch
        XCTAssertTrue(known.waitForExistence(timeout: 5))
        known.tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 4))
        app.buttons["save"].tap()
        XCTAssertTrue(app.buttons["connection.Studio"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["connection.Mac Studio"].exists)
    }

    func testRepeatedScanFromPopulatedLibrary() throws {
        try open(gallery: true)
        XCTAssertTrue(app.buttons["addToolbar"].waitForExistence(timeout: 6))
        app.buttons["addToolbar"].tap()
        app.buttons["newConnection"].tap()
        let browse = app.buttons["browseNearby"]
        XCTAssertTrue(browse.waitForExistence(timeout: 4))
        browse.tap()
        let scan = app.buttons["rescanNearby"]
        XCTAssertTrue(scan.waitForExistence(timeout: 6))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if system.alerts.firstMatch.exists, system.alerts.buttons["Allow"].exists {
            system.alerts.buttons["Allow"].tap()
        }
        for _ in 0..<2 {
            let old = scan.value as? String
            XCTAssertNotNil(old)
            scan.tap()
            XCTAssertNotEqual(scan.value as? String, old)
        }
        app.buttons["Enter Address Manually"].tap()
        XCTAssertTrue(browse.waitForExistence(timeout: 4))
        browse.tap()
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scan.tap()
        XCTAssertTrue(scan.isEnabled)
    }

    func testDeviceIconPicker() throws {
        try open(true)
        let tile = app.buttons["connection.Studio"]
        XCTAssertTrue(tile.waitForExistence(timeout: 6))
        XCTAssertEqual(tile.value as? String, "Mac Studio")
        for (option, expected) in [("mini", "Mac mini"), ("auto", "Mac Studio")] {
            app.buttons["Mac options"].tap()
            app.buttons["Edit Mac"].tap()
            app.buttons["deviceIcon"].tap()
            let choice = app.buttons["device." + option]
            XCTAssertTrue(choice.waitForExistence(timeout: 4))
            if option == "mini" { snapshot("Device picker") }
            choice.tap()
            app.buttons["save"].tap()
            XCTAssertTrue(tile.waitForExistence(timeout: 4))
            XCTAssertEqual(tile.value as? String, expected)
        }
    }
}
