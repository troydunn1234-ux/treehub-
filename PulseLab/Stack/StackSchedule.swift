import Foundation

// The Stack's scheduling rules, kept free of SwiftUI and SwiftData so they're easy to test (PulseLabTests/StackTests).
// Pulse Lab only records what you enter: nothing here suggests what or how much to take.

/// What an item in the stack is.
enum StackKind: String, CaseIterable, Identifiable {
    case supplement = "Supplement", peptide = "Peptide", other = "Other"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .supplement: String(localized: "Supplement")
        case .peptide: String(localized: "Peptide")
        case .other: String(localized: "Other")
        }
    }
    var symbol: String {
        switch self {
        case .supplement: "pills.fill"
        case .peptide: "testtube.2"
        case .other: "circle.grid.2x2.fill"
        }
    }
}

/// How it's taken.
enum StackRoute: String, CaseIterable, Identifiable {
    case oral = "Oral"
    case nasal = "Nasal spray"
    case subcutaneous = "Injection – subcutaneous"
    case intramuscular = "Injection – intramuscular"
    case topical = "Topical"
    case other = "Other"
    var id: String { rawValue }
    var isInjection: Bool { self == .subcutaneous || self == .intramuscular }
    var label: String {
        switch self {
        case .oral: String(localized: "Oral")
        case .nasal: String(localized: "Nasal spray")
        case .subcutaneous: String(localized: "Injection – subcutaneous")
        case .intramuscular: String(localized: "Injection – intramuscular")
        case .topical: String(localized: "Topical")
        case .other: String(localized: "Other")
        }
    }
    /// For a row's one-line summary.
    var short: String {
        switch self {
        case .oral: String(localized: "oral")
        case .nasal: String(localized: "nasal")
        case .subcutaneous: String(localized: "subQ")
        case .intramuscular: String(localized: "IM")
        case .topical: String(localized: "topical")
        case .other: String(localized: "other route")
        }
    }
    var symbol: String {
        switch self {
        case .oral: "pills"
        case .nasal: "nose"
        case .subcutaneous, .intramuscular: "syringe"
        case .topical: "hand.raised"
        case .other: "ellipsis.circle"
        }
    }
}

/// How often it's due.
enum StackRepeat: String, CaseIterable, Identifiable {
    case daily, everyOtherDay = "eod", weekdays, everyN
    var id: String { rawValue }
    var label: String {
        switch self {
        case .daily: String(localized: "Daily")
        case .everyOtherDay: String(localized: "Every other day")
        case .weekdays: String(localized: "Specific weekdays")
        case .everyN: String(localized: "Every N days")
        }
    }
}

/// Places an injection can be logged at (optional when checking one off).
enum InjectionSite: String, CaseIterable, Identifiable {
    case abdomenL = "Abdomen L", abdomenR = "Abdomen R"
    case thighL = "Thigh L", thighR = "Thigh R"
    case deltoidL = "Deltoid L", deltoidR = "Deltoid R"
    case gluteL = "Glute L", gluteR = "Glute R"
    var id: String { rawValue }
    var label: String { String(localized: String.LocalizationValue(rawValue)) }

    /// The site used longest ago (one never used comes first, in this list's order). Only a rotation hint.
    static func suggestion(history: [(site: InjectionSite, at: Date)]) -> InjectionSite {
        var last: [InjectionSite: Date] = [:]
        for h in history where (last[h.site] ?? .distantPast) < h.at { last[h.site] = h.at }
        return allCases.min { (last[$0] ?? .distantPast) < (last[$1] ?? .distantPast) } ?? .abdomenL
    }

    /// The most recent use.
    static func lastUsed(history: [(site: InjectionSite, at: Date)]) -> (site: InjectionSite, at: Date)? {
        history.max { $0.at < $1.at }
    }
}

/// When an item is due. Days are "yyyy-MM-dd" keys (`Day.key`), counted as whole calendar days, so daylight
/// saving and month or year ends never shift an every-other-day schedule.
struct StackSchedule: Equatable {
    var rule: StackRepeat = .daily
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday (for `.weekdays`; empty means every day).
    var weekdays: Set<Int> = []
    /// For `.everyN`.
    var every: Int = 2
    /// Day 1 of the schedule: every-N and cycle counting starts here (the start date, else the day it was added).
    var anchor: String
    /// Nothing is due before this day (the start date, else the earlier of the day it was added and its first check-off).
    var begin: String
    /// On/off cycle in weeks (both > 0 to switch it on), counted from `anchor`.
    var cycleOn: Int = 0
    var cycleOff: Int = 0

    init(rule: StackRepeat = .daily, weekdays: Set<Int> = [], every: Int = 2, anchor: String, begin: String? = nil,
         cycleOn: Int = 0, cycleOff: Int = 0) {
        self.rule = rule; self.weekdays = weekdays; self.every = every; self.anchor = anchor
        self.begin = begin ?? anchor; self.cycleOn = cycleOn; self.cycleOff = cycleOff
    }

    var hasCycle: Bool { cycleOn > 0 && cycleOff > 0 }
    /// Days between due days for interval rules.
    var interval: Int {
        switch rule {
        case .everyOtherDay: 2
        case .everyN: max(1, every)
        default: 1
        }
    }
    /// Due every day it's on (no gaps from the rule or a cycle).
    var isPlainDaily: Bool { !hasCycle && (rule == .daily || (rule == .everyN && every <= 1) || (rule == .weekdays && (weekdays.isEmpty || weekdays.count == 7))) }

    // MARK: Day arithmetic (UTC, so a key maps to exactly one whole day)

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private static let keyFmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = StackSchedule.utc; f.timeZone = StackSchedule.utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Whole days since 1970-01-01 for a day key.
    static func ordinal(_ key: String) -> Int? {
        guard let d = keyFmt.date(from: key) else { return nil }
        return Int((d.timeIntervalSince1970 / 86_400).rounded(.down))
    }
    static func key(ordinal: Int) -> String { keyFmt.string(from: Date(timeIntervalSince1970: Double(ordinal) * 86_400)) }
    static func shift(_ key: String, by days: Int) -> String { ordinal(key).map { Self.key(ordinal: $0 + days) } ?? key }
    static func daysBetween(_ a: String, _ b: String) -> Int? {
        guard let x = ordinal(a), let y = ordinal(b) else { return nil }
        return y - x
    }
    /// 1 = Sunday … 7 = Saturday.
    static func weekday(_ key: String) -> Int? {
        guard let d = keyFmt.date(from: key) else { return nil }
        return utc.component(.weekday, from: d)
    }

    private static func mod(_ a: Int, _ n: Int) -> Int { ((a % n) + n) % n }

    // MARK: Rules

    /// Where `day` falls in the on/off cycle (nil without a cycle or before the anchor).
    func cycle(on day: String) -> (on: Bool, week: Int, of: Int)? {
        guard hasCycle, let since = Self.daysBetween(anchor, day), since >= 0 else { return nil }
        let pos = (since / 7) % (cycleOn + cycleOff)
        return pos < cycleOn ? (true, pos + 1, cycleOn) : (false, pos - cycleOn + 1, cycleOff)
    }

    func isDue(_ day: String) -> Bool {
        guard let d = Self.ordinal(day), let b = Self.ordinal(begin), let a = Self.ordinal(anchor), d >= b else { return false }
        if hasCycle {
            guard d >= a, let c = cycle(on: day), c.on else { return false }
        }
        switch rule {
        case .daily: return true
        case .everyOtherDay, .everyN: return Self.mod(d - a, interval) == 0
        case .weekdays:
            guard !weekdays.isEmpty, let w = Self.weekday(day) else { return true }
            return weekdays.contains(w)
        }
    }

    /// The next due day after `day` (within `limit` days).
    func nextDue(after day: String, limit: Int = 400) -> String? {
        for i in 1...limit { let k = Self.shift(day, by: i); if isDue(k) { return k } }
        return nil
    }

    /// The latest due day before `day` (within `limit` days).
    func lastDue(before day: String, limit: Int = 60) -> String? {
        for i in 1...limit {
            let k = Self.shift(day, by: -i)
            if let o = Self.ordinal(k), let b = Self.ordinal(begin), o < b { return nil }
            if isDue(k) { return k }
        }
        return nil
    }

    /// Due days from `from` through `to`, both included.
    func dueDays(from: String, to: String) -> [String] {
        guard let a = Self.ordinal(from), let z = Self.ordinal(to), a <= z else { return [] }
        return (a...z).map { Self.key(ordinal: $0) }.filter(isDue)
    }

    /// "Every other day", "Mon, Wed, Fri", "Every 3 days", plus "· 8 wk on / 4 off".
    var summary: String {
        var s: String
        switch rule {
        case .daily: s = String(localized: "Daily")
        case .everyOtherDay: s = String(localized: "Every other day")
        case .everyN: s = every <= 1 ? String(localized: "Daily") : (every == 2 ? String(localized: "Every other day") : String(localized: "Every \(every) days"))
        case .weekdays:
            if weekdays.isEmpty || weekdays.count == 7 { s = String(localized: "Daily") }
            else {
                let names = Calendar(identifier: .gregorian).shortWeekdaySymbols
                s = weekdays.sorted().map { names[($0 - 1) % 7] }.joined(separator: ", ")
            }
        }
        if hasCycle { s += " · " + String(localized: "\(cycleOn) wk on / \(cycleOff) off") }
        return s
    }
}

/// Streaks and adherence count due days only.
enum StackAdherence {
    struct Item {
        let schedule: StackSchedule
        let taken: Set<String>
    }

    /// Due days in [from, to] and how many of them were checked off.
    static func summary(_ item: Item, from: String, to: String) -> (due: Int, taken: Int) {
        let due = item.schedule.dueDays(from: from, to: to)
        return (due.count, due.filter { item.taken.contains($0) }.count)
    }

    /// Days in a row (back from today) where everything due was checked off. Days with nothing due neither count
    /// nor break it; today only counts once it's complete.
    static func streak(_ items: [Item], today: String) -> Int {
        guard !items.isEmpty else { return 0 }
        let earliest = items.compactMap { StackSchedule.ordinal($0.schedule.begin) }.min() ?? 0
        var n = 0
        var k = today
        for step in 0..<3650 {
            guard let o = StackSchedule.ordinal(k), o >= earliest else { break }
            let due = items.filter { $0.schedule.isDue(k) }
            if !due.isEmpty {
                let complete = due.allSatisfy { $0.taken.contains(k) }
                if complete { n += 1 } else if step > 0 { break }
            }
            k = StackSchedule.shift(k, by: -1)
        }
        return n
    }
}

/// An opened vial or bottle: "day 12" and whether it's past the "use within" days you set.
enum StackVial {
    static func status(opened: String, useWithin: Int, today: String) -> (day: Int, past: Bool)? {
        guard let d = StackSchedule.daysBetween(opened, today), d >= 0 else { return nil }
        return (d + 1, useWithin > 0 && d >= useWithin)
    }
}

/// A pre-filled "add to stack" link. It never adds anything by itself: the app opens a confirm sheet.
///
///     pulselab://stack/add?name=Peptide%20A&kind=peptide&dose=20&unit=mg&route=nasal&schedule=daily&time=08:00&start=2026-12-01
///
/// Parameters (all optional except `name`; unknown ones are ignored):
/// - `name`      item name (an item with the same name, any case, is updated instead of duplicated)
/// - `kind`      supplement | peptide | other
/// - `dose`      amount, a number like 20 or 0.25
/// - `unit`      mg | mcg | g | iu | units | ml | sprays | capsules | tablets | softgels | scoops | drops
/// - `route`     oral | nasal | subq (subcutaneous) | im (intramuscular) | topical | other
/// - `schedule`  daily | eod (every other day) | weekdays | everyn
/// - `every`     N for every N days (every=2 is every other day; implies schedule=everyn)
/// - `days`      weekdays for schedule=weekdays, e.g. mon,wed,fri
/// - `time`      reminder time, HH:mm (24 h)
/// - `start`     start date, YYYY-MM-DD
/// - `cycle`     on/off weeks, e.g. 8-4 (or `on=8&off=4`)
/// - `emoji`     icon
enum StackLink {
    struct Draft: Equatable, Identifiable {
        var name: String
        var kind: StackKind?
        var amount: Double?
        var unit: String?
        var route: StackRoute?
        var rule: StackRepeat?
        var every: Int?
        var weekdays: Set<Int>?
        /// Minutes after midnight.
        var time: Int?
        var start: String?
        var cycleOn: Int?
        var cycleOff: Int?
        var emoji: String?
        var id: String { name }
    }

    static func isAddLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "pulselab" && url.host?.lowercased() == "stack"
            && url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "add"
    }

    static func parse(_ url: URL) -> Draft? {
        guard isAddLink(url), let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var q: [String: String] = [:]
        for item in comps.queryItems ?? [] { if let v = item.value { q[item.name.lowercased()] = v.trimmingCharacters(in: .whitespaces) } }
        guard let name = q["name"], !name.isEmpty else { return nil }
        var d = Draft(name: String(name.prefix(60)))
        if let k = q["kind"]?.lowercased() { d.kind = StackKind.allCases.first { $0.rawValue.lowercased() == k } }
        if let a = q["dose"].flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }), a > 0, a < 1_000_000 { d.amount = a }
        if let u = q["unit"] { d.unit = unit(u) }
        if let r = q["route"] { d.route = route(r) }
        if let s = q["schedule"]?.lowercased() {
            switch s {
            case "daily": d.rule = .daily
            case "eod", "everyotherday", "every-other-day", "alternate": d.rule = .everyOtherDay
            case "weekdays", "weekly", "days": d.rule = .weekdays
            case "everyn", "every-n", "interval": d.rule = .everyN
            default: break
            }
        }
        if let n = q["every"].flatMap(Int.init), (1...60).contains(n) {
            d.every = n
            if d.rule == nil || d.rule == .everyN { d.rule = n == 1 ? StackRepeat.daily : (n == 2 ? StackRepeat.everyOtherDay : StackRepeat.everyN) }
        }
        if let days = q["days"] {
            let map = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
            let set = Set(days.lowercased().split(separator: ",").compactMap { map[String($0.trimmingCharacters(in: .whitespaces).prefix(3))] })
            if !set.isEmpty { d.weekdays = set; if d.rule == nil { d.rule = .weekdays } }
        }
        if let t = q["time"] {
            let parts = t.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) { d.time = parts[0] * 60 + parts[1] }
        }
        if let s = q["start"], StackSchedule.ordinal(s) != nil, StackSchedule.key(ordinal: StackSchedule.ordinal(s)!) == s { d.start = s }
        if let c = q["cycle"] {
            let p = c.split(whereSeparator: { "-/:,".contains($0) }).compactMap { Int($0) }
            if p.count == 2 { d.cycleOn = p[0]; d.cycleOff = p[1] }
        }
        if let on = q["on"].flatMap(Int.init) { d.cycleOn = on }
        if let off = q["off"].flatMap(Int.init) { d.cycleOff = off }
        if let on = d.cycleOn, let off = d.cycleOff, !((1...104).contains(on) && (1...104).contains(off)) { d.cycleOn = nil; d.cycleOff = nil }
        if (d.cycleOn == nil) != (d.cycleOff == nil) { d.cycleOn = nil; d.cycleOff = nil }
        if let e = q["emoji"], !e.isEmpty, e.count <= 2 { d.emoji = e }
        return d
    }

    /// Link unit → the unit name the Stack uses (`DoseParts.units`).
    static func unit(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "mg": return "mg"
        case "mcg", "ug", "µg": return "mcg"
        case "g": return "g"
        case "iu": return "IU"
        case "unit", "units", "u": return "unit"
        case "ml": return "mL"
        case "spray", "sprays": return "spray"
        case "capsule", "capsules", "cap", "caps": return "capsule"
        case "tablet", "tablets", "tab", "tabs": return "tablet"
        case "softgel", "softgels": return "softgel"
        case "scoop", "scoops": return "scoop"
        case "drop", "drops": return "drop"
        default: return nil
        }
    }

    static func route(_ raw: String) -> StackRoute? {
        switch raw.lowercased() {
        case "oral", "mouth", "po": return .oral
        case "nasal", "nasal-spray", "nasalspray", "spray": return .nasal
        case "subq", "subcutaneous", "sc", "sq", "injection", "inject": return .subcutaneous
        case "im", "intramuscular": return .intramuscular
        case "topical", "skin", "cream": return .topical
        case "other": return .other
        default: return nil
        }
    }
}
