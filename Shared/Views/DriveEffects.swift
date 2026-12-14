import SwiftUI
import MapKit

/// Speedometer + speed-limit sign shown while driving.
struct DriveHUD: View {
    let speed: Double                      // m/s
    let limit: SpeedLimitService.Limit?
    let over: Bool

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: Int { Int((max(0, speed) * (Units.metric ? 3.6 : 2.236936)).rounded()) }
    private var unit: String { Units.metric ? "KM/H" : "MPH" }
    private var limitShown: Int? { limit.map { Int(($0.mps * (Units.metric ? 3.6 : 2.236936)).rounded()) } }
    private var fill: Double {
        guard let l = limit, l.mps > 0 else { return min(1, max(0, speed) / 40) }
        return min(1.25, max(0, speed) / l.mps) / 1.25
    }
    private var tint: Color {
        guard let l = limit else { return Theme.glow }
        return SpeedBand.of(speed: speed, limit: l.mps).color
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(.black.opacity(0.72))
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(135))
                #if TRACK_APP
                TachTicks()
                #endif
                Circle().trim(from: 0, to: 0.75 * fill)
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: tint.opacity(0.9), radius: 6)
                    .animation(.easeOut(duration: 0.5), value: fill)
                VStack(spacing: -2) {
                    Text("\(shown)")
                        #if TRACK_APP
                        .font(.system(size: 34, weight: .black).width(.condensed).italic())
                        #else
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        #endif
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(shown)))
                        .animation(.snappy, value: shown)
                    Text(unit).font(.system(size: 8, weight: .heavy, design: .rounded)).tracking(1).opacity(0.7)
                }
                .foregroundStyle(over ? Color(red: 1, green: 0.35, blue: 0.4) : .white)
            }
            .frame(width: 92, height: 92)
            .overlay(Circle().stroke(over ? Color.red : .clear, lineWidth: 3).scaleEffect(pulse ? 1.18 : 1).opacity(pulse ? 0 : 0.9))
            .onChange(of: over) { _, isOver in
                pulse = false
                // Reduce Motion: the red ring stays still instead of pulsing.
                if isOver && !reduceMotion { withAnimation(.easeOut(duration: 0.9).repeatForever(autoreverses: false)) { pulse = true } }
            }

            if let limitShown {
                VStack(spacing: 0) {
                    Text("SPEED").font(.system(size: 7, weight: .heavy))
                    Text("LIMIT").font(.system(size: 7, weight: .heavy))
                    Text("\(limitShown)").font(.system(size: 24, weight: .black)).monospacedDigit()
                    if limit?.estimated == true {
                        Text("EST.").font(.system(size: 6, weight: .heavy)).opacity(0.6)
                    }
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(minWidth: 52)
                .background(.white, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.black, lineWidth: 1.5).padding(3))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Speed limit \(limitShown)\(limit?.estimated == true ? ", estimated" : "")")
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: limitShown)
    }
}

/// Marker for a stretch where you were well over the limit.
struct OverZoneBadge: View {
    let overMph: Double
    var body: some View {
        let shown = Units.metric ? Int((overMph * 1.609344).rounded()) : Int(overMph.rounded())
        HStack(spacing: 3) {
            Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 10, weight: .bold))
            Text("+\(shown)").font(.system(size: 12, weight: .black, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(SpeedBand.of(speed: overMph * 0.44704 + 20, limit: 20).color, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1.5))
        .shadow(color: .red.opacity(0.6), radius: 6)
    }
}

/// Speed streaks at the screen edges that grow with speed, plus a red edge glow when over the limit.
struct SpeedFX: View {
    let speed: Double        // m/s
    let overLimit: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Streak { var x: Double; var y: Double; var len: Double; var phase: Double }
    @State private var streaks: [Streak] = (0..<26).map { _ in
        Streak(x: .random(in: 0...1), y: .random(in: 0...1), len: .random(in: 0.06...0.16), phase: .random(in: 0...1))
    }

    var body: some View {
        let intensity = min(1, max(0, (speed - 13) / 22))   // starts ~30 mph, full by ~78 mph
        ZStack {
            // Reduce Motion: no flying streaks (the over-the-limit glow below still shows).
            if intensity > 0.01 && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    Canvas { ctx, size in
                        let cx = size.width / 2, cy = size.height * 0.55
                        for s in streaks {
                            // Streaks fly outward from the center, only drawn near the edges.
                            let p = (s.phase + t * (0.35 + intensity * 0.9)).truncatingRemainder(dividingBy: 1)
                            let ang = s.x * .pi * 2
                            let r0 = 0.55 + p * 0.6
                            let r1 = r0 + s.len * (0.6 + intensity)
                            let rx = size.width * 0.75, ry = size.height * 0.6
                            var path = Path()
                            path.move(to: CGPoint(x: cx + cos(ang) * rx * r0, y: cy + sin(ang) * ry * r0))
                            path.addLine(to: CGPoint(x: cx + cos(ang) * rx * r1, y: cy + sin(ang) * ry * r1))
                            ctx.stroke(path, with: .color(.white.opacity(0.10 + 0.25 * intensity * (1 - p))),
                                       style: StrokeStyle(lineWidth: 1.5 + s.y * 1.5, lineCap: .round))
                        }
                    }
                }
                .transition(.opacity)
            }
            if overLimit {
                RadialGradient(colors: [.clear, .clear, Color.red.opacity(0.32)], center: .center, startRadius: 120, endRadius: 520)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: overLimit)
        .animation(.easeInOut(duration: 0.6), value: intensity > 0.01)
    }
}

// MARK: - Tap the route to see your speed


enum RouteProbe {
    /// The route point nearest a tap, if the tap is within ~44 pt of the line.
    @MainActor
    static func nearest(_ pts: [RoutePoint], tap: CGPoint, proxy: MapProxy) -> RoutePoint? {
        var best: (d: CGFloat, p: RoutePoint)?
        for p in pts {
            guard let s = proxy.convert(p.coordinate, to: .local) else { continue }
            let d = hypot(s.x - tap.x, s.y - tap.y)
            if best == nil || d < best!.d { best = (d, p) }
        }
        guard let b = best, b.d < 44 else { return nil }
        return b.p
    }
}

/// Small glass card above a point on the route: speed, limit, time.
struct SpeedCallout: View {
    let point: RoutePoint
    var body: some View {
        let toUnit = Units.metric ? 3.6 : 2.236936
        let speed = max(0, point.speed) * toUnit
        let band = SpeedBand.of(speed: point.speed, limit: point.limit)
        VStack(spacing: 4) {
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(point.speed >= 0 ? "\(Int(speed.rounded()))" : "—")
                        .font(.system(size: 26, weight: .black, design: .rounded)).monospacedDigit()
                    Text(Units.metric ? "km/h" : "mph").font(.system(size: 11, weight: .heavy, design: .rounded)).opacity(0.7)
                }
                if point.limit > 0 {
                    let lim = Int((point.limit * toUnit).rounded())
                    let over = Int(((point.speed - point.limit) * toUnit).rounded())
                    Text(over > 0 ? "+\(over) over \(lim)" : "limit \(lim)")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(over > 0 ? band.color : .white.opacity(0.75))
                }
                Text(Date(timeIntervalSince1970: point.t).formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(band.color, lineWidth: 1.5))
            .shadow(color: band.color.opacity(0.5), radius: 8)
            Circle().fill(band.color).frame(width: 12, height: 12)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(color: band.color, radius: 6)
        }
        .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
    }
}

// MARK: - Lane changes

/// The quick-cut accent: Roamr's second neon (cyan, never pink); hot pink elsewhere.
private var quickCutColor: Color {
    #if TRACK_APP
    return Theme.neonCyan
    #else
    return Color(red: 1, green: 0.2, blue: 0.55)
    #endif
}

private var quickCutChipColor: Color {
    #if TRACK_APP
    return Theme.neonCyan
    #else
    return Color(red: 1, green: 0.3, blue: 0.6)
    #endif
}

/// Little arrow on the map where you changed lanes; quick cuts glow in the accent color.
struct LaneMarker: View {
    let change: LaneChange
    var body: some View {
        Image(systemName: change.left ? "arrow.turn.up.left" : "arrow.turn.up.right")
            .font(.system(size: 10, weight: .black))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(change.quick ? quickCutColor : Color(white: 0.2).opacity(0.85)))
            .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
            .shadow(color: change.quick ? quickCutColor : .clear, radius: 6)
            .accessibilityLabel(change.quick ? "Quick lane change" : "Lane change")
    }
}

/// "LANES 7 · CUTS 2" chip for the live drive dashboard.
struct LaneChip: View {
    let lanes: Int
    let cuts: Int
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 10, weight: .black))
            Text("\(lanes)").font(.system(size: 14, weight: .black, design: .rounded)).monospacedDigit()
            if cuts > 0 {
                Text("·").opacity(0.5)
                Image(systemName: "bolt.fill").font(.system(size: 10, weight: .black)).foregroundStyle(quickCutChipColor)
                Text("\(cuts)").font(.system(size: 14, weight: .black, design: .rounded)).monospacedDigit()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.72), in: Capsule())
        .contentTransition(.numericText())
        .animation(.snappy, value: lanes)
        .accessibilityLabel("\(lanes) lane changes, \(cuts) quick")
    }
}

#if TRACK_APP
/// Tachometer ticks around the speed dial's 270° arc, with the last stretch painted red like a redline.
struct TachTicks: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = Double(min(size.width, size.height)) / 2 - 12
            let count = 27
            for i in 0...count {
                let f = Double(i) / Double(count)
                let ang = (135 + 270 * f) * .pi / 180
                let major = i % 3 == 0
                let len = major ? 7.0 : 4.0
                let p0 = CGPoint(x: c.x + cos(ang) * (r - len), y: c.y + sin(ang) * (r - len))
                let p1 = CGPoint(x: c.x + cos(ang) * r, y: c.y + sin(ang) * r)
                var p = Path(); p.move(to: p0); p.addLine(to: p1)
                let red = f > 0.8
                ctx.stroke(p, with: .color(red ? Color(red: 1, green: 0.15, blue: 0.2) : .white.opacity(major ? 0.55 : 0.3)),
                           lineWidth: major ? 1.6 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
