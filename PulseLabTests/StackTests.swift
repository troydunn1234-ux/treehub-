import XCTest
import SwiftData
@testable import PulseLab

/// The Stack's schedules (due days, cycles), adherence and streaks, injection site rotation, the add-to-stack
/// link, and older Stack data loading with the new fields' defaults. Names and doses here are made up.
final class StackTests: XCTestCase {

    // MARK: Due days

    func testDailyIsDueFromItsFirstDayOnly() {
        let s = StackSchedule(anchor: "2026-11-10")
        XCTAssertFalse(s.isDue("2026-11-09"))
        XCTAssertTrue(s.isDue("2026-11-10"))
        XCTAssertTrue(s.isDue("2026-12-25"))
        XCTAssertTrue(s.isPlainDaily)
    }

    func testEarlierCheckOffsExtendTheFirstDay() {
        let s = StackSchedule(anchor: "2026-11-10", begin: "2026-11-01")
        XCTAssertTrue(s.isDue("2026-11-01"))
        XCTAssertFalse(s.isDue("2026-10-31"))
    }

    func testEveryOtherDayAcrossAMonthAndYearEnd() {
        let s = StackSchedule(rule: .everyOtherDay, anchor: "2026-01-30")
        XCTAssertTrue(s.isDue("2026-01-30"))
        XCTAssertFalse(s.isDue("2026-01-31"))
        XCTAssertTrue(s.isDue("2026-02-01"))
        XCTAssertFalse(s.isDue("2026-02-02"))
        XCTAssertTrue(s.isDue("2026-02-03"))
        // February (28 days) into March.
        XCTAssertTrue(s.isDue("2026-02-27"))
        XCTAssertFalse(s.isDue("2026-02-28"))
        XCTAssertTrue(s.isDue("2026-03-01"))
        let y = StackSchedule(rule: .everyOtherDay, anchor: "2026-12-30")
        XCTAssertEqual(y.dueDays(from: "2026-12-30", to: "2027-01-05"), ["2026-12-30", "2027-01-01", "2027-01-03", "2027-01-05"])
    }

    func testEveryOtherDayAcrossDaylightSavingChanges() {
        // US clocks change on 2026-03-08 and 2026-11-01.
        let spring = StackSchedule(rule: .everyOtherDay, anchor: "2026-03-07")
        XCTAssertFalse(spring.isDue("2026-03-08"))
        XCTAssertTrue(spring.isDue("2026-03-09"))
        XCTAssertTrue(spring.isDue("2026-03-11"))
        let fall = StackSchedule(rule: .everyOtherDay, anchor: "2026-10-31")
        XCTAssertFalse(fall.isDue("2026-11-01"))
        XCTAssertTrue(fall.isDue("2026-11-02"))

        // Day keys made by the app on local dates around the change still alternate exactly.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let fmt = DateFormatter()
        fmt.calendar = cal; fmt.timeZone = cal.timeZone; fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd"
        let start = cal.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 23, minute: 30))!
        let keys = (0..<14).map { fmt.string(from: cal.date(byAdding: .day, value: $0, to: start)!) }
        XCTAssertEqual(Set(keys).count, 14, "one key per day")
        let s = StackSchedule(rule: .everyOtherDay, anchor: keys[0])
        for (i, k) in keys.enumerated() { XCTAssertEqual(s.isDue(k), i % 2 == 0, k) }
    }

    func testSpecificWeekdays() {
        // 2026-11-30 is a Monday.
        let s = StackSchedule(rule: .weekdays, weekdays: [2, 4, 6], anchor: "2026-11-01")
        XCTAssertEqual(StackSchedule.weekday("2026-11-30"), 2)
        XCTAssertEqual(s.dueDays(from: "2026-11-30", to: "2026-12-06"), ["2026-11-30", "2026-12-02", "2026-12-04"])
        XCTAssertFalse(s.isPlainDaily)
        // No weekdays picked: treated as every day rather than never.
        XCTAssertTrue(StackSchedule(rule: .weekdays, anchor: "2026-11-01").isDue("2026-11-03"))
    }

    func testEveryNDays() {
        let s = StackSchedule(rule: .everyN, every: 3, anchor: "2026-11-28")
        XCTAssertEqual(s.dueDays(from: "2026-11-28", to: "2026-12-07"), ["2026-11-28", "2026-12-01", "2026-12-04", "2026-12-07"])
        XCTAssertEqual(s.nextDue(after: "2026-11-28"), "2026-12-01")
        XCTAssertEqual(s.lastDue(before: "2026-12-03"), "2026-12-01")
        XCTAssertNil(s.lastDue(before: "2026-11-28"), "nothing before the first day")
    }

    func testOnOffCycleWeeks() {
        // 2 weeks on, 1 week off, from 2026-01-01.
        let s = StackSchedule(anchor: "2026-01-01", cycleOn: 2, cycleOff: 1)
        XCTAssertTrue(s.isDue("2026-01-01"))
        XCTAssertTrue(s.isDue("2026-01-14"))
        XCTAssertFalse(s.isDue("2026-01-15"))
        XCTAssertFalse(s.isDue("2026-01-21"))
        XCTAssertTrue(s.isDue("2026-01-22"))
        XCTAssertEqual(s.cycle(on: "2026-01-08")?.week, 2)
        XCTAssertEqual(s.cycle(on: "2026-01-08")?.of, 2)
        XCTAssertEqual(s.cycle(on: "2026-01-08")?.on, true)
        XCTAssertEqual(s.cycle(on: "2026-01-16")?.on, false)
        XCTAssertEqual(s.cycle(on: "2026-01-16")?.week, 1)
        XCTAssertEqual(s.cycle(on: "2026-01-23")?.week, 1, "next cycle starts over")
        XCTAssertFalse(s.isPlainDaily)

        // Every other day inside an 8-on / 4-off cycle.
        let eod = StackSchedule(rule: .everyOtherDay, anchor: "2026-01-01", cycleOn: 8, cycleOff: 4)
        XCTAssertTrue(eod.isDue("2026-02-24"))   // day 54, week 8
        XCTAssertFalse(eod.isDue("2026-02-26"))  // day 56: first off week
        XCTAssertFalse(eod.isDue("2026-02-27"))
        XCTAssertTrue(eod.isDue("2026-03-26"))   // day 84: back on, even day
        XCTAssertEqual(eod.cycle(on: "2026-03-26")?.week, 1)
        // A cycle needs both numbers.
        XCTAssertFalse(StackSchedule(anchor: "2026-01-01", cycleOn: 8, cycleOff: 0).hasCycle)
    }

    func testScheduleSummary() {
        XCTAssertEqual(StackSchedule(anchor: "2026-01-01").summary, "Daily")
        XCTAssertEqual(StackSchedule(rule: .everyOtherDay, anchor: "2026-01-01").summary, "Every other day")
        XCTAssertTrue(StackSchedule(rule: .everyN, every: 3, anchor: "2026-01-01", cycleOn: 8, cycleOff: 4).summary.contains("8"))
    }

    // MARK: Adherence and streaks (due days only)

    func testAdherenceCountsOnlyDueDays() {
        let eod = StackAdherence.Item(schedule: StackSchedule(rule: .everyOtherDay, anchor: "2026-11-01"),
                                      taken: ["2026-11-01", "2026-11-03", "2026-11-04", "2026-11-07"])
        let r = StackAdherence.summary(eod, from: "2026-11-01", to: "2026-11-10")
        XCTAssertEqual(r.due, 5)   // 1, 3, 5, 7, 9
        XCTAssertEqual(r.taken, 3) // the 4th was off-schedule and doesn't count
    }

    func testStreakSkipsDaysWithNothingDue() {
        let daily = StackAdherence.Item(schedule: StackSchedule(anchor: "2026-11-01"),
                                        taken: Set((1...10).map { String(format: "2026-11-%02d", $0) }))
        let eod = StackAdherence.Item(schedule: StackSchedule(rule: .everyOtherDay, anchor: "2026-11-01"),
                                      taken: ["2026-11-01", "2026-11-03", "2026-11-05", "2026-11-07", "2026-11-09"])
        // Today (the 11th) isn't done yet: it doesn't break the streak.
        XCTAssertEqual(StackAdherence.streak([daily, eod], today: "2026-11-11"), 10)
        // Missing the every-other-day item on the 5th breaks it there.
        let missed = StackAdherence.Item(schedule: eod.schedule, taken: eod.taken.subtracting(["2026-11-05"]))
        XCTAssertEqual(StackAdherence.streak([daily, missed], today: "2026-11-11"), 5)
        // Only an every-other-day item: its off days neither count nor break the streak.
        XCTAssertEqual(StackAdherence.streak([eod], today: "2026-11-10"), 5)
        XCTAssertEqual(StackAdherence.streak([], today: "2026-11-10"), 0)
    }

    // MARK: Injection sites

    func testSiteRotationSuggestsTheOneUsedLongestAgo() {
        XCTAssertEqual(InjectionSite.suggestion(history: []), .abdomenL)
        let now = Date()
        XCTAssertEqual(InjectionSite.suggestion(history: [(site: InjectionSite.abdomenL, at: now)]), .abdomenR)
        var all = InjectionSite.allCases.enumerated().map { (site: $0.element, at: now.addingTimeInterval(Double($0.offset) * 86_400)) }
        XCTAssertEqual(InjectionSite.suggestion(history: all), .abdomenL)
        all.append((site: .abdomenL, at: now.addingTimeInterval(30 * 86_400)))
        XCTAssertEqual(InjectionSite.suggestion(history: all), .abdomenR)
        XCTAssertEqual(InjectionSite.lastUsed(history: all)?.site, .abdomenL)
        XCTAssertNil(InjectionSite.lastUsed(history: []))
    }

    func testVialDays() {
        XCTAssertEqual(StackVial.status(opened: "2026-11-01", useWithin: 28, today: "2026-11-12")?.day, 12)
        XCTAssertEqual(StackVial.status(opened: "2026-11-01", useWithin: 28, today: "2026-11-28")?.past, false)
        XCTAssertEqual(StackVial.status(opened: "2026-11-01", useWithin: 28, today: "2026-11-29")?.past, true)
        XCTAssertEqual(StackVial.status(opened: "2026-11-01", useWithin: 0, today: "2027-01-29")?.past, false)
        XCTAssertNil(StackVial.status(opened: "", useWithin: 28, today: "2026-11-29"))
    }

    // MARK: Doses

    func testNewDoseUnits() {
        XCTAssertEqual(DoseParts("20 units").unit, "unit")
        XCTAssertEqual(DoseParts("20 units").text, "20 units")
        XCTAssertEqual(DoseParts("2 sprays").unit, "spray")
        XCTAssertEqual(DoseParts("1 spray").text, "1 spray")
        XCTAssertEqual(DoseParts("0.25 ml").unit, "mL")
        XCTAssertEqual(DoseParts("0.25 mL").amount, 0.25)
        XCTAssertEqual(DoseParts("250 mcg").text, "250 mcg")
        XCTAssertEqual(DoseParts("2 capsules").unit, "capsule")
    }

    // MARK: Add-to-stack link

    func testFullLinkParses() throws {
        let url = URL(string: "pulselab://stack/add?name=Peptide%20A&kind=peptide&dose=20&unit=mg&route=nasal&schedule=daily&time=08:00&start=2026-12-01")!
        let d = try XCTUnwrap(StackLink.parse(url))
        XCTAssertEqual(d.name, "Peptide A")
        XCTAssertEqual(d.kind, .peptide)
        XCTAssertEqual(d.amount, 20)
        XCTAssertEqual(d.unit, "mg")
        XCTAssertEqual(d.route, .nasal)
        XCTAssertEqual(d.rule, .daily)
        XCTAssertEqual(d.time, 8 * 60)
        XCTAssertEqual(d.start, "2026-12-01")
    }

    func testLinkScheduleVariants() throws {
        func parse(_ q: String) -> StackLink.Draft? { StackLink.parse(URL(string: "pulselab://stack/add?name=X&\(q)")!) }
        XCTAssertEqual(parse("schedule=eod")?.rule, .everyOtherDay)
        XCTAssertEqual(parse("every=2")?.rule, .everyOtherDay)
        XCTAssertEqual(parse("every=3")?.rule, .everyN)
        XCTAssertEqual(parse("every=3")?.every, 3)
        XCTAssertEqual(parse("schedule=everyn&every=5")?.every, 5)
        XCTAssertEqual(parse("days=mon,wed,fri")?.weekdays, [2, 4, 6])
        XCTAssertEqual(parse("days=mon,wed,fri")?.rule, .weekdays)
        XCTAssertEqual(parse("cycle=8-4")?.cycleOn, 8)
        XCTAssertEqual(parse("cycle=8-4")?.cycleOff, 4)
        XCTAssertEqual(parse("on=6&off=2")?.cycleOff, 2)
        XCTAssertNil(parse("on=6")?.cycleOn, "a cycle needs both numbers")
        XCTAssertEqual(parse("route=subq")?.route, .subcutaneous)
        XCTAssertEqual(parse("route=im")?.route, .intramuscular)
        XCTAssertEqual(parse("unit=units")?.unit, "unit")
        XCTAssertEqual(parse("unit=ml")?.unit, "mL")
        XCTAssertEqual(parse("unit=sprays")?.unit, "spray")
        XCTAssertEqual(parse("unit=IU")?.unit, "IU")
        XCTAssertEqual(parse("dose=0.25")?.amount, 0.25)
    }

    func testBadLinkValuesAreIgnoredAndNameIsRequired() {
        XCTAssertNil(StackLink.parse(URL(string: "pulselab://stack/add?kind=peptide")!))
        XCTAssertNil(StackLink.parse(URL(string: "pulselab://stack/add?name=")!))
        XCTAssertNil(StackLink.parse(URL(string: "pulselab://stack?name=X")!), "only the add path")
        XCTAssertNil(StackLink.parse(URL(string: "https://stack/add?name=X")!))
        let d = StackLink.parse(URL(string: "pulselab://stack/add?name=X&time=25:00&start=2026-13-40&dose=-3&unit=bucket&schedule=hourly&kind=candy")!)
        XCTAssertNotNil(d)
        XCTAssertNil(d?.time); XCTAssertNil(d?.start); XCTAssertNil(d?.amount); XCTAssertNil(d?.unit)
        XCTAssertNil(d?.rule); XCTAssertNil(d?.kind)
        XCTAssertTrue(StackLink.isAddLink(URL(string: "pulselab://stack/add/")!))
    }

    // MARK: Older Stack data

    /// An item saved before these fields existed reads back as a plain daily supplement.
    func testOlderStackItemsLoadWithDefaults() throws {
        let schema = Schema([Supplement.self, SuppDose.self])
        let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let ctx = ModelContext(c)
        let s = Supplement(name: "Test magnesium", dose: "2 capsules", emoji: "🌙", time: .night, order: 0)
        ctx.insert(s)
        ctx.insert(SuppDose(suppID: s.id, day: "2026-11-15"))
        try ctx.save()
        let back = try XCTUnwrap(ModelContext(c).fetch(FetchDescriptor<Supplement>()).first)
        XCTAssertEqual(back.kind, .supplement)
        XCTAssertNil(back.route)
        XCTAssertEqual(back.repeatRule, .daily)
        XCTAssertFalse(back.hasReminderTime)
        XCTAssertEqual(back.startDay, "")
        XCTAssertEqual(back.vialOpenedDay, "")
        XCTAssertTrue(back.schedule().isPlainDaily)
        XCTAssertTrue(back.schedule().isDue(Day.key(Date())))
        // Check-offs from before the item's created day still count (begin moves back to the first one).
        XCTAssertTrue(back.schedule(firstDose: "2026-11-15").isDue("2026-11-15"))
        let dose = try XCTUnwrap(ModelContext(c).fetch(FetchDescriptor<SuppDose>()).first)
        XCTAssertEqual(dose.doseTaken, "")
        XCTAssertEqual(dose.site, "")
    }

    /// Reminders: at most one per item per due day, and plain daily items keep their part-of-day reminder.
    @MainActor
    func testRemindersAtMostOnePerItemPerDay() {
        let daily = Supplement(name: "Test D", dose: "1 tablet", emoji: "💊", time: .morning, order: 0)
        let eod = Supplement(name: "Test E", dose: "1 spray", emoji: "👃", time: .morning, order: 1)
        eod.repeatRaw = StackRepeat.everyOtherDay.rawValue
        eod.reminderMinute = 20 * 60
        let reqs = Reminders.plan([daily, eod], now: Date())
        XCTAssertEqual(reqs.filter { $0.identifier == "supps.Morning" }.count, 1)
        let perDay = reqs.compactMap { $0.identifier.hasPrefix("supps.item.\(eod.id.uuidString).") ? $0.identifier : nil }
        XCTAssertEqual(perDay.count, Set(perDay).count)
        XCTAssertGreaterThanOrEqual(perDay.count, 6)
        XCTAssertLessThanOrEqual(perDay.count, 8)
        XCTAssertFalse(reqs.contains { $0.content.body.contains("Test E") && $0.identifier == "supps.Morning" })
    }
}
