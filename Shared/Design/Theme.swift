import SwiftUI
import UIKit

enum Theme {
    #if TRACK_APP
    // JDM underground palette for Roamr: red-black night, neon red, cyan accents.
    static let forestDeep = Color(red: 0.04, green: 0.02, blue: 0.03)
    static let forest = Color(red: 0.13, green: 0.04, blue: 0.06)
    static let moss = Color(red: 0.32, green: 0.06, blue: 0.10)
    static let leaf = Color(red: 1.0, green: 0.12, blue: 0.16)
    static let glow = Color(red: 1.0, green: 0.28, blue: 0.26)
    /// Second neon for highlights and data.
    static let neonCyan = Color(red: 0.15, green: 0.90, blue: 1.0)
    #else
    static let forestDeep = Color(red: 0.04, green: 0.13, blue: 0.09)
    static let forest = Color(red: 0.08, green: 0.24, blue: 0.16)
    static let moss = Color(red: 0.16, green: 0.38, blue: 0.24)
    static let leaf = Color(red: 0.36, green: 0.72, blue: 0.42)
    static let glow = Color(red: 0.74, green: 0.96, blue: 0.55)
    #endif
    static let cream = Color(red: 0.98, green: 0.96, blue: 0.90)
    static let bark = Color(red: 0.42, green: 0.29, blue: 0.18)
    #if TRACK_APP
    /// Roamr's highlight colour is neon cyan instead of gold.
    static let gold = Color(red: 0.15, green: 0.90, blue: 1.0)
    #else
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.32)
    #endif
    static let sky = Color(red: 0.45, green: 0.78, blue: 1.0)
    static let card = Color.white.opacity(0.08)
    static let cardStroke = Color.white.opacity(0.12)
    static let textDim = Color.white.opacity(0.65)

    #if TRACK_APP
    static let background = LinearGradient(
        colors: [Color(red: 0.17, green: 0.03, blue: 0.05), forestDeep, Color(red: 0.01, green: 0.01, blue: 0.01)],
        startPoint: .top, endPoint: .bottom)
    #else
    static let background = LinearGradient(
        colors: [Color(red: 0.06, green: 0.20, blue: 0.14), forestDeep, Color(red: 0.02, green: 0.07, blue: 0.06)],
        startPoint: .top, endPoint: .bottom)
    #endif

    #if TRACK_APP
    static let goldGradient = LinearGradient(colors: [Color(red: 0.6, green: 1, blue: 1), gold, Color(red: 0.10, green: 0.55, blue: 0.85)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    #else
    static let goldGradient = LinearGradient(colors: [Color(red: 1, green: 0.9, blue: 0.5), gold, Color(red: 0.9, green: 0.55, blue: 0.15)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    #endif
    static let leafGradient = LinearGradient(colors: [glow, leaf], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Both apps follow Dynamic Type: sizes scale with the text-size setting, capped so big fixed-layout
    /// numbers (speedometer, HUD, hero titles) don't overflow.
    static func scaled(_ size: CGFloat) -> CGFloat {
        let s = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        #if TRACK_APP
        return min(s, size * (size >= 28 ? 1.15 : 1.6))
        #else
        return min(s, size * (size >= 28 ? 1.15 : 1.45))
        #endif
    }
    #if TRACK_APP
    /// Street-racer headline: black, condensed, italic.
    static func title(_ size: CGFloat = 30) -> Font { .system(size: scaled(size), weight: .black).width(.condensed).italic() }
    #else
    static func title(_ size: CGFloat = 30) -> Font { .system(size: scaled(size), weight: .bold, design: .serif) }
    #endif

    /// Spacing scale (8-pt grid) so every screen lines up.
    static let pad: CGFloat = 20
    static let gap: CGFloat = 14
    /// Family card corners (continuous): 20 for cards, 12 for tiles and rows inside them.
    static let radius: CGFloat = 20
    static let innerRadius: CGFloat = 12
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: scaled(size), weight: weight, design: .rounded) }
}

// MARK: - Background with drifting leaves

struct ForestBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.background
            if #available(iOS 18.0, *), !reduceMotion {
                AuroraMesh()
            } else {
                RadialGradient(colors: [Theme.leaf.opacity(0.25), .clear], center: .topTrailing, startRadius: 10, endRadius: 460)
                RadialGradient(colors: [Theme.gold.opacity(0.08), .clear], center: .bottomLeading, startRadius: 10, endRadius: 380)
            }
            // The light of the hour: Rootbound's sky follows the time of day and season (RBAtmosphere.swift);
            // Roamr turns a little more violet after sunset, a night cruise (NightDrive.swift).
            #if TRACK_APP
            NightCruiseWash()
            #else
            ForestSkyWash()
            #endif
            #if TRACK_APP
            // Underground: a neon grid floor, a faint kanji watermark and scanlines.
            UndergroundLayer(animated: !reduceMotion)
            #endif
            // Soft vignette keeps edges calm and text readable.
            RadialGradient(colors: [.clear, .black.opacity(0.45)], center: .center, startRadius: 220, endRadius: 700)
            #if !TRACK_APP
            if !reduceMotion { FallingLeaves() }
            #endif
        }
        .ignoresSafeArea()
    }
}

/// Slowly breathing aurora of the app's colors (iOS 18+).
@available(iOS 18.0, *)
struct AuroraMesh: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let w1 = Float(sin(t * 0.21) * 0.12), w2 = Float(cos(t * 0.17) * 0.12), w3 = Float(sin(t * 0.13 + 1) * 0.1)
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5 + w1, 0], [1, 0],
                    [0, 0.45 + w2], [0.55 + w3, 0.5 + w1], [1, 0.4 + w3],
                    [0, 1], [0.45 + w2, 1], [1, 1],
                ],
                colors: [
                    Theme.forest, Theme.leaf.opacity(0.55), Theme.forest,
                    Theme.forestDeep, Theme.moss.opacity(0.9), Theme.glow.opacity(0.22),
                    Theme.forestDeep, Theme.forestDeep, Theme.forest,
                ],
                smoothsColors: true
            )
            .opacity(0.85)
        }
    }
}

struct FallingLeaves: View {
    private struct Flake { let x: Double; let speed: Double; let size: Double; let phase: Double; let hue: Int }
    private let flakes: [Flake] = {
        var rng = SeededRNG(seed: "leaves")
        return (0..<6).map { _ in
            Flake(x: rng.next(), speed: 0.018 + rng.next() * 0.02, size: 10 + rng.next() * 12, phase: rng.next(), hue: Int(rng.next() * 3))
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            Canvas { gc, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                for f in flakes {
                    let p = (t * f.speed + f.phase).truncatingRemainder(dividingBy: 1)
                    let y = p * (size.height + 60) - 30
                    let x = f.x * size.width + sin(t * 0.8 + f.phase * 6) * 24
                    var g = gc
                    g.translateBy(x: x, y: y)
                    g.rotate(by: .radians(sin(t * 1.1 + f.phase * 9) * 1.2))
                    let r = CGRect(x: -f.size / 2, y: -f.size / 2, width: f.size, height: f.size)
                    let colors: [Color] = [Theme.leaf, Theme.gold, Color(red: 0.9, green: 0.45, blue: 0.2)]
                    g.opacity = 0.13
                    g.fill(LeafPath(shape: .oval).path(in: r), with: .color(colors[f.hue]))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Cards & chips

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(0.6)
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                // Light catches the top edge, fades toward the bottom.
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            // A soft lift only (family spec: no heavy shadows).
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }
}

struct SectionHeader: View {
    let title: String
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.glow)
            }
            Text(title).font(Theme.rounded(18, .bold)).foregroundStyle(.white)
            Spacer()
        }
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var symbol: String? = nil
    var tint: Color = Theme.glow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.16), in: Circle())
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: Theme.scaled(22), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(label.uppercased())
                    .font(.system(size: Theme.scaled(10), weight: .bold, design: .rounded)).tracking(0.8)
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
    }
}

struct Chip: View {
    let label: String
    var symbol: String? = nil
    var selected: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .bold)) }
            Text(label).font(Theme.rounded(14, .semibold))
            if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(selected ? Theme.forestDeep : .white)
        .background(selected ? AnyShapeStyle(Theme.leafGradient) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.cardStroke, lineWidth: 1))
        .shadow(color: selected ? Theme.glow.opacity(0.35) : .clear, radius: 8, y: 2)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The one primary button (family spec: filled accent, 14 pt corners, at least 50 pt tall). Disabled buttons
/// dim so they don't look tappable; the press spring is skipped with Reduce Motion.
struct PrimaryButtonStyle: ButtonStyle {
    var gradient: LinearGradient = Theme.leafGradient
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, gradient: gradient)
    }
}

/// A view (not the style itself) so the enabled state and Reduce Motion come from where the button is shown.
private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let gradient: LinearGradient
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(Theme.rounded(17, .bold))
            .foregroundStyle(Theme.forestDeep)
            .multilineTextAlignment(.center)
            .padding(.vertical, 15)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: Theme.glow.opacity(enabled ? 0.35 : 0), radius: configuration.isPressed ? 4 : 14, y: 4)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Wrapping row layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width.isFinite ? width : maxX, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Photo helpers

struct PhotoView: View {
    let data: Data?
    var placeholder: String = "tree.fill"

    var body: some View {
        if let data, let ui = UIImage(data: data) {
            Image(uiImage: ui).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Theme.moss, Theme.forest], startPoint: .top, endPoint: .bottom)
                Image(systemName: placeholder).font(.system(size: 30)).foregroundStyle(Theme.glow.opacity(0.6))
            }
        }
    }
}

enum ImageTools {
    /// Shrinks big camera photos so the library and iCloud sync stay light.
    static func compressed(_ data: Data, maxSide: CGFloat = 1800, quality: CGFloat = 0.82) -> Data {
        guard let img = UIImage(data: data) else { return data }
        let size = img.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: target))
        }
        return out.jpegData(compressionQuality: quality) ?? data
    }
}

extension View {
    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) -> some View {
        simultaneousGesture(TapGesture().onEnded { UIImpactFeedbackGenerator(style: style).impactOccurred() })
    }
}

extension View {
    /// Forest background behind a whole screen, with a see-through navigation bar.
    func forestScreen() -> some View {
        self
            .background { ForestBackground() }
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Motion

extension View {
    /// Cards ease in as they scroll into view and settle back as they leave. With Reduce Motion they only fade
    /// (no scaling or blur while scrolling).
    func cardAppear() -> some View { modifier(CardAppear()) }

    /// Springy press feedback for tappable cards.
    func pressable() -> some View { buttonStyle(PressableStyle()) }
}

private struct CardAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let still = reduceMotion
        return content.scrollTransition(.interactive, axis: .vertical) { view, phase in
            view
                .opacity(phase.isIdentity ? 1 : 0.55)
                .scaleEffect(phase.isIdentity || still ? 1 : 0.95)
                .blur(radius: phase.isIdentity || still ? 0 : 1.5)
        }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Floating tab bar

struct TabBarItem: Identifiable {
    let id: String
    let symbol: String
    let label: String
    var alert: Bool = false
}

/// The tab bar's center action (Rootbound's "Log a hug"): a glowing disc with a slow, soft ripple around it
/// (no ripple with Reduce Motion). A tap bounces the symbol and gives a firm tap feel.
private struct CenterActionButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var taps = 0
    @State private var ripple = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            ZStack {
                Circle().fill(Theme.glow.opacity(0.35))
                    .frame(width: 58, height: 58)
                    .scaleEffect(ripple ? 1.25 : 1)
                    .opacity(ripple ? 0 : 0.6)
                Circle().fill(Theme.leafGradient)
                    .frame(width: 58, height: 58)
                    .shadow(color: Theme.glow.opacity(0.55), radius: 14, y: 4)
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.forestDeep)
                    .symbolEffect(.bounce, value: taps)
            }
        }
        .pressable()
        .accessibilityLabel(label)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 3.2).repeatForever(autoreverses: false)) { ripple = true }
        }
    }
}

/// Glass tab bar with a sliding highlight pill and an optional center action button.
struct FloatingTabBar: View {
    let items: [TabBarItem]
    @Binding var selection: String
    var centerSymbol: String? = nil
    var centerLabel: String = ""
    var centerAction: (() -> Void)? = nil
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            let half = centerAction == nil ? items.count : items.count / 2
            ForEach(items.prefix(half)) { tabButton($0) }
            if let centerAction, let centerSymbol {
                CenterActionButton(symbol: centerSymbol, label: centerLabel, action: centerAction)
                    .offset(y: -14)
                    .frame(maxWidth: .infinity)
            }
            ForEach(items.dropFirst(half)) { tabButton($0) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial)
            Capsule(style: .continuous).fill(Theme.forestDeep.opacity(0.35))
        }
        .overlay(Capsule(style: .continuous).strokeBorder(
            LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func tabButton(_ item: TabBarItem) -> some View {
        let active = selection == item.id
        return Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { selection = item.id }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .font(.system(size: 19, weight: active ? .bold : .semibold))
                    .symbolEffect(.pulse, isActive: item.alert)
                    .symbolEffect(.bounce, value: active)
                Text(item.label).font(.system(size: 10, weight: .bold, design: .rounded))
            }
            .foregroundStyle(active ? Theme.forestDeep : (item.alert ? Color.red : Color.white.opacity(0.6)))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(Theme.leafGradient)
                        .matchedGeometryEffect(id: "pill", in: pill)
                        .shadow(color: Theme.glow.opacity(0.4), radius: 8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(item.label)")
        .sensoryFeedback(.selection, trigger: active)
    }
}

// MARK: - Screen header & pill switcher

/// Big title with a dim subtitle, used at the top of every main screen.
struct ScreenHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.title(36))
                .foregroundStyle(.white)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.rounded(14, .semibold))
                    .foregroundStyle(Theme.textDim)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }
}

/// Capsule switcher with a sliding highlight (replaces the stock segmented control).
struct PillSwitcher: View {
    struct Option: Identifiable, Hashable {
        let id: Int
        let label: String
        var symbol: String? = nil
    }

    let options: [Option]
    @Binding var selection: Int
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { opt in
                let active = selection == opt.id
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) { selection = opt.id }
                } label: {
                    HStack(spacing: 6) {
                        if let s = opt.symbol { Image(systemName: s).font(.system(size: 13, weight: .bold)) }
                        Text(opt.label).font(Theme.rounded(14, .bold))
                    }
                    .foregroundStyle(active ? Theme.forestDeep : Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if active {
                            Capsule(style: .continuous)
                                .fill(Theme.leafGradient)
                                .matchedGeometryEffect(id: "pill", in: ns)
                                .shadow(color: Theme.glow.opacity(0.35), radius: 8)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pill-\(opt.label)")
                .sensoryFeedback(.selection, trigger: active)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.07), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }
}

#if TRACK_APP
/// A scrolling neon LED strip of Japanese street names, like a sign over an underpass.
struct NeonTicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let words = "首都高 ・ 湾岸線 ・ 峠 ・ 走り屋 ・ 環状線 ・ ドリフト ・ 夜 ・ ストリート ・ "

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                let unit = Double(g.size.width) * 1.6
                let x = -(t * 38).truncatingRemainder(dividingBy: unit)
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in
                        Text(words)
                            .font(.system(size: 15, weight: .black))
                            .tracking(3)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: unit, alignment: .leading)
                    }
                }
                .foregroundStyle(Theme.leaf)
                .shadow(color: Theme.leaf.opacity(0.9), radius: 4)
                .shadow(color: Theme.leaf.opacity(0.6), radius: 10)
                .opacity(0.88 + 0.12 * sin(t * 7))
                .offset(x: x)
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: 30)
        .clipped()
        .background(Color.black.opacity(0.55))
        .overlay(alignment: .top) { Rectangle().fill(Theme.leaf.opacity(0.7)).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.leaf.opacity(0.7)).frame(height: 1) }
        .overlay { UndergroundScanlines().opacity(0.8) }
        .accessibilityHidden(true)
    }
}

/// Over the live drive map: red sodium-light glow at the edges, a darker top band, scanlines and a faint
/// vertical 首都高 (Shuto Expressway) sign on the left. Leaves the middle of the map clear so the route,
/// speed colours and your car read as before.
struct JDMStreetOverlay: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [.clear, .clear, Theme.leaf.opacity(0.22), Color.black.opacity(0.5)],
                           center: .center, startRadius: 120, endRadius: 620)
            LinearGradient(colors: [Color.black.opacity(0.35), .clear], startPoint: .top, endPoint: .center)
            UndergroundScanlines().opacity(0.7)
            VStack(spacing: 0) {
                ForEach(Array("首都高"), id: \.self) { ch in
                    Text(String(ch)).font(.system(size: 22, weight: .black))
                }
            }
            .foregroundStyle(Theme.leaf.opacity(0.35))
            .shadow(color: Theme.leaf.opacity(0.6), radius: 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .offset(y: 40)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Thin scanlines for a film-camera finish over the home map.
struct UndergroundScanlines: View {
    var body: some View {
        Canvas { ctx, size in
            var y = 0.0
            while y < Double(size.height) {
                ctx.fill(Path(CGRect(x: 0, y: y, width: Double(size.width), height: 1)), with: .color(.black.opacity(0.16)))
                y += 3
            }
        }
        .accessibilityHidden(true)
    }
}

/// Roamr's JDM underground backdrop: a perspective grid floor in neon that slowly scrolls toward you, a big
/// faint 走 watermark, and scanlines. Kept dim so cards and numbers stay easy to read.
struct UndergroundLayer: View {
    var animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated)) { tl in
            let t = animated ? tl.date.timeIntervalSinceReferenceDate : 0
            Canvas(rendersAsynchronously: true) { ctx, size in
                let w = Double(size.width), h = Double(size.height)
                let horizon = h * 0.62
                // Grid floor.
                var floor = ctx
                floor.opacity = 0.32
                let vx = w / 2
                for i in -10...10 {
                    var p = Path()
                    p.move(to: CGPoint(x: vx, y: horizon))
                    p.addLine(to: CGPoint(x: vx + Double(i) * w * 0.22, y: h))
                    floor.stroke(p, with: .color(Theme.leaf.opacity(0.35)), lineWidth: 0.8)
                }
                let phase = (t * 0.25).truncatingRemainder(dividingBy: 1)
                for k in 0..<10 {
                    let z = (Double(k) + phase) / 10
                    let y = horizon + (h - horizon) * z * z
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    floor.stroke(p, with: .color(Theme.neonCyan.opacity(0.10 + 0.30 * z)), lineWidth: 0.8)
                }
                // Horizon glow.
                ctx.fill(Path(CGRect(x: 0, y: horizon - 40, width: w, height: 80)),
                         with: .linearGradient(Gradient(colors: [.clear, Theme.leaf.opacity(0.16), .clear]),
                                               startPoint: CGPoint(x: 0, y: horizon - 40), endPoint: CGPoint(x: 0, y: horizon + 40)))
                // Scanlines.
                var y = 0.0
                while y < h { ctx.fill(Path(CGRect(x: 0, y: y, width: w, height: 1)), with: .color(.black.opacity(0.10))); y += 3 }
            }
            .overlay(alignment: .trailing) {
                Text("走")
                    .font(.system(size: 260, weight: .black, design: .serif))
                    .foregroundStyle(Theme.leaf.opacity(0.05))
                    .offset(x: 40, y: -60)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
