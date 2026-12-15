import XCTest

/// UI tests on synthetic fixtures (HEYGENDA_FIXTURES=1: fixed clock Monday 2026-11-23 10:00 Europe/Berlin, temporary
/// data, in-memory secrets). Functional flows first, then the screenshot set used in docs/SCREENSHOTS.md.
final class HeyGendaUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func launch(theme: String = "dark", tab: String? = nil, select: String? = nil, extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HEYGENDA_FIXTURES"] = "1"
        app.launchEnvironment["HEYGENDA_THEME"] = theme
        if let tab { app.launchEnvironment["HEYGENDA_TAB"] = tab }
        if let select { app.launchEnvironment["HEYGENDA_SELECT"] = select }
        extra.forEach { app.launchEnvironment[$0] = $1 }
        app.launch()
        return app
    }

    // MARK: - Functional

    // Todo-first (desktop optional modules spec §8, T23): the iPhone app has no standalone Notes or Mail and no Features
    // page; task notes are part of To-do.
    func testTodoTabsAndModuleSwitcherWithoutNotesOrMail() {
        let app = launch()
        for title in ["My Day", "Planned", "Lists"] { XCTAssertTrue(app.tabBars.buttons[title].exists, title) }
        XCTAssertFalse(app.tabBars.buttons["Notes"].exists)
        XCTAssertTrue(app.staticTexts["Send the workshop agenda"].waitForExistence(timeout: 5))
        app.buttons["module-switcher"].tap()
        XCTAssertTrue(app.buttons["Calendar"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Mail"].exists)
        XCTAssertTrue(app.buttons["Contacts"].exists)
        app.buttons["Contacts"].tap()
        XCTAssertTrue(app.staticTexts["Maya Chen"].waitForExistence(timeout: 5))
    }

    func testQuickAddCompleteAndUndo() {
        // Undo stays 30 s here: on a loaded simulator the 5-second toast could vanish between finding and tapping it.
        let app = launch(extra: ["HEYGENDA_UNDO_SECONDS": "30"])
        let field = app.textFields["New task title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Call the plumber\n")
        XCTAssertTrue(app.staticTexts["Call the plumber"].waitForExistence(timeout: 10))
        app.buttons.matching(identifier: "Complete").firstMatch.tap()
        // Shared CI simulators can be slow; the toast itself stays for several seconds.
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 10), "Undo after completing")
        app.buttons["Undo"].tap()
    }

    func testTaskDetailShowsStepsFilesAndTags() {
        let app = launch(select: "Send the workshop agenda")
        XCTAssertTrue(app.staticTexts["Book the room"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["workshop-outline.pdf"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["#Focus"].exists)
    }

    func testANoteIsNeverOpenedOrFound() {
        // "Weekend in Lyon" is a note of the fixtures: neither opening it by name nor searching shows it.
        // The app opens normally on its tabs; no note editor (a web view) appears.
        let opened = launch(select: "Weekend in Lyon")
        XCTAssertTrue(opened.tabBars.buttons["My Day"].waitForExistence(timeout: 5), "tabs")
        XCTAssertFalse(opened.tabBars.buttons["Notes"].exists)
        XCTAssertFalse(opened.webViews.firstMatch.waitForExistence(timeout: 2))
        opened.terminate()
        // Search for words only in the note's text (an event shares the note's title): nothing is found.
        let search = launch(select: "search", extra: ["HEYGENDA_QUERY": "Bouchon dinner"])
        XCTAssertTrue(search.navigationBars["Search"].waitForExistence(timeout: 5), "search sheet")
        XCTAssertTrue(search.staticTexts["No matches for “Bouchon dinner”"].waitForExistence(timeout: 5), "no note hit")
    }

    func testSearchFindsTasks() {
        let app = launch(select: "search", extra: ["HEYGENDA_QUERY": "workshop"])
        XCTAssertTrue(app.staticTexts["Send the workshop agenda"].waitForExistence(timeout: 5))
    }

    func testSettingsHasNoFeaturesPage() {
        let app = launch(select: "settings")
        XCTAssertTrue(app.buttons["Account & Cloud"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Features"].exists)
    }

    func testSettingsOffersPasswordlessSignIn() {
        let app = launch(select: "settings")
        app.buttons["Account & Cloud"].tap()
        XCTAssertTrue(app.textFields["Email address"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Email me a code"].exists)
    }

    // AL1-SPEC-0024 §4: the Lists screen starts with My Day, Important and Planned, then My lists; the other views wait
    // under More views (collapsed) and come back in Settings → Navigation.
    func testListsScreenShowsThreeViewsFirstAndMoreViewsCollapsed() {
        let app = launch(tab: "lists")
        for key in ["myday", "important", "planned"] { XCTAssertTrue(app.buttons["nav-view-\(key)"].waitForExistence(timeout: 5), key) }
        XCTAssertFalse(app.buttons["nav-view-upcoming"].exists, "Upcoming waits under More views")
        // Waited for like the views above: on a loaded simulator these can render a moment after them.
        XCTAssertTrue(app.buttons["New list"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New group"].waitForExistence(timeout: 5))
        // More views follows the lists, below the fold on a phone.
        let more = app.descendants(matching: .any).matching(identifier: "nav-more-views").firstMatch
        for _ in 0..<4 where !more.isHittable { app.swipeUp() }
        XCTAssertTrue(more.waitForExistence(timeout: 3), "More views")
        more.tap()
        for _ in 0..<2 where !app.buttons["nav-view-upcoming"].exists { app.swipeUp() }
        XCTAssertTrue(app.buttons["nav-view-upcoming"].waitForExistence(timeout: 3), "More views opens")
    }

    // AL1-SPEC-0023 §5: Planned opens as a list of the day; Month shows the month, and a date opens its agenda.
    func testPlannedListAndMonth() {
        let app = launch(tab: "planned")
        XCTAssertTrue(app.buttons["Previous day"].waitForExistence(timeout: 5), "List is the phone's first mode")
        XCTAssertTrue(app.staticTexts["Confirm the handoff owner"].exists || app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confirm the handoff owner'")).firstMatch.exists)
        app.buttons["Month"].tap()
        XCTAssertTrue(app.buttons["Previous month"].waitForExistence(timeout: 3))
        app.buttons["Next month"].tap()
        app.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["Previous month"].exists)
    }

    func testSettingsHasNavigationPage() {
        let app = launch(select: "settings")
        XCTAssertTrue(app.buttons["Navigation"].waitForExistence(timeout: 3))
        app.buttons["Navigation"].tap()
        XCTAssertTrue(app.switches["Show my lists above the views"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["nav-reset"].exists)
    }

    func testAccessibilityLargeText() {
        let app = XCUIApplication()
        app.launchEnvironment["HEYGENDA_FIXTURES"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Send the workshop agenda"].waitForExistence(timeout: 5))
        if #available(iOS 17.0, *) {
            try? app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription]) { issue in
                // Navigation-bar items cap their text size and show the Large Content Viewer instead (HIG). The two-tone
                // wordmark of the module switcher is such an item (AL1-SPEC-0026): its name "Todelora" and its visible
                // lowercase text "todelora" (D-046); any other issue fails, naming the element.
                let id = issue.element?.identifier ?? "", label = issue.element?.label ?? ""
                let barItem = issue.auditType == .dynamicType && (["module-switcher", "wordmark"].contains(id) || ["Todelora", "todelora", "Switch module"].contains(label))
                if !barItem {
                    // Fail with the element named, so the CI annotation says which text it is (not only the log).
                    XCTFail("accessibility audit: \(issue.compactDescription) id=\(id) label=\(label) type=\(issue.element?.elementType.rawValue ?? 0)")
                }
                return true
            }
        }
    }

    // MARK: - Screenshots (docs/screenshots/iphone/<theme>/<device>-<screen>.png)

    func testScreenshots() throws {
        let device = ProcessInfo.processInfo.environment["SCREENSHOT_DEVICE"] ?? "iphone"
        let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"]
        let shots: [(String, String?, String?)] = [
            ("my-day", "myday", nil), ("planned", "planned", nil), ("calendar", "planned", "calendar"), ("lists", "lists", nil),
            ("task-detail-attachment-tags", nil, "Send the workshop agenda"), ("contacts", nil, "contacts"),
            ("search", nil, "search"), ("settings", nil, "settings"), ("plan-for-me", nil, "plan"),
            ("welcome", nil, nil), // first run: the leaves symbol on the welcome (D-046, AL1-SPEC-0026 BRAND-09)
        ]
        for theme in ["light", "dark"] {
            for (name, tab, select) in shots {
                let target = dir.map { URL(fileURLWithPath: $0).appendingPathComponent(theme).appendingPathComponent("\(device)-\(name).png") }
                // A retry after a simulator flake continues where the previous attempt stopped.
                if let target, FileManager.default.fileExists(atPath: target.path) { continue }
                var extra = ["HEYGENDA_QUERY": "pass"]
                if name == "welcome" { extra["HEYGENDA_ONBOARDING"] = "1" }
                let app = launch(theme: theme, tab: tab, select: select, extra: extra)
                _ = app.wait(for: .runningForeground, timeout: 5)
                Thread.sleep(forTimeInterval: name.contains("editor") ? 5 : 2)
                let png = XCUIScreen.main.screenshot().pngRepresentation
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "\(theme)/\(device)-\(name)"
                attachment.lifetime = .keepAlways
                add(attachment)
                if let url = target {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try png.write(to: url)
                }
                app.terminate()
                Thread.sleep(forTimeInterval: 1) // let the simulator settle before the next launch
            }
        }
    }
}
