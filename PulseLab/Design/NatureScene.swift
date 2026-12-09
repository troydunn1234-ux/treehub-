// A live mountain landscape drawn in code: sky that follows the real time of day, a sun or moon with soft
// bloom, stars at night, five ridgelines with atmospheric perspective (far ridges fade into the sky),
// rim light along the crests, and slow drifting valley mist. `clarity` (0–1, e.g. readiness / 100) clears
// the mist on good days and thickens it on low ones. No photos or bundled assets; nothing is stored.

import SwiftUI

struct NatureScene: View {
    /// 0 = heavy mist, 1 = crystal clear.
    var clarity: Double = 0.75
    /// Animate mist and stars. Off for static backdrops.
    var animated = true
    /// Fixed hour for previews; nil follows the clock.
    var hourOverride: Double? = nil
    /// Park the sun or moon in the top-right corner (for cards with a centred headline).
    var cornerSky = false
    /// Where the far ridges start, as a share of the height (lower number = taller mountains).
    var horizon: Double = 0.58

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { tl in
                canvas(time: tl.date.timeIntervalSinceReferenceDate, now: tl.date)
            }
        } else {
            TimelineView(.periodic(from: .now, by: 60)) { tl in
                canvas(time: 0, now: tl.date)
            }
        }
    }

    private func canvas(time: Double, now: Date) -> some View {
        let hour = hourOverride ?? Self.hour(now)
        let pal = Palette.at(hour: hour)
        let clear = min(max(clarity, 0), 1)
        return Canvas(rendersAsynchronously: true) { ctx, size in
            let w = Double(size.width), h = Double(size.height)
            let horizon = h * self.horizon

            // Sky.
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [
                    .init(color: pal.skyTop.color, location: 0),
                    .init(color: pal.skyMid.color, location: 0.45),
                    .init(color: pal.horizon.color, location: 0.72),
                ]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

            // Stars.
            if pal.stars > 0.01 {
                var rng = SceneRandom(seed: 7)
                for i in 0..<140 {
                    let x = rng.next() * w, y = rng.next() * horizon * 0.95
                    let r = 0.4 + rng.next() * 1.1
                    let twinkle = 0.55 + 0.45 * sin(time * (0.6 + rng.next()) + Double(i))
                    let a = pal.stars * twinkle * (1 - y / horizon) * (0.4 + rng.next() * 0.6)
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(a)))
                }
            }

            // Sun or moon, on an arc across the sky.
            let isNight = pal.stars > 0.5
            let arcT = isNight ? Self.nightProgress(hour) : Self.dayProgress(hour)
            let bodyX = cornerSky ? w * 0.86 : w * (0.12 + 0.76 * arcT)
            let bodyY = cornerSky ? h * 0.14 : horizon - sin(arcT * .pi) * horizon * 0.78 + h * 0.04
            let bloom = isNight ? 90.0 : 190.0
            ctx.fill(Path(ellipseIn: CGRect(x: bodyX - bloom, y: bodyY - bloom, width: bloom * 2, height: bloom * 2)),
                     with: .radialGradient(Gradient(colors: [pal.sun.color.opacity(isNight ? 0.28 : 0.55), .clear]),
                                           center: CGPoint(x: bodyX, y: bodyY), startRadius: 0, endRadius: bloom))
            let disc = (isNight ? 9.0 : 13.0) * (cornerSky ? 0.7 : 1)
            ctx.fill(Path(ellipseIn: CGRect(x: bodyX - disc, y: bodyY - disc, width: disc * 2, height: disc * 2)),
                     with: .color(pal.sun.color.opacity(isNight ? 0.85 : 0.95)))

            // Ridges, far to near. Far ones take on the sky colour (atmospheric perspective).
            let layers = 5
            for i in 0..<layers {
                let depth = Double(i) / Double(layers - 1)          // 0 far … 1 near
                let base = horizon + h * (0.02 + 0.10 * depth)
                let amp = h * (0.10 + 0.13 * depth)
                let freq = 1.6 + 1.2 * Double(i)
                let seed = Double(i) * 37.1 + 11
                let drift = animated ? time * 0.0008 * (1 - depth) : 0
                let haze = (1 - depth) * (0.55 + 0.35 * (1 - clear))
                let fill = pal.ridge.mix(pal.horizon, haze)

                var crest = Path()
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                let step = max(2.0, w / 220)
                var x = 0.0
                var first = true
                while x <= w + step {
                    let n = Noise.fbm(x / w * freq + seed + drift, octaves: 6)
                    let y = base - amp * n
                    let p = CGPoint(x: x, y: y)
                    ridge.addLine(to: p)
                    if first { crest.move(to: p); first = false } else { crest.addLine(to: p) }
                    x += step
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()

                ctx.fill(ridge, with: .linearGradient(
                    Gradient(colors: [fill.color, fill.mix(pal.ridge, 0.5).darker(0.25 + 0.35 * depth).color]),
                    startPoint: CGPoint(x: 0, y: base - amp), endPoint: CGPoint(x: 0, y: h)))
                // Rim light on the crest, brighter on the side facing the sun.
                ctx.stroke(crest, with: .linearGradient(
                    Gradient(colors: [pal.sun.color.opacity(0.10), pal.sun.color.opacity(0.55 * (1 - depth * 0.5))]),
                    startPoint: CGPoint(x: bodyX < w / 2 ? w : 0, y: 0), endPoint: CGPoint(x: bodyX, y: 0)),
                    lineWidth: 1)

                // Mist pooled in front of this ridge.
                if i < layers - 1 {
                    let mistA = (0.10 + 0.22 * (1 - clear)) * pal.mistStrength
                    for k in 0..<3 {
                        let speed = 6.0 + Double(k) * 3 + Double(i) * 2
                        let span = w * 1.6
                        let mx = (Double(k) * w * 0.55 + (animated ? time * speed : 0)).truncatingRemainder(dividingBy: span) - w * 0.3
                        let my = base + h * 0.015 * Double(k)
                        let mw = w * (0.7 + 0.2 * Double(k)), mh = h * (0.05 + 0.02 * depth)
                        ctx.fill(Path(ellipseIn: CGRect(x: mx - mw / 2, y: my - mh / 2, width: mw, height: mh)),
                                 with: .radialGradient(Gradient(colors: [pal.mist.color.opacity(mistA), .clear]),
                                                       center: CGPoint(x: mx, y: my), startRadius: 0, endRadius: mw / 2))
                    }
                }
            }

            // Gentle vignette for a lens-like finish.
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [.clear, .black.opacity(0.35)]),
                center: CGPoint(x: w / 2, y: h * 0.45), startRadius: min(w, h) * 0.35, endRadius: max(w, h) * 0.85))
        }
        .accessibilityHidden(true)
    }

    // MARK: time

    static func hour(_ d: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
    }
    /// 0 at sunrise (~6:00) → 1 at sunset (~19:00).
    static func dayProgress(_ h: Double) -> Double { min(max((h - 6) / 13, 0), 1) }
    /// 0 at dusk (~19:00) → 1 at dawn (~6:00).
    static func nightProgress(_ h: Double) -> Double {
        let t = h >= 19 ? h - 19 : h + 5
        return min(max(t / 11, 0), 1)
    }
}

// MARK: - Palette by time of day

private struct RGB {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    var color: Color { Color(red: r, green: g, blue: b) }
    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    func darker(_ t: Double) -> RGB { RGB(r * (1 - t), g * (1 - t), b * (1 - t)) }
}

private struct Palette {
    var skyTop, skyMid, horizon, sun, ridge, mist: RGB
    var stars: Double
    var mistStrength: Double

    func mix(_ o: Palette, _ t: Double) -> Palette {
        Palette(skyTop: skyTop.mix(o.skyTop, t), skyMid: skyMid.mix(o.skyMid, t), horizon: horizon.mix(o.horizon, t),
                sun: sun.mix(o.sun, t), ridge: ridge.mix(o.ridge, t), mist: mist.mix(o.mist, t),
                stars: stars + (o.stars - stars) * t, mistStrength: mistStrength + (o.mistStrength - mistStrength) * t)
    }

    static let night = Palette(skyTop: RGB(0.02, 0.03, 0.08), skyMid: RGB(0.06, 0.09, 0.19), horizon: RGB(0.20, 0.25, 0.40),
                               sun: RGB(0.85, 0.88, 0.95), ridge: RGB(0.07, 0.09, 0.15), mist: RGB(0.55, 0.62, 0.78),
                               stars: 1, mistStrength: 0.7)
    static let dawn = Palette(skyTop: RGB(0.14, 0.18, 0.36), skyMid: RGB(0.55, 0.45, 0.58), horizon: RGB(0.98, 0.70, 0.52),
                              sun: RGB(1.00, 0.82, 0.60), ridge: RGB(0.13, 0.12, 0.20), mist: RGB(1.00, 0.86, 0.80),
                              stars: 0.15, mistStrength: 1)
    static let day = Palette(skyTop: RGB(0.12, 0.33, 0.62), skyMid: RGB(0.36, 0.58, 0.82), horizon: RGB(0.78, 0.86, 0.93),
                             sun: RGB(1.00, 0.97, 0.88), ridge: RGB(0.10, 0.17, 0.22), mist: RGB(0.95, 0.97, 1.00),
                             stars: 0, mistStrength: 0.8)
    static let dusk = Palette(skyTop: RGB(0.09, 0.10, 0.27), skyMid: RGB(0.45, 0.28, 0.45), horizon: RGB(0.99, 0.55, 0.33),
                              sun: RGB(1.00, 0.66, 0.38), ridge: RGB(0.09, 0.07, 0.14), mist: RGB(0.98, 0.72, 0.62),
                              stars: 0.2, mistStrength: 1)

    /// Keyframes through the day, blended smoothly.
    static func at(hour: Double) -> Palette {
        let keys: [(Double, Palette)] = [(0, night), (5, night), (6.5, dawn), (9, day), (16.5, day),
                                         (18.8, dusk), (20.5, night), (24, night)]
        let h = hour.truncatingRemainder(dividingBy: 24)
        for i in 0..<(keys.count - 1) where h >= keys[i].0 && h <= keys[i + 1].0 {
            let t = (h - keys[i].0) / max(keys[i + 1].0 - keys[i].0, 0.001)
            let eased = t * t * (3 - 2 * t)
            return keys[i].1.mix(keys[i + 1].1, eased)
        }
        return night
    }
}

// MARK: - Noise

private enum Noise {
    static func hash(_ i: Int) -> Double {
        var x = UInt64(bitPattern: Int64(i)) &* 0x9E3779B97F4A7C15
        x ^= x >> 31; x &*= 0xBF58476D1CE4E5B9; x ^= x >> 29
        return Double(x % 10_000) / 10_000
    }
    static func value(_ x: Double) -> Double {
        let i = Int(floor(x)), f = x - floor(x)
        let u = f * f * (3 - 2 * f)
        return hash(i) * (1 - u) + hash(i + 1) * u
    }
    /// Fractal noise in 0…1 with sharpened peaks, so crests read as mountains rather than hills.
    static func fbm(_ x: Double, octaves: Int) -> Double {
        var sum = 0.0, amp = 0.5, freq = 1.0, norm = 0.0
        for _ in 0..<octaves {
            let n = value(x * freq)
            // Mostly smooth with a little ridging: soft shoulders, defined peaks.
            sum += amp * (0.65 * n + 0.35 * (1 - abs(n * 2 - 1)))
            norm += amp
            amp *= 0.5; freq *= 2.03
        }
        let v = sum / norm
        return pow(v, 1.25)
    }
}

private struct SceneRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x2545F4914F6CDD1D | 1 }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state % 1_000_000) / 1_000_000
    }
}
