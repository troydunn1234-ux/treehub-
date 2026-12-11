// Today, simplified: one readiness hero for all three trackers, then one clean table where every stat shows
// whichever of Apple Watch, WHOOP and Oura actually have it. Nothing is shown as "missing" — a source
// without that stat is simply left out of the row, and a stat no source has is hidden.

import SwiftUI

/// The three trackers, for display only (stored data keeps its own Watch / WHOOP split).
enum Tracker: String, CaseIterable, Identifiable {
    case watch, whoop, oura
    var id: String { rawValue }
    var name: String {
        switch self {
        case .watch: "Watch"
        case .whoop: "WHOOP"
        case .oura: "Oura"
        }
    }
    var color: Color {
        switch self {
        case .watch: Lab.watch
        case .whoop: Lab.whoop
        case .oura: Lab.oura
        }
    }
}

/// A value for the table, optionally tagged with how old it is ("3D AGO") when it isn't from today or last night.
protocol TrioInput { var trioValue: Double { get }; var trioAge: String? { get } }
extension Double: TrioInput { var trioValue: Double { self }; var trioAge: String? { nil } }
struct Tagged: TrioInput {
    let trioValue: Double; let trioAge: String?
    /// Temperature deviation in the user's unit (°F or °C), keeping the age.
    var inTempUnit: Tagged { Tagged(trioValue: Units.tempDelta(trioValue).0 ?? trioValue, trioAge: trioAge) }
}

/// One stat's values from each tracker (nil = that tracker doesn't have it).
struct Trio {
    var watch: Double?
    var whoop: Double?
    var oura: Double?
    /// Trackers whose value is older than yesterday, with a short age label.
    var ages: [Tracker: String] = [:]

    init(watch: (any TrioInput)? = nil, whoop: (any TrioInput)? = nil, oura: (any TrioInput)? = nil) {
        self.watch = watch?.trioValue; self.whoop = whoop?.trioValue; self.oura = oura?.trioValue
        if let a = watch?.trioAge { ages[.watch] = a }
        if let a = whoop?.trioAge { ages[.whoop] = a }
        if let a = oura?.trioAge { ages[.oura] = a }
    }
    func age(_ t: Tracker) -> String? { ages[t] }
    func value(_ t: Tracker) -> Double? {
        switch t {
        case .watch: watch
        case .whoop: whoop
        case .oura: oura
        }
    }
    var present: [Tracker] { Tracker.allCases.filter { value($0) != nil } }
    var mean: Double? {
        let fresh = present.filter { ages[$0] == nil }
        return Stats.mean((fresh.isEmpty ? present : fresh).compactMap(value))
    }
}

// MARK: - Readiness hero

struct ReadyHero: View {
    let scores: Trio
    /// Shown as a "+" WHOOP ring when there's no WHOOP recovery: opens Log WHOOP.
    var onAddWhoop: (() -> Void)? = nil
    @State private var oura = OuraStore.shared
    /// nil = the average of every tracker that scored you.
    @State private var pick: Tracker?
    @State private var shown: Double = 0
    @State private var taps = 0

    private var current: Double? { pick.flatMap(scores.value) ?? scores.mean }

    var body: some View {
        VStack(spacing: 18) {
            rings
            gauge
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .background(scene)
        .clipShape(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous).stroke(Color.white.opacity(0.12)))
        .sensoryFeedback(.selection, trigger: taps)
        .onAppear { sweep() }
        .onChange(of: pick) { _, _ in sweep() }
        .onChange(of: current) { _, _ in sweep() }
    }

    private var rings: some View {
        HStack(spacing: 10) {
            ForEach(Tracker.allCases) { t in
                if scores.value(t) == nil {
                    missingRing(t)
                } else {
                Button {
                    taps += 1
                    withAnimation(.snappy) { pick = pick == t ? nil : t }
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                                .opacity(pick == t ? 1 : 0.65)
                            Circle().trim(from: 0, to: (scores.value(t) ?? 0) / 100)
                                .stroke(t.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .padding(3)
                            Text(String(Int((scores.value(t) ?? 0).rounded())))
                                .font(Lab.number(20, .semibold)).foregroundStyle(.white)
                        }
                        .frame(width: 66, height: 66)
                        Text(scores.age(t).map { "\(t.name) · \($0.lowercased())" } ?? t.name)
                            .font(.caption.weight(pick == t ? .bold : .regular))
                            .foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(t.name) \(Int((scores.value(t) ?? 0).rounded()))")
                }
            }
        }
        .frame(maxWidth: 340)
    }

    /// A tracker with no score yet: WHOOP gets a "+" to log it by hand; the others show a quiet dash.
    @ViewBuilder private func missingRing(_ t: Tracker) -> some View {
        let canAdd = t == .whoop && onAddWhoop != nil
        let ring = VStack(spacing: 6) {
            ZStack {
                Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).opacity(0.5)
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])).foregroundStyle(t.color.opacity(0.7))
                Image(systemName: canAdd ? "plus" : "minus")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.white.opacity(canAdd ? 0.9 : 0.4))
            }
            .frame(width: 66, height: 66)
            Text(canAdd ? "\(t.name) · log" : t.name)
                .font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        if canAdd {
            Button { onAddWhoop?() } label: { ring }
                .buttonStyle(.plain)
                .accessibilityLabel("Log today's WHOOP recovery")
        } else {
            ring.accessibilityLabel("\(t.name): no score yet")
        }
    }

    private var gauge: some View {
        let frac = min(max((current ?? 0) / 100, 0), 1)
        return ZStack {
            HeroArc(progress: 1).stroke(.white.opacity(0.16), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            HeroArc(progress: frac * min(shown / max(current ?? 1, 1), 1))
                .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .shadow(color: .white.opacity(0.5), radius: 8)
            VStack(spacing: 4) {
                Text(current == nil ? "–" : String(Int(shown.rounded())))
                    .font(.system(size: 76, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: shown))
                Text(label.uppercased())
                    .font(.system(size: 12, weight: .semibold)).tracking(2.5)
                    .foregroundStyle(.white.opacity(0.85))
                Text(word)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.top, 2)
            }
            .padding(.top, 44)
        }
        .frame(height: 230)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    private var label: String {
        if let pick { return pick == .whoop ? "WHOOP recovery" : "\(pick.name) readiness" }
        let n = scores.present.count
        return n > 1 ? "Readiness · \(n) trackers" : "Readiness"
    }

    private var word: String {
        guard let v = current else { return "Waiting for tonight's data" }
        return v >= 85 ? "Optimal" : v >= 70 ? "Good" : v >= 55 ? "Fair" : "Take it easy"
    }

    /// Clear on good days, misty on low ones.
    private var scene: some View {
        NatureScene(clarity: (scores.mean ?? 75) / 100, cornerSky: true, horizon: 0.5)
            .overlay(LinearGradient(stops: [
                .init(color: .black.opacity(0.25), location: 0),
                .init(color: .clear, location: 0.3),
                .init(color: .black.opacity(0.15), location: 0.6),
                .init(color: .black.opacity(0.55), location: 1),
            ], startPoint: .top, endPoint: .bottom))
    }

    private func sweep() {
        shown = 0
        withAnimation(.easeOut(duration: 1.1)) { shown = current ?? 0 }
    }
}

/// A 200° arc opening downward.
private struct HeroArc: Shape {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let start = Angle.degrees(170), sweep = 200.0
        // The 200° arc dips sin(10°)·r below its centre; size it so the whole arc stays inside the frame.
        let dip = sin(10 * Double.pi / 180)
        let r = min(rect.width / 2 - 10, (rect.height - 12) / (1 + dip))
        let c = CGPoint(x: rect.midX, y: rect.minY + 6 + r)
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: start,
                 endAngle: .degrees(start.degrees + sweep * max(0, min(progress, 1))), clockwise: false)
        return p
    }
}

// MARK: - Stats table

struct TrioRow: Identifiable {
    let id: String
    let title: String
    let unit: String
    let symbol: String
    let values: Trio
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var note: String? = nil
    var metric: MetricKey? = nil
}

struct TrioTable: View {
    let rows: [TrioRow]
    var onOpen: (MetricKey) -> Void = { _ in }

    var body: some View {
        let shown = rows.filter { !$0.values.present.isEmpty }
        LabPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Your stats").font(.system(.title3, design: .serif)).foregroundStyle(Lab.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    HStack(spacing: 10) {
                        ForEach(Tracker.allCases) { t in
                            HStack(spacing: 4) {
                                Circle().fill(t.color).frame(width: 6, height: 6)
                                Text(t.name).font(.caption2.weight(.semibold)).foregroundStyle(Lab.dim)
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
                if shown.isEmpty {
                    Text("Your stats appear here once a tracker syncs.")
                        .font(.subheadline).foregroundStyle(Lab.dim).padding(.vertical, 12)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Divider().overlay(Lab.line) }
                    Button {
                        if let m = row.metric {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onOpen(m)
                        }
                    } label: { rowView(row) }
                    .buttonStyle(.plain)
                    .allowsHitTesting(row.metric != nil)
                }
            }
        }
    }

    private func rowView(_ row: TrioRow) -> some View {
        ViewThatFits(in: .horizontal) {
            inlineRow(row)
            stackedRow(row)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Narrow screens or long numbers: title on top, the trackers' numbers in a full-width line underneath.
    private func stackedRow(_ row: TrioRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                icon(row)
                titleBlock(row)
                Spacer(minLength: 0)
                if row.metric != nil {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Lab.faint)
                }
            }
            HStack(spacing: 0) {
                ForEach(row.values.present) { t in
                    valueCell(row, t).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, 46)
        }
    }

    private func icon(_ row: TrioRow) -> some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.03)],
                                         startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            Image(systemName: row.symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Lab.text, Lab.dim], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 34, height: 34)
    }

    private func titleBlock(_ row: TrioRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L(row.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Lab.text)
            Text(row.note ?? row.unit).font(.caption2).foregroundStyle(Lab.faint).lineLimit(1)
            if row.values.present.count > 1 { AgreementStrip(values: row.values).padding(.top, 3) }
        }
    }

    private func valueCell(_ row: TrioRow, _ t: Tracker) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.format(row.values.value(t) ?? 0))
                .font(Lab.number(19, .semibold)).foregroundStyle(t.color)
                .opacity(row.values.age(t) == nil ? 1 : 0.55)
                .lineLimit(1).fixedSize()
            Text(row.values.age(t).map { "\(t.name.uppercased()) · \($0)" } ?? t.name.uppercased())
                .font(.system(size: 9, weight: .bold)).tracking(1)
                .foregroundStyle(Lab.faint).lineLimit(1).fixedSize()
        }
    }

    /// Everything on one line (only used when it fits without squeezing).
    private func inlineRow(_ row: TrioRow) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.03)],
                                             startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                Image(systemName: row.symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [Lab.text, Lab.dim], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(L(row.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Lab.text)
                Text(row.note ?? row.unit).font(.caption2).foregroundStyle(Lab.faint).lineLimit(1)
                if row.values.present.count > 1 { AgreementStrip(values: row.values).padding(.top, 3) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 14) {
                ForEach(row.values.present) { t in
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(row.format(row.values.value(t) ?? 0))
                            .font(Lab.number(19, .semibold)).foregroundStyle(t.color)
                            .opacity(row.values.age(t) == nil ? 1 : 0.55)
                            .lineLimit(1)
                            .fixedSize()
                        Text(row.values.age(t).map { "\(t.name.uppercased()) · \($0)" } ?? t.name.uppercased())
                            .font(.system(size: 9, weight: .bold)).tracking(1)
                            .foregroundStyle(Lab.faint).lineLimit(1).fixedSize()
                    }
                    .frame(minWidth: 44, alignment: .trailing)
                }
            }
            if row.metric != nil {
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Lab.faint)
            }
        }
    }
}

extension TrioRow {
    static func hours(_ h: Double) -> String {
        let m = Int((h * 60).rounded())
        return "\(m / 60)h \(m % 60)m"
    }
    /// Short form for tight columns: 6h58.
    static func hoursShort(_ h: Double) -> String {
        let m = Int((h * 60).rounded())
        return String(format: "%dh%02d", m / 60, m % 60)
    }
}

// MARK: - Screen hero (Sleep, Heart, Moves)

/// A big headline number over the landscape (the average of every tracker that has it), with each
/// tracker's own value underneath. `hour` pins the scene's time of day (e.g. night for Sleep).
struct StatHero: View {
    let label: String
    let values: Trio
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var unit: String = ""
    var caption: String? = nil
    var hour: Double? = nil
    var clarity: Double = 0.8

    @ViewBuilder private var chips: some View {
        ForEach(values.present) { t in
            HStack(spacing: 6) {
                Circle().fill(t.color).frame(width: 7, height: 7)
                Text(t.name).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                Text(format(values.value(t) ?? 0)).font(Lab.number(15, .semibold)).foregroundStyle(.white)
                if let a = values.age(t) {
                    Text(a).font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(label.uppercased())
                .font(.system(size: 12, weight: .semibold)).tracking(2.5)
                .foregroundStyle(.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(values.mean.map(format) ?? "–")
                    .font(.system(size: 64, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit).font(.system(.title3, design: .serif)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            if let caption {
                Text(caption).font(.system(.subheadline, design: .serif)).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            if values.present.count > 1 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips }
                    VStack(spacing: 6) { chips }
                }
            }
        }
        .padding(.vertical, 26)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 230)
        .background(
            NatureScene(clarity: clarity, hourOverride: hour, cornerSky: true, horizon: 0.46)
                .overlay(LinearGradient(stops: [
                    .init(color: .black.opacity(0.10), location: 0),
                    .init(color: .clear, location: 0.4),
                    .init(color: .black.opacity(0.35), location: 1),
                ], startPoint: .top, endPoint: .bottom))
        )
        .clipShape(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous).stroke(Color.white.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

/// A thin track with a dot per tracker, scaled to the spread between them: dots close together mean the
/// trackers agree. The label says how far apart the highest and lowest are.
struct AgreementStrip: View {
    let values: Trio

    var body: some View {
        let vals = values.present.compactMap { t in values.value(t).map { (t, $0) } }
        let lo = vals.map(\.1).min() ?? 0, hi = vals.map(\.1).max() ?? 0
        let mid = (lo + hi) / 2
        // Pad the scale so a tight spread sits close together and a wide one spreads out.
        let span = max(hi - lo, abs(mid) * 0.12, 0.5)
        let gapPct = mid == 0 ? 0 : (hi - lo) / abs(mid) * 100
        HStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 3)
                    ForEach(vals.map { $0.0 }) { t in
                        let v = values.value(t) ?? mid
                        let x = ((v - (mid - span)) / (2 * span)) * g.size.width
                        Circle().fill(t.color).frame(width: 7, height: 7)
                            .shadow(color: t.color.opacity(0.6), radius: 3)
                            .offset(x: min(max(x - 3.5, 0), g.size.width - 7))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: 70, height: 8)
            Text(gapPct < 5 ? "Agree" : gapPct < 15 ? "Close" : "Apart")
                .font(.system(size: 9, weight: .bold)).tracking(1)
                .foregroundStyle(gapPct < 5 ? Lab.good : gapPct < 15 ? Lab.dim : Lab.warn)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Newest value per tracker, up to a week old

enum TrioAge {
    /// nil when current; otherwise "YESTERDAY" or "3D AGO". Overnight stats (sleep, HRV, resting HR) count
    /// last night as current; daily totals (steps, calories) only count today.
    static func label(_ day: Date, daily: Bool = false) -> String? {
        let n = Calendar.current.dateComponents([.day], from: day.dayStart, to: Date().dayStart).day ?? 0
        if n <= 0 || (n == 1 && !daily) { return nil }
        return n == 1 ? String(localized: "YESTERDAY") : String(localized: "\(n)D AGO")
    }
}

extension LabStore {
    /// Today's / last night's value when there is one; otherwise the newest value from the past 7 days,
    /// tagged with its age, so a tracker that synced a few days ago still shows instead of leaving a gap.
    /// `daily`: a day's running total (steps, calories…), where only today's number is today's.
    func tagged(_ s: Source, _ kp: KeyPath<DayStat, Double?>, recent key: String? = nil, manual field: ManualField? = nil,
                daily: Bool = false) -> Tagged? {
        if !daily, let r = reading(s, kp, recent: key, manual: field) { return Tagged(trioValue: r.value, trioAge: nil) }
        let cut = Date().dayStart.adding(days: -7)
        guard let d = days(s).last(where: { $0[keyPath: kp] != nil }), d.day >= cut, let v = d[keyPath: kp] else { return nil }
        return Tagged(trioValue: v, trioAge: TrioAge.label(d.day, daily: daily))
    }
}

extension OuraStore {
    /// Same rule for Oura: newest value from the past 7 days, aged when older than yesterday.
    func tagged(_ kp: KeyPath<Day, Double?>, daily: Bool = false) -> Tagged? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        guard let d = days.last(where: { $0[keyPath: kp] != nil }), let v = d[keyPath: kp],
              let date = f.date(from: d.day), date >= Date().dayStart.adding(days: -7) else { return nil }
        return Tagged(trioValue: v, trioAge: TrioAge.label(date, daily: daily))
    }
}
