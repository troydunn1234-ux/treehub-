import SwiftUI

/// "Does my stack show up in my numbers?" For each item, looks only at the days it was due (its schedule, start
/// date and cycle) over the last 60 days, and compares the next morning's recovery, HRV, resting heart rate and
/// sleep after due days it was checked off vs due days it wasn't. Days it wasn't due never count either way.
/// With too few days on either side it says so instead of showing a number.
struct StackInsightsCard: View {
    let supps: [Supplement]
    let doses: [SuppDose]
    @Environment(LabStore.self) private var store

    static let windowDays = 60
    /// Fewest due days on each side before a comparison is shown.
    static let minDays = 4

    struct Metric: Identifiable {
        let id: String
        let label: String
        let tint: Color
        /// Lower is better (resting heart rate).
        let lowerIsBetter: Bool
        let format: (Double) -> String
        let on: Double
        let off: Double
        let onCount: Int
        let offCount: Int
        var relative: Double { off == 0 ? 0 : abs(on - off) / abs(off) }
    }

    struct Row: Identifiable {
        let id: UUID
        let name: String
        let emoji: String
        let due: Int
        let taken: Int
        let metrics: [Metric]
        var biggest: Double { metrics.map(\.relative).max() ?? 0 }
    }

    private struct Series {
        let id: String
        let label: String
        let tint: Color
        let lowerIsBetter: Bool
        let format: (Double) -> String
        /// Value keyed by the day before the morning it belongs to (the day the item was due).
        let byDueDay: [String: Double]
    }

    @MainActor
    private func series() -> [Series] {
        let cal = Calendar.current
        func shift(_ byMorning: [Date: Double]) -> [String: Double] {
            var out: [String: Double] = [:]
            for (m, v) in byMorning { if let prev = cal.date(byAdding: .day, value: -1, to: m) { out[Day.key(prev)] = v } }
            return out
        }
        func days(_ list: [DayStat], _ kp: KeyPath<DayStat, Double?>) -> [Date: Double] {
            var out: [Date: Double] = [:]
            for d in list { if let v = d[keyPath: kp] { out[d.day] = v } }
            return out
        }
        let rec = Correlations.outcome(.recovery, store: store)
        let hrv = Correlations.outcome(.hrv, store: store)
        let sleep = Correlations.outcome(.sleep, store: store)
        let whoopRHR = days(store.whoopDays, \.rhr), watchRHR = days(store.watchDays, \.rhr)
        let useWhoop = whoopRHR.count > watchRHR.count
        return [
            Series(id: "recovery", label: rec.noun.capitalizedFirst, tint: Lab.whoop, lowerIsBetter: false, format: rec.format, byDueDay: shift(rec.byMorning)),
            Series(id: "hrv", label: hrv.noun, tint: Lab.watch, lowerIsBetter: false, format: hrv.format, byDueDay: shift(hrv.byMorning)),
            Series(id: "rhr", label: useWhoop ? String(localized: "WHOOP resting HR") : String(localized: "Watch resting HR"),
                   tint: Lab.bad, lowerIsBetter: true, format: { "\(Int($0.rounded())) bpm" }, byDueDay: shift(useWhoop ? whoopRHR : watchRHR)),
            Series(id: "sleep", label: sleep.noun.capitalizedFirst, tint: Lab.violet, lowerIsBetter: false, format: sleep.format, byDueDay: shift(sleep.byMorning)),
        ]
    }

    /// Rows with at least one comparison, and the names of items without enough due days yet.
    @MainActor
    private func compute() -> (rows: [Row], waiting: [String]) {
        let today = Day.key(Date())
        let from = Day.shift(today, by: -Self.windowDays)
        let to = Day.shift(today, by: -1)
        let all = series()
        var rows: [Row] = []
        var waiting: [String] = []
        let ix = StackIndex(supps: supps, doses: doses)
        for s in supps {
            let sched = ix.schedule(s)
            let taken = ix.takenDays(s)
            let due = sched.dueDays(from: from, to: to)
            let metrics: [Metric] = all.compactMap { m in
                var on: [Double] = [], off: [Double] = []
                for k in due { if let v = m.byDueDay[k] { if taken.contains(k) { on.append(v) } else { off.append(v) } } }
                guard on.count >= Self.minDays, off.count >= Self.minDays else { return nil }
                return Metric(id: m.id, label: m.label, tint: m.tint, lowerIsBetter: m.lowerIsBetter, format: m.format,
                              on: on.reduce(0, +) / Double(on.count), off: off.reduce(0, +) / Double(off.count),
                              onCount: on.count, offCount: off.count)
            }
            if metrics.isEmpty { waiting.append(s.name) }
            else { rows.append(Row(id: s.id, name: s.name, emoji: s.emoji, due: due.count, taken: due.filter(taken.contains).count, metrics: metrics)) }
        }
        return (Array(rows.sorted { $0.biggest > $1.biggest }.prefix(4)), waiting)
    }

    var body: some View {
        let c = compute()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("STACK VS RECOVERY").font(Ember.font(11, .heavy)).tracking(0.4).foregroundStyle(Lab.duel)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("due days · 60 days").font(Ember.font(11, .medium)).foregroundStyle(Lab.faint)
            }
            if c.rows.isEmpty {
                Text("Not enough data yet. This compares the mornings after due days you checked an item off with due days you didn't, so it needs at least \(Self.minDays) of each, plus WHOOP or Watch numbers for those mornings.")
                    .font(Ember.font(13, .regular)).foregroundStyle(Lab.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(c.rows) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(r.emoji) \(r.name)").font(Ember.font(15, .bold)).foregroundStyle(Lab.text)
                            Spacer()
                            Text("\(r.taken) of \(r.due) due days").font(Ember.font(12, .medium)).foregroundStyle(Lab.faint)
                                .monospacedDigit()
                        }
                        ForEach(r.metrics) { m in line(m) }
                    }
                    .padding(.vertical, 4)
                }
                if !c.waiting.isEmpty {
                    Text("Not enough data yet for \(c.waiting.prefix(4).joined(separator: ", ")).")
                        .font(Ember.font(12, .regular)).foregroundStyle(Lab.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Next morning after due days taken vs missed. Patterns, not proof: sleep, training and stress move these numbers too.")
                    .font(Ember.font(11, .regular)).foregroundStyle(Lab.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Ember.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ember.line))
    }

    private func line(_ m: Metric) -> some View {
        let diff = m.on - m.off
        let better = m.lowerIsBetter ? diff < 0 : diff > 0
        let small = m.relative < 0.02
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Circle().fill(m.tint).frame(width: 7, height: 7)
                Text(m.label).font(Ember.font(12, .medium)).foregroundStyle(Lab.dim)
                Spacer()
                values(m)
                arrow(small: small, up: diff > 0, better: better)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(m.label).font(Ember.font(12, .medium)).foregroundStyle(Lab.dim)
                HStack(spacing: 8) { values(m); arrow(small: small, up: diff > 0, better: better) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(m.label): \(m.format(m.on)) after \(m.onCount) due days taken, vs \(m.format(m.off)) after \(m.offCount) due days missed")
    }

    private func values(_ m: Metric) -> some View {
        HStack(spacing: 6) {
            Text("\(m.format(m.on)) taken").font(Ember.font(12, .semibold)).foregroundStyle(Lab.text).monospacedDigit()
            Text("vs \(m.format(m.off)) missed").font(Ember.font(12, .regular)).foregroundStyle(Lab.faint).monospacedDigit()
        }
    }

    private func arrow(small: Bool, up: Bool, better: Bool) -> some View {
        Image(systemName: small ? "equal" : (up ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill"))
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(small ? Lab.dim : (better ? Lab.good : Lab.bad))
            .frame(width: 14)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
