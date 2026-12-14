// Roamr's car card, JDM street-racer style. Your own photo of your car is cut out on the iPhone (Vision's
// subject lift: the houses, fences and other cars go), lightly graded, and dropped onto a night street:
// neon signs and kanji, a wet road that reflects the neon, rain, speed streaks and underglow. The car
// pops out over the top of the card and moves on its own layer when the phone tilts, so it reads in 3D.
//
// Files live on this iPhone only (Application Support/CarPhotos): <id>.jpg is your original photo, kept
// untouched; <id>-cut.png is the cut-out car. Trips and fill-ups are not touched.

import SwiftUI
import SwiftData
import PhotosUI
import CoreMotion
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Files

enum CarPhotoStore {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CarPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jpg") }
    static func cutURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString)-cut.png") }
    static func load(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: url(id).path) }
    static func loadCut(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: cutURL(id).path) }

    static func save(_ data: Data, for id: UUID) -> UIImage? {
        guard let raw = UIImage(data: data) else { return nil }
        let img = raw.normalized(maxSide: 2200)
        try? img.jpegData(compressionQuality: 0.9)?.write(to: url(id), options: .atomic)
        try? FileManager.default.removeItem(at: cutURL(id))
        return img
    }
    static func saveCut(_ img: UIImage, for id: UUID) {
        try? img.pngData()?.write(to: cutURL(id), options: .atomic)
    }
    /// The cut-out top-down photo used as your car on the map (one per phone).
    static var mapCarURL: URL { folder.appendingPathComponent("map-car.png") }

    static func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
        try? FileManager.default.removeItem(at: cutURL(id))
    }
}

private extension UIImage {
    /// Upright (EXIF orientation applied) and at most `maxSide` px on the long side.
    func normalized(maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

/// Your own top-down car for the live map and lane view (nil = the drawn white coupe).
@MainActor @Observable
final class MapCar {
    static let shared = MapCar()
    var image: UIImage? = UIImage(contentsOfFile: CarPhotoStore.mapCarURL.path)

    /// Cut the car out of a straight-down photo (nose up) and keep it.
    func set(from data: Data) async -> Bool {
        guard let raw = UIImage(data: data) else { return false }
        let img = raw.normalized(maxSide: 1600)
        guard let cut = await CarCutout.make(from: img), let png = cut.pngData() else { return false }
        try? png.write(to: CarPhotoStore.mapCarURL, options: .atomic)
        image = cut
        return true
    }
    func clear() {
        try? FileManager.default.removeItem(at: CarPhotoStore.mapCarURL)
        image = nil
    }
}

// MARK: - Cut-out

enum CarCutout {
    /// The main subject (the biggest, most central one — your car, not a car parked behind it), cropped to its
    /// outline on a transparent background, with a little extra contrast and punch. Nil if nothing was found.
    static func make(from image: UIImage) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let cg = image.cgImage else { return nil }
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
            let request = VNGenerateForegroundInstanceMaskRequest()
            do { try handler.perform([request]) } catch { return nil }
            guard let obs = request.results?.first, !obs.allInstances.isEmpty else { return nil }
            let pick = bestInstance(obs)
            guard let buffer = try? obs.generateMaskedImage(ofInstances: pick, from: handler, croppedToInstancesExtent: true)
            else { return nil }
            var ci = CIImage(cvPixelBuffer: buffer)
            let grade = CIFilter.colorControls()
            grade.inputImage = ci; grade.contrast = 1.12; grade.saturation = 1.08; grade.brightness = 0.0
            ci = grade.outputImage ?? ci
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = ci; sharpen.sharpness = 0.5
            ci = sharpen.outputImage ?? ci
            let ctx = CIContext()
            guard let out = ctx.createCGImage(ci, from: ci.extent) else { return nil }
            return UIImage(cgImage: out)
        }.value
    }

    /// Instance with the most pixels, weighted toward the middle of the frame.
    private static func bestInstance(_ obs: VNInstanceMaskObservation) -> IndexSet {
        let mask = obs.instanceMask
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return obs.allInstances }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        let row = CVPixelBufferGetBytesPerRow(mask)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var score: [Int: Double] = [:]
        let step = 2
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let label = Int(p[y * row + x])
                guard label != 0 else { continue }
                let dx = Double(x) / Double(w) - 0.5, dy = Double(y) / Double(h) - 0.55
                score[label, default: 0] += 1.0 - min(0.8, (dx * dx + dy * dy) * 1.6)
            }
        }
        guard let best = score.max(by: { $0.value < $1.value })?.key else { return obs.allInstances }
        return IndexSet(integer: best)
    }
}

// MARK: - Tilt

/// Device tilt, smoothed, only while the card is on screen.
@MainActor @Observable
final class TiltMotion {
    var pitch: Double = 0
    var roll: Double = 0
    private let manager = CMMotionManager()
    private var base: (Double, Double)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let a = m?.attitude else { return }
            let ap = a.pitch, ar = a.roll
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.base == nil { self.base = (ap, ar) }
                let p = ap - (self.base?.0 ?? 0), r = ar - (self.base?.1 ?? 0)
                self.pitch += (p - self.pitch) * 0.15
                self.roll += (r - self.roll) * 0.15
            }
        }
    }
    func stop() { manager.stopDeviceMotionUpdates(); base = nil; pitch = 0; roll = 0 }
}

// MARK: - Palette

private enum JDM {
    /// The neon red of the signs (Roamr is red neon on black, never pink).
    static let neon = Color(red: 1.00, green: 0.10, blue: 0.20)
    static let cyan = Color(red: 0.15, green: 0.90, blue: 1.00)
    static let maroon = Color(red: 0.55, green: 0.03, blue: 0.10)
    static let red = Color(red: 1.00, green: 0.16, blue: 0.20)
    static let amber = Color(red: 1.00, green: 0.66, blue: 0.20)
}

// MARK: - Night street backdrop

/// Wet Tokyo-style street at night, drawn in code: skyline with lit windows, neon signs with kanji and
/// katakana, a road that mirrors the neon, rain and passing light streaks.
private struct NightStreet: View {
    var animated: Bool
    var shift: Double   // parallax, points

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { tl in
            let t = animated ? tl.date.timeIntervalSinceReferenceDate : 0
            Canvas(rendersAsynchronously: true) { ctx, size in
                draw(&ctx, size: size, t: t)
            } symbols: {
                ForEach(Array(Self.signs.enumerated()), id: \.offset) { i, s in
                    Text(s.text)
                        .font(.system(size: s.size, weight: .black))
                        .foregroundStyle(s.color)
                        .shadow(color: s.color, radius: 6)
                        .shadow(color: s.color.opacity(0.8), radius: 14)
                        .tag(i)
                }
            }
        }
    }

    private struct Sign { let text: String; let x: Double; let y: Double; let size: CGFloat; let color: Color; let vertical: Bool }
    private static let signs: [Sign] = [
        Sign(text: "走\n り\n 屋", x: 0.08, y: 0.20, size: 15, color: JDM.neon, vertical: true),
        Sign(text: "峠", x: 0.24, y: 0.12, size: 22, color: JDM.cyan, vertical: false),
        Sign(text: "ドリフト", x: 0.78, y: 0.10, size: 13, color: JDM.amber, vertical: false),
        Sign(text: "首\n 都\n 高", x: 0.93, y: 0.22, size: 13, color: JDM.cyan, vertical: true),
        Sign(text: "夜", x: 0.62, y: 0.15, size: 18, color: JDM.red, vertical: false),
    ]

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let horizon = h * 0.52
        let full = Path(CGRect(origin: .zero, size: size))

        // Sky: deep red-black into black, with a red city glow at the horizon.
        ctx.fill(full, with: .linearGradient(Gradient(stops: [
            .init(color: Color(red: 0.03, green: 0.01, blue: 0.02), location: 0),
            .init(color: Color(red: 0.14, green: 0.03, blue: 0.06), location: 0.35),
            .init(color: Color(red: 0.45, green: 0.05, blue: 0.08), location: 0.52),
            .init(color: Color(red: 0.06, green: 0.02, blue: 0.03), location: 0.53),
            .init(color: Color(red: 0.02, green: 0.02, blue: 0.04), location: 1),
        ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

        // Skyline: blocks with lit windows, slightly behind the car's parallax.
        var rng = Seeded(9)
        var x = -20.0 + shift * 0.3
        while x < w + 20 {
            let bw = 22 + rng.next() * 46
            let bh = h * (0.12 + rng.next() * 0.32)
            let rect = CGRect(x: x, y: horizon - bh, width: bw, height: bh)
            ctx.fill(Path(rect), with: .color(Color(red: 0.06, green: 0.04, blue: 0.11)))
            var wy = rect.minY + 5
            while wy < horizon - 5 {
                var wx = rect.minX + 4
                while wx < rect.maxX - 4 {
                    if rng.next() > 0.62 {
                        let c = rng.next() > 0.8 ? JDM.amber : Color(red: 0.95, green: 0.85, blue: 0.70)
                        ctx.fill(Path(CGRect(x: wx, y: wy, width: 2.4, height: 3)), with: .color(c.opacity(0.45)))
                    }
                    wx += 6
                }
                wy += 7
            }
            x += bw + 2
        }

        // Neon signs (glow already on the symbols).
        for (i, s) in Self.signs.enumerated() {
            guard let sym = ctx.resolveSymbol(id: i) else { continue }
            let flicker = 0.85 + 0.15 * sin(t * 3 + Double(i) * 1.7)
            var c = ctx
            c.opacity = flicker
            c.draw(sym, at: CGPoint(x: s.x * w + shift * 0.5, y: s.y * h))
        }

        // Wet road: neon smeared downward in long reflections.
        let refl: [(Double, Color)] = [(0.08, JDM.neon), (0.24, JDM.cyan), (0.62, JDM.red), (0.78, JDM.amber), (0.93, JDM.cyan)]
        for (rx, col) in refl {
            let cx = rx * w + shift * 0.5
            let rect = CGRect(x: cx - 6, y: horizon + 4, width: 12, height: h - horizon)
            ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: [col.opacity(0.35), .clear]),
                                                     startPoint: CGPoint(x: cx, y: horizon), endPoint: CGPoint(x: cx, y: h)))
        }
        // Road markings rushing toward the viewer.
        for k in 0..<6 {
            let phase = ((t * 0.9 + Double(k) / 6).truncatingRemainder(dividingBy: 1))
            let y = horizon + (h - horizon) * phase * phase
            let len = 4 + 26 * phase
            let width = 1 + 4 * phase
            ctx.fill(Path(CGRect(x: w / 2 - width / 2 + shift * 0.2, y: y, width: width, height: len)),
                     with: .color(.white.opacity(0.25 * phase)))
        }

        // Passing light streaks (taillights / headlights) across the far road.
        for k in 0..<5 {
            let speed = 140.0 + Double(k) * 60
            let dir: Double = k.isMultiple(of: 2) ? 1 : -1
            let span = w + 300
            var px = (t * speed + Double(k) * 170).truncatingRemainder(dividingBy: span)
            if dir < 0 { px = span - px }
            let y = horizon + 6 + Double(k % 3) * 5
            let col = dir > 0 ? JDM.red : Color.white
            ctx.fill(Path(roundedRect: CGRect(x: px - 150, y: y, width: 120, height: 1.6), cornerRadius: 1),
                     with: .linearGradient(Gradient(colors: [.clear, col.opacity(0.75)]),
                                           startPoint: CGPoint(x: px - 150, y: y), endPoint: CGPoint(x: px - 30, y: y)))
        }

        // Rain.
        var r2 = Seeded(3)
        for _ in 0..<70 {
            let rx = r2.next() * w, speed = 380 + r2.next() * 260
            let ry = (r2.next() * h + t * speed).truncatingRemainder(dividingBy: h)
            var p = Path()
            p.move(to: CGPoint(x: rx, y: ry))
            p.addLine(to: CGPoint(x: rx - 3, y: ry + 12))
            ctx.stroke(p, with: .color(.white.opacity(0.12)), lineWidth: 0.8)
        }

        // Scanlines + vignette for a film-camera finish.
        var sy = 0.0
        while sy < h { ctx.fill(Path(CGRect(x: 0, y: sy, width: w, height: 1)), with: .color(.black.opacity(0.12))); sy += 3 }
        ctx.fill(full, with: .radialGradient(Gradient(colors: [.clear, .black.opacity(0.6)]),
                                             center: CGPoint(x: w / 2, y: h * 0.55), startRadius: min(w, h) * 0.3, endRadius: max(w, h) * 0.8))
    }
}

private struct Seeded {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17
        return Double(s % 1_000_000) / 1_000_000
    }
}

// MARK: - Card

struct CarHeroCard: View {
    @Query(sort: \GasVehicle.created) private var vehicles: [GasVehicle]
    @Query(sort: \FillUp.date, order: .reverse) private var fills: [FillUp]
    @AppStorage("gas.vehicleID") private var vehicleRaw = ""
    @AppStorage("roamr.car.showOriginal") private var showOriginal = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var photo: UIImage?
    @State private var cut: UIImage?
    @State private var working = false
    @State private var pick: PhotosPickerItem?
    @State private var topPick: PhotosPickerItem?
    @State private var mapCar = MapCar.shared
    @State private var topNote: String?
    @State private var motion = TiltMotion()
    @State private var drag: CGSize = .zero

    private let height: CGFloat = 270
    private let popOut: CGFloat = 34

    private var vehicle: GasVehicle? { vehicles.first { $0.id.uuidString == vehicleRaw } ?? vehicles.first }

    var body: some View {
        Group {
            if let photo, let v = vehicle {
                if let cut, !showOriginal { jdmCard(cut, v) } else { originalCard(photo, v) }
            } else {
                emptyCard
            }
        }
        .onAppear { reload(); if !reduceMotion { motion.start() } }
        .onDisappear { motion.stop() }
        .onChange(of: vehicleRaw) { _, _ in reload() }
        .onChange(of: topPick) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let ok = await mapCar.set(from: data)
                    topNote = ok ? String(localized: "Your car is on the map now.")
                                 : String(localized: "Couldn't find the car in that photo. Try a daytime shot from straight above, nose pointing up.")
                }
                topPick = nil
            }
        }
        .alert(Text(topNote ?? ""), isPresented: Binding(get: { topNote != nil }, set: { if !$0 { topNote = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onChange(of: pick) { _, item in
            guard let item, let id = vehicle?.id else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = CarPhotoStore.save(data, for: id) {
                    photo = img; cut = nil; showOriginal = false
                    await makeCut(img, id)
                }
                pick = nil
            }
        }
    }

    // MARK: tilt values

    private var tiltX: Double { reduceMotion ? 0 : max(-9, min(9, motion.pitch * 20 - Double(drag.height) / 12)) }
    private var tiltY: Double { reduceMotion ? 0 : max(-12, min(12, motion.roll * 24 + Double(drag.width) / 10)) }

    // MARK: JDM card

    private func jdmCard(_ car: UIImage, _ v: GasVehicle) -> some View {
        let ty = tiltY, tx = tiltX
        return ZStack(alignment: .bottom) {
            // Back layer: the street, clipped to the card.
            NightStreet(animated: !reduceMotion, shift: -ty * 1.2)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [JDM.neon.opacity(0.9), JDM.maroon.opacity(0.4), JDM.cyan.opacity(0.9)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5))
                .shadow(color: JDM.neon.opacity(0.35), radius: 24, y: 10)

            // Big vertical kanji on the right.
            VStack(spacing: -4) {
                ForEach(Array("走り屋"), id: \.self) { ch in
                    Text(String(ch)).font(.system(size: 34, weight: .black, design: .serif))
                }
            }
            .foregroundStyle(.white.opacity(0.13))
            .frame(maxWidth: .infinity, maxHeight: height, alignment: .topTrailing)
            .padding(.top, 14).padding(.trailing, 14)
            .offset(x: -ty * 0.6)
            .allowsHitTesting(false)

            // Front layer: underglow, shadow, reflection and the car — not clipped, so it pops out the top.
            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(RadialGradient(colors: [JDM.maroon.opacity(0.85), JDM.neon.opacity(0.35), .clear],
                                         center: .center, startRadius: 4, endRadius: 170))
                    .frame(height: 46).blur(radius: 14)
                    .offset(y: -40)
                Ellipse().fill(.black.opacity(0.75)).frame(height: 20).blur(radius: 8).offset(y: -52)
                // Drift: black skid arcs on the wet road and tire smoke rolling off the wheels.
                SkidMarks().frame(height: 90).offset(y: -6).opacity(0.85)
                TireSmoke(animated: !reduceMotion).frame(height: height * 0.75).offset(y: -40)
                Image(uiImage: car)
                    .resizable().scaledToFit()
                    .scaleEffect(x: 1, y: -1)
                    .opacity(0.28)
                    .mask(LinearGradient(colors: [.white.opacity(0.9), .clear], startPoint: .top, endPoint: .bottom))
                    .frame(height: 80, alignment: .top)
                    .clipped()
                    .offset(y: 26)
                    .blur(radius: 1.5)
                Image(uiImage: car)
                    .resizable().scaledToFit()
                    .shadow(color: JDM.cyan.opacity(0.35), radius: 10, x: -6)
                    .shadow(color: JDM.neon.opacity(0.35), radius: 10, x: 6)
                    .rotationEffect(.degrees(-3.5))          // a touch of drift angle
                    .padding(.bottom, 54)
            }
            .frame(height: height + popOut, alignment: .bottom)
            .padding(.horizontal, 46)
            .offset(x: ty * 1.4, y: -tx * 0.8)
            .allowsHitTesting(false)

            // Plate-style name and numbers.
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.name.uppercased())
                        .font(.system(size: 30, weight: .black).width(.condensed)).italic()
                        .foregroundStyle(.white)
                        .shadow(color: JDM.neon, radius: 8)
                    Rectangle().fill(LinearGradient(colors: [JDM.red, JDM.neon, .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 120, height: 3)
                    Text(caption(v)).font(.system(size: 11, weight: .bold).width(.condensed))
                        .tracking(1.5).foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Text("ストリート")
                    .font(.system(size: 10, weight: .heavy)).tracking(2)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().strokeBorder(JDM.cyan.opacity(0.8), lineWidth: 1))
                    .foregroundStyle(JDM.cyan)
            }
            .padding(16)
            .frame(height: height, alignment: .bottom)
        }
        .frame(height: height + popOut, alignment: .bottom)
        .rotation3DEffect(.degrees(tx * 0.6), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .rotation3DEffect(.degrees(ty * 0.6), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .contentShape(Rectangle())
        .gesture(dragTilt)
        .contextMenu { menu(v) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(v.name). \(caption(v))"))
        .accessibilityHint(Text("Touch and hold to change the photo"))
    }

    // MARK: original photo card (fallback, or when chosen)

    private func originalCard(_ img: UIImage, _ v: GasVehicle) -> some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: height)
                .scaleEffect(1.06)
                .offset(x: -tiltY * 0.8, y: -tiltX * 0.6)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(v.name.uppercased()).font(.system(size: 28, weight: .black).width(.condensed)).italic().foregroundStyle(.white)
                Text(working ? String(localized: "Cutting out your car…") : caption(v))
                    .font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(.white.opacity(0.8))
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 12)
        .rotation3DEffect(.degrees(tiltX * 0.6), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .rotation3DEffect(.degrees(tiltY * 0.6), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .gesture(dragTilt)
        .contextMenu { menu(v) }
        .accessibilityElement(children: .combine)
    }

    private var dragTilt: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { _ in withAnimation(.spring(duration: 0.6, bounce: 0.4)) { drag = .zero } }
    }

    @ViewBuilder private func menu(_ v: GasVehicle) -> some View {
        PhotosPicker(selection: $pick, matching: .images) { Label("Change photo", systemImage: "photo") }
        PhotosPicker(selection: $topPick, matching: .images) {
            Label(mapCar.image == nil ? "Top-down photo for the map" : "Change map car photo", systemImage: "car.top.radiowaves.rear.left.and.rear.right")
        }
        if mapCar.image != nil {
            Button(role: .destructive) { mapCar.clear() } label: { Label("Use the drawn car on the map", systemImage: "arrow.uturn.backward") }
        }
        if cut != nil {
            Button { withAnimation { showOriginal.toggle() } } label: {
                Label(showOriginal ? "Street style" : "Show original photo", systemImage: showOriginal ? "sparkles" : "photo.on.rectangle")
            }
        }
        Button(role: .destructive) {
            CarPhotoStore.remove(v.id); withAnimation { photo = nil; cut = nil }
        } label: { Label("Remove photo", systemImage: "trash") }
    }

    // MARK: empty

    @ViewBuilder private var emptyCard: some View {
        if vehicle == nil {
            // No car yet: name it in the gas log first (the photo belongs to a vehicle).
            Button { GasLogRequest.open(adding: true) } label: { emptyFace }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Names your car, then logs its first fill-up"))
        } else {
            PhotosPicker(selection: $pick, matching: .images) { emptyFace }
                .buttonStyle(.plain)
        }
    }

    private var emptyFace: some View {
        HStack(spacing: 14) {
            Image(systemName: "car.side.fill").font(.system(size: 30, weight: .semibold))
                .foregroundStyle(JDM.neon)
                .frame(width: 58, height: 58)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(vehicle.map { "Add a photo of \($0.name)" } ?? "Add your car")
                    .font(Theme.rounded(17, .heavy)).foregroundStyle(.white)
                Text(vehicle == nil ? "Name your car, then add its photo. Roamr cuts it out and puts it on a night street."
                                    : "Roamr cuts your car out and puts it on a night street.")
                    .font(Theme.rounded(13, .medium)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.cardStroke))
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    // MARK: helpers

    private func reload() {
        guard let id = vehicle?.id else { photo = nil; cut = nil; return }
        photo = CarPhotoStore.load(id)
        cut = CarPhotoStore.loadCut(id)
        // A photo picked before the street style existed: cut it out now.
        if let p = photo, cut == nil { Task { await makeCut(p, id) } }
    }

    private func makeCut(_ img: UIImage, _ id: UUID) async {
        guard !working else { return }
        working = true
        defer { working = false }
        if let c = await CarCutout.make(from: img) {
            CarPhotoStore.saveCut(c, for: id)
            if vehicle?.id == id { withAnimation(.spring(duration: 0.7)) { cut = c } }
        }
    }

    private func caption(_ v: GasVehicle) -> String {
        // The same split as the gas log and the Stats fuel card (fill-ups without a vehicle belong to the first one).
        let mine = GasMath.fills(for: v.id, all: fills, vehicles: vehicles)
        guard let last = mine.first else { return String(localized: "NO FILL-UPS YET") }
        let n = mine.count
        let when = last.date.formatted(.dateTime.month(.abbreviated).day()).uppercased()
        return n == 1 ? String(localized: "1 FILL-UP · LAST \(when)") : String(localized: "\(n) FILL-UPS · LAST \(when)")
    }
}

// MARK: - Drift effects

/// Two long black skid arcs sweeping across the road, as if the car slid in sideways.
private struct SkidMarks: View {
    var body: some View {
        Canvas { ctx, size in
            let w = Double(size.width), h = Double(size.height)
            for (i, dy) in [0.0, 14.0].enumerated() {
                var p = Path()
                p.move(to: CGPoint(x: -10, y: h * 0.25 + dy))
                p.addCurve(to: CGPoint(x: w * 0.55, y: h * 0.80 + dy),
                           control1: CGPoint(x: w * 0.20, y: h * 0.05 + dy), control2: CGPoint(x: w * 0.35, y: h * 0.95 + dy))
                ctx.stroke(p, with: .linearGradient(Gradient(colors: [.clear, .black.opacity(0.7 - Double(i) * 0.1)]),
                                                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w * 0.55, y: 0)),
                           style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
        }
        .blur(radius: 1.2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Tire smoke: soft puffs that billow out from the rear wheels, grow, drift up and fade, tinted by the neon.
private struct TireSmoke: View {
    var animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { tl in
            let t = animated ? tl.date.timeIntervalSinceReferenceDate : 12
            Canvas(rendersAsynchronously: true) { ctx, size in
                let w = Double(size.width), h = Double(size.height)
                // Two emitters: left rear wheel (big plume) and right rear (smaller).
                let sources: [(x: Double, y: Double, scale: Double, dir: Double)] = [(0.12, 0.92, 1.0, -1), (0.86, 0.95, 0.6, 1)]
                for s in sources {
                    for k in 0..<14 {
                        let life = 2.6
                        let age = (t * 0.9 + Double(k) * life / 14).truncatingRemainder(dividingBy: life) / life   // 0…1
                        let drift = Double((k * 37) % 11) / 11 - 0.5
                        let x = s.x * w + s.dir * age * w * 0.22 * s.scale + drift * 30 * age
                        let y = s.y * h - age * h * 0.55 * s.scale - drift * 10
                        let r = (14 + age * 70) * s.scale
                        let a = (1 - age) * (1 - age) * 0.32
                        let tint = k.isMultiple(of: 3) ? Color(red: 1, green: 0.32, blue: 0.30) : Color.white
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.7, width: r * 2, height: r * 1.4)),
                                 with: .radialGradient(Gradient(colors: [tint.opacity(a), .clear]),
                                                       center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
