import XCTest

/// Exact exclusions of the iPhone accessibility audit (owner decision 2026-12-15, SET-ACC-01). Each entry matches one
/// finding: screen, audit type and element (label 'x', value v'x'; "-" with the audit's description when the audit gives
/// no element). A new element with the same problem still fails. Screenshots: docs/screenshots/iphone/<theme>/.
struct AuditExclusion {
    let screen: String
    let type: XCUIAccessibilityAuditType
    let element: String
    var description: String? = nil
    let reason: String

    func matches(_ screen: String, _ issue: XCUIAccessibilityAuditIssue, _ element: String) -> Bool {
        self.screen == screen && type == issue.auditType && self.element == element
            && (description == nil || description == issue.compactDescription)
    }
}

extension AccessibilityAuditTests {
    static func drawn(_ screen: String, _ type: XCUIAccessibilityAuditType, _ element: String, _ what: String,
                      description: String? = nil) -> AuditExclusion {
        AuditExclusion(screen: screen, type: type, element: element, description: description,
                       reason: "system-drawn (SwiftUI/UIKit): " + what)
    }

    static func visible(_ screen: String, _ element: String, _ screenshot: String) -> AuditExclusion {
        AuditExclusion(screen: screen, type: .textClipped, element: element,
                       reason: "text clipped: false reading, text fully visible in screenshot \(screenshot)")
    }

    static func contrast(_ screen: String, _ element: String, _ tokens: String) -> AuditExclusion {
        AuditExclusion(screen: screen, type: .contrast, element: element,
                       reason: "contrast: false reading, tokens pass (\(tokens)), see strategy DOCUMENTATION_GAPS")
    }

    static let exclusions: [AuditExclusion] = clipped + contrasts + monthDays + drawnByTheSystem

    static let clipped: [AuditExclusion] = [
        visible("my-day", "'Send the workshop agenda'", "large-my-day.png"),
        visible("my-day", "'Confirm the handoff owner'", "large-my-day.png"),
        visible("my-day", "'My Day · 🚀 Launch'", "large-my-day.png"),
        visible("my-day", "'Add a task to My Day'", "large-my-day.png"),
        visible("planned-list", "'Send the workshop agenda'", "large-planned.png"),
        visible("planned-list", "'Confirm the handoff owner'", "large-planned.png"),
        visible("planned-list", "'Monday, November 23'", "large-planned.png"),
        visible("planned-list", "'Filter'", "large-planned.png"),
        visible("planned-list", "'Add a task to this day'", "large-planned.png"),
        visible("planned-month", "'November 2026'", "large-calendar.png"),
        visible("planned-month", "'Filter'", "large-calendar.png"),
        visible("lists", "'🛒 Groceries'", "large-lists.png"),
        visible("plan-guest", "'Unlock Magic with a Todelora account'", "large-plan-for-me.png"),
        visible("task", "'Repeat'", "large-task-detail-attachment-tags.png"),
    ]

    static let contrasts: [AuditExclusion] = [
        contrast("my-day", "'Monday, November 23'", "text-muted on chrome 5.4:1 light, 9.1:1 dark"),
        contrast("my-day", "'3 open'", "text-muted on chrome 5.4:1 light, 9.1:1 dark"),
        contrast("my-day", "'My Day · Tasks'", "text-muted on panel 5.8:1 light, 7.9:1 dark"),
        contrast("my-day", "'Today 11:30'", "text-muted on panel 5.8:1 light, 7.9:1 dark"),
        contrast("my-day", "'Thu, Nov 26'", "text-muted on panel 5.8:1 light, 7.9:1 dark"),
        contrast("my-day", "'Renew passport'", "text on panel 12.2:1 light, 12.7:1 dark"),
        contrast("planned-list", "'Monday, November 23'", "text on chrome 11.5:1 light, 14.6:1 dark"),
        contrast("planned-list", "'Filter'", "accent on chrome 5.3:1 light, 9.6:1 dark"),
        contrast("planned-month", "'November 2026'", "text on chrome 11.5:1 light, 14.6:1 dark"),
        contrast("planned-month", "'Filter'", "accent on chrome 5.3:1 light, 9.6:1 dark"),
        contrast("lists", "'MY LISTS'", "text-muted on chrome 5.4:1 light, 9.1:1 dark"),
        contrast("lists", "'SHARED LISTS'", "text-muted on chrome 5.4:1 light, 9.1:1 dark"),
        contrast("lists", "'🚀 Launch'", "text on chrome 11.5:1 light, 14.6:1 dark"),
        contrast("lists", "'Reviews'", "text on chrome 11.5:1 light, 14.6:1 dark"),
        contrast("task", "'Tags'", "text on panel 12.2:1 light, 12.7:1 dark"),
        contrast("task", "'Edit'", "accent on panel 5.6:1 light, 8.4:1 dark"),
        contrast("task", "'Remind me'", "text on panel 12.2:1 light, 12.7:1 dark"),
        // Reported in main run 49728871733 (dark), not in branch run 49706697126: the audit's readings vary between runs.
        contrast("task", "'Add reminder'", "text on panel 12.2:1 light, 12.7:1 dark"),
        contrast("task", "'Repeat'", "text on panel 12.2:1 light, 12.7:1 dark"),
        contrast("plan-guest", "'View plans'", "accent on raised 5.0:1 light, 7.3:1 dark"),
    ]
    // List counts (text-muted on chrome) and the month's day numbers (text or text-muted on panel or raised).
    + ["2", "3", "4", "5", "8"].map { contrast("lists", "'\($0)'", "text-muted on chrome 5.4:1 light, 9.1:1 dark") }

    static let monthDays: [AuditExclusion] = (1...31).map {
        contrast("planned-month", "'\($0)'", "text-muted on raised 5.2:1 light, 6.9:1 dark; text on panel 12.2:1")
    }

    static let drawnByTheSystem: [AuditExclusion] = [
        drawn("settings", .dynamicType, "'Done'", "navigation-bar button (keeps its size, Large Content Viewer)"),
        drawn("plan-guest", .dynamicType, "'Close'", "navigation-bar button (keeps its size, Large Content Viewer)"),
        drawn("account", .textClipped, "'Account & Cloud'", "navigation-bar title"),
        drawn("account", .dynamicType, "'SIGN IN OR CREATE AN ACCOUNT'", "grouped Form section header"),
        drawn("account", .contrast, "'SIGN IN OR CREATE AN ACCOUNT'", "grouped Form section header color"),
        drawn("account", .contrast, "'Email me a code'", "disabled Form button (WCAG 1.4.3 exempts inactive controls)"),
        drawn("account", .dynamicType, "'Email me a code'", "Form button cell"),
        drawn("account", .dynamicType, "'Development build: connects to the Todelora Dev cloud only.'", "Form cell"),
        drawn("account", .dynamicType, "-", "Form cell content reported without an element",
              description: "Dynamic Type font sizes are unsupported"),
        drawn("account", .dynamicType, "-", "Form cell content reported without an element",
              description: "Dynamic Type font sizes are partially unsupported"),
        drawn("account", .textClipped, "-", "Form cell content reported without an element", description: "Text clipped"),
        drawn("settings", .dynamicType, "-", "List cell content reported without an element",
              description: "Dynamic Type font sizes are unsupported"),
        drawn("settings", .textClipped, "-", "List cell content reported without an element", description: "Text clipped"),
        drawn("lists", .textClipped, "-", "List cell content reported without an element", description: "Text clipped"),
        drawn("lists", .dynamicType, "-", "List cell content reported without an element",
              description: "Dynamic Type font sizes are unsupported"),
        drawn("lists", .dynamicType, "-", "List cell content reported without an element",
              description: "Dynamic Type font sizes are partially unsupported"),
        drawn("lists", .contrast, "-", "List content reported without an element", description: "Contrast failed"),
        // Task detail: the compact DatePicker buttons (UIKit draws their text and background).
        drawn("task", .contrast, "'3:00 PM'", "compact DatePicker time button"),
        drawn("task", .contrast, "'4:00 PM'", "compact DatePicker time button"),
        drawn("task", .contrast, "'Nov 23, 2026'", "compact DatePicker date button"),
    ]
    // "Potentially inaccessible text" reported without an element, on a different screen in different runs (task:
    // 49728871733, lists: 49849706508); nothing to locate or fix without an element. One entry per audited screen,
    // matched by screen, type and the audit's exact description; a finding that names an element still fails.
    + ["my-day", "planned-list", "planned-month", "lists", "task", "settings", "account", "plan-guest"].map {
        drawn($0, .elementDetection, "-", "text reported without an element", description: "Potentially inaccessible text")
    }
}
