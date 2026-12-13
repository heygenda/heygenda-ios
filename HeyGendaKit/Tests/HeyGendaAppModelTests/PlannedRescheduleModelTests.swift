import Foundation
import Testing
import HeyGendaKit
@testable import HeyGendaUI

/// AL1-SPEC-0024 §6.1/6.2 on Apple: rescheduling from Planned (drag and drop, Move to previous/next day, Move to date…,
/// the Mac Task menu) goes through `AppModel.reschedule`, the same write as the task details, with Undo.
@MainActor
@Suite("Planned rescheduling in the app model", .serialized)
struct PlannedRescheduleModelTests {
    @Test func movesKeepTheTimeAndUndoRestoresTheTask() throws {
        let m = AppModelHarness.model(secrets: MemorySecrets(), cloud: PathCloud())
        let today = m.today
        var t = try m.workspace.addTask(title: "Dentist", due: today)
        t.dueTime = LocalTime(hour: 9, minute: 30)
        m.workspace.save(t)
        let before = try #require(m.workspace.task(t.id))

        // Drop on another day (or Move to date…).
        #expect(m.reschedule(t.id, to: today.adding(days: 3)))
        #expect(m.workspace.task(t.id)?.dueDate == today.adding(days: 3))
        #expect(m.workspace.task(t.id)?.dueTime == LocalTime(hour: 9, minute: 30))
        let undo = try #require(m.undo)
        #expect(undo.message.hasPrefix("Moved to "))
        undo.undo()
        #expect(m.workspace.task(t.id)?.json == before.json)

        // Move to next day / previous day.
        #expect(m.reschedule(t.id, byDays: 1))
        #expect(m.workspace.task(t.id)?.dueDate == today.adding(days: 1))
        #expect(m.undo?.message == "Moved to Tomorrow")
        #expect(m.reschedule(t.id, byDays: -2))
        #expect(m.workspace.task(t.id)?.dueDate == today.adding(days: -1))
        m.undo?.undo()
        #expect(m.workspace.task(t.id)?.dueDate == today.adding(days: 1))
    }

    @Test func nothingMovesWithoutADateOrAChange() throws {
        let m = AppModelHarness.model(secrets: MemorySecrets(), cloud: PathCloud())
        let undated = try m.workspace.addTask(title: "Someday")
        let dated = try m.workspace.addTask(title: "Call", due: m.today)
        m.undo = nil
        #expect(!m.reschedule(undated.id, byDays: 1))
        #expect(!m.reschedule(dated.id, to: m.today))
        #expect(!m.reschedule("missing", to: m.today))
        #expect(m.undo == nil)
        #expect(m.workspace.task(undated.id)?.dueDate == nil)
    }
}
