import SwiftUI

/// Bird's-eye white sports coupe (your car) that always points down the road.
/// `bearing` is the direction of travel relative to the screen (course − map heading),
/// and `pitch` is the map camera tilt, so the truck lies flat on the 3D road.
struct TopDownTruck: View {
    let bearing: Double      // degrees, 0 = up the screen
    let pitch: Double        // camera pitch in degrees
    let speed: Double        // m/s
    var overLimit = false

    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduce || speed < 0.3)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                // Ground glow + soft shadow
                Ellipse()
                    .fill(RadialGradient(colors: [(overLimit ? Color.red : Theme.leaf).opacity(0.6), .clear],
                                         center: .center, startRadius: 2, endRadius: 46))
                    .frame(width: 92, height: 92)
                    .scaleEffect(overLimit ? 1 + 0.08 * sin(t * 8) : 1)
                carBody(t)
                    .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 3)
            }
            .rotationEffect(.degrees(shown))
            .rotation3DEffect(.degrees(min(70, pitch) * 0.85), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
        }
        .frame(width: 96, height: 96)
        .onAppear { shown = bearing }
        .onChange(of: bearing) { _, new in
            // Turn the short way round (359° → 1° is a 2° turn, not a full spin).
            var delta = (new - shown).truncatingRemainder(dividingBy: 360)
            if delta > 180 { delta -= 360 } else if delta < -180 { delta += 360 }
            withAnimation(.easeOut(duration: 0.6)) { shown += delta }
        }
        .accessibilityLabel("Your car")
    }

    /// Your own top-down photo when you've set one (Roamr: car card → Top-down photo for the map),
    /// otherwise the drawn coupe.
    @ViewBuilder private func carBody(_ t: Double) -> some View {
        #if TRACK_APP
        if let img = MapCar.shared.image {
            Image(uiImage: img).resizable().scaledToFit().frame(width: 40, height: 80)
        } else {
            Canvas { ctx, size in draw(&ctx, size, t: t) }.frame(width: 34, height: 74)
        }
        #else
        Canvas { ctx, size in draw(&ctx, size, t: t) }.frame(width: 34, height: 74)
        #endif
    }

    /// Bird's-eye white two-door sports coupe (long hood, cabin set back, wide rear haunches, ducktail),
    /// pearl white with neon-red tail lights.
    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, t: Double) {
        let w = size.width, h = size.height
        let pearl = Color(white: 0.97)
        let pearlShade = Color(red: 0.80, green: 0.82, blue: 0.86)
        let glass = Color(red: 0.06, green: 0.07, blue: 0.10)
        func rr(_ x: CGFloat, _ y: CGFloat, _ ww: CGFloat, _ hh: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: ww, height: hh), cornerRadius: r)
        }
        // Tires, set wide at the corners
        for (x, y) in [(0.0, 0.15), (w - 4, 0.15), (0.0, 0.70), (w - 4, 0.70)] {
            ctx.fill(rr(x, h * y, 4, h * 0.14, 1.5), with: .color(.black))
        }
        // Body: narrow nose, flared rear fenders, rounded tail.
        var body = Path()
        body.move(to: CGPoint(x: w * 0.30, y: 1))
        body.addQuadCurve(to: CGPoint(x: w * 0.70, y: 1), control: CGPoint(x: w * 0.5, y: -1))
        body.addQuadCurve(to: CGPoint(x: w - 3, y: h * 0.16), control: CGPoint(x: w - 2, y: h * 0.03))
        body.addLine(to: CGPoint(x: w - 4, y: h * 0.48))
        body.addQuadCurve(to: CGPoint(x: w - 1.5, y: h * 0.70), control: CGPoint(x: w - 1, y: h * 0.58))
        body.addQuadCurve(to: CGPoint(x: w * 0.74, y: h - 1), control: CGPoint(x: w - 1.5, y: h - 2))
        body.addLine(to: CGPoint(x: w * 0.26, y: h - 1))
        body.addQuadCurve(to: CGPoint(x: 1.5, y: h * 0.70), control: CGPoint(x: 1.5, y: h - 2))
        body.addQuadCurve(to: CGPoint(x: 4, y: h * 0.48), control: CGPoint(x: 1, y: h * 0.58))
        body.addLine(to: CGPoint(x: 3, y: h * 0.16))
        body.addQuadCurve(to: CGPoint(x: w * 0.30, y: 1), control: CGPoint(x: 2, y: h * 0.03))
        body.closeSubpath()
        ctx.fill(body, with: .linearGradient(Gradient(colors: [pearlShade, pearl, pearl, pearlShade]),
                                             startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w, y: 0)))
        ctx.stroke(body, with: .color(.black.opacity(0.35)), lineWidth: 0.6)
        // Hood: two creases running back to the windshield
        for x in [w * 0.36, w * 0.64] {
            ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: h * 0.05)); p.addLine(to: CGPoint(x: x, y: h * 0.30)) },
                       with: .color(.black.opacity(0.12)), lineWidth: 0.8)
        }
        // Angular headlights
        let beam = speed > 0.3 ? 0.85 + 0.15 * sin(t * 3) : 0.7
        let lamp = Color(red: 0.85, green: 0.95, blue: 1).opacity(beam)
        ctx.fill(Path { p in p.move(to: CGPoint(x: 3.5, y: h * 0.07)); p.addLine(to: CGPoint(x: w * 0.30, y: h * 0.035))
            p.addLine(to: CGPoint(x: w * 0.30, y: h * 0.07)); p.addLine(to: CGPoint(x: 4, y: h * 0.11)); p.closeSubpath() }, with: .color(lamp))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w - 3.5, y: h * 0.07)); p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.035))
            p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.07)); p.addLine(to: CGPoint(x: w - 4, y: h * 0.11)); p.closeSubpath() }, with: .color(lamp))
        // Cabin: raked windshield, short roof, fastback glass
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.20, y: h * 0.40)); p.addLine(to: CGPoint(x: w * 0.27, y: h * 0.31))
            p.addLine(to: CGPoint(x: w * 0.73, y: h * 0.31)); p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.40)); p.closeSubpath() },
                 with: .color(glass.opacity(0.92)))
        ctx.fill(rr(w * 0.20, h * 0.40, w * 0.60, h * 0.15, 3), with: .linearGradient(Gradient(colors: [pearlShade, pearl, pearlShade]),
                                                                                     startPoint: CGPoint(x: w * 0.2, y: 0), endPoint: CGPoint(x: w * 0.8, y: 0)))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.20, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.55))
            p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.70)); p.addLine(to: CGPoint(x: w * 0.26, y: h * 0.70)); p.closeSubpath() },
                 with: .color(glass.opacity(0.88)))
        // Side windows (thin strips)
        ctx.fill(rr(w * 0.15, h * 0.40, 2, h * 0.15, 1), with: .color(glass.opacity(0.8)))
        ctx.fill(rr(w * 0.85 - 2, h * 0.40, 2, h * 0.15, 1), with: .color(glass.opacity(0.8)))
        // Mirrors
        ctx.fill(rr(-1, h * 0.36, 3, 3.5, 1), with: .color(pearl))
        ctx.fill(rr(w - 2, h * 0.36, 3, 3.5, 1), with: .color(pearl))
        // Ducktail spoiler
        ctx.fill(rr(w * 0.22, h * 0.84, w * 0.56, 2.2, 1), with: .color(Color(white: 0.12)))
        // Full-width neon tail-light bar (pulses when over the limit)
        let tail = overLimit ? (0.6 + 0.4 * sin(t * 10)) : 0.85
        ctx.fill(rr(w * 0.18, h - 5, w * 0.64, 2.2, 1), with: .color(Color(red: 1, green: 0.1, blue: 0.14).opacity(tail)))
        ctx.fill(rr(w * 0.16, h - 6, 5, 3.5, 1), with: .color(Color(red: 1, green: 0.08, blue: 0.1).opacity(tail)))
        ctx.fill(rr(w * 0.84 - 5, h - 6, 5, 3.5, 1), with: .color(Color(red: 1, green: 0.08, blue: 0.1).opacity(tail)))
    }
}
