import XCTest

/// Automated accessibility audits (FEATURE-MAP SET-ACC-01, BL-070; AL1-SPEC-0014 UI quality gate "accessibility"):
/// `performAccessibilityAudit()` with every audit type on the main To-do screens (My Day, Planned list and month, Lists,
/// a task's details, Settings and Settings → Account & Cloud, the Plan for me sheet with its guest gate), in the light
/// and the dark theme and at a large Dynamic Type size (Accessibility XL), on the synthetic fixtures
/// (HEYGENDA_FIXTURES=1). The issues of each group of screens are collected and reported in one failure per test, so a
/// CI run names all of them at once (screen, audit type, element).
final class AccessibilityAuditTests: XCTestCase {
    struct Screen {
        let name: String
        var tab: String? = nil
        var select: String? = nil
        /// An element that shows the screen is ready to audit.
        let ready: (XCUIApplication) -> XCUIElement
        /// Steps from the launched screen to the audited one.
        var open: (XCUIApplication) -> Void = { _ in }
    }

    static let todo: [Screen] = [
        Screen(name: "my-day", tab: "myday") { $0.taskCard("Send the workshop agenda") },
        Screen(name: "planned-list", tab: "planned") { $0.buttons["Previous day"] },
        Screen(name: "planned-month", select: "calendar") { $0.buttons["Previous month"] },
        Screen(name: "lists", tab: "lists") { $0.buttons["nav-view-myday"] },
    ]
    static let more: [Screen] = [
        Screen(name: "task", select: "Send the workshop agenda") { $0.staticTexts["Book the room"] },
        Screen(name: "settings", select: "settings") { $0.buttons["Account & Cloud"] },
        Screen(name: "account", select: "settings", ready: { $0.textFields["Email address"] },
               open: { app in
                   XCTAssertTrue(app.buttons["Account & Cloud"].waitForExistence(timeout: 10))
                   app.buttons["Account & Cloud"].tap()
               }),
        // The gate's identifier is on its container, so its texts and buttons carry it too.
        Screen(name: "plan-guest", select: "plan") { $0.descendants(matching: .any).matching(identifier: "MagicGate").firstMatch },
    ]

    static func typeName(_ t: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "detection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "description"), (.dynamicType, "dynamicType"), (.textClipped, "clipped"), (.trait, "trait"),
        ]
        return names.first { t.contains($0.0) }?.1 ?? "type\(t.rawValue)"
    }

    /// Short: the label, else the value, else type and frame (an element without either is found by its frame).
    static func describe(_ el: XCUIElement?) -> String {
        guard let el else { return "-" }
        if !el.label.isEmpty { return "'\(el.label)'" }
        if let v = el.value as? String, !v.isEmpty { return "v'\(v)'" }
        let f = el.frame
        return "t\(el.elementType.rawValue)@\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))"
    }

    override func setUp() { continueAfterFailure = true }

    func testAccessibilityAuditTodoLight() throws { try audit(Self.todo, theme: "light") }
    func testAccessibilityAuditTodoDark() throws { try audit(Self.todo, theme: "dark") }
    func testAccessibilityAuditTodoLargeText() throws { try audit(Self.todo, theme: "light", largeText: true) }
    func testAccessibilityAuditDetailsAndSettingsLight() throws { try audit(Self.more, theme: "light") }
    func testAccessibilityAuditDetailsAndSettingsDark() throws { try audit(Self.more, theme: "dark") }
    func testAccessibilityAuditDetailsAndSettingsLargeText() throws { try audit(Self.more, theme: "light", largeText: true) }

    func audit(_ screens: [Screen], theme: String, largeText: Bool = false) throws {
        let config = largeText ? "\(theme)-AX-XL" : theme
        var issues: [String] = []
        for screen in screens {
            let app = XCUIApplication()
            app.launchEnvironment["HEYGENDA_FIXTURES"] = "1"
            app.launchEnvironment["HEYGENDA_THEME"] = theme
            if let tab = screen.tab { app.launchEnvironment["HEYGENDA_TAB"] = tab }
            if let select = screen.select { app.launchEnvironment["HEYGENDA_SELECT"] = select }
            if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"] }
            app.launch()
            screen.open(app)
            XCTAssertTrue(screen.ready(app).waitForExistence(timeout: 10), "\(config)/\(screen.name) is shown")
            // Let the sheet or push animation and the first layout finish: with 1 s the audit reported different
            // transient findings from run to run (e.g. runs 49728871733, 49806649375, 49849706508).
            Thread.sleep(forTimeInterval: 3)
            // .all: every audit type iOS offers (contrast, element detection, hit region, element description, Dynamic
            // Type, clipped text, traits). No type is excluded; only the exact findings in AccessibilityAuditExclusions.
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = Self.describe(issue.element)
                if Self.exclusions.contains(where: { $0.matches(screen.name, issue, element) }) { return true }
                let line = "\(screen.name) \(Self.typeName(issue.auditType)): \(issue.compactDescription) \(Self.describe(issue.element))"
                if !issues.contains(line) { issues.append(line) }
                return true // reported below, together with the other issues of these screens
            }
            app.terminate()
        }
        XCTAssertTrue(issues.isEmpty, "\(config): \(issues.count) accessibility issue(s): " + issues.joined(separator: " | "))
    }
}
