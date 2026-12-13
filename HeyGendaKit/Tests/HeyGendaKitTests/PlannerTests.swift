import Foundation
import Testing
@testable import HeyGendaKit

private func d(_ s: String) -> CalendarDate { CalendarDate(s)! }

private func task(_ id: String, due: String? = nil, time: String? = nil, position: Double = 0, completed: Bool = false, rule: RecurrenceRule? = nil) -> TodoTask {
    var t = TodoTask(id: id, listId: "l", title: id, position: position, now: Instant.parse("2026-12-01T10:00:00Z")!)
    t.dueDate = due.map(d)
    t.dueTime = time.flatMap(LocalTime.init)
    t.completed = completed
    t.recurrence = rule
    return t
}

/// AL1-SPEC-0023 §6: the shared cases of heygenda-backend contract/fixtures/color-tags-v1.json.
@Suite("Color tags (shared fixture)")
struct ColorTagTests {
    struct Fixture: Decodable {
        struct Name: Decodable { let name: String; let color: String? }
        struct Tags: Decodable { let tags: [String]; let color: String? }
        let palette: [String]
        let names: [Name]
        let tasks: [Tags]
    }

    @Test func matchesTheSharedFixture() throws {
        let f = try JSONDecoder().decode(Fixture.self, from: fixture("color-tags-v1.json"))
        #expect(ColorTag.allCases.map(\.rawValue) == f.palette)
        for n in f.names { #expect(ColorTag(tagName: n.name)?.rawValue == n.color, "name \(n.name)") }
        for t in f.tasks { #expect(ColorTag.effective(t.tags)?.rawValue == t.color, "tags \(t.tags)") }
        #expect(ColorTag.gray.label == "Gray")
    }
}

/// AL1-SPEC-0023 §5: the same cases as heygenda-web test/planner.test.ts (firstWeekday 1 = Sunday, 2 = Monday).
@Suite("Planned month and agenda")
struct PlannerTests {
    @Test func laysOutFourFiveOrSixWeeksWithTheFirstWeekday() {
        #expect(PlannedCalendar.monthWeeks(d("2026-02-10"), firstWeekday: 1).count == 4) // February 2026 starts on Sunday
        #expect(PlannedCalendar.monthWeeks(d("2026-02-10"), firstWeekday: 2).count == 5)
        #expect(PlannedCalendar.monthWeeks(d("2026-08-10"), firstWeekday: 1).count == 6) // Saturday the 1st, 31 days
        #expect(PlannedCalendar.monthWeeks(d("2026-12-08"), firstWeekday: 2)[0][0] == d("2026-11-30"))
        #expect(PlannedCalendar.monthWeeks(d("2026-12-08"), firstWeekday: 1)[0][0] == d("2026-11-29"))
        #expect(PlannedCalendar.monthWeeks(d("2028-02-15"), firstWeekday: 2).flatMap { $0 }.contains(d("2028-02-29")))
        let r = PlannedCalendar.monthRange(d("2026-12-08"), firstWeekday: 2)
        #expect(r.lowerBound == d("2026-11-30") && r.upperBound == d("2027-01-03"))
    }

    @Test func placesDatedTasksOnceAndOrdersAllDayBeforeTimed() {
        let tasks = [
            task("b", due: "2026-12-08", time: "09:00:00"),
            task("a", due: "2026-12-08", time: "09:00:00"),
            task("c", due: "2026-12-08", position: 2),
            task("d", due: "2026-12-08", position: 1),
            task("e", due: "2026-12-08", time: "07:30:00"),
            task("undated"),
            task("done", due: "2026-12-08", completed: true),
        ]
        #expect(PlannedCalendar.entries(tasks, from: d("2026-12-01"), to: d("2026-12-31"), includeCompleted: false).map(\.task.id) == ["d", "c", "e", "a", "b"])
        #expect(PlannedCalendar.entries(tasks, from: d("2026-12-01"), to: d("2026-12-31"), includeCompleted: true).map(\.task.id).contains("done"))
    }

    @Test func projectsARepeatingTaskInsideTheRangeBounded() {
        let weekly = task("w", due: "2026-12-01", rule: RecurrenceRule(frequency: .weekly, anchor: d("2026-12-01")))
        let e = PlannedCalendar.entries([weekly], from: d("2026-11-30"), to: d("2027-01-03"), includeCompleted: false)
        #expect(e.map(\.date) == [d("2026-12-01"), d("2026-12-08"), d("2026-12-15"), d("2026-12-22"), d("2026-12-29")])
        #expect(e.map(\.projected) == [false, true, true, true, true])
        let daily = task("d", due: "2026-01-01", rule: RecurrenceRule(frequency: .daily))
        #expect(PlannedCalendar.entries([daily], from: d("2026-01-01"), to: d("2027-12-31"), includeCompleted: false).count <= 63)
        let ended = task("u", due: "2026-12-01", rule: RecurrenceRule(frequency: .daily, until: d("2026-12-03")))
        #expect(PlannedCalendar.entries([ended], from: d("2026-12-01"), to: d("2026-12-31"), includeCompleted: false).map(\.date) == [d("2026-12-01"), d("2026-12-02"), d("2026-12-03")])
        var done = weekly
        done.completed = true
        #expect(PlannedCalendar.entries([done], from: d("2026-11-30"), to: d("2027-01-03"), includeCompleted: true).count == 1)
    }

    @Test func crossesMonthAndYearBoundaries() {
        let tasks = [task("x", due: "2026-12-31"), task("y", due: "2027-01-01")]
        let map = PlannedCalendar.byDate(PlannedCalendar.entries(tasks, from: d("2026-12-28"), to: d("2027-01-03"), includeCompleted: false))
        #expect(map.keys.sorted() == [d("2026-12-31"), d("2027-01-01")])
        let r = PlannedCalendar.agendaRange(d("2026-12-25"), days: 14)
        #expect(r.lowerBound == d("2026-12-25") && r.upperBound == d("2027-01-07"))
        #expect(PlannedCalendar.entries([task("dst", due: "2027-03-28")], from: d("2027-03-28"), to: d("2027-03-28"), includeCompleted: false).count == 1)
    }

    @Test func keepsAReadableNumberOfLabelsPerCell() {
        #expect(PlannedCalendar.cellCapacity(width: 390) == 2)
        #expect(PlannedCalendar.cellCapacity(width: 800) == 3)
        #expect(PlannedCalendar.cellCapacity(width: 1440) == 4)
    }
}

/// AL1-SPEC-0024 §6.1/6.2: rescheduling from Planned (drag and drop, Move to previous/next day, Move to date…), the same
/// rule as heygenda-web `rescheduleTask`: only the due date changes.
@Suite("Planned rescheduling")
struct PlannedRescheduleTests {
    @Test func dateOnlyStaysDateOnlyAndKeepsEverythingElse() throws {
        var t = task("a", due: "2026-12-08", rule: RecurrenceRule(frequency: .monthly, anchor: d("2026-11-08")))
        t.startDate = d("2026-12-01")
        t.important = true
        t.reminders = [TaskReminder(id: "r", at: LocalDateTime(date: d("2026-12-08"), time: LocalTime("08:00:00")!))]
        let moved = try #require(PlannedCalendar.reschedule(t, to: d("2026-12-15")))
        #expect(moved.dueDate == d("2026-12-15"))
        #expect(moved.dueTime == nil)
        // Nothing but the due date differs (rule and anchor, start, importance, reminders, ids).
        var back = moved
        back.dueDate = t.dueDate
        #expect(back.json == t.json)
        #expect(PlannedCalendar.reschedule(t, to: d("2026-12-08")) == nil) // same day: nothing to do
    }

    @Test func timedKeepsItsLocalTimeAcrossDaylightSavingInAmsterdam() throws {
        let ams = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        // Saturday 28 March 2026 09:00 CET → Monday 30 March 09:00 CEST (clocks go forward on Sunday the 29th).
        let t = task("t", due: "2026-03-28", time: "09:00:00")
        let moved = try #require(PlannedCalendar.reschedule(t, to: d("2026-03-30")))
        #expect(moved.dueTime == LocalTime("09:00:00"))
        let before = t.dueDate!.at(t.dueTime!).instant(in: ams), after = moved.dueDate!.at(moved.dueTime!).instant(in: ams)
        #expect(after.timeIntervalSince(before) == 47 * 3600) // two calendar days, one hour shorter
        #expect(LocalTime(after, in: ams) == LocalTime("09:00:00"))
        #expect(Instant.format(after) == "2026-03-30T07:00:00Z")
        // And back across the October change, a day at a time: 25 October 2026 has 25 hours.
        let oct = task("o", due: "2026-10-24", time: "23:30:00")
        let next = try #require(PlannedCalendar.reschedule(oct, byDays: 1))
        #expect(next.dueDate == d("2026-10-25") && next.dueTime == LocalTime("23:30:00"))
        #expect(next.dueDate!.at(next.dueTime!).instant(in: ams).timeIntervalSince(oct.dueDate!.at(oct.dueTime!).instant(in: ams)) == 25 * 3600)
    }

    @Test func crossesMonthAndYearBoundaries() {
        #expect(PlannedCalendar.reschedule(task("a", due: "2026-12-31"), byDays: 1)?.dueDate == d("2027-01-01"))
        #expect(PlannedCalendar.reschedule(task("a", due: "2027-01-01"), byDays: -1)?.dueDate == d("2026-12-31"))
        #expect(PlannedCalendar.reschedule(task("a", due: "2028-02-28"), byDays: 1)?.dueDate == d("2028-02-29"))
        #expect(PlannedCalendar.reschedule(task("a", due: "2026-02-28"), byDays: 1)?.dueDate == d("2026-03-01"))
        #expect(PlannedCalendar.reschedule(task("a", due: "2026-11-30", time: "18:15:00"), byDays: 1)?.dueTime == LocalTime("18:15:00"))
        // Undated tasks have no day to move from; zero days is no move.
        #expect(PlannedCalendar.reschedule(task("u"), byDays: 1) == nil)
        #expect(PlannedCalendar.reschedule(task("a", due: "2026-12-08"), byDays: 0) == nil)
    }

    @Test func weekStartPlaysNoPart() {
        // The same drop in a Sunday-first and a Monday-first grid: the target cell's date is the due date.
        let t = task("a", due: "2026-12-08")
        for first in [1, 2, 7] {
            let target = PlannedCalendar.monthWeeks(d("2026-12-08"), firstWeekday: first).flatMap { $0 }.first { $0 == d("2026-12-13") }!
            #expect(PlannedCalendar.reschedule(t, to: target)?.dueDate == d("2026-12-13"))
        }
    }

    @Test func undoRestoresTheTaskExactly() throws {
        let ws = try memoryWorkspace(zone: TimeZone(identifier: "Europe/Amsterdam")!)
        var t = try ws.addTask(title: "Dentist", due: d("2026-11-23"))
        t.dueTime = LocalTime("09:30:00")
        ws.save(t)
        let before = try #require(ws.task(t.id))
        ws.save(try #require(PlannedCalendar.reschedule(before, byDays: 1)))
        #expect(ws.task(t.id)?.dueDate == d("2026-11-24"))
        #expect(ws.task(t.id)?.dueTime == LocalTime("09:30:00"))
        ws.restore(.task, before.json) // what Undo does
        #expect(ws.task(t.id)?.json == before.json)
    }
}
