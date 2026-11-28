import Foundation
import SwiftData

enum SuppTime: String, CaseIterable, Identifiable, Codable {
    case morning = "Morning", midday = "Midday", evening = "Evening", night = "Bedtime", anytime = "Anytime"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .morning: return "sunrise.fill"
        case .midday: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .night: return "moon.zzz.fill"
        case .anytime: return "clock.fill"
        }
    }
    /// Reminder hour for this part of the day.
    var hour: Int {
        switch self { case .morning: return 8; case .midday: return 12; case .evening: return 18; case .night: return 22; case .anytime: return 14 }
    }
    /// The part of the day a reminder time falls in (so an item with its own time sits in the matching group).
    static func forHour(_ h: Int) -> SuppTime {
        switch h {
        case 4..<11: return .morning
        case 11..<16: return .midday
        case 16..<21: return .evening
        default: return .night
        }
    }
}

@Model
final class Supplement {
    var id: UUID = UUID()
    var name: String = ""
    var dose: String = ""
    var emoji: String = "💊"
    var timeRaw: String = SuppTime.morning.rawValue
    var order: Int = 0
    var createdAt: Date = Date()
    /// Take it with a meal (shown on the checklist).
    var withFood: Bool = false

    // Added Nov 2026 for peptides and non-daily items. DATA SAFETY: new fields only, each with a default, so
    // stacks saved by earlier builds (and their iCloud copies) load unchanged as daily supplements.
    /// StackKind raw value.
    var kindRaw: String = StackKind.supplement.rawValue
    /// StackRoute raw value; empty = not set.
    var routeRaw: String = ""
    /// StackRepeat raw value.
    var repeatRaw: String = StackRepeat.daily.rawValue
    /// Weekdays for "Specific weekdays", comma-separated, 1 = Sunday … 7 = Saturday.
    var repeatWeekdays: String = ""
    /// N for "Every N days".
    var repeatEvery: Int = 2
    /// Optional start date as a day key ("2026-12-01"); empty = none.
    var startDay: String = ""
    /// Optional on/off cycle in weeks (both > 0 to use it).
    var cycleOnWeeks: Int = 0
    var cycleOffWeeks: Int = 0
    /// Optional reminder time, minutes after midnight; -1 = none.
    var reminderMinute: Int = -1
    /// Optional vial/bottle tracking: day it was opened (empty = not tracked) and "use within" days (0 = no reminder).
    var vialOpenedDay: String = ""
    var vialUseWithinDays: Int = 0

    var time: SuppTime { SuppTime(rawValue: timeRaw) ?? .anytime }
    var kind: StackKind { StackKind(rawValue: kindRaw) ?? .supplement }
    var route: StackRoute? { StackRoute(rawValue: routeRaw) }
    var isInjection: Bool { route?.isInjection ?? false }
    var repeatRule: StackRepeat { StackRepeat(rawValue: repeatRaw) ?? .daily }
    var weekdaySet: Set<Int> { Set(repeatWeekdays.split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) }) }
    var hasReminderTime: Bool { reminderMinute >= 0 && reminderMinute < 24 * 60 }

    /// When this item is due. `firstDose` (its earliest check-off) keeps older history counted for items
    /// without a start date.
    func schedule(firstDose: String? = nil) -> StackSchedule {
        let created = Day.key(createdAt)
        let start = StackSchedule.ordinal(startDay) != nil ? startDay : nil
        let anchor = start ?? created
        var begin = anchor
        if start == nil, let f = firstDose, f < begin { begin = f }
        return StackSchedule(rule: repeatRule, weekdays: weekdaySet, every: repeatEvery, anchor: anchor, begin: begin,
                             cycleOn: cycleOnWeeks, cycleOff: cycleOffWeeks)
    }

    init(name: String, dose: String, emoji: String, time: SuppTime, order: Int) {
        self.name = name; self.dose = dose; self.emoji = emoji; self.timeRaw = time.rawValue; self.order = order
    }
}

/// One check-off: supplement X taken on day Y.
@Model
final class SuppDose {
    var suppID: UUID = UUID()
    var day: String = ""
    var takenAt: Date = Date()
    /// What was taken, e.g. "20 mg" (pre-filled from the item, editable). Empty on check-offs from earlier builds.
    var doseTaken: String = ""
    /// InjectionSite raw value, when one was picked.
    var site: String = ""
    init(suppID: UUID, day: String) { self.suppID = suppID; self.day = day }
}

/// Common picks to add in one tap (dose left for you to edit).
struct SuppPreset: Hashable {
    let name: String, dose: String, emoji: String, time: SuppTime
    static let all: [SuppPreset] = [
        .init(name: "Multivitamin", dose: "1 tablet", emoji: "💊", time: .morning),
        .init(name: "Vitamin D3", dose: "1 softgel", emoji: "☀️", time: .morning),
        .init(name: "Omega-3 / Fish oil", dose: "1 softgel", emoji: "🐟", time: .morning),
        .init(name: "Vitamin C", dose: "1 tablet", emoji: "🍊", time: .morning),
        .init(name: "B12", dose: "1 tablet", emoji: "⚡️", time: .morning),
        .init(name: "Creatine", dose: "1 scoop", emoji: "💪", time: .anytime),
        .init(name: "Protein powder", dose: "1 scoop", emoji: "🥤", time: .anytime),
        .init(name: "Electrolytes", dose: "1 packet", emoji: "🧂", time: .midday),
        .init(name: "Greens powder", dose: "1 scoop", emoji: "🥬", time: .morning),
        .init(name: "Collagen", dose: "1 scoop", emoji: "✨", time: .morning),
        .init(name: "Pre-workout", dose: "1 scoop", emoji: "🔥", time: .midday),
        .init(name: "Probiotic", dose: "1 capsule", emoji: "🦠", time: .morning),
        .init(name: "Zinc", dose: "1 tablet", emoji: "🛡️", time: .evening),
        .init(name: "Magnesium", dose: "1 capsule", emoji: "🌙", time: .night),
        .init(name: "Ashwagandha", dose: "1 capsule", emoji: "🌿", time: .night),
        .init(name: "Melatonin", dose: "1 tablet", emoji: "😴", time: .night),
        .init(name: "Iron", dose: "1 tablet", emoji: "🧲", time: .morning),
        .init(name: "Turmeric", dose: "1 capsule", emoji: "🟡", time: .evening),
    ]
}
