import SwiftUI
import SwiftData

/// What the edit sheet is working on.
enum SuppSheet: Identifiable {
    case edit(Supplement)
    case preset(SuppPreset)
    case new
    /// Opened from a pulselab://stack/add link: a confirm sheet, never a silent add.
    case link(StackLink.Draft)

    var id: String {
        switch self {
        case .edit(let s): return "edit-\(s.id.uuidString)"
        case .preset(let p): return "preset-\(p.name)"
        case .new: return "new"
        case .link(let d): return "link-\(d.name)"
        }
    }
}

/// Split a dose like "5000 IU", "1 tablet", "2 scoops", "0.5 capsule" into amount + unit.
struct DoseParts {
    var amount: Double
    var unit: String

    static let units = ["mg", "mcg", "g", "IU", "unit", "mL", "spray", "capsule", "tablet", "softgel", "scoop", "drop", "gummy", "packet"]
    /// Units you count (get an "s" when there's more than one).
    static let countUnits: Set<String> = ["capsule", "tablet", "softgel", "scoop", "drop", "gummy", "packet", "unit", "spray"]

    init(amount: Double, unit: String) { self.amount = amount; self.unit = unit }

    init(_ dose: String) {
        let t = dose.trimmingCharacters(in: .whitespaces)
        var num = ""
        var rest = Substring(t)
        while let c = rest.first, c.isNumber || c == "." || c == "," {
            if c != "," { num.append(c) }
            rest = rest.dropFirst()
        }
        amount = Double(num) ?? 1
        var u = rest.trimmingCharacters(in: .whitespaces)
        if u.isEmpty { u = "tablet" }
        // Match a known unit, ignoring case and a plural "s" ("2 Scoops" -> scoop).
        let low = u.lowercased()
        let single = low.hasSuffix("ies") ? String(low.dropLast(3)) + "y" : (low.hasSuffix("s") && low != "s" ? String(low.dropLast()) : low)
        unit = Self.units.first { $0.lowercased() == low || $0.lowercased() == single } ?? u
    }

    /// Unit as shown on a chip ("units", "sprays" read better than the singular).
    static func unitLabel(_ u: String) -> String {
        switch u {
        case "unit": "units"
        case "spray": "sprays"
        case "capsule": "capsules"
        default: u
        }
    }

    var amountText: String {
        amount == amount.rounded() ? String(Int(amount)) : String(format: "%g", amount)
    }

    var text: String {
        var u = unit
        if Self.countUnits.contains(unit) && amount != 1 { u = unit == "gummy" ? "gummies" : unit + "s" }
        return "\(amountText) \(u)"
    }

    /// One tap of − / +.
    var step: Double {
        switch unit {
        case "mg": return amount < 100 ? 5 : 50
        case "mcg": return amount < 100 ? 10 : 50
        case "g": return amount < 5 ? 0.5 : 1
        case "IU": return amount < 1000 ? 100 : 1000
        case "mL": return amount < 1 ? 0.05 : (amount < 5 ? 0.5 : 5)
        case "unit": return amount < 10 ? 1 : 5
        case "drop", "spray": return 1
        default: return amount < 1 ? 0.5 : (amount < 2 ? 0.5 : 1)
        }
    }

    /// Common amounts for this unit, as one-tap chips.
    var quick: [Double] {
        switch unit {
        case "mg": return [50, 100, 200, 250, 500, 1000]
        case "mcg": return [50, 100, 500, 1000, 2500, 5000]
        case "g": return [1, 2, 3, 5, 10, 20]
        case "IU": return [400, 1000, 2000, 5000, 10000]
        case "mL": return [0.1, 0.25, 0.5, 1, 5, 10]
        case "unit": return [1, 2, 5, 10, 20]
        case "spray": return [1, 2, 3, 4]
        case "drop": return [1, 2, 5, 10]
        default: return [0.5, 1, 2, 3, 4]
        }
    }
}

/// Edit any item in the stack (or one you're about to add from a preset or a link): name, kind, dose with big
/// steppers, unit, route, how often, time of day, and (under More options) start date, cycle, reminder time and
/// vial tracking. It only records what you enter.
struct SuppEditSheet: View {
    let target: SuppSheet
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("suppReminders") private var reminders = false
    @Query private var doses: [SuppDose]

    @State private var item: Supplement?
    @State private var name = ""
    @State private var kind: StackKind = .supplement
    @State private var dose = DoseParts(amount: 1, unit: "tablet")
    @State private var emoji = "💊"
    @State private var time: SuppTime = .morning
    @State private var withFood = false
    @State private var route: StackRoute?
    @State private var rule: StackRepeat = .daily
    @State private var weekdays: Set<Int> = []
    @State private var every = 3
    @State private var hasStart = false
    @State private var start = Date()
    @State private var hasCycle = false
    @State private var cycleOn = 8
    @State private var cycleOff = 4
    @State private var hasReminder = false
    @State private var reminderTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var trackVial = false
    @State private var vialOpened = Date()
    @State private var useWithin = 0
    @State private var showMore = false
    @State private var typingAmount = false
    @State private var amountField = ""
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    private let emojis = ["💊", "💉", "🧪", "🧬", "👃", "🧴", "☀️", "🐟", "🍊", "⚡️", "💪", "🥤", "🧂", "🥬", "✨", "🔥", "🦠", "🛡️", "🌙", "🌿", "😴", "🧲", "🟡", "🍵"]

    private var fromLink: Bool { if case .link = target { return true }; return false }
    private var title: String {
        if fromLink { return item == nil ? String(localized: "Add from link") : String(localized: "Update from link") }
        return item == nil ? String(localized: "Add to stack") : String(localized: "Edit")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if fromLink { linkBanner }
                    nameCard
                    kindPicker
                    doseCard
                    section("UNIT") { unitChips }
                    section("HOW") { routeChips }
                    section("HOW OFTEN") { repeatPicker }
                    section("WHEN") { timeChips }
                    if route == nil || route == .oral { withFoodRow }
                    moreOptions
                    section("ICON") { emojiRow }
                    if let s = item, s.isInjection { siteHistory(s) }
                    if item != nil && !fromLink { deleteButton }
                }
                .padding(20)
                .padding(.bottom, 90)
            }
            .scrollIndicators(.hidden)
            .background(Ember.bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { saveButton }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.foregroundStyle(Ember.dim) }
            }
            .confirmationDialog("Remove \(name) from your stack?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { delete() }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    // MARK: pieces

    private var linkBanner: some View {
        Label {
            Text(item == nil
                 ? "Filled in from a link. Check the details: nothing is added until you tap Add."
                 : "You already have \(item?.name ?? name). The link's details are filled in: nothing changes until you tap Update.")
                .font(Ember.font(13, .medium)).foregroundStyle(Ember.cream)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "link").foregroundStyle(Ember.orange)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ember.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var nameCard: some View {
        HStack(spacing: 14) {
            Text(emoji).font(.system(size: 34))
                .frame(width: 60, height: 60)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            TextField("", text: $name, prompt: Text("Name").foregroundStyle(Ember.dim))
                .font(Ember.font(22, .heavy)).foregroundStyle(Ember.cream)
                .submitLabel(.done)
        }
    }

    private var kindPicker: some View {
        Picker("Kind", selection: $kind.animation(.spring(response: 0.3))) {
            ForEach(StackKind.allCases) { k in Text(k.label).tag(k) }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: kind)
    }

    private var doseCard: some View {
        VStack(spacing: 14) {
            Text("DOSE").font(Ember.font(11, .heavy)).tracking(0.4).foregroundStyle(Ember.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 16) {
                stepButton("minus") { setAmount(max(dose.step >= 1 ? dose.step : min(0.5, dose.step), dose.amount - dose.step)) }
                Group {
                    if typingAmount {
                        TextField("", text: $amountField)
                            .keyboardType(.decimalPad)
                            .focused($amountFocused)
                            .multilineTextAlignment(.center)
                            .onSubmit(commitTyped)
                            .onChange(of: amountFocused) { _, f in if !f { commitTyped() } }
                    } else {
                        Text(dose.amountText)
                            .contentTransition(.numericText())
                            .onTapGesture {
                                amountField = dose.amountText
                                typingAmount = true
                                amountFocused = true
                            }
                    }
                }
                .font(Ember.font(46, .black)).foregroundStyle(Ember.cream)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Amount \(dose.amountText)")
                stepButton("plus") { setAmount(dose.amount + dose.step) }
            }
            Text(dose.text).font(Ember.font(15, .bold)).foregroundStyle(Ember.dim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(dose.quick, id: \.self) { q in
                        let d = DoseParts(amount: q, unit: dose.unit)
                        chip(d.amountText, on: dose.amount == q) { setAmount(q) }
                    }
                }
            }
            Text("Type or tap the amount you use. Pulse Lab only records it.")
                .font(Ember.font(11, .regular)).foregroundStyle(Lab.faint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(Ember.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ember.line))
    }

    private var unitChips: some View {
        let list = DoseParts.units.contains(dose.unit) ? DoseParts.units : [dose.unit] + DoseParts.units
        return SuppFlowChips(items: list) { u in
            chip(DoseParts.unitLabel(u), on: dose.unit == u) {
                withAnimation(.spring(response: 0.3)) { dose.unit = u }
            }
        }
    }

    private var routeChips: some View {
        SuppFlowChips(items: StackRoute.allCases.map(\.rawValue)) { raw in
            chip(StackRoute(rawValue: raw)?.label ?? raw, on: route?.rawValue == raw) {
                withAnimation(.spring(response: 0.3)) { route = route?.rawValue == raw ? nil : StackRoute(rawValue: raw) }
            }
        }
    }

    private var repeatPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SuppFlowChips(items: StackRepeat.allCases.map(\.rawValue)) { raw in
                chip(StackRepeat(rawValue: raw)?.label ?? raw, on: rule.rawValue == raw) {
                    withAnimation(.spring(response: 0.3)) { rule = StackRepeat(rawValue: raw) ?? .daily }
                }
            }
            if rule == .weekdays {
                HStack(spacing: 6) {
                    ForEach(Array(1...7), id: \.self) { (w: Int) in weekdayButton(w) }
                }
                .sensoryFeedback(.selection, trigger: weekdays)
            }
            if rule == .everyN {
                Stepper(value: $every, in: 2...60) {
                    Text("Every \(every) days").font(Ember.font(16, .bold)).foregroundStyle(Ember.cream).monospacedDigit()
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Ember.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if rule == .everyOtherDay || rule == .everyN {
                Text(hasStart ? "Counted from the start date." : "Counted from the day it's added. Set a start date under More options to pick the first day.")
                    .font(Ember.font(12, .regular)).foregroundStyle(Ember.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static let weekdayShort = Calendar(identifier: .gregorian).veryShortWeekdaySymbols
    private static let weekdayFull = Calendar(identifier: .gregorian).weekdaySymbols

    private func weekdayButton(_ w: Int) -> some View {
        let on = weekdays.contains(w)
        return Button {
            if on { weekdays.remove(w) } else { weekdays.insert(w) }
        } label: {
            Text(Self.weekdayShort[w - 1]).font(Ember.font(15, .heavy))
                .foregroundStyle(on ? Color.white : Ember.cream)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { if on { Circle().fill(Ember.fire) } else { Circle().fill(Ember.card) } }
        }
        .buttonStyle(Squish())
        .accessibilityLabel(Self.weekdayFull[w - 1])
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var emojiRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(emojis, id: \.self) { e in
                    Button { emoji = e; UISelectionFeedbackGenerator().selectionChanged() } label: {
                        Text(e).font(.system(size: 26)).padding(8)
                            .background(emoji == e ? Ember.orange.opacity(0.3) : Ember.card,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(e)
                    .accessibilityAddTraits(emoji == e ? .isSelected : [])
                }
            }
        }
    }

    private var timeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SuppTime.allCases) { t in
                    Button {
                        withAnimation(.spring(response: 0.3)) { time = t }
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Label(t.rawValue, systemImage: t.symbol)
                            .font(Ember.font(14, .bold))
                            .foregroundStyle(time == t ? Color.white : Ember.cream)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background {
                                if time == t { Capsule().fill(Ember.fire) } else { Capsule().fill(Ember.card) }
                            }
                            .overlay(Capsule().strokeBorder(time == t ? Color.clear : Ember.line))
                    }
                    .buttonStyle(Squish())
                }
            }
        }
    }

    private var withFoodRow: some View {
        Toggle(isOn: $withFood) {
            Label("Take with food", systemImage: "fork.knife").font(Ember.font(16, .bold)).foregroundStyle(Ember.cream)
        }
        .tint(Ember.orange)
        .padding(16)
        .background(Ember.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// Start date, cycle, reminder time and vial: hidden until asked for (or already set).
    private var moreOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.spring(response: 0.35)) { showMore.toggle() } } label: {
                HStack {
                    Label("More options", systemImage: "slider.horizontal.below.rectangle")
                        .font(Ember.font(16, .bold)).foregroundStyle(Ember.cream)
                    Spacer()
                    Text(moreSummary).font(Ember.font(12, .medium)).foregroundStyle(Ember.dim).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Ember.dim)
                        .rotationEffect(.degrees(showMore ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Start date, cycle, reminder time and vial")
            if showMore {
                VStack(alignment: .leading, spacing: 14) {
                    optionToggle("Start date", "calendar", $hasStart)
                    if hasStart {
                        DatePicker("Starts", selection: $start, displayedComponents: .date)
                            .font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream)
                    }
                    Divider().overlay(Ember.line)
                    optionToggle("On/off cycle", "arrow.triangle.2.circlepath", $hasCycle)
                    if hasCycle {
                        Stepper(value: $cycleOn, in: 1...52) {
                            Text("\(cycleOn) weeks on").font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream).monospacedDigit()
                        }
                        Stepper(value: $cycleOff, in: 1...52) {
                            Text("\(cycleOff) weeks off").font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream).monospacedDigit()
                        }
                        if let c = previewSchedule.cycle(on: Day.key(Date())) {
                            Text(c.on ? "Today: cycle week \(c.week) of \(c.of)" : "Today: off week \(c.week) of \(c.of)")
                                .font(Ember.font(13, .bold)).foregroundStyle(Ember.orange)
                        } else {
                            Text("The cycle starts on the start date (or the day it's added).")
                                .font(Ember.font(12, .regular)).foregroundStyle(Ember.dim)
                        }
                    }
                    Divider().overlay(Ember.line)
                    optionToggle("Reminder time", "bell.fill", $hasReminder)
                    if hasReminder {
                        DatePicker("Remind me at", selection: $reminderTime, displayedComponents: .hourAndMinute)
                            .font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream)
                            .onChange(of: reminderTime) { _, t in time = SuppTime.forHour(Calendar.current.component(.hour, from: t)) }
                        Text(reminders ? "One reminder on each day it's due." : "One reminder on each day it's due, once Reminders is on in the Stack tab.")
                            .font(Ember.font(12, .regular)).foregroundStyle(Ember.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider().overlay(Ember.line)
                    optionToggle("Track vial or bottle", "testtube.2", $trackVial)
                    if trackVial {
                        DatePicker("Opened", selection: $vialOpened, in: ...Date(), displayedComponents: .date)
                            .font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream)
                        Stepper(value: $useWithin, in: 0...365) {
                            Text(useWithin == 0 ? "Use within: not set" : "Use within \(useWithin) days")
                                .font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream).monospacedDigit()
                        }
                        if useWithin > 0 {
                            Text(reminders ? "You'll get a reminder when that many days have passed." : "With Reminders on, you'll get a reminder when that many days have passed.")
                                .font(Ember.font(12, .regular)).foregroundStyle(Ember.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .background(Ember.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ember.line))
    }

    private var moreSummary: String {
        var parts: [String] = []
        if hasStart { parts.append(String(localized: "start")) }
        if hasCycle { parts.append(String(localized: "cycle")) }
        if hasReminder { parts.append(reminderTime.formatted(date: .omitted, time: .shortened)) }
        if trackVial { parts.append(String(localized: "vial")) }
        return parts.joined(separator: " · ")
    }

    private var previewSchedule: StackSchedule {
        StackSchedule(rule: rule, weekdays: weekdays, every: every,
                      anchor: hasStart ? Day.key(start) : Day.key(item?.createdAt ?? Date()),
                      cycleOn: hasCycle ? cycleOn : 0, cycleOff: hasCycle ? cycleOff : 0)
    }

    private func optionToggle(_ label: LocalizedStringKey, _ symbol: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on.animation(.spring(response: 0.3))) {
            Label(label, systemImage: symbol).font(Ember.font(15, .bold)).foregroundStyle(Ember.cream)
        }
        .tint(Ember.orange)
        .sensoryFeedback(.selection, trigger: on.wrappedValue)
    }

    /// Where the last few injections were logged.
    private func siteHistory(_ s: Supplement) -> some View {
        let recent = doses.filter { $0.suppID == s.id && !$0.site.isEmpty }.sorted { $0.takenAt > $1.takenAt }.prefix(8)
        return section("RECENT SITES") {
            if recent.isEmpty {
                Text("Pick a site when you check it off and it shows up here.")
                    .font(Ember.font(13, .regular)).foregroundStyle(Ember.dim)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(recent), id: \.persistentModelID) { d in
                        HStack {
                            Text(InjectionSite(rawValue: d.site)?.label ?? d.site).font(Ember.font(14, .bold)).foregroundStyle(Ember.cream)
                            Spacer()
                            Text(d.takenAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .font(Ember.font(13, .medium)).foregroundStyle(Ember.dim)
                        }
                    }
                }
            }
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            Label("Remove from stack", systemImage: "trash")
                .font(Ember.font(15, .bold)).foregroundStyle(Ember.pink)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Ember.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(Squish())
    }

    private var saveButton: some View {
        Button(action: save) {
            Text(item == nil ? "Add · \(dose.text)" : (fromLink ? "Update · \(dose.text)" : "Save · \(dose.text)"))
                .font(Ember.font(18, .heavy)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Ember.fire, in: Capsule())
        }
        .buttonStyle(Squish())
        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        .opacity(name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    // MARK: helpers

    private func section<C: View>(_ label: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(Ember.font(11, .heavy)).tracking(0.4).foregroundStyle(Ember.orange)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func stepButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Ember.fire, in: Circle())
        }
        .buttonStyle(Squish())
        .accessibilityLabel(symbol == "plus" ? "More" : "Less")
    }

    private func chip(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(Ember.font(15, .bold))
                .foregroundStyle(on ? Color.white : Ember.cream)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .frame(minHeight: 44)
                .background {
                    if on { Capsule().fill(Ember.fire) } else { Capsule().fill(Ember.card) }
                }
                .overlay(Capsule().strokeBorder(on ? Color.clear : Ember.line))
        }
        .buttonStyle(Squish())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func setAmount(_ v: Double) {
        typingAmount = false
        let clean = (v * 100).rounded() / 100
        withAnimation(.spring(response: 0.25)) { dose.amount = max(0.01, clean) }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func commitTyped() {
        guard typingAmount else { return }
        if let v = Double(amountField.replacingOccurrences(of: ",", with: ".")), v > 0 { dose.amount = v }
        typingAmount = false
    }

    private func fill(from s: Supplement) {
        name = s.name; dose = DoseParts(s.dose); emoji = s.emoji; time = s.time; withFood = s.withFood
        kind = s.kind; route = s.route; rule = s.repeatRule; weekdays = s.weekdaySet; every = max(2, s.repeatEvery)
        hasStart = StackSchedule.ordinal(s.startDay) != nil
        if hasStart { start = Day.date(s.startDay) }
        hasCycle = s.cycleOnWeeks > 0 && s.cycleOffWeeks > 0
        if hasCycle { cycleOn = s.cycleOnWeeks; cycleOff = s.cycleOffWeeks }
        hasReminder = s.hasReminderTime
        if hasReminder {
            reminderTime = Calendar.current.date(bySettingHour: s.reminderMinute / 60, minute: s.reminderMinute % 60, second: 0, of: Date()) ?? reminderTime
        }
        trackVial = StackSchedule.ordinal(s.vialOpenedDay) != nil
        if trackVial { vialOpened = Day.date(s.vialOpenedDay) }
        useWithin = s.vialUseWithinDays
    }

    private func load() {
        switch target {
        case .edit(let s):
            item = s
            fill(from: s)
        case .preset(let p):
            name = p.name; dose = DoseParts(p.dose); emoji = p.emoji; time = p.time; withFood = false
        case .new:
            name = ""; dose = DoseParts(amount: 1, unit: "capsule"); emoji = "💊"; time = .morning; withFood = false
        case .link(let d):
            let all = (try? context.fetch(FetchDescriptor<Supplement>())) ?? []
            if let s = all.first(where: { $0.name.lowercased() == d.name.lowercased() }) {
                item = s
                fill(from: s)
            } else {
                name = d.name; dose = DoseParts(amount: 1, unit: "capsule"); emoji = "💊"; time = .morning
            }
            apply(d)
        }
        showMore = hasStart || hasCycle || hasReminder || trackVial
    }

    /// A link's values win over what's there; anything the link leaves out stays as it was.
    private func apply(_ d: StackLink.Draft) {
        if let k = d.kind { kind = k }
        if let u = d.unit { dose.unit = u }
        if let a = d.amount { dose.amount = a }
        if let r = d.route { route = r }
        if let r = d.rule { rule = r }
        if let n = d.every, n > 2 { every = n }
        if let w = d.weekdays { weekdays = w }
        if let t = d.time {
            hasReminder = true
            reminderTime = Calendar.current.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: Date()) ?? reminderTime
            time = SuppTime.forHour(t / 60)
        }
        if let s = d.start { hasStart = true; start = Day.date(s) }
        if let on = d.cycleOn, let off = d.cycleOff { hasCycle = true; cycleOn = on; cycleOff = off }
        if let e = d.emoji { emoji = e }
        else if item == nil {
            emoji = route?.isInjection == true ? "💉" : (route == .nasal ? "👃" : (kind == .peptide ? "🧪" : emoji))
        }
    }

    private func write(_ s: Supplement) {
        s.dose = dose.text; s.emoji = emoji; s.timeRaw = time.rawValue; s.withFood = (route == nil || route == .oral) && withFood
        s.kindRaw = kind.rawValue
        s.routeRaw = route?.rawValue ?? ""
        s.repeatRaw = rule.rawValue
        s.repeatWeekdays = weekdays.sorted().map(String.init).joined(separator: ",")
        s.repeatEvery = rule == .everyN ? every : (rule == .everyOtherDay ? 2 : s.repeatEvery)
        s.startDay = hasStart ? Day.key(start) : ""
        s.cycleOnWeeks = hasCycle ? cycleOn : 0
        s.cycleOffWeeks = hasCycle ? cycleOff : 0
        if hasReminder {
            let c = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
            s.reminderMinute = (c.hour ?? 8) * 60 + (c.minute ?? 0)
        } else {
            s.reminderMinute = -1
        }
        s.vialOpenedDay = trackVial ? Day.key(vialOpened) : ""
        s.vialUseWithinDays = trackVial ? useWithin : 0
    }

    private func save() {
        commitTyped()
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if let s = item {
            // Edits apply from now on; past check-offs (SuppDose) only reference the id, so history is untouched.
            s.name = n
            write(s)
        } else {
            let all = (try? context.fetch(FetchDescriptor<Supplement>())) ?? []
            let s = Supplement(name: n, dose: dose.text, emoji: emoji, time: time, order: (all.map(\.order).max() ?? -1) + 1)
            write(s)
            context.insert(s)
        }
        try? context.save()
        afterChange()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    private func delete() {
        guard let s = item else { return }
        context.delete(s)
        try? context.save()
        afterChange()
        dismiss()
    }

    private func afterChange() {
        if reminders {
            let all = (try? context.fetch(FetchDescriptor<Supplement>(sortBy: [SortDescriptor(\.order)]))) ?? []
            Reminders.update(on: true, supps: all)
        }
    }
}

/// Simple wrapping row of chips.
struct SuppFlowChips<Content: View>: View {
    let items: [String]
    let content: (String) -> Content

    var body: some View {
        SuppFlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct SuppFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
