import Foundation
@testable import LimitBarKit
import Testing

/// The system date detector reads the real clock, so phrases are checked against today.
@Suite struct ResetPhraseTests {
    private let cal = Calendar.current
    private func read(_ s: String) -> ResetPhrase? { try? ResetPhrase.parse(s).get() }
    private func day(_ plus: Int, _ h: Int, _ m: Int) -> Date {
        cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: plus, to: Date())!)!
    }
    private func words(_ d: Date, _ f: String) -> String {
        let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x.string(from: d)
    }

    @Test func datesWithATime() {
        let d = day(5, 23, 59)
        for f in ["MMM d h:mm a", "MMM d 'at' h:mma", "MMMM d, h:mm a", "h:mm a 'on' MMM d", "EEEE 'at' h:mm a", "M/d h:mm a"] {
            #expect(read(words(d, f))?.date == d, "\(words(d, f))")
            #expect(read(words(d, f))?.assumedEndOfDay == false)
        }
        #expect(read("tomorrow at 5pm")?.date == day(1, 17, 0))
        #expect(read("resets tomorrow 9:30 am")?.date == day(1, 9, 30))
        #expect(read("in 3 days at 5pm")?.date == day(3, 17, 0))
    }

    @Test func noTimeMeansEndOfDay() {
        #expect(read("tomorrow") == ResetPhrase(date: day(1, 23, 59), count: 1, assumedEndOfDay: true))
        #expect(read(words(day(5, 12, 0), "MMM d"))?.date == day(5, 23, 59))
    }

    @Test func spans() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func span(_ s: String) -> Double? { (try? ResetPhrase.parse(s, now: t).get())?.date.timeIntervalSince(t) }
        #expect(span("in 20 hours") == 72_000)
        #expect(span("3 d 11 h left") == 298_800)
        #expect(span("2 weeks") == 1_209_600)
        #expect(span("in 1 day and 2 hours") == 93_600)
    }

    @Test func counts() {
        let d = day(5, 18, 0)
        for s in ["2 resets \(words(d, "MMM d h a"))", "\(words(d, "MMM d h a")), two resets", "\(words(d, "MMM d h a")) x2"] {
            #expect(read(s) == ResetPhrase(date: d, count: 2, assumedEndOfDay: false), "\(s)")
        }
    }

    @Test func refusesNonsenseAndThePast() {
        #expect(ResetPhrase.parse("") == .failure(.notUnderstood))
        #expect(ResetPhrase.parse("whenever") == .failure(.notUnderstood))
        #expect(ResetPhrase.parse("yesterday at 5pm") == .failure(.alreadyPassed))
        #expect(ResetPhrase.parse("\(words(day(-3, 12, 0), "MMM d")) 5pm") == .failure(.alreadyPassed))
    }
}
