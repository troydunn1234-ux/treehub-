// Roamr's car card: your own photo of your car, full width, with a 3D feel — it tilts with the phone (and
// with your finger), a light sheen slides across it, and it sits over a soft reflection and glow.
// The photo is kept as a file on this iPhone (Application Support/CarPhotos/<vehicle id>.jpg). It does not
// go into the trip store or iCloud, and nothing about trips or fill-ups changes.

import SwiftUI
import SwiftData
import PhotosUI
import CoreMotion

enum CarPhotoStore {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CarPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jpg") }
    static func load(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: url(id).path) }
    static func save(_ data: Data, for id: UUID) -> UIImage? {
        guard let img = UIImage(data: data) else { return nil }
        // Keep it sharp but reasonable: longest side 2200 px.
        let maxSide: CGFloat = 2200
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let out = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        try? out.jpegData(compressionQuality: 0.88)?.write(to: url(id), options: .atomic)
        return out
    }
    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
}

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

struct CarHeroCard: View {
    @Query(sort: \GasVehicle.created) private var vehicles: [GasVehicle]
    @Query(sort: \FillUp.date, order: .reverse) private var fills: [FillUp]
    @AppStorage("gas.vehicleID") private var vehicleRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var image: UIImage?
    @State private var pick: PhotosPickerItem?
    @State private var motion = TiltMotion()
    @State private var drag: CGSize = .zero

    private var vehicle: GasVehicle? { vehicles.first { $0.id.uuidString == vehicleRaw } ?? vehicles.first }

    var body: some View {
        Group {
            if let image, let v = vehicle {
                photoCard(image, v)
            } else {
                emptyCard
            }
        }
        .onAppear { reload(); if !reduceMotion { motion.start() } }
        .onDisappear { motion.stop() }
        .onChange(of: vehicleRaw) { _, _ in reload() }
        .onChange(of: pick) { _, item in
            guard let item, let id = vehicle?.id else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let img = CarPhotoStore.save(data, for: id)
                    withAnimation(.spring(duration: 0.6)) { image = img }
                }
                pick = nil
            }
        }
    }

    // MARK: photo

    private func photoCard(_ img: UIImage, _ v: GasVehicle) -> some View {
        let dh = Double(drag.height), dw = Double(drag.width)
        let tiltX: Double = reduceMotion ? 0 : max(-10, min(10, motion.pitch * 22 - dh / 12))
        let tiltY: Double = reduceMotion ? 0 : max(-12, min(12, motion.roll * 26 + dw / 10))
        let sheen: Double = 0.5 + tiltY / 24
        return VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 250)
                    .scaleEffect(1.06)
                    .offset(x: -tiltY * 0.8, y: -tiltX * 0.6)   // parallax inside the frame
                    .clipped()
                // Moving sheen, like light across paint.
                LinearGradient(stops: [
                    .init(color: .clear, location: max(0, sheen - 0.25)),
                    .init(color: .white.opacity(0.18), location: sheen),
                    .init(color: .clear, location: min(1, sheen + 0.25)),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
                .blendMode(.screen)
                .allowsHitTesting(false)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.name).font(Theme.rounded(26, .heavy)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 6)
                    Text(caption(v)).font(Theme.rounded(13, .semibold)).foregroundStyle(.white.opacity(0.8))
                }
                .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 22, y: 16)
            .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = $0.translation }
                .onEnded { _ in withAnimation(.spring(duration: 0.6, bounce: 0.4)) { drag = .zero } })
            .contextMenu {
                PhotosPicker(selection: $pick, matching: .images) { Label("Change photo", systemImage: "photo") }
                Button(role: .destructive) {
                    CarPhotoStore.remove(v.id); withAnimation { image = nil }
                } label: { Label("Remove photo", systemImage: "trash") }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("\(v.name). \(caption(v))"))
            .accessibilityHint(Text("Touch and hold to change the photo"))

            // Reflection on a glossy floor.
            Image(uiImage: img)
                .resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: 70, alignment: .bottom)
                .clipped()
                .scaleEffect(x: 1, y: -1)
                .opacity(0.22)
                .blur(radius: 3)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .accessibilityHidden(true)
        }
        .background(alignment: .bottom) {
            Ellipse().fill(RadialGradient(colors: [Color.white.opacity(0.18), .clear], center: .center, startRadius: 0, endRadius: 180))
                .frame(height: 90).offset(y: -40).blur(radius: 10)
                .allowsHitTesting(false)
        }
    }

    // MARK: empty

    private var emptyCard: some View {
        PhotosPicker(selection: $pick, matching: .images) {
            HStack(spacing: 14) {
                Image(systemName: "car.side.fill").font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(vehicle == nil ? "Add your car" : "Add a photo of \(vehicle!.name)")
                        .font(Theme.rounded(17, .heavy)).foregroundStyle(.white)
                    Text("Pick a photo of your car. It tilts in 3D as you move your phone.")
                        .font(Theme.rounded(13, .medium)).foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 0)
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.white.opacity(0.8))
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .disabled(vehicle == nil)
        .opacity(vehicle == nil ? 0.6 : 1)
    }

    // MARK: helpers

    private func reload() {
        image = vehicle.flatMap { CarPhotoStore.load($0.id) }
    }

    private func caption(_ v: GasVehicle) -> String {
        let mine = fills.filter { $0.vehicleID == v.id }
        guard let last = mine.first else { return String(localized: "No fill-ups yet") }
        let n = mine.count
        return String(localized: "\(n) fill-ups · last \(last.date.formatted(.dateTime.month(.abbreviated).day()))")
    }
}
