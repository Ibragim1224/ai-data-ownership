import Foundation
import Testing
@testable import AIDataOwnershipCore

/// The month timeline for far-apart dates (issue #62). All data here is fake.
@Suite("Scan report: timeline speed")
struct ScanReportTimelineSpeedTests {

    /// 2025-01-15 00:00 UTC
    private let jan15of2025 = Date(timeIntervalSince1970: 1_736_899_200)
    /// 2025-02-20 00:00 UTC
    private let feb20of2025 = Date(timeIntervalSince1970: 1_740_009_600)
    /// 9999-12-31 00:00 UTC, the last valid day.
    private let lastDay = Date(timeIntervalSince1970: 253_402_214_400)

    private func report(_ dates: [Date], calendar: Calendar = ScanReport.utcCalendar) -> ScanReport {
        let messages = dates.enumerated().map { i, date in
            Message(id: "m\(i)", role: .user, text: "fake text", createdAt: date)
        }
        let chat = Conversation(id: "c1", title: "fake chat", createdAt: nil, updatedAt: nil, messages: messages)
        return ScanReport(conversations: [chat], findings: [], calendar: calendar)
    }

    /// "yyyy-MM" keys for every month from (year1, month1) to (year2, month2).
    private func expectedKeys(from year1: Int, _ month1: Int, to year2: Int, _ month2: Int) -> [String] {
        (year1 * 12 + month1 - 1...year2 * 12 + month2 - 1).map { index in
            let year = String(index / 12)
            let month = String(index % 12 + 1)
            return String(repeating: "0", count: 4 - year.count) + year + "-"
                + String(repeating: "0", count: 2 - month.count) + month
        }
    }

    @Test func farDateTimelineHasNoGapsAndIsFast() {
        let clock = ContinuousClock()
        // Calendars other than Gregorian still use the slow month-by-month
        // walk, so one of them shows how long the walk takes on this machine.
        var walkCalendar = Calendar(identifier: .buddhist)
        walkCalendar.timeZone = TimeZone(identifier: "UTC")!
        let normal = report([jan15of2025, feb20of2025])
        var far: ScanReport?
        var walked: ScanReport?
        var farTime = Duration.seconds(1_000)
        var walkTime = Duration.seconds(1_000)
        // Best of 3, taking turns, so a busy CI runner slows both the same way.
        for _ in 0..<3 {
            farTime = min(farTime, clock.measure { far = report([jan15of2025, lastDay]) })
            walkTime = min(walkTime, clock.measure { walked = report([jan15of2025, lastDay], calendar: walkCalendar) })
        }
        let keys = far?.months.map(\.month) ?? []
        #expect(normal.months.map(\.month) == ["2025-01", "2025-02"])
        #expect(keys.first == "2025-01")
        #expect(keys.last == "9999-12")
        #expect(keys.count == (9999 - 2025 + 1) * 12)
        #expect(keys == expectedKeys(from: 2025, 1, to: 9999, 12), "every month, no gaps")
        #expect(far?.months.first?.messages == 1)
        #expect(far?.months.last?.messages == 1)
        #expect(far?.months.map(\.messages).reduce(0, +) == 2)
        #expect(walked?.months.count == keys.count, "the walk lists the same number of months")
        // Compared with the walk, not with a fixed time: a fixed limit of
        // 100 ms failed on a busy CI runner although the code was fine.
        #expect(farTime < walkTime / 2, "month numbers: \(farTime), month-by-month walk: \(walkTime)")
    }

    @Test(arguments: [0, -5, 3])
    func monthNumbersGiveTheSameKeysAsTheCalendar(hoursFromUTC: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: hoursFromUTC * 3600)!
        // Every ~10 days around year 1 (where the era changes), around 2025,
        // and at the end of 9999.
        let ranges: [(Double, Double)] = [
            (-62_230_000_000, -62_070_000_000),
            (1_730_000_000, 1_770_000_000),
            (253_370_000_000, 253_402_300_799),
        ]
        for (from, to) in ranges {
            var previous = Int.min
            for seconds in stride(from: from, through: to, by: 864_000) {
                let date = Date(timeIntervalSince1970: seconds)
                let index = ScanReport.monthIndex(date, calendar: calendar)
                #expect(ScanReport.monthKey(index: index) == ScanReport.monthKey(date, calendar: calendar))
                #expect(index >= previous, "month numbers go up with time")
                previous = index
            }
        }
    }

    @Test func gapAcrossTheYearEndIsFilledWithZeros() {
        let nov = Date(timeIntervalSince1970: 1_762_000_000)   // 2025-11-01
        let feb = Date(timeIntervalSince1970: 1_771_000_000)   // 2026-02-13
        let months = report([nov, feb]).months
        #expect(months.map(\.month) == ["2025-11", "2025-12", "2026-01", "2026-02"])
        #expect(months.map(\.messages) == [1, 0, 0, 1])
    }

    @Test func oneMonthOnly() {
        let months = report([jan15of2025, jan15of2025]).months
        #expect(months.map(\.month) == ["2025-01"])
        #expect(months.first?.messages == 2)
    }

    @Test func otherCalendarsKeepTheirOwnMonths() {
        // Buddhist years are the Gregorian year + 543. Calendars other than
        // Gregorian use the month-by-month walk, as before.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        let months = report([jan15of2025, Date(timeIntervalSince1970: 1_743_465_600)], calendar: buddhist).months  // 2025-04-01
        #expect(months.map(\.month) == ["2568-01", "2568-02", "2568-03", "2568-04"])
    }
}
