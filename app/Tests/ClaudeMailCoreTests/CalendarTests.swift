import XCTest
@testable import ClaudeMailCore

final class CalendarTests: XCTestCase {
    private let c: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()
    private func at(_ m: Int, _ d: Int, _ h: Int = 0, year: Int = 2026) -> Date { c.date(from: DateComponents(year: year, month: m, day: d, hour: h))! }

    func testRules() {
        let start = at(12, 25, 15) // 金曜。第 4 で、最終でもある。
        let names = Recurrence.presets(start, calendar: c).map { $0.text(calendar: c) }
        XCTAssertEqual(names, ["毎日", "毎週 金曜日", "毎月 25日", "毎月 第4金曜日", "毎月 最終金曜日", "毎年 12月25日", "毎週 平日（月〜金）"])
        for var r in Recurrence.presets(start, calendar: c) {
            for end in [Recurrence.End.never, .count(5), .on(at(3, 31, year: 2027))] {
                r.end = end
                r.every = 2
                for allDay in [true, false] { XCTAssertEqual(Recurrence(lines: [r.line(allDay: allDay, calendar: c)], start: start, calendar: c), r) }
            }
        }
        XCTAssertEqual(Recurrence(.daily, end: .on(at(3, 31, year: 2027))).line(allDay: false, calendar: c), "RRULE:FREQ=DAILY;UNTIL=20270331T145959Z")
        // 画面で扱えない決まりは、読めないと答える。
        for line in ["RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "RRULE:FREQ=MONTHLY;BYDAY=MO,TU;BYSETPOS=1", "RRULE:FREQ=HOURLY"] {
            XCTAssertNil(Recurrence(lines: [line], start: start, calendar: c))
        }
        XCTAssertEqual(Recurrence(.weekly([2, 6])).moved(from: start, to: at(12, 24), calendar: c), Recurrence(.weekly([2, 5])))
        XCTAssertEqual(Recurrence(.monthlyWeek(4, 6)).moved(from: start, to: at(12, 16), calendar: c), Recurrence(.monthlyWeek(3, 4)))
        XCTAssertEqual(Recurrence(.weekly([2, 4])).aligned(start, calendar: c), at(12, 28, 15))
        XCTAssertEqual(Recurrence.ending(["RRULE:FREQ=WEEKLY;COUNT=9;BYDAY=FR"], before: start, allDay: false, c), ["RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261224T145959Z"])
        // 前の版が、その日の直前で切ったもの。その日は含まない。
        XCTAssertEqual(Recurrence(lines: ["RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261225T055959Z"], start: start, calendar: c)?.end, .on(at(12, 24)))
        XCTAssertEqual(Recurrence.ending(["RRULE:FREQ=DAILY"], before: at(12, 25), allDay: true, c), ["RRULE:FREQ=DAILY;UNTIL=20261224"])
    }

    func testWeekRow() {
        func e(_ id: String, _ a: Date, _ b: Date, allDay: Bool = true) -> CalendarEvent { CalendarEvent(calendar: "c", eventID: id, title: id, start: a, end: b, allDay: allDay) }
        let days = (0..<7).map { at(12, 20 + $0) }
        let list = [e("旅", at(12, 18), at(12, 23)), e("合宿", at(12, 22), at(12, 29)), e("朝", at(12, 22, 9), at(12, 22, 10), allDay: false),
                    e("昼", at(12, 20, 12), at(12, 20, 13), allDay: false), e("夜", at(12, 26, 22), at(12, 27), allDay: false), e("次の週", at(12, 27), at(12, 28))]
        func draw(_ room: Int) -> [String] {
            WeekRow(list, days: days, room: room, calendar: c, isBanner: \.allDay).bars.map { "\($0.event.eventID)\($0.first)-\($0.last)/\($0.line)\($0.before ? "<" : "")\($0.after ? ">" : "")" }
        }
        XCTAssertEqual(draw(9), ["旅0-2/0<", "合宿2-6/1>", "昼0-0/1", "朝2-2/2", "夜6-6/0"])
        // 2 行しかないと、22 日があふれる。帯も隠れるので、その日はどれも数える。
        XCTAssertEqual(draw(2), ["旅0-2/0<", "昼0-0/1", "夜6-6/0"])
        XCTAssertEqual(WeekRow(list, days: days, room: 2, calendar: c, isBanner: \.allDay).more, [0, 0, 2, 1, 1, 1, 1])
    }
}
