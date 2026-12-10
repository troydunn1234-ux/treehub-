import SwiftUI
import SwiftData
import CoreLocation

// MARK: - Live readings

/// Speed, heading and altitude straight from the GPS chip while the home screen is showing.
/// It never asks for permission (Roamr already does) and it stops the moment the screen goes away.
@MainActor
final class HomeLiveReader: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var speed: Double = 0        // m/s
    @Published var course: Double = -1      // degrees, -1 unknown
    @Published var altitude: Double = 0     // meters
    @Published var live = false

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
    }

    func start() {
        let s = manager.authorizationStatus
        guard s == .authorizedWhenInUse || s == .authorizedAlways else { return }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        live = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let spd = max(0, loc.speed)
        let crs = loc.course
        let alt = loc.altitude
        Task { @MainActor in
            self.speed = spd
            self.course = crs
            self.altitude = alt
            self.live = true
        }
    }
}

// MARK: - Palette

private enum Neon {
    static let night = Color(red: 0.03, green: 0.0, blue: 0.09)
    static let violet = Color(red: 0.16, green: 0.05, blue: 0.32)
    static let pink = Color(red: 1.0, green: 0.18, blue: 0.62)
    static let cyan = Color(red: 0.12, green: 0.92, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.22)
}

// MARK: - Home

/// Roamr's first screen: the car, a live dashboard and one big Drive button, in a Tokyo-night look.
struct BRZHomeView: View {
    var onDrive: () -> Void
    var onOpenMap: () -> Void

    @AppStorage("car.name") private var carName = "2022 Subaru BRZ"
    @AppStorage("car.trim") private var carTrim = "Limited · Automatic"
    @AppStorage("gas.vehicleID") private var vehicleRaw = ""
    @Query(sort: \GasVehicle.created) private var vehicles: [GasVehicle]
    @Query(sort: \FillUp.date, order: .reverse) private var fills: [FillUp]
    @Query private var drives: [Activity]

    @StateObject private var reader = HomeLiveReader()
    @State private var showPicker = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            NeonBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                    hero
                    dashboard
                    driveButton
                    Button(action: onOpenMap) {
                        Label("Open map", systemImage: "map")
                            .font(Theme.rounded(14, .semibold))
                            .foregroundStyle(Neon.cyan.opacity(0.9))
                    }
                    .padding(.bottom, 110)   // room for the floating tab bar
                }
                .padding(.horizontal, 18)
                .padding(.top, 52)           // room for the miles-mapped chip
            }
        }
        .onAppear {
            reader.start()
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
            }
        }
        .onDisappear { reader.stop() }
        .sheet(isPresented: $showPicker) {
            CarPickerSheet(name: $carName, trim: $carTrim)
                .presentationDetents([.medium])
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("首都高")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Neon.pink)
                    .shadow(color: Neon.pink.opacity(0.9), radius: 6)
                Text("TOKYO NIGHT")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(3)
                    .foregroundStyle(Neon.cyan.opacity(0.8))
            }
            Spacer()
            Button { showPicker = true } label: {
                Label("Change car", systemImage: "arrow.triangle.2.circlepath")
                    .font(Theme.rounded(12, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().strokeBorder(Neon.cyan.opacity(0.8), lineWidth: 1))
                    .shadow(color: Neon.cyan.opacity(0.5), radius: 6)
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 6) {
            Text(carName.uppercased())
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: Neon.pink.opacity(0.85), radius: 10)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            BRZSilhouette()
                .frame(height: 118)
                .accessibilityLabel(carName)
            Text(carTrim)
                .font(Theme.rounded(12, .medium))
                .tracking(1.5)
                .foregroundStyle(Neon.cyan.opacity(0.85))
        }
        .frame(maxWidth: .infinity)
    }

    private var dashboard: some View {
        let metric = Units.metric
        let speedValue = metric ? reader.speed * 3.6 : reader.speed * 2.236936
        let altValue = metric ? reader.altitude : reader.altitude * 3.28084
        let economy = CommuteEconomy.current(vehicleRaw: vehicleRaw, vehicles: vehicles, fills: fills, drives: drives)
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            DashTile(label: "SPEED", value: String(format: "%.0f", speedValue), unit: metric ? "km/h" : "mph", tint: Neon.cyan, live: reader.live)
            DashTile(label: "HEADING", value: Self.compass(reader.course), unit: reader.course >= 0 ? String(format: "%.0f°", reader.course) : "", tint: Neon.pink, live: reader.live)
            DashTile(label: "ALTITUDE", value: reader.live ? String(format: "%.0f", altValue) : "--", unit: metric ? "m" : "ft", tint: Neon.amber, live: reader.live)
            DashTile(label: "MPG", value: economy.map { String(format: "%.1f", $0.mpg) } ?? "--", unit: "avg", tint: Neon.cyan, live: economy != nil)
        }
    }

    private var driveButton: some View {
        Button(action: onDrive) {
            HStack(spacing: 10) {
                Image(systemName: "steeringwheel")
                    .font(.system(size: 24, weight: .bold))
                VStack(alignment: .leading, spacing: 0) {
                    Text("DRIVE")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .tracking(4)
                    Text("ドライブ")
                        .font(.system(size: 11, weight: .bold))
                        .opacity(0.8)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                Capsule().fill(LinearGradient(colors: [Neon.pink, Color(red: 0.62, green: 0.1, blue: 1.0)],
                                              startPoint: .leading, endPoint: .trailing))
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 1))
            .shadow(color: Neon.pink.opacity(pulse ? 0.95 : 0.45), radius: pulse ? 22 : 10)
        }
        .pressable()
        .accessibilityLabel("Start drive")
    }

    static func compass(_ course: Double) -> String {
        guard course >= 0 else { return "--" }
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let i = Int(((course + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return names[min(max(i, 0), 7)]
    }
}

// MARK: - Dashboard tile

private struct DashTile: View {
    let label: String
    let value: String
    let unit: String
    let tint: Color
    let live: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(live ? tint : Color.white.opacity(0.25)).frame(width: 6, height: 6)
                    .shadow(color: live ? tint : .clear, radius: 4)
                Text(label)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(2)
                    .foregroundStyle(tint.opacity(0.9))
            }
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(Theme.rounded(12, .semibold))
                        .foregroundStyle(Theme.textDim)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.7), lineWidth: 1))
        .shadow(color: tint.opacity(0.35), radius: 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Car

/// A white sports coupe with a cyan underglow and a pink rim light, drawn in one Canvas.
private struct BRZSilhouette: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width / 300, size.height / 80)
            let dx = (size.width - 300 * s) / 2
            let dy = (size.height - 80 * s) / 2
            var c = ctx
            c.translateBy(x: dx, y: dy)
            c.scaleBy(x: s, y: s)

            // Underglow
            c.fill(Path(ellipseIn: CGRect(x: 14, y: 56, width: 272, height: 16)), with: .color(Neon.cyan.opacity(0.45)))
            c.fill(Path(ellipseIn: CGRect(x: 40, y: 60, width: 220, height: 8)), with: .color(Neon.cyan.opacity(0.85)))

            // Body
            var body = Path()
            body.move(to: CGPoint(x: 26, y: 50))
            body.addQuadCurve(to: CGPoint(x: 58, y: 36), control: CGPoint(x: 28, y: 38))
            body.addLine(to: CGPoint(x: 98, y: 25))
            body.addQuadCurve(to: CGPoint(x: 160, y: 12), control: CGPoint(x: 120, y: 12))
            body.addQuadCurve(to: CGPoint(x: 214, y: 30), control: CGPoint(x: 196, y: 12))
            body.addLine(to: CGPoint(x: 256, y: 36))
            body.addQuadCurve(to: CGPoint(x: 276, y: 50), control: CGPoint(x: 276, y: 38))
            body.addLine(to: CGPoint(x: 276, y: 56))
            body.addLine(to: CGPoint(x: 26, y: 56))
            body.closeSubpath()
            c.fill(body, with: .color(Color(red: 0.96, green: 0.97, blue: 0.98)))
            c.stroke(body, with: .color(Neon.pink.opacity(0.9)), lineWidth: 1.4)

            // Windows
            var glass = Path()
            glass.move(to: CGPoint(x: 104, y: 29))
            glass.addQuadCurve(to: CGPoint(x: 158, y: 17), control: CGPoint(x: 124, y: 17))
            glass.addQuadCurve(to: CGPoint(x: 204, y: 31), control: CGPoint(x: 190, y: 17))
            glass.closeSubpath()
            c.fill(glass, with: .color(Color(red: 0.08, green: 0.05, blue: 0.18)))

            // Tail light
            c.fill(Path(roundedRect: CGRect(x: 262, y: 42, width: 12, height: 4), cornerRadius: 2), with: .color(Neon.pink))

            // Wheels
            for x in [82.0, 224.0] {
                c.fill(Path(ellipseIn: CGRect(x: x - 14, y: 42, width: 28, height: 28)), with: .color(Color(red: 0.04, green: 0.02, blue: 0.1)))
                c.stroke(Path(ellipseIn: CGRect(x: x - 14, y: 42, width: 28, height: 28)), with: .color(Neon.cyan.opacity(0.9)), lineWidth: 1.4)
                c.fill(Path(ellipseIn: CGRect(x: x - 6, y: 50, width: 12, height: 12)), with: .color(Color(red: 0.75, green: 0.78, blue: 0.85)))
            }
        }
    }
}

// MARK: - Backdrop

/// Night sky, a hazy neon sun and a perspective road grid.
private struct NeonBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Neon.night, Neon.violet, Color(red: 0.32, green: 0.05, blue: 0.35)],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let horizon = h * 0.46
                // Sun
                Circle()
                    .fill(LinearGradient(colors: [Neon.amber, Neon.pink], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.62, height: w * 0.62)
                    .position(x: w / 2, y: horizon - w * 0.12)
                    .opacity(0.55)
                    .blur(radius: 1)
                // Road grid
                Canvas { ctx, size in
                    let top = horizon
                    var p = Path()
                    for i in -8...8 {
                        let x = size.width / 2 + CGFloat(i) * size.width * 0.12
                        p.move(to: CGPoint(x: size.width / 2 + CGFloat(i) * 6, y: top))
                        p.addLine(to: CGPoint(x: x + CGFloat(i) * size.width * 0.18, y: size.height))
                    }
                    for j in 1...9 {
                        let t = CGFloat(j) / 9
                        let y = top + (size.height - top) * t * t
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(p, with: .color(Neon.pink.opacity(0.35)), lineWidth: 1)
                }
            }
            .allowsHitTesting(false)
            RadialGradient(colors: [.clear, .black.opacity(0.5)], center: .center, startRadius: 200, endRadius: 700)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Change car

struct CarPickerSheet: View {
    @Binding var name: String
    @Binding var trim: String
    @Environment(\.dismiss) private var dismiss

    private let presets: [(String, String)] = [
        ("2022 Subaru BRZ", "Limited · Automatic"),
        ("2022 Toyota GR86", "Premium"),
        ("2022 Subaru BRZ", "Limited · 6-speed"),
        ("1997 Dodge Ram 1500", "Pickup")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Pick a car") {
                    ForEach(presets, id: \.1) { p in
                        Button {
                            name = p.0
                            trim = p.1
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.0)
                                    Text(p.1).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if name == p.0 && trim == p.1 { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Section("Or type your own") {
                    TextField("Car name", text: $name)
                    TextField("Trim", text: $trim)
                }
            }
            .navigationTitle("Change car")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}
