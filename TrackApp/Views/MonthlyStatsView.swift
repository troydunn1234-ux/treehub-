import SwiftUI
import SwiftData

/// Month-by-month driving stats: distance, drive time, drives, average speed and the longest drive per month.
/// Opened from Stats ("Month by month"); lifetime totals and the weekly chart live on Stats and All time.
@MainActor
struct MonthlyStatsView: View {
    @Query(sort: \Activity.start, order: .reverse) private var activities: [Activity]
    /// Re-renders when the unit setting changes.
    @AppStorage("useMetric") private var useMetric = false
    @ObservedObject private var unlock = Unlock.shared

    private struct MonthStat: Identifiable {
        let month: Date
        let distance: Double
        let seconds: Double
        let drives: Int
        let avgSpeed: Double
        let longest: Activity?
        var id: Date { month }
    }

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f
    }()

    // MARK: Data

    private var drives: [Activity] { activities.filter { $0.kind == .drive } }

    private var months: [MonthStat] {
        let cal = Calendar.current
        let dict: [Date: [Activity]] = Dictionary(grouping: drives) { (a: Activity) -> Date in
            cal.dateInterval(of: .month, for: a.start)?.start ?? cal.startOfDay(for: a.start)
        }
        let keys: [Date] = dict.keys.sorted(by: >)
        return keys.map { (key: Date) -> MonthStat in
            let items: [Activity] = dict[key] ?? []
            let distance: Double = items.reduce(0.0) { $0 + $1.distanceM }
            let seconds: Double = items.reduce(0.0) { $0 + $1.elapsedSec }
            let moving: Double = items.reduce(0.0) { $0 + ($1.movingSec > 0 ? $1.movingSec : $1.elapsedSec) }
            let avg: Double = moving > 0 ? distance / moving : 0
            let longest: Activity? = items.max { $0.distanceM < $1.distanceM }
            return MonthStat(month: key, distance: distance, seconds: seconds, drives: items.count, avgSpeed: avg, longest: longest)
        }
    }

    private static func hours(_ seconds: Double) -> String {
        let h = seconds / 3600
        if h < 1 { return "\(Int((seconds / 60).rounded())) min" }
        return h < 10 ? String(format: "%.1f h", h) : "\(Int(h.rounded())) h"
    }

    // MARK: Body

    var body: some View {
        if unlock.isPro {
            stats
        } else {
            ScrollView {
                RoamrProLock(symbol: "calendar", title: "Month by month is Pro",
                             message: "Distance, drive time, average speed and your longest drive, month by month.",
                             context: "Monthly recap")
                    .padding(.top, 60)
            }
            .forestScreen()
            .navigationTitle("By month")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        }
    }

    private var stats: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                header
                if drives.isEmpty {
                    emptyState
                } else {
                    ForEach(months) { (m: MonthStat) in
                        monthCard(m).cardAppear()
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
            .padding(.top, 8)
            .padding(.bottom, 130)
        }
        .scrollIndicators(.hidden)
        .forestScreen()
        .navigationTitle("By month")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Driving by month")
                .font(Theme.title(30))
                .foregroundStyle(.white)
            Text(drives.isEmpty ? "Your drives, month by month"
                 : "\(months.count) \(months.count == 1 ? "month" : "months") with drives")
                .font(Theme.rounded(14, .semibold))
                .foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Month cards

    private func monthCard(_ m: MonthStat) -> some View {
        GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.monthFormatter.string(from: m.month))
                        .font(Theme.rounded(17, .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(Format.distance(m.distance))
                        .font(Theme.rounded(17, .heavy))
                        .monospacedDigit()
                        .foregroundStyle(Theme.glow)
                }
                HStack(spacing: 0) {
                    miniStat(value: Self.hours(m.seconds), label: "Drive time", symbol: "clock.fill", tint: Theme.sky)
                    divider
                    miniStat(value: "\(m.drives)", label: m.drives == 1 ? "Drive" : "Drives", symbol: "car.fill", tint: Theme.leaf)
                    divider
                    miniStat(value: m.avgSpeed > 0 ? Format.speed(m.avgSpeed) : "—", label: "Avg speed", symbol: "speedometer", tint: Theme.gold)
                }
                if let longest = m.longest {
                    NavigationLink(value: longest.id) {
                        HStack(spacing: 10) {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.gold)
                            Text("Longest: \(Format.distance(longest.distanceM)) · \(Format.day(longest.start))")
                                .font(Theme.rounded(13, .semibold))
                                .foregroundStyle(Theme.textDim)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.textDim)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 1, height: 34)
            .padding(.horizontal, 6)
    }

    private func miniStat(value: String, label: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1)
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(1)
            }
            Text(value)
                .font(Theme.rounded(17, .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        GlassCard(padding: 28) {
            VStack(spacing: 12) {
                Image(systemName: "car.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(Theme.leafGradient)
                    .frame(width: 76, height: 76)
                    .background(Theme.glow.opacity(0.12), in: Circle())
                Text("No drives yet")
                    .font(Theme.rounded(18, .bold))
                    .foregroundStyle(.white)
                Text("Start a drive from the Track tab to see monthly totals here.")
                    .font(Theme.rounded(13, .medium))
                    .foregroundStyle(Theme.textDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    NotificationCenter.default.post(name: RoamrTabs.openTrack, object: nil)
                } label: {
                    Label("Start a drive", systemImage: "car.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 12)
    }
}
