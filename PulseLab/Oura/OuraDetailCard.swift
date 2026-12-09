// On a stat's detail screen: Oura's own numbers for that stat over the last 14 days, so every detail
// covers all three trackers. Hidden when Oura isn't connected or doesn't measure that stat.

import SwiftUI
import Charts

struct OuraDetailCard: View {
    let statID: String
    @State private var oura = OuraStore.shared

    private struct Point: Identifiable { let id: Date; let value: Double }

    var body: some View {
        if oura.connected, let kp = OuraStore.keyPath(forStat: statID) {
            let pts = points(kp)
            if let last = pts.last {
                LabPanel(tint: Lab.oura) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 6) {
                                Circle().fill(Lab.oura).frame(width: 7, height: 7)
                                Text("Oura").font(.subheadline.weight(.bold)).foregroundStyle(Lab.text)
                            }
                            Spacer()
                            Text("Last 14 days").font(.caption).foregroundStyle(Lab.faint)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(format(last.value)).font(Lab.number(34, .semibold)).foregroundStyle(Lab.oura)
                            Text(last.id.formatted(.dateTime.weekday(.wide))).font(.caption).foregroundStyle(Lab.dim)
                        }
                        if pts.count > 1 {
                            Chart(pts) { p in
                                LineMark(x: .value("Day", p.id), y: .value("Value", p.value))
                                    .foregroundStyle(Lab.oura)
                                    .interpolationMethod(.catmullRom)
                                PointMark(x: .value("Day", p.id), y: .value("Value", p.value))
                                    .foregroundStyle(Lab.oura).symbolSize(18)
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                                AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                            .frame(height: 120)
                        }
                        if let avg = Stats.mean(pts.map(\.value)) {
                            Text("14-day average \(format(avg))").font(.caption).foregroundStyle(Lab.faint)
                        }
                    }
                }
            }
        }
    }

    private func points(_ kp: KeyPath<OuraStore.Day, Double?>) -> [Point] {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return oura.days.compactMap { d in
            guard let v = d[keyPath: kp], let date = f.date(from: d.day) else { return nil }
            let shown = statID == "tempDev" ? (Units.tempDelta(v).0 ?? v) : v
            return Point(id: date, value: shown)
        }
    }

    private func format(_ v: Double) -> String {
        switch statID {
        case "asleep": TrioRow.hours(v)
        case "resp": String(format: "%.1f", v)
        case "tempDev": String(format: "%+.1f", v) + (Units.fahrenheit ? "°F" : "°C")
        case "spo2": String(format: "%.0f%%", v)
        case "steps", "activeKcal", "totalKcal": v.formatted(.number.precision(.fractionLength(0)))
        default: String(Int(v.rounded()))
        }
    }
}
