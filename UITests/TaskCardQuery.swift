import XCTest

/// A task card is one accessibility element (SET-ACC-01): identifier "task-card", its label starts with the title
/// ("Send the workshop agenda, My Day, 🚀 Launch, due Today 16:00, …"); complete and importance are its actions.
extension XCUIApplication {
    func taskCard(_ title: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'task-card' AND (label == %@ OR label BEGINSWITH %@)", title, title + ","))
            .firstMatch
    }
}

extension XCUIElement {
    /// Taps the card's round checkbox: the first 44 points of the card (custom accessibility actions cannot be
    /// performed from XCUITest).
    func tapCheckbox() {
        coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 22, dy: 0)).tap()
    }
}
