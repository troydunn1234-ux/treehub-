import SwiftUI
import SwiftData
import PhotosUI
import Photos
import UIKit
import MapKit
import ImageIO

/// Everything typed into the form, applied to a Hug only on Save (so Cancel never changes anything).
struct HugDraft {
    var date = Date()
    var treeID: UUID? = nil          // nil = new tree
    var treeName = ""
    var species = ""
    var latitude: Double? = nil
    var longitude: Double? = nil
    var locationSource = ""
    var placeName = ""
    var treePhoto: Data? = nil
    var selfiePhoto: Data? = nil
    /// Legacy third photo of an older hug (kept as is; not offered for new hugs).
    var legacyPhoto: Data? = nil
    var tags: Set<String> = []
    var barefoot = false
    var feetInWater = false
    var waterSetting = ""
    var weather = ""
    var moodBefore = 0
    var moodAfter = 0
    var notes = ""
    var exercise = ""                 // breathwork is opt-in: nothing is filled in by default
    var durationMin: Double? = nil
    var avgHR: Double? = nil
    var minHR: Double? = nil
    var maxHR: Double? = nil
    var respRate: Double? = nil
    var hrStart: Double? = nil
    var hrEnd: Double? = nil
    var hrv: Double? = nil
    var fromWatch = false
    /// Breath sessions linked to this hug.
    var linked: [LinkedSession] = []
    /// False for an older hug whose sessions haven't been looked at yet: saving then keeps its "no list" state.
    var hasLinkList = true
    /// Walks attached to this hug (Roamr / Apple Health).
    var walks: [LinkedWalk] = []
    /// False until walks are attached or the user picks none: app-open sync can still attach them later.
    var hasWalkList = false

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init() {}

    init(_ h: Hug) {
        date = h.date; treeID = h.treeID; treeName = h.treeName; species = h.species
        latitude = h.latitude; longitude = h.longitude; placeName = h.placeName
        locationSource = h.latitude != nil ? "Saved pin" : ""
        treePhoto = h.treePhoto; selfiePhoto = h.selfiePhoto; legacyPhoto = h.garminPhoto
        tags = Set(h.tags); barefoot = h.barefoot; feetInWater = h.feetInWater; waterSetting = h.waterSetting; weather = h.weather
        moodBefore = h.moodBefore; moodAfter = h.moodAfter; notes = h.notes
        exercise = h.exercise; durationMin = h.durationMin > 0 ? h.durationMin : nil
        avgHR = h.avgHR; minHR = h.minHR; maxHR = h.maxHR; respRate = h.respRate
        hrStart = h.hrStart; hrEnd = h.hrEnd; hrv = h.hrv; fromWatch = h.fromWatch
        linked = h.linkedSessions; hasLinkList = h.hasLinkList
        walks = h.linkedWalks; hasWalkList = h.hasWalkList
    }

    init(watch w: WatchHug) {
        date = w.start
        durationMin = (w.minutes * 10).rounded() / 10
        avgHR = w.avgHR; minHR = w.minHR; maxHR = w.maxHR
        hrStart = w.startHR; hrEnd = w.endHR
        fromWatch = true
        exercise = "Free breathing"
    }

    func apply(to h: Hug) {
        h.date = date
        h.treeName = treeName.trimmingCharacters(in: .whitespacesAndNewlines)
        h.species = species.trimmingCharacters(in: .whitespacesAndNewlines)
        h.latitude = latitude; h.longitude = longitude; h.placeName = placeName
        h.treePhoto = treePhoto; h.selfiePhoto = selfiePhoto; h.garminPhoto = legacyPhoto
        // Known tags in their usual order; a tag this build doesn't know (saved by another build) is kept, not dropped.
        let known = HugTag.all.map(\.id)
        h.tags = known.filter { tags.contains($0) } + tags.filter { !known.contains($0) }.sorted()
        h.barefoot = barefoot; h.feetInWater = feetInWater; h.waterSetting = waterSetting; h.weather = weather
        h.moodBefore = moodBefore; h.moodAfter = moodAfter
        h.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        h.exercise = exercise; h.durationMin = max(0, durationMin ?? 0)
        h.avgHR = avgHR; h.minHR = minHR; h.maxHR = maxHR; h.respRate = respRate
        h.hrStart = hrStart; h.hrEnd = hrEnd; h.hrv = hrv; h.fromWatch = fromWatch
        if hasLinkList { h.linkedSessions = linked }
        if hasWalkList { h.linkedWalks = walks }
    }
}

struct CelebrationData: Identifiable {
    let id = UUID()
    let breakdown: XPBreakdown
    let leaf: LeafType?
    let newBadges: [BadgeState]
    let levelBefore: LevelInfo
    let levelAfter: LevelInfo
    let treeName: String
    /// First hug of a rare / epic / legendary species: the celebration makes a big deal of it.
    var rareFind: Rarity? = nil
    var species: String = ""
    /// The seasonal event running when the hug was logged.
    var event: SeasonalEvent? = nil
    /// The tree's stable id ("Breathe with this tree" syncs the Still Pointz session back under it).
    var treeID: UUID? = nil
    /// Breath sessions linked to the hug just logged (shown with all their data).
    var sessions: [LinkedSession] = []
    /// How many hugs there are now, this one included, and how many with this tree (warm milestone moments;
    /// 0 = don't show one).
    var hugNumber: Int = 0
    var treeVisits: Int = 0
}

@MainActor
struct HugLogView: View {
    let editing: Hug?
    /// Nature Roll "Make this a hug": a camera-roll photo (PHAsset id) to start the hug with (NatureRoll/).
    var prefillAssetID: String? = nil
    /// A hug timed on the Rootbound Watch app (WatchHugs.swift): its time and heart data fill the form.
    var watchHug: WatchHug? = nil
    /// The tree picked in "Hug from Watch — pick tree" (nil = new tree).
    var preselectTree: UUID? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Hug.date, order: .reverse) private var hugs: [Hug]
    @Query(sort: \Activity.start, order: .reverse) private var activities: [Activity]

    @State private var d = HugDraft()
    @State private var loaded = false
    @State private var pinText = ""
    @State private var photoCoord: CLLocationCoordinate2D?
    @State private var locating = false
    @State private var healthMessage = ""
    @State private var healthBusy = false
    @State private var celebration: CelebrationData?
    @State private var errorText = ""
    @State private var fetcher = LocationFetcher()
    @State private var guesses: [SpeciesGuess] = []
    @State private var guessing = false
    @State private var guessNote = ""
    @State private var showHeartDetails = true
    @State private var showTags = true
    @ObservedObject private var unlock = Unlock.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showPlans = false
    /// The multi-select session sheet (sessions within ±60 min of the photo / hug time).
    @State private var picker: SessionPickRequest?
    /// Bumped by every Health pull; an older pull still in flight (e.g. the one on open) never overwrites a newer one (the photo's).
    @State private var pullToken = 0
    /// The tree was picked automatically from where the phone is (not tapped): a camera-roll photo's own location
    /// can still change it, so logging later from home doesn't stick the hug on a tree near the house.
    @State private var autoPickedTree = false
    /// A tree was tapped (here or in the Watch prompt, "New tree" included): nothing automatic changes it.
    @State private var userPickedTree = false
    /// Sessions linked automatically on open (around "now"), and the length they set: a photo taken at another
    /// time replaces them, and drops them when nothing is near the photo's time.
    @State private var autoLinked = false
    /// Breathwork is opt-in for a new hug (Watch hugs always carry it). Off = nothing is pulled from Health.
    @State private var logBreath = false
    @State private var autoMinutes: Double? = nil
    /// Sessions chosen in the picker, or the saved list of the hug being edited: "Refresh from Apple Watch" only
    /// refreshes their data and never swaps them for whatever is near.
    @State private var userLinked = false

    /// "Sync Roamr": the walk picker (walks overlapping or within ±2 h of the hug).
    @State private var walkPicker: WalkPickRequest?
    @State private var walkBusy = false
    @State private var walkMessage = ""

    struct WalkPickRequest: Identifiable {
        let id = UUID()
        let around: Date
        let candidates: [LinkedWalk]
        let selected: Set<UUID>
    }

    struct SessionPickRequest: Identifiable {
        let id = UUID()
        let around: Date
        let candidates: [LinkedSession]
        let selected: Set<UUID>
    }

    private static let speciesSuggestions = [
        "Coast Redwood", "Coast Live Oak", "Valley Oak", "California Sycamore", "Eucalyptus", "Monterey Pine",
        "Monterey Cypress", "Giant Sequoia", "Douglas Fir", "California Bay Laurel", "Pepper Tree", "Olive",
        "Magnolia", "Japanese Maple", "Bigleaf Maple", "Ginkgo", "Palm", "Willow", "Birch", "Cedar", "Pine",
        "California Buckeye", "Madrone", "Jacaranda", "Elm", "Ash", "Cherry", "Fig", "Unknown"]

    private static let exercises = ["Tranquility", "Coherence", "Relaxation & Focus", "Box Breathing", "4-7-8 Breathing", "Free breathing", "Meditation"]
    private static let weathers: [(String, String)] = [
        ("sun.max.fill", "Sunny"), ("cloud.sun.fill", "Partly cloudy"), ("cloud.fill", "Cloudy"),
        ("cloud.fog.fill", "Foggy"), ("cloud.rain.fill", "Rainy"), ("wind", "Windy"), ("moon.stars.fill", "Night")]
    private static let moods = ["😣", "😕", "😐", "🙂", "😌"]

    private var trees: [TreeSummary] { TreeSummary.build(from: hugs.filter { $0.id != editing?.id }) }

    private var nearbyTrees: [(TreeSummary, Double?)] {
        let here = d.coordinate
        return trees.map { t -> (TreeSummary, Double?) in
            guard let here, let c = t.coordinate else { return (t, nil) }
            return (t, Geo.distance(here, c))
        }.sorted { ($0.1 ?? .infinity) < ($1.1 ?? .infinity) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RB.l) {
                    if d.fromWatch && editing == nil {
                        banner("Timed on your Watch", symbol: "applewatch")
                    }
                    photosCard
                    treeCard
                    locationCard
                    breathCard
                    walksCard
                    groundingCard
                    feelCard
                    tagsCard
                    if !errorText.isEmpty {
                        // The family's friendly error row; the fix (Save, "I'm here now", Pin) sits right above it.
                        FamilyErrorRow(message: errorText, tint: Theme.glow)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, RB.l)
                .padding(.top, RB.s)
                .padding(.bottom, RB.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            // Sticky Save: always reachable at the bottom.
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    Label(editing == nil ? "Save this hug" : "Save changes", systemImage: "heart.fill")
                }
                .buttonStyle(RBPrimaryButtonStyle())
                .padding(.horizontal, RB.l)
                .padding(.top, RB.m)
                .padding(.bottom, RB.s)
                .background {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(alignment: .top) { Rectangle().fill(RB.stroke).frame(height: 1) }
                        .ignoresSafeArea()
                }
            }
            .forestScreen()
            .navigationTitle(editing == nil ? "Log a Hug" : "Edit Hug")
            .sheet(item: $picker) { req in
                SessionPickerSheet(around: req.around, candidates: req.candidates, selected: req.selected) { chosen in
                    Task { await applyLinked(chosen) }
                }
            }
            .sheet(item: $walkPicker) { req in
                WalkPickerSheet(around: req.around, candidates: req.candidates, selected: req.selected) { chosen in
                    d.walks = chosen.sorted { $0.start < $1.start }
                    d.hasWalkList = true
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .keyboard) {
                    HStack { Spacer(); Button("Done") { hideKeyboard() } }
                }
            }
        }
        .onAppear(perform: setup)
        .sensoryFeedback(.selection, trigger: d.tags)
        .sensoryFeedback(.impact(weight: .light), trigger: d.barefoot)
        .sensoryFeedback(.impact(weight: .light), trigger: d.feetInWater)
        .sensoryFeedback(.selection, trigger: d.waterSetting)
        .paywall(isPresented: $showPlans, spec: RootboundPro.spec, context: "Tree selfies")
        .fullScreenCover(item: $celebration) { c in
            CelebrationView(data: c) {
                celebration = nil
                dismiss()
            }
        }
    }

    private func banner(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(RB.text(.subheadline, .bold))
            .foregroundStyle(Theme.forestDeep)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.glow, in: Capsule())
    }

    /// Small grey label above a group of fields.
    private func groupLabel(_ text: String) -> some View { RBGroupLabel(text: text) }

    /// One logger section: numbered title, optional one-line hint, content.
    private func section<C: View>(_ title: String, symbol: String, hint: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        RBCard {
            VStack(alignment: .leading, spacing: RB.m) {
                VStack(alignment: .leading, spacing: 2) {
                    RBSectionTitle(title: title, symbol: symbol)
                    if let hint {
                        Text(hint).font(RB.text(.footnote)).foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
            }
        }
    }

    // MARK: Sections

    private var photosCard: some View {
        section("Photos", symbol: "camera.fill", hint: "The tree photo's time finds your breath sessions; its location pins the tree.") {
            HStack(spacing: RB.m) {
                PhotoSlot(title: "Tree", symbol: "tree.fill", data: $d.treePhoto) { data, info in
                    readPhotoMetadata(data, info: info)
                    Task { await guessSpecies(data) }
                }
                // Rootbound Pro: the second photo (tree selfie). A selfie that's already on a hug always stays.
                PhotoSlot(title: "You + Tree", symbol: "person.crop.square.fill", data: $d.selfiePhoto,
                          locked: !unlock.isPro, onLocked: { showPlans = true }) { data, info in
                    if d.treePhoto == nil { readPhotoMetadata(data, info: info) }
                }
            }
        }
    }

    private var treeCard: some View {
        section("The tree", symbol: "leaf.fill") {
            if !trees.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RB.s) {
                        treeChoice(id: nil, name: "New tree", sub: "Make a new friend", photo: nil, symbol: "plus")
                        ForEach(nearbyTrees, id: \.0.id) { pair in
                            treeChoice(id: pair.0.id, name: pair.0.name,
                                       sub: pair.1.map { $0 < 1000 ? "\(Int($0)) m away" : Format.distance($0) + " away" } ?? "\(pair.0.hugCount) hugs",
                                       photo: pair.0.coverPhoto, symbol: nil)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if let id = d.treeID, let t = trees.first(where: { $0.id == id }) {
                HStack(spacing: RB.s) {
                    HeartsView(filled: t.bond)
                    Text("Hug #\(t.hugCount + 1) with \(t.name)").font(RB.text(.footnote, .semibold)).foregroundStyle(Theme.textDim)
                }
            }
            field("Name", text: $d.treeName, prompt: d.treeID == nil ? "e.g. Grandpa Oak" : "Tree name")
            field("Species", text: $d.species, prompt: "What kind of tree?")
            if guessing || !guesses.isEmpty || !guessNote.isEmpty {
                VStack(alignment: .leading, spacing: RB.s) {
                    Label(guessing ? "Looking at your photo…" : "Suggested from your photo", systemImage: "sparkles")
                        .font(RB.text(.caption, .bold)).foregroundStyle(Theme.glow)
                    if guessing {
                        HStack(spacing: RB.s) {
                            ForEach(0..<3, id: \.self) { _ in RBChip(label: "Coast Live Oak · 80%") }
                        }
                        .rbSkeleton()
                    }
                    if !guesses.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: RB.s) {
                                ForEach(guesses) { g in
                                    Button { withAnimation(.snappy) { d.species = g.name } } label: {
                                        RBChip(label: "\(g.name) · \(Int((g.confidence * 100).rounded()))%", symbol: "leaf.fill",
                                             selected: d.species == g.name)
                                    }
                                    .buttonStyle(.plain)
                                    .haptic()
                                }
                            }
                        }
                    }
                    if !guessNote.isEmpty {
                        Text(guessNote).font(RB.text(.caption)).foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(RB.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .rbInner(Theme.leaf.opacity(0.12))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            let q = d.species.lowercased()
            let suggestions = Self.speciesSuggestions.filter { q.isEmpty || ($0.lowercased().contains(q) && $0.lowercased() != q) }
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RB.s) {
                        ForEach(suggestions.prefix(12), id: \.self) { s in
                            Button { d.species = s } label: { RBChip(label: s) }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func treeChoice(id: UUID?, name: String, sub: String, photo: Data?, symbol: String?) -> some View {
        let selected = d.treeID == id
        // Wider tiles and two-line names at the largest text sizes, so names aren't cut short.
        let big = typeSize.isAccessibilitySize
        let width: CGFloat = big ? 150 : 96
        return Button {
            withAnimation(.snappy) { selectTree(id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    if let symbol {
                        Color.white.opacity(0.08)
                        Image(systemName: symbol).font(.title3.weight(.bold)).foregroundStyle(Theme.glow)
                    } else {
                        RBPhotoView(data: photo, points: max(width, 72))
                    }
                }
                .frame(width: width, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: RB.inner, style: .continuous))
                Text(name).font(RB.text(.footnote, .bold)).foregroundStyle(.white)
                    .lineLimit(big ? 2 : 1, reservesSpace: big)
                Text(sub).font(RB.text(.caption2, .medium)).foregroundStyle(Theme.textDim)
                    .lineLimit(big ? 2 : 1, reservesSpace: big)
            }
            .frame(width: width, alignment: .leading)
            .padding(RB.s)
            .background(selected ? Theme.leaf.opacity(0.22) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? Theme.glow : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectTree(_ id: UUID?) {
        autoPickedTree = false
        userPickedTree = true
        d.treeID = id
        if let id, let t = trees.first(where: { $0.id == id }) {
            d.treeName = t.name
            d.species = t.species
            if d.coordinate == nil, let c = t.coordinate {
                d.latitude = c.latitude; d.longitude = c.longitude
                d.locationSource = "Same spot as last time"
                d.placeName = t.placeName
            }
        } else {
            d.treeName = ""
            d.species = ""
        }
    }

    private var locationCard: some View {
        section("Where", symbol: "mappin.and.ellipse") {
            if let c = d.coordinate {
                Map(initialPosition: .region(MKCoordinateRegion(center: c, latitudinalMeters: 300, longitudinalMeters: 300)),
                    interactionModes: []) {
                    Annotation(d.treeName.isEmpty ? "Tree" : d.treeName, coordinate: c) {
                        TreePin(photo: d.treePhoto)
                    }
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 140)
                .clipShape(RoundedRectangle(cornerRadius: RB.inner, style: .continuous))
                .id("\(c.latitude),\(c.longitude)")
                .accessibilityLabel("Map of the tree's pin")
                VStack(alignment: .leading, spacing: 2) {
                    if !d.placeName.isEmpty { Text(d.placeName).font(RB.text(.subheadline, .bold)).foregroundStyle(.white) }
                    Text("\(Format.coord(c)) · \(d.locationSource)").font(RB.text(.caption)).foregroundStyle(Theme.textDim)
                }
            } else if locating {
                RoundedRectangle(cornerRadius: RB.inner, style: .continuous).fill(Color.white.opacity(0.08))
                    .frame(height: 140)
                    .overlay { Label("Finding your spot…", systemImage: "location.fill").font(RB.text(.footnote, .semibold)).foregroundStyle(Theme.textDim) }
            } else {
                Label("No pin yet. Use where you are, the photo's spot, or paste a map link.", systemImage: "mappin.slash")
                    .font(RB.text(.footnote)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: RB.s) {
                Button { Task { await useCurrentLocation() } } label: {
                    RBChip(label: locating ? "Locating…" : "I'm here now", symbol: "location.fill")
                }
                .buttonStyle(.plain).disabled(locating)
                if let pc = photoCoord {
                    Button { setCoordinate(pc, source: "From photo") } label: { RBChip(label: "Photo's spot", symbol: "photo") }
                        .buttonStyle(.plain)
                }
            }
            HStack {
                TextField("", text: $pinText, prompt: Text("Paste coordinates or a map link").foregroundStyle(Theme.textDim))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(RB.text(.subheadline))
                Button("Pin") {
                    if let c = Geo.parseCoordinates(pinText) {
                        setCoordinate(c, source: "Pasted pin")
                        pinText = ""
                    } else {
                        errorText = "Couldn't find coordinates in that. Try \"37.77, -122.45\" or a map pin link."
                    }
                }
                .font(RB.text(.subheadline, .bold))
                .frame(minWidth: 44, minHeight: 44)
                .disabled(pinText.isEmpty)
            }
            .padding(.horizontal, RB.m)
            .rbInner()
        }
    }

    private var breathCard: some View {
        section("Breathwork & heart", symbol: "wind") {
            // Opt-in: nothing is filled in until you turn breathwork on for this hug.
            Toggle(isOn: $logBreath.animation(.snappy)) {
                Text("Log a breathwork session").font(RB.text(.subheadline, .bold))
            }
            .tint(Theme.leaf)
            if !logBreath {
                Text("Off for this hug. Turn it on only if you did a breathwork session.")
                    .font(RB.text(.caption)).foregroundStyle(Theme.textDim)
            }
            if logBreath {
            // 1. Linked Still Pointz / Health sessions (EXIF time → multi-select picker)
            VStack(alignment: .leading, spacing: RB.s) {
                HStack {
                    groupLabel(d.linked.isEmpty ? "Breath sessions" : "\(d.linked.count) linked session\(d.linked.count == 1 ? "" : "s")")
                    Spacer()
                    Button {
                        Task { await openPicker(around: d.date) }
                    } label: {
                        Label(d.linked.isEmpty ? "Find" : "Change", systemImage: "checklist")
                            .font(RB.text(.subheadline, .bold))
                            .frame(minHeight: 44)
                    }
                    .disabled(healthBusy)
                }
                if d.linked.isEmpty && healthBusy {
                    RBSkeletonRow()
                } else if d.linked.isEmpty {
                    Text("No Still Pointz or Health sessions linked. Tap Find to look within an hour of the hug.")
                        .font(RB.text(.footnote)).foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(d.linked) { s in LinkedSessionCard(session: s, compact: true) }
                }
            }

            Divider().overlay(RB.stroke)

            // 2. When + how long
            VStack(alignment: .leading, spacing: RB.s) {
                groupLabel("The hug")
                DatePicker("Started", selection: $d.date, in: ...Date().addingTimeInterval(3600))
                    .font(RB.text(.subheadline))
                HStack(spacing: RB.s) {
                    NumberField(label: "Minutes", value: $d.durationMin)
                    NumberField(label: "Avg heart rate", value: $d.avgHR)
                }
                Menu {
                    ForEach(Self.exercises, id: \.self) { e in Button(e) { d.exercise = e } }
                } label: {
                    HStack {
                        Text("Practice").font(RB.text(.subheadline)).foregroundStyle(Theme.textDim)
                        Spacer()
                        Text(d.exercise.isEmpty ? "Choose" : d.exercise).font(RB.text(.subheadline, .bold))
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, RB.m)
                    .frame(minHeight: 44)
                    .rbInner()
                }
            }

            // 3. Fill from Apple Health (Apple Watch heart data)
            Button {
                Task { await pullFromHealth() }
            } label: {
                HStack(spacing: RB.s) {
                    if healthBusy { ProgressView().controlSize(.small).tint(Theme.glow) } else { Image(systemName: "applewatch") }
                    Text(healthBusy ? "Reading Apple Health…" : (healthMessage.isEmpty ? "Fill from Apple Watch" : "Refresh from Apple Watch"))
                }
            }
            .buttonStyle(RBSecondaryButtonStyle(compact: true))
            .disabled(healthBusy)
            if !healthMessage.isEmpty {
                Text(healthMessage).font(RB.text(.caption)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 4. Heart details (expanded by default)
            DisclosureGroup(isExpanded: $showHeartDetails) {
                LazyVGrid(columns: rbColumns(2, typeSize, spacing: RB.s), spacing: RB.s) {
                    NumberField(label: "Lowest HR", value: $d.minHR)
                    NumberField(label: "Max HR", value: $d.maxHR)
                    NumberField(label: "HR at start", value: $d.hrStart)
                    NumberField(label: "HR at end", value: $d.hrEnd)
                    NumberField(label: "HRV (ms)", value: $d.hrv)
                    NumberField(label: "Breaths / min", value: $d.respRate)
                }
                .padding(.top, RB.s)
            } label: {
                Text(heartSummary).font(RB.text(.subheadline, .bold)).foregroundStyle(Theme.textDim)
            }
            .tint(Theme.glow)
            }
        }
    }

    /// The walk (Roamr / Apple Health), shown as a stat under the hug.
    private var walksCard: some View {
        section("Walks", symbol: "figure.walk", hint: "Walks from Roamr or Apple Health within 2 hours of the hug.") {
            ForEach(d.walks) { w in LinkedWalkCard(walk: w, compact: true) }
            Button { Task { await openWalkPicker() } } label: {
                SyncRoamrLabel(busy: walkBusy, title: d.walks.isEmpty ? "Sync walks" : "Change walks")
            }
            .buttonStyle(.plain)
            .disabled(walkBusy)
            if !walkMessage.isEmpty {
                Text(walkMessage).font(RB.text(.caption)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if d.walks.isEmpty && !WellnessLinks.roamrInstalled && !walkMessage.isEmpty { GetRoamrCard() }
        }
    }

    private var heartSummary: String {
        var parts: [String] = []
        if let a = d.hrStart, let b = d.hrEnd { parts.append(String(format: "HR %+.0f", b - a)) }
        if let v = d.hrv { parts.append(String(format: "HRV %.0f ms", v)) }
        if let r = d.respRate { parts.append(String(format: "%.1f br/min", r)) }
        return parts.isEmpty ? "Heart details" : "Heart details · " + parts.joined(separator: " · ")
    }

    private var groundingCard: some View {
        section("Grounding", symbol: "shoeprints.fill") {
            groundingToggle("Barefoot", "Shoes off, feet on the earth (+25 XP)", "shoeprints.fill", on: $d.barefoot)
            groundingToggle("Feet in water", "Toes in a creek, lake or the ocean (+25 XP)", "drop.fill", on: $d.feetInWater)
            VStack(alignment: .leading, spacing: RB.s) {
                groupLabel("Where the tree stands")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RB.s) { waterChips }
                    VStack(spacing: RB.s) { waterChips }
                }
            }
        }
    }

    @ViewBuilder private var waterChips: some View {
        waterChip("land", "On land", "tree.fill")
        waterChip("edge", "Water's edge", "water.waves.and.arrow.down")
        waterChip("water", "Water tree", "water.waves")
    }

    private var feelCard: some View {
        section("How it felt", symbol: "sparkles") {
            VStack(spacing: RB.xs) {
                moodRow("Before", value: $d.moodBefore)
                moodRow("After", value: $d.moodAfter)
            }
            TextField("", text: $d.notes, prompt: Text("How did it feel? Anything the tree told you?").foregroundStyle(Theme.textDim), axis: .vertical)
                .lineLimit(3...8)
                .font(RB.text(.body))
                .padding(RB.m)
                .rbInner()
        }
    }

    /// The 28 tags + weather (expanded by default).
    private var tagsCard: some View {
        RBCard {
            DisclosureGroup(isExpanded: $showTags) {
                VStack(alignment: .leading, spacing: RB.m) {
                    FlowLayout(spacing: RB.s) {
                        ForEach(HugTag.all) { t in
                            Button {
                                withAnimation(.snappy) {
                                    if d.tags.contains(t.id) { d.tags.remove(t.id) } else { d.tags.insert(t.id) }
                                }
                            } label: {
                                RBChip(label: t.label, selected: d.tags.contains(t.id))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    groupLabel("Weather")
                    FlowLayout(spacing: RB.s) {
                        ForEach(Self.weathers, id: \.1) { w in
                            Button { d.weather = d.weather == w.1 ? "" : w.1 } label: {
                                RBChip(label: w.1, symbol: w.0, selected: d.weather == w.1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, RB.m)
            } label: {
                HStack(spacing: RB.s) {
                    Image(systemName: "tag.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.glow)
                    Text("Tags & weather").font(RB.text(.headline, .bold)).foregroundStyle(.white)
                    if tagCount > 0 {
                        Text("\(tagCount)").font(RB.text(.caption, .heavy)).monospacedDigit()
                            .foregroundStyle(Theme.forestDeep)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.glow, in: Capsule())
                            .contentTransition(.numericText())
                    }
                }
            }
            .tint(Theme.glow)
        }
    }

    private var tagCount: Int { d.tags.count + (d.weather.isEmpty ? 0 : 1) }

    private func moodRow(_ label: String, value: Binding<Int>) -> some View {
        HStack {
            Text(label).font(RB.text(.subheadline, .bold)).foregroundStyle(Theme.textDim).frame(minWidth: 56, alignment: .leading)
            ForEach(1...5, id: \.self) { i in
                Button { value.wrappedValue = value.wrappedValue == i ? 0 : i } label: {
                    Text(Self.moods[i - 1])
                        .font(.system(size: value.wrappedValue == i ? 30 : 24))
                        .opacity(value.wrappedValue == 0 || value.wrappedValue == i ? 1 : 0.4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label): \(i) of 5")
                .accessibilityAddTraits(value.wrappedValue == i ? .isSelected : [])
            }
        }
        .animation(.spring(response: 0.3), value: value.wrappedValue)
        .sensoryFeedback(.selection, trigger: value.wrappedValue)
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: RB.xs) {
            groupLabel(label)
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(Color.white.opacity(0.35)))
                .font(RB.text(.body, .semibold))
                .padding(.horizontal, RB.m)
                .frame(minHeight: 48)
                .rbInner()
        }
    }

    // MARK: Actions

    private func setup() {
        guard !loaded else { return }
        loaded = true
        if let editing {
            d = HugDraft(editing)
            userLinked = true   // an existing hug keeps its sessions (and its time) unless the picker changes them
            logBreath = !d.linked.isEmpty || !d.exercise.isEmpty || (d.durationMin ?? 0) > 0 || d.respRate != nil || d.avgHR != nil
            // Older hug (no list yet): show the sessions that overlap its time so they can be kept or changed;
            // refresh the data of the ones already linked.
            Task {
                let list = d.hasLinkList ? d.linked : await HugSessions.overlapping(editing)
                let rich = await HugSessions.enrich(list)
                if !d.hasLinkList { d.hasLinkList = true }
                d.linked = rich
            }
        } else if let watchHug {
            d = HugDraft(watch: watchHug)
            logBreath = true
            if let preselectTree { selectTree(preselectTree) } else { userPickedTree = true }
            // The tree was chosen in "Hug from Watch — pick tree" ("New tree" included): only fill the pin.
            Task { await useCurrentLocation(autoPickTree: true, pickTree: false) }
            // HRV, breathing rate and any Still Pointz sessions done during the Watch hug.
            Task { await pullFromHealth(quiet: true, prompt: false) }
        } else {
            Task { await useCurrentLocation(autoPickTree: true) }
            // Your watch's breathwork syncs to Apple Health; grab it straight away (no session sheet yet:
            // a camera-roll photo usually follows and asks around its own time).
            Task { await pullFromHealth(quiet: true, prompt: false) }
            if let prefillAssetID {
                Task {
                    guard let p = await NatureRollPhotos.original(prefillAssetID) else { return }
                    readPhotoMetadata(p.data, info: p.info)
                    let raw = p.data
                    d.treePhoto = await Task.detached(priority: .userInitiated) { ImageTools.compressed(raw) }.value
                    await guessSpecies(p.data)
                }
            }
        }
    }

    private func setCoordinate(_ c: CLLocationCoordinate2D, source: String) {
        d.latitude = c.latitude
        d.longitude = c.longitude
        d.locationSource = source
        errorText = ""
        Task {
            let name = await Geo.placeName(for: c)
            if d.latitude == c.latitude && d.longitude == c.longitude { d.placeName = name }
        }
    }

    /// `autoPickTree`: the automatic lookup on open (quiet, never replaces a pin). `pickTree`: also select the
    /// nearest known tree within 40 m.
    private func useCurrentLocation(autoPickTree: Bool = false, pickTree: Bool = true) async {
        locating = true
        defer { locating = false }
        guard let loc = await fetcher.current() else {
            if !autoPickTree { errorText = "Couldn't get your location. Check that Rootbound has Location access in Settings." }
            return
        }
        // Don't overwrite a pin the user already chose (or a photo's) while we were waiting.
        if autoPickTree && d.coordinate != nil { return }
        setCoordinate(loc.coordinate, source: "GPS ±\(Int(loc.horizontalAccuracy)) m")
        if autoPickTree, pickTree, !userPickedTree, d.treeID == nil { autoPickNearestTree() }
    }

    /// Select the known tree within 40 m of the pin (automatic picks only; a tapped tree is never replaced).
    private func autoPickNearestTree() {
        if let first = nearbyTrees.first, let dist = first.1, dist < 40 {
            let t = first.0
            d.treeID = t.id
            d.treeName = t.name
            d.species = t.species
            autoPickedTree = true
        } else if autoPickedTree {
            // The earlier automatic pick doesn't match the new pin: back to a new tree.
            d.treeID = nil
            d.treeName = ""
            d.species = ""
            autoPickedTree = false
        }
    }

    private func readPhotoMetadata(_ data: Data, info: PhotoAssetInfo? = nil) {
        let props = CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
        // EXIF first; the Photos library's own date / place when the file carries none.
        if editing == nil, !d.fromWatch, let shot = Self.photoDate(props) ?? info?.date {
            d.date = shot
            Task { await pullFromHealth(quiet: true, pickAround: shot) }
        }
        var coord: CLLocationCoordinate2D? = nil
        if let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any],
           var lat = (gps[kCGImagePropertyGPSLatitude as String] as? NSNumber)?.doubleValue,
           var lng = (gps[kCGImagePropertyGPSLongitude as String] as? NSNumber)?.doubleValue {
            if (gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased() == "S" { lat = -abs(lat) }
            if (gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased() == "W" { lng = -abs(lng) }
            if !(lat == 0 && lng == 0) { coord = CLLocationCoordinate2D(latitude: lat, longitude: lng) }
        }
        if let c = coord ?? info?.coordinate {
            photoCoord = c
            // A photo's own location beats "where I'm sitting now", but never a pin the user pasted.
            if d.locationSource != "Pasted pin" {
                setCoordinate(c, source: "From photo")
                // Logged later from the camera roll: the photo's spot, not where the phone is now, says which tree.
                if editing == nil, !userPickedTree, d.treeID == nil || autoPickedTree { autoPickNearestTree() }
            }
        }
    }

    private func guessSpecies(_ data: Data) async {
        withAnimation(.snappy) { guessing = true; guesses = []; guessNote = "" }
        let r = await SpeciesGuesser.guess(from: data)
        withAnimation(.snappy) {
            guessing = false
            guesses = r.guesses
            if r.guesses.isEmpty {
                guessNote = r.looksLikeTree
                    ? "Can't tell the exact species from this one. For a sharper ID, open the photo in Photos, swipe up and tap Look Up Plant."
                    : "That doesn't look much like a tree to me. Try a shot of the trunk and leaves."
            } else if d.species.isEmpty, let top = r.guesses.first, top.confidence >= 0.5 {
                d.species = top.name
                guessNote = "Best guess filled in. Tap another if it's wrong."
            }
        }
    }

    private func groundingToggle(_ title: String, _ detail: String, _ symbol: String, on: Binding<Bool>) -> some View {
        Button {
            withAnimation(.snappy) { on.wrappedValue.toggle() }
        } label: {
            HStack(spacing: RB.m) {
                Image(systemName: symbol).font(.title3).frame(width: 28)
                    .symbolEffect(.bounce, value: on.wrappedValue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(RB.text(.subheadline, .bold))
                    Text(detail).font(RB.text(.caption)).opacity(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: RB.s)
                Image(systemName: on.wrappedValue ? "checkmark.circle.fill" : "circle").font(.title3)
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(on.wrappedValue ? Theme.glow : .white)
            .padding(RB.m)
            .frame(minHeight: 56)
            .rbInner(on.wrappedValue ? Theme.leaf.opacity(0.22) : RB.innerFill)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }

    private func waterChip(_ value: String, _ label: String, _ symbol: String) -> some View {
        let on = d.waterSetting == value
        return Button {
            withAnimation(.snappy) { d.waterSetting = on ? "" : value }
        } label: {
            VStack(spacing: RB.xs) {
                Image(systemName: symbol).font(.headline)
                Text(label).font(RB.text(.caption, .bold)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.vertical, RB.xs)
            .foregroundStyle(on ? Theme.glow : .white)
            .rbInner(on ? Theme.leaf.opacity(0.22) : RB.innerFill)
            .overlay(RoundedRectangle(cornerRadius: RB.inner, style: .continuous).strokeBorder(on ? Theme.glow.opacity(0.6) : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// When the photo was taken, from its EXIF data (with its time-zone offset when present).
    static func photoDate(_ props: [String: Any]) -> Date? {
        guard let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let raw = (exif[kCGImagePropertyExifDateTimeOriginal as String] ?? exif[kCGImagePropertyExifDateTimeDigitized as String]) as? String
        else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if let off = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String {
            f.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let d = f.date(from: raw + off) { return d }
        }
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.timeZone = .current
        return f.date(from: raw)
    }

    /// The multi-select sheet for sessions within an hour of `date`. Already-linked ones stay checked; when
    /// nothing is linked yet, every session found is preselected.
    private func openPicker(around date: Date) async {
        healthBusy = true
        var found = await HugSessions.candidates(near: date)
        healthBusy = false
        for s in d.linked where !found.contains(where: { $0.sameSession(as: s) }) { found.append(s) }
        guard !found.isEmpty else {
            healthMessage = "No Still Pointz or Health breath sessions within an hour of \(date.formatted(date: .omitted, time: .shortened))."
            return
        }
        // Keep the linked copies (with their data) in the list so their ids stay checked.
        let list = found.map { f in d.linked.first(where: { $0.sameSession(as: f) }) ?? f }
        let selected = d.linked.isEmpty ? Set(list.map(\.id)) : Set(list.filter { s in d.linked.contains { $0.id == s.id } }.map(\.id))
        picker = SessionPickRequest(around: date, candidates: list, selected: selected)
    }

    /// "Sync Roamr": walks overlapping or within ±2 h of the hug. Attached ones stay checked; when none are
    /// attached yet, the ones that overlap the hug itself are preselected.
    private func openWalkPicker() async {
        walkBusy = true
        var found = await RoamrWalks.candidates(start: d.date, minutes: d.durationMin ?? 12)
        walkBusy = false
        for w in d.walks where !found.contains(where: { $0.sameWalk(as: w) }) { found.append(w) }
        guard !found.isEmpty else {
            walkMessage = "No walks within 2 hours of \(d.date.formatted(date: .omitted, time: .shortened)). Record one with Roamr, or any app that saves walks to Apple Health."
            return
        }
        walkMessage = ""
        let list = found.map { f in d.walks.first(where: { $0.sameWalk(as: f) }) ?? f }
        let hugEnd = d.date.addingTimeInterval(max(d.durationMin ?? 12, 1) * 60)
        let selected = d.walks.isEmpty
            ? Set(list.filter { $0.start <= hugEnd && $0.end >= d.date }.map(\.id))
            : Set(list.filter { s in d.walks.contains { $0.id == s.id } }.map(\.id))
        walkPicker = WalkPickRequest(around: d.date, candidates: list, selected: selected)
    }

    /// Link the chosen sessions; the hug then takes their time span (unless it was timed on the Watch) and heart data.
    private func applyLinked(_ chosen: [LinkedSession]) async {
        autoLinked = false
        userLinked = true
        d.hasLinkList = true
        d.linked = chosen.sorted { $0.start < $1.start }
        if let first = d.linked.first, !d.fromWatch {
            d.date = first.start
            d.durationMin = (d.linked.totalMinutes * 10).rounded() / 10
        }
        let label = chosen.isEmpty ? nil : "\(chosen.count) session\(chosen.count == 1 ? "" : "s") (\(Format.minutes((d.linked.totalMinutes * 10).rounded() / 10)))"
        await pullFromHealth(quiet: true, skipSession: true, label: label)
        let rich = await HugSessions.enrich(d.linked)
        if rich.map(\.id) == d.linked.map(\.id) { d.linked = rich }
    }

    private func pullFromHealth(quiet: Bool = false, pickAround: Date? = nil, skipSession: Bool = false, label: String? = nil,
                                prompt: Bool = true) async {
        // A new hug only pulls breathwork from Health once it's switched on (never filled in on its own).
        if editing == nil, !d.fromWatch, !logBreath { return }
        pullToken += 1
        let token = pullToken
        healthBusy = true
        defer { if token == pullToken { healthBusy = false } }
        let hs = HealthService.shared
        guard hs.isAvailable, await hs.requestAccess() else {
            if !quiet { healthMessage = "Apple Health isn't available. You can type the numbers in." }
            return
        }
        guard token == pullToken else { return }
        var found: [String] = []
        if let label { found.append(label) }
        // A list the user chose stays as it is unless a new photo moves the hug to another time.
        if !skipSession, !(userLinked && pickAround == nil) {
            let around = pickAround ?? d.date
            let near = await HugSessions.candidates(near: around)
            guard token == pullToken else { return }
            if near.isEmpty, pickAround != nil, autoLinked {
                // The photo was taken at another time than "now": the sessions found on open don't belong to it.
                d.linked = []
                if !d.fromWatch, d.durationMin == autoMinutes { d.durationMin = HugDraft().durationMin }
                autoLinked = false
                autoMinutes = nil
            }
            if !near.isEmpty {
                // Every session within the hour is preselected; with several, the sheet opens so any that don't
                // belong can be unchecked. Present only once the photo picker has finished going away.
                d.hasLinkList = true
                d.linked = near.sorted { $0.start < $1.start }
                autoLinked = true
                if !d.fromWatch, let first = d.linked.first {
                    d.date = first.start
                    d.durationMin = (d.linked.totalMinutes * 10).rounded() / 10
                    autoMinutes = d.durationMin
                }
                found.append("\(near.count) breath session\(near.count == 1 ? "" : "s")")
                if near.count > 1 && prompt {
                    let list = d.linked
                    Task {
                        try? await Task.sleep(for: .milliseconds(650))
                        guard token == pullToken else { return }
                        picker = SessionPickRequest(around: around, candidates: list, selected: Set(list.map(\.id)))
                    }
                } else if near.count > 1 {
                    found.append("tap Change to review them")
                }
            }
        }
        let start = d.date
        let end = d.date.addingTimeInterval(max(1, d.durationMin ?? 12) * 60)
        var hrFound: HealthService.HeartStats? = nil
        if !(d.fromWatch && d.avgHR != nil) { hrFound = await hs.heartRate(from: start, to: end) }
        let st = await hs.breathStats(from: start, to: end)
        let rrFound = await hs.respiratoryRate(from: start, to: end)
        guard token == pullToken else { return }
        if let hr = hrFound {
            d.avgHR = hr.avg.rounded()
            d.minHR = hr.min.rounded()
            d.maxHR = hr.max.rounded()
            found.append("heart rate (\(hr.samples) readings)")
        }
        if d.hrStart == nil, let a = st.startHR { d.hrStart = a.rounded() }
        if d.hrEnd == nil, let b = st.endHR { d.hrEnd = b.rounded() }
        if let v = st.hrv {
            d.hrv = v.rounded()
            found.append("HRV")
        }
        if let rr = rrFound {
            d.respRate = (rr * 10).rounded() / 10
            found.append("breathing rate")
        }
        if !d.linked.isEmpty {
            let rich = await HugSessions.enrich(d.linked)
            if token == pullToken, rich.map(\.id) == d.linked.map(\.id) { d.linked = rich }
        }
        if found.isEmpty {
            healthMessage = quiet ? "" : "Nothing in Apple Health for that time yet. Your Apple Watch can take a few minutes to sync after a session, so try Refresh in a bit."
        } else {
            healthMessage = "Filled from Apple Health: " + found.joined(separator: ", ") + "."
        }
    }

    private func save() {
        hideKeyboard()
        // New hug with breathwork off: store none of it.
        if editing == nil, !d.fromWatch, !logBreath {
            d.linked = []; d.exercise = ""; d.durationMin = nil
            d.avgHR = nil; d.minHR = nil; d.maxHR = nil; d.respRate = nil
        }
        let all = hugs
        BreathBark.sync(hugs: all)   // count earlier Breath & Bark days first, so only this hug's shows as new
        let levelBefore = GameEngine.level(for: GameEngine.totalXP(hugs: all, activities: activities))
        let badgesBefore = Set(GameEngine.badges(hugs: all, activities: activities).filter(\.earned).map(\.id))

        let hug = editing ?? Hug()
        let newTree = d.treeID == nil
        hug.treeID = d.treeID ?? (editing?.treeID ?? UUID())
        if newTree, editing != nil, trees.contains(where: { $0.id == hug.treeID }) {
            hug.treeID = UUID()   // moved to a brand-new tree while editing
        }
        d.apply(to: hug)
        if editing == nil { Reviews.noteWin() }
        if hug.treeName.isEmpty {
            hug.treeName = newTree ? "Tree #\(trees.count + 1)" : (trees.first { $0.id == hug.treeID }?.name ?? "Tree")
        }
        let isNew = editing == nil
        if isNew {
            hug.leafKey = GameEngine.rollLeaf(for: hug).id
            context.insert(hug)
        }
        // Renaming a tree renames it everywhere.
        for other in all where other.treeID == hug.treeID && other.id != hug.id {
            if other.treeName != hug.treeName { other.treeName = hug.treeName }
            if !hug.species.isEmpty && other.species != hug.species { other.species = hug.species }
        }
        let breakdown = GameEngine.xp(for: hug, existing: all)
        hug.xp = breakdown.total

        do { try context.save() } catch {
            errorText = "Couldn't save: \(error.localizedDescription)"
            return
        }
        if let watchHug { WatchHugInbox.shared.remove(watchHug.id) }
        // Walks weren't looked at in the logger: attach the Roamr / Health walks around this hug now, the same way
        // app-open sync does (no prompt), so the hug page shows them without leaving the app first.
        if !hug.hasWalkList, !DemoData.isOn {
            let ctx = context
            Task { await RoamrWalks.sync([hug], context: ctx) }
        }

        let after = isNew ? all + [hug] : all
        // Hug + a Still Pointz session today = Breath & Bark (bonus XP lives in BreathBark, not in hug.xp).
        let breathBarkNew = BreathBark.sync(hugs: after).contains(WellnessBridge.dayKey(hug.date))
        RootboundWellness.publish(hugs: after)
        let levelAfter = GameEngine.level(for: GameEngine.totalXP(hugs: after, activities: activities))
        let newBadges = GameEngine.badges(hugs: after, activities: activities).filter { $0.earned && !badgesBefore.contains($0.id) }

        if isNew {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let sp = hug.species.lowercased().trimmingCharacters(in: .whitespaces)
            let firstOfSpecies = !sp.isEmpty && !all.contains { $0.id != hug.id && $0.species.lowercased().trimmingCharacters(in: .whitespaces) == sp }
            let r = SpeciesRarity.rarity(for: hug.species)
            var shown = breakdown
            if breathBarkNew { shown.add("Breath & Bark (Still Pointz today)", BreathBark.bonusXP) }
            celebration = CelebrationData(breakdown: shown, leaf: LeafType.find(hug.leafKey), newBadges: newBadges,
                                          levelBefore: levelBefore, levelAfter: levelAfter, treeName: hug.treeName,
                                          rareFind: firstOfSpecies && r > .common ? r : nil, species: hug.species,
                                          event: SeasonalEvent.active(on: hug.date), treeID: hug.treeID,
                                          sessions: hug.linkedSessions, hugNumber: after.count,
                                          treeVisits: after.filter { $0.treeID == hug.treeID }.count)
        } else {
            dismiss()
        }
    }
}


func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

// MARK: - Pieces

struct TreePin: View {
    let photo: Data?
    var size: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            RBPhotoView(data: photo, points: size)
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().stroke(Theme.glow, lineWidth: 3))
                .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            Image(systemName: "triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.glow)
                .rotationEffect(.degrees(180))
                .offset(y: -3)
        }
    }
}

/// Number entry that allows blank (= unknown).
struct NumberField: View {
    let label: String
    @Binding var value: Double?
    var allowNegative = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(RB.text(.caption, .bold)).foregroundStyle(Theme.textDim).lineLimit(2)
            TextField("", text: $text, prompt: Text("Add").foregroundStyle(Color.white.opacity(0.3)))
                .keyboardType(allowNegative ? .numbersAndPunctuation : .decimalPad)
                .font(RB.number(.title3))
                .monospacedDigit()
                .accessibilityLabel(label)
                .focused($focused)
                .onChange(of: text) { _, t in
                    let cleaned = t.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
                    if cleaned.isEmpty { value = nil }
                    else if let v = Double(cleaned), allowNegative || v >= 0 { value = v }
                }
        }
        .padding(RB.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rbInner()
        .onAppear { text = Self.render(value) }
        .onChange(of: value) { _, v in
            if !focused { text = Self.render(v) }
        }
    }

    static func render(_ v: Double?) -> String {
        guard let v else { return "" }
        return v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v)
    }
}

/// When / where the Photos library says a picked photo was taken. Only looked up when the file itself has no
/// EXIF capture time (saved from another app, some edits): then Rootbound asks for library access once.
struct PhotoAssetInfo {
    var date: Date?
    var coordinate: CLLocationCoordinate2D?

    @MainActor
    static func lookup(_ identifier: String?, raw: Data) async -> PhotoAssetInfo? {
        let props = CGImageSourceCreateWithData(raw as CFData, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
        guard HugLogView.photoDate(props) == nil, let identifier else { return nil }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
        return PhotoAssetInfo(date: asset.creationDate, coordinate: asset.location?.coordinate)
    }
}

/// Polaroid-style photo slot: camera or library.
struct PhotoSlot: View {
    let title: String
    let symbol: String
    @Binding var data: Data?
    var tilt: Double = 0
    /// Pro-only slot: when empty, a tap opens the paywall instead of the picker.
    var locked: Bool = false
    var onLocked: () -> Void = {}
    var onPicked: (Data, PhotoAssetInfo?) -> Void

    @State private var item: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var loading = false

    var body: some View {
        if locked && data == nil {
            Button(action: onLocked) { polaroid }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), Rootbound Pro")
        } else {
            picker
        }
    }

    private var picker: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { after { showCamera = true } } label: { Label("Take photo", systemImage: "camera") }
            }
            Button { after { showLibrary = true } } label: { Label("Choose from camera roll", systemImage: "photo.on.rectangle") }
            if data != nil {
                Button(role: .destructive) { data = nil } label: { Label("Remove", systemImage: "trash") }
            }
        } label: {
            polaroid
        }
        .background {
            // Present the picker from a plain view, not from the menu that is still closing (that's what froze it).
            Color.clear
                .photosPicker(isPresented: $showLibrary, selection: $item, matching: .images,
                              preferredItemEncoding: .current, photoLibrary: .shared())
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            loading = true
            Task {
                // .current encoding: the original file (HEIC/JPEG) with its EXIF time and GPS.
                if let raw = try? await newItem.loadTransferable(type: Data.self) {
                    let info = await PhotoAssetInfo.lookup(newItem.itemIdentifier, raw: raw)
                    onPicked(raw, info)
                    // Shrinking a 12–48 MP original takes a moment: off the main thread, so the form stays live.
                    data = await Task.detached(priority: .userInitiated) { ImageTools.compressed(raw) }.value
                }
                loading = false
                item = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(onImage: { raw in
                onPicked(raw, nil)
                loading = true
                Task {
                    data = await Task.detached(priority: .userInitiated) { ImageTools.compressed(raw) }.value
                    loading = false
                }
            }, onClose: { showCamera = false })
            .ignoresSafeArea()
        }
    }

    /// Let the menu finish closing before presenting a picker.
    private func after(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    private var polaroid: some View {
        ZStack(alignment: .bottomLeading) {
            if let data {
                RBCachedPhoto(data: data, points: 200) { RBSkeletonBlock() }
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                Label(title, systemImage: "pencil")
                    .font(RB.text(.caption, .bold)).foregroundStyle(.white)
                    .padding(RB.s)
            } else {
                // A soft shimmer while the picked photo loads (no spinner).
                if loading { RBSkeletonBlock() } else { Color.white.opacity(0.06) }
                VStack(spacing: 6) {
                    if !loading {
                        Image(systemName: symbol).font(.title2.weight(.semibold))
                    }
                    Text(title).font(RB.text(.footnote, .bold))
                    if loading {
                        Text("Loading photo…").font(RB.text(.caption2)).foregroundStyle(Theme.textDim)
                    } else if locked {
                        Label("Pro", systemImage: "lock.fill").font(RB.text(.caption2, .heavy))
                            .foregroundStyle(Theme.gold)
                    } else {
                        Text("Camera or library").font(RB.text(.caption2)).foregroundStyle(Theme.textDim)
                    }
                }
                .foregroundStyle(Theme.glow)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                RoundedRectangle(cornerRadius: RB.inner + 2, style: .continuous)
                    .strokeBorder(Theme.glow.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
        }
        .frame(height: 150)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: RB.inner + 2, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(loading ? "Loading \(title) photo" : data == nil ? "Add \(title) photo" : "\(title) photo, change")
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (Data) -> Void
    var onClose: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage, let data = img.jpegData(compressionQuality: 0.9) {
                parent.onImage(data)
            }
            parent.onClose()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onClose()
        }
    }
}
