import Foundation
import SwiftData

/// Made-up sample stack for `-demo` launches only (simulator QA and App Store screenshots), so the Stack tab shows
/// a filled checklist instead of its empty state.
///
/// DATA SAFETY: the sample lives in its own in-memory container, used only when the app was launched with
/// `-demo`. It is never written to the real Stack store (or iCloud), and a normal launch never builds it.
enum StackDemo {
    static let container: ModelContainer = {
        let schema = Schema([Supplement.self, SuppDose.self])
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let c = try! ModelContainer(for: schema, configurations: memory)
        seed(ModelContext(c))
        return c
    }()

    /// Sample items (name, dose, emoji, time, with food). Generic picks, nobody's real stack.
    private static let items: [(String, String, String, SuppTime, Bool)] = [
        ("Vitamin D3", "2000 IU", "☀️", .morning, true),
        ("Omega-3", "1 softgel", "🐟", .morning, true),
        ("Creatine", "5 g", "💪", .anytime, false),
        ("Electrolytes", "1 packet", "🧂", .midday, false),
        ("Magnesium", "200 mg", "🌙", .night, false),
    ]

    private static func seed(_ context: ModelContext) {
        let today = Day.key(Date())
        let created = Calendar.current.date(byAdding: .day, value: -61, to: Date()) ?? Date()
        var supps: [Supplement] = []
        for (i, it) in items.enumerated() {
            let s = Supplement(name: it.0, dose: it.1, emoji: it.2, time: it.3, order: i)
            s.withFood = it.4
            s.createdAt = created
            context.insert(s)
            supps.append(s)
        }
        // Made-up peptide examples (generic names, nobody's real stack): a daily nasal spray with its own reminder
        // time, and an every-other-day injection on an 8-on / 4-off cycle with a tracked vial and logged sites.
        let a = Supplement(name: "Peptide A", dose: "2 sprays", emoji: "👃", time: .morning, order: items.count)
        a.kindRaw = StackKind.peptide.rawValue
        a.routeRaw = StackRoute.nasal.rawValue
        a.reminderMinute = 8 * 60
        a.createdAt = created
        context.insert(a)
        supps.append(a)
        let b = Supplement(name: "Peptide B", dose: "250 mcg", emoji: "💉", time: .evening, order: items.count + 1)
        b.kindRaw = StackKind.peptide.rawValue
        b.routeRaw = StackRoute.subcutaneous.rawValue
        b.repeatRaw = StackRepeat.everyOtherDay.rawValue
        b.startDay = Day.shift(today, by: -40)
        b.cycleOnWeeks = 8
        b.cycleOffWeeks = 4
        b.vialOpenedDay = Day.shift(today, by: -11)
        b.vialUseWithinDays = 28
        b.createdAt = created
        context.insert(b)

        // A 9-day streak before today (the day before it skipped), and a 60-day history. The demo health data
        // (DemoData) has its easy weeks about 17-33 and 50-60 days back, so the stack is mostly taken then and mostly
        // skipped in the hard weeks between: the Stack vs recovery card shows the made-up stack helping.
        for back in 1...60 {
            let k = Day.shift(today, by: -back)
            for (i, s) in supps.enumerated() {
                let taken: Bool
                switch back {
                case 1...9: taken = true
                case 10...16: taken = false
                case 17...33, 50...60: taken = (back + i) % 7 != 0
                default: taken = (back + i) % 6 == 0
                }
                if taken {
                    let d = SuppDose(suppID: s.id, day: k)
                    d.doseTaken = s.dose
                    d.takenAt = Calendar.current.date(bySettingHour: s.time.hour, minute: 5, second: 0, of: Day.date(k)) ?? d.takenAt
                    context.insert(d)
                }
            }
        }
        // Peptide B on its due days only, rotating through the sites, one due day missed.
        let schedule = b.schedule()
        var site = 0
        for k in schedule.dueDays(from: b.startDay, to: Day.shift(today, by: -1)) where k != Day.shift(today, by: -14) {
            let d = SuppDose(suppID: b.id, day: k)
            d.doseTaken = b.dose
            d.site = InjectionSite.allCases[site % InjectionSite.allCases.count].rawValue
            d.takenAt = Calendar.current.date(bySettingHour: 19, minute: 10, second: 0, of: Day.date(k)) ?? d.takenAt
            context.insert(d)
            site += 1
        }
        for s in supps where s.time == .morning {
            let d = SuppDose(suppID: s.id, day: today)
            d.doseTaken = s.dose
            context.insert(d)
        }
        try? context.save()
    }
}
