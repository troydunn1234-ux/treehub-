// Today's Oura hero, in the spirit of the Oura app: a row of score rings (Readiness, Sleep, HRV, Resting HR)
// over a dusk-sky gradient, and a big arc gauge for the selected score that sweeps and counts up when it
// appears. Tap a ring to switch the gauge. A 7-day strip sits underneath. Hidden until Oura is connected.

import SwiftUI

struct OuraHero: View {
    @State private var oura = OuraStore.shared
    @State private var pick: Metric = .readiness
    @State private var shown: Double = 0
    @State private var taps = 0

    enum Metric: String, CaseIterable, Identifiable {
        case readiness, sleep, hrv, rhr
        var id: String { rawValue }
        var title: String {
            switch self {
            case .readiness: "Readiness"
            case .sleep: "Sleep"
            case .hrv: "HRV"
            case .rhr: "Resting HR"
            }
        }
        var symbol: String {
            switch self {
            case .readiness: "crown.fill"
            case .sleep: "moon.fill"
            case .hrv: "waveform.path.ecg"
            case .rhr: "heart"
            }
        }
        var unit: String {
            switch self {
            case .readiness, .sleep: ""
            case .hrv: "ms"
            case .rhr: "bpm"
            }
        }
        /// Scale for the gauge: scores are 0–100; HRV and resting HR use a fixed everyday range.
        var range: ClosedRange<Double> {
            switch self {
            case .readiness, .sleep: 0...100
            case .hrv: 0...150
            case .rhr: 30...100
            }
        }
        func value(_ d: OuraStore.Day) -> Double? {
            switch self {
            case .readiness: d.readiness
            case .sleep: d.sleep
            case .hrv: d.hrv
            case .rhr: d.restingHR
            }
        }
    }

    var body: some View {
        if oura.connected {
            VStack(spacing: 18) {
                header
                rings
                gauge
                week
            }
            .padding(.vertical, 18)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .background(sky)
            .clipShape(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Lab.radius, style: .continuous).stroke(Color.white.opacity(0.10)))
            .sensoryFeedback(.selection, trigger: taps)
            .onAppear { sweep() }
            .onChange(of: pick) { _, _ in sweep() }
            .onChange(of: oura.latest) { _, _ in sweep() }
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack {
            Text("ŌURA").font(.system(size: 13, weight: .semibold)).tracking(3).foregroundStyle(.white.opacity(0.85))
            Spacer()
            if oura.loading {
                Text("Updating…").font(.footnote).foregroundStyle(.white.opacity(0.7))
            } else if let t = oura.lastSync {
                Text("Updated \(t.formatted(.relative(presentation: .named)))")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private var rings: some View {
        HStack(spacing: 8) {
            ForEach(Metric.allCases) { m in
                Button {
                    taps += 1
                    withAnimation(.snappy) { pick = m }
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).opacity(pick == m ? 1 : 0.6)
                            Circle().fill(.white.opacity(pick == m ? 0.10 : 0.0))
                            Circle().stroke(.white.opacity(pick == m ? 0.55 : 0.12), lineWidth: 1)
                            VStack(spacing: 2) {
                                Image(systemName: m.symbol).font(.system(size: 11, weight: .semibold))
                                Text(text(m)).font(Lab.number(19, .semibold))
                            }
                            .foregroundStyle(.white)
                        }
                        .frame(width: 66, height: 66)
                        Text(m.title).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(m.title) \(text(m)) \(m.unit)")
            }
        }
    }

    private var gauge: some View {
        let current = oura.latest.flatMap(pick.value)
        let r = pick.range
        let frac = current.map { min(max(($0 - r.lowerBound) / (r.upperBound - r.lowerBound), 0), 1) } ?? 0
        return ZStack {
            Arc(progress: 1).stroke(.white.opacity(0.14), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Arc(progress: frac * min(shown / max(current ?? 1, 1), 1))
                .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .shadow(color: .white.opacity(0.5), radius: 8)
            VStack(spacing: 4) {
                Text(current == nil ? "–" : String(Int(shown.rounded())))
                    .font(.system(size: 72, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: shown))
                Text((pick.unit.isEmpty ? pick.title : "\(pick.title) · \(pick.unit)").uppercased())
                    .font(.system(size: 13, weight: .semibold)).tracking(2.5)
                    .foregroundStyle(.white.opacity(0.85))
                Text(caption(current))
                    .font(.system(.title3, design: .serif)).foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(.top, 40)
        }
        .frame(height: 230)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    private var week: some View {
        let last = Array(oura.days.suffix(7))
        let vals = last.map { pick.value($0) }
        let hi = vals.compactMap { $0 }.max() ?? 1
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(last.enumerated()), id: \.offset) { i, d in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(.white.opacity(i == last.count - 1 ? 0.9 : 0.35))
                        .frame(width: 8, height: max(6, 44 * ((vals[i] ?? 0) / max(hi, 1))))
                    Text(weekday(d.day)).font(.caption2).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 64)
        .opacity(last.isEmpty ? 0 : 1)
    }

    /// The live landscape: clearer on high-readiness days, mistier on low ones.
    private var sky: some View {
        NatureScene(clarity: (oura.latest?.readiness ?? 75) / 100)
            .overlay(LinearGradient(stops: [
                .init(color: .black.opacity(0.25), location: 0),
                .init(color: .clear, location: 0.3),
                .init(color: .black.opacity(0.15), location: 0.6),
                .init(color: .black.opacity(0.55), location: 1),
            ], startPoint: .top, endPoint: .bottom))
    }

    // MARK: helpers

    private func sweep() {
        shown = 0
        let target = oura.latest.flatMap(pick.value) ?? 0
        withAnimation(.easeOut(duration: 1.1)) { shown = target }
    }

    private func text(_ m: Metric) -> String {
        guard let v = oura.latest.flatMap(m.value) else { return "–" }
        return String(Int(v.rounded()))
    }

    private func caption(_ v: Double?) -> String {
        guard let v else { return oura.error ?? "No Oura data yet. Wear the ring tonight and it'll fill in." }
        let suffix = oura.isToday ? "" : " (latest night)"
        switch pick {
        case .readiness, .sleep:
            let word = v >= 85 ? "Optimal" : v >= 70 ? "Good" : "Pay attention"
            return word + suffix
        case .hrv: return "Average overnight HRV" + suffix
        case .rhr: return "Lowest overnight heart rate" + suffix
        }
    }

    private func weekday(_ key: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key) else { return "" }
        return d.formatted(.dateTime.weekday(.narrow))
    }
}

/// A 200° arc opening downward, like the Oura gauge.
private struct Arc: Shape {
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
