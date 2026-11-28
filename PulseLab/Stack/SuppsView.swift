import SwiftUI
import SwiftData
import UserNotifications

/// Who is being checked off with details (dose, time, site).
struct StackLogTarget: Identifiable {
    let supp: Supplement
    let day: String
    var id: String { "\(supp.id.uuidString)-\(day)" }
}

/// Everything the Stack screen needs about the check-offs, worked out once per render.
struct StackIndex {
    let byItem: [UUID: [String: SuppDose]]
    let schedules: [UUID: StackSchedule]

    init(supps: [Supplement], doses: [SuppDose]) {
        var by: [UUID: [String: SuppDose]] = [:]
        for d in doses { by[d.suppID, default: [:]][d.day] = d }
        byItem = by
        var sched: [UUID: StackSchedule] = [:]
        for s in supps { sched[s.id] = s.schedule(firstDose: by[s.id]?.keys.min()) }
        schedules = sched
    }

    func dose(_ s: Supplement, on day: String) -> SuppDose? { byItem[s.id]?[day] }
    func schedule(_ s: Supplement) -> StackSchedule { schedules[s.id] ?? s.schedule() }
    func isDue(_ s: Supplement, on day: String) -> Bool { schedule(s).isDue(day) }
    func takenDays(_ s: Supplement) -> Set<String> { Set(byItem[s.id]?.keys.map { $0 } ?? []) }
    func adherenceItems(_ supps: [Supplement]) -> [StackAdherence.Item] {
        supps.map { StackAdherence.Item(schedule: schedule($0), taken: takenDays($0)) }
    }
}

/// Daily checklist: the items due on the chosen day, tap to check off. Items on other schedules (every other day,
/// some weekdays, every N days, off weeks of a cycle) only show on the days they're due.
struct SuppsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Supplement.order) private var supps: [Supplement]
    @Query private var doses: [SuppDose]
    @AppStorage("suppReminders") private var reminders = false
    @State private var editing = false
    @State private var celebrate = 0
    @State private var day = Day.key(Date())
    @State private var sheet: SuppSheet?
    @State private var logging: StackLogTarget?
    @State private var showNotDue = false
    @State private var tick = 0

    var body: some View {
        let ix = StackIndex(supps: supps, doses: doses)
        let due = supps.filter { ix.isDue($0, on: day) || ix.dose($0, on: day) != nil }
        let notDue = supps.filter { !ix.isDue($0, on: day) && ix.dose($0, on: day) == nil }
        ZStack {
            EmberBackground()
            ScrollView {
                VStack(spacing: 20) {
                    header
                    dayPicker
                    if supps.isEmpty { emptyState } else {
                        progressCard(ix, due: due)
                        weekDots(ix)
                        StackInsightsCard(supps: supps, doses: doses)
                        InsightsButton()
                        if due.isEmpty { nothingDue }
                        ForEach(SuppTime.allCases) { time in group(time, items: due, ix) }
                        if !notDue.isEmpty { notDueSection(notDue, ix) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 140)
            }
            .scrollIndicators(.hidden)
            Confetti(trigger: celebrate)
        }
        .sensoryFeedback(.selection, trigger: tick)
        .sheet(isPresented: $editing) { StackEditor().presentationDetents([.large]) }
        .sheet(item: $sheet) { SuppEditSheet(target: $0).presentationDetents([.large]) }
        .sheet(item: $logging) { t in
            StackLogSheet(supp: t.supp, day: t.day) { dose, at, site in log(t.supp, day: t.day, dose: dose, at: at, site: site) }
                .presentationDetents([.large])
        }
        .onAppear {
            day = Day.key(Date())
            takePendingLink()
            // Keeps the rolling window of per-day reminders filled (no new permission prompt: only when already on).
            if reminders { Reminders.update(on: true, supps: supps) }
        }
        .onReceive(NotificationCenter.default.publisher(for: StackLinkPending.note)) { _ in takePendingLink() }
    }

    private func takePendingLink() {
        guard let d = StackLinkPending.take() else { return }
        editing = false
        // Let the tab switch settle before the sheet comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = .link(d) }
    }

    private var onlySupplements: Bool { supps.allSatisfy { $0.kind == .supplement } }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("DAILY STACK · SYNCED TO HEALTH").font(Ember.font(11, .heavy)).tracking(0.4).foregroundStyle(Ember.fire)
                Text(onlySupplements ? "Supplements" : "Stack").font(Ember.font(28, .heavy)).foregroundStyle(Ember.cream)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            Button { editing = true } label: {
                Label(supps.isEmpty ? "Add" : "Edit", systemImage: supps.isEmpty ? "plus" : "slider.horizontal.3")
                    .font(Ember.font(14, .bold)).foregroundStyle(Ember.cream)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(minHeight: 44)
                    .background(Ember.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Ember.line))
            }
            .buttonStyle(Squish())
        }
        .padding(.top, 6)
    }

    private var isToday: Bool { day == Day.key(Date()) }

    /// Flip between days so a missed dose can be checked off (or unchecked) after the fact.
    private var dayPicker: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.snappy) { day = Day.shift(day, by: -1) } } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                    .frame(width: 44, height: 44).background(Ember.card, in: Circle())
            }
            .buttonStyle(Squish()).accessibilityLabel("Previous day")
            Text(dayTitle).font(Ember.font(15, .heavy)).foregroundStyle(isToday ? Ember.cream : Ember.orange)
                .frame(maxWidth: .infinity).contentTransition(.numericText())
            Button { withAnimation(.snappy) { day = Day.shift(day, by: 1) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold))
                    .frame(width: 44, height: 44).background(Ember.card, in: Circle())
            }
            .buttonStyle(Squish()).disabled(isToday).opacity(isToday ? 0.35 : 1).accessibilityLabel("Next day")
            if !isToday {
                Button { withAnimation(.snappy) { day = Day.key(Date()) } } label: {
                    Text("Today").font(Ember.font(13, .bold)).foregroundStyle(Ember.cream)
                        .padding(.horizontal, 12).frame(minHeight: 44).background(Ember.card, in: Capsule())
                }
                .buttonStyle(Squish())
            }
        }
        .foregroundStyle(Ember.cream)
        .padding(.top, 10)
    }

    private var dayTitle: String {
        if isToday { return String(localized: "Today") }
        if day == Day.shift(Day.key(Date()), by: -1) { return String(localized: "Yesterday") }
        return Day.date(day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func progressCard(_ ix: StackIndex, due: [Supplement]) -> some View {
        let dueCount = due.filter { ix.isDue($0, on: day) }.count
        let takenCount = due.filter { ix.isDue($0, on: day) && ix.dose($0, on: day) != nil }.count
        let allDone = dueCount > 0 && takenCount == dueCount
        let streak = StackAdherence.streak(ix.adherenceItems(supps), today: Day.key(Date()))
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Ember.card, lineWidth: 10)
                Circle().trim(from: 0, to: dueCount == 0 ? 0 : Double(takenCount) / Double(dueCount))
                    .stroke(Ember.fire, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.5, dampingFraction: 0.75), value: takenCount)
                Text(allDone ? "✓" : (dueCount == 0 ? "–" : "\(takenCount)/\(dueCount)"))
                    .font(Ember.font(allDone ? 28 : 18, .black)).foregroundStyle(Ember.cream)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 74, height: 74)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dueCount == 0 ? "Nothing due" : "\(takenCount) of \(dueCount) taken")
            VStack(alignment: .leading, spacing: 4) {
                Text(dueCount == 0 ? String(localized: "Nothing due \(isToday ? String(localized: "today") : dayTitle)")
                     : (allDone ? String(localized: "Stack complete") : String(localized: "\(dueCount - takenCount) left \(isToday ? String(localized: "today") : dayTitle)")))
                    .font(Ember.font(20, .heavy)).foregroundStyle(Ember.cream)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill").foregroundStyle(Ember.fire).accessibilityHidden(true)
                    Text(streak == 1 ? "1 day streak" : "\(streak) day streak").font(Ember.font(14, .bold)).foregroundStyle(Ember.dim)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)
                Toggle(isOn: $reminders) {
                    Text("Reminders").font(Ember.font(13, .bold)).foregroundStyle(Ember.dim)
                }
                .tint(Ember.orange)
                .onChange(of: reminders) { _, on in Reminders.update(on: on, supps: supps) }
            }
        }
        .padding(16)
        .background(Ember.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ember.line))
    }

    /// Last 7 days: full dot = everything due was taken, ring = partial, dash = nothing due.
    private func weekDots(_ ix: StackIndex) -> some View {
        HStack(spacing: 0) {
            ForEach((0..<7).reversed(), id: \.self) { back in
                let d = Day.shift(Day.key(Date()), by: -back)
                let dueItems = supps.filter { ix.isDue($0, on: d) }
                let n = dueItems.filter { ix.dose($0, on: d) != nil }.count
                VStack(spacing: 6) {
                    Text(Day.date(d).formatted(.dateTime.weekday(.narrow))).font(Ember.font(11, .heavy)).foregroundStyle(Ember.dim)
                    ZStack {
                        if dueItems.isEmpty {
                            Capsule().fill(Ember.line).frame(width: 10, height: 2)
                        } else {
                            Circle().stroke(Ember.line, lineWidth: 2)
                            if n == dueItems.count { Circle().fill(Ember.fire) }
                            else if n > 0 { Circle().trim(from: 0, to: Double(n) / Double(dueItems.count)).stroke(Ember.orange, lineWidth: 3).rotationEffect(.degrees(-90)) }
                        }
                    }
                    .frame(width: 22, height: 22)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Day.date(d).formatted(.dateTime.weekday(.wide)))
                .accessibilityValue(dueItems.isEmpty ? "Nothing due" : "\(n) of \(dueItems.count) taken")
            }
        }
    }

    private var nothingDue: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal").font(.system(size: 30, weight: .semibold)).foregroundStyle(Ember.orange)
                .accessibilityHidden(true)
            Text(isToday ? "Nothing due today" : "Nothing was due this day").font(Ember.font(17, .heavy)).foregroundStyle(Ember.cream)
            Text("Items on other schedules show up on the days they're due.")
                .font(Ember.font(13, .medium)).foregroundStyle(Ember.dim).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    @ViewBuilder private func group(_ time: SuppTime, items all: [Supplement], _ ix: StackIndex) -> some View {
        let items = all.filter { $0.time == time }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(time.rawValue, systemImage: time.symbol).font(Ember.font(16, .heavy)).foregroundStyle(Ember.cream)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { s in row(s, ix) }
            }
        }
    }

    /// One line under the name: dose, route, schedule, cycle week, vial, with food; or what was logged.
    private func subtitle(_ s: Supplement, _ ix: StackIndex, done: SuppDose?) -> String {
        if let d = done {
            var parts = [d.doseTaken.isEmpty ? s.dose : d.doseTaken]
            parts.append(d.takenAt.formatted(date: .omitted, time: .shortened))
            if let site = InjectionSite(rawValue: d.site) { parts.append(site.label) }
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let sched = ix.schedule(s)
        var parts = [s.dose]
        if let r = s.route, r != .oral { parts.append(r.short) }
        if !sched.isPlainDaily { parts.append(sched.summary.components(separatedBy: " · ").first ?? "") }
        if let c = sched.cycle(on: day), c.on { parts.append(String(localized: "cycle wk \(c.week) of \(c.of)")) }
        if s.hasReminderTime {
            let t = Calendar.current.date(bySettingHour: s.reminderMinute / 60, minute: s.reminderMinute % 60, second: 0, of: Date()) ?? Date()
            parts.append(t.formatted(date: .omitted, time: .shortened))
        }
        if s.withFood { parts.append(String(localized: "with food")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func vialLine(_ s: Supplement) -> (text: String, past: Bool)? {
        guard let v = StackVial.status(opened: s.vialOpenedDay, useWithin: s.vialUseWithinDays, today: day) else { return nil }
        if v.past { return (String(localized: "Vial opened \(v.day - 1) days ago · past the \(s.vialUseWithinDays) days you set"), true) }
        if s.vialUseWithinDays > 0 { return (String(localized: "Vial day \(v.day) of \(s.vialUseWithinDays)"), false) }
        return (String(localized: "Vial day \(v.day)"), false)
    }

    private func row(_ s: Supplement, _ ix: StackIndex) -> some View {
        let taken = ix.dose(s, on: day)
        let done = taken != nil
        let sub = subtitle(s, ix, done: taken)
        let vial = vialLine(s)
        return Button { tap(s, ix) } label: {
            HStack(spacing: 14) {
                Text(s.emoji).font(.system(size: 28))
                    .frame(width: 48, height: 48)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(Ember.font(17, .bold)).foregroundStyle(Ember.cream)
                        .strikethrough(done, color: Ember.dim)
                    if !sub.isEmpty {
                        Text(sub).font(Ember.font(13, .medium)).foregroundStyle(Ember.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let vial, !done {
                        Label(vial.text, systemImage: vial.past ? "exclamationmark.circle" : "testtube.2")
                            .font(Ember.font(12, .semibold)).foregroundStyle(vial.past ? Ember.gold : Ember.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle().strokeBorder(done ? Color.clear : Ember.line, lineWidth: 2)
                    if done {
                        Circle().fill(Ember.fire)
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    } else if s.isInjection {
                        Image(systemName: "syringe").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ember.dim)
                    }
                }
                .frame(width: 32, height: 32)
            }
            .padding(12)
            .background(done ? Ember.orange.opacity(0.10) : Ember.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(done ? Ember.orange.opacity(0.35) : Ember.line))
            .opacity(done ? 0.8 : 1)
        }
        .buttonStyle(Squish())
        .contextMenu {
            if !done {
                Button { logging = StackLogTarget(supp: s, day: day) } label: { Label("Log dose & time…", systemImage: "square.and.pencil") }
            }
            Button { sheet = .edit(s) } label: { Label("Edit item", systemImage: "slider.horizontal.3") }
        }
        .accessibilityLabel("\(s.name), \(sub)")
        .accessibilityHint(done ? "Double-tap to uncheck" : (s.isInjection ? "Double-tap to log dose, time and site" : "Double-tap to check off"))
        .accessibilityAction(named: "Log dose and time") { logging = StackLogTarget(supp: s, day: day) }
        .accessibilityAction(named: "Edit") { sheet = .edit(s) }
        .accessibilityValue(done ? "Taken" : "Not taken")
    }

    /// Items not due on this day, tucked away. A missed last due day can still be logged late from here.
    private func notDueSection(_ items: [Supplement], _ ix: StackIndex) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.spring(response: 0.35)) { showNotDue.toggle() }; tick += 1 } label: {
                HStack {
                    Label(isToday ? "Not due today · \(items.count)" : "Not due this day · \(items.count)", systemImage: "calendar.badge.clock")
                        .font(Ember.font(15, .heavy)).foregroundStyle(Ember.dim)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Ember.dim)
                        .rotationEffect(.degrees(showNotDue ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showNotDue {
                ForEach(items) { s in notDueRow(s, ix) }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func notDueRow(_ s: Supplement, _ ix: StackIndex) -> some View {
        let sched = ix.schedule(s)
        var why: String
        if let c = sched.cycle(on: day), !c.on { why = String(localized: "Off week \(c.week) of \(c.of)") }
        else if let next = sched.nextDue(after: day) { why = String(localized: "Next: \(Day.title(next))") }
        else { why = sched.summary }
        if let first = StackSchedule.ordinal(sched.begin), let d = StackSchedule.ordinal(day), d < first {
            why = String(localized: "Starts \(Day.title(sched.begin))")
        }
        // The latest due day within the last week that has no check-off.
        let missed: String? = sched.lastDue(before: day, limit: 7).flatMap { k -> String? in ix.dose(s, on: k) == nil ? k : nil }
        return HStack(spacing: 12) {
            Text(s.emoji).font(.system(size: 22)).frame(width: 40, height: 40)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(Ember.font(15, .bold)).foregroundStyle(Ember.cream)
                Text(missed.map { String(localized: "Not logged \(Day.title($0)) · \(why)") } ?? why)
                    .font(Ember.font(12, .medium)).foregroundStyle(Ember.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let missed {
                Button { logging = StackLogTarget(supp: s, day: missed) } label: {
                    Text("Log late").font(Ember.font(13, .bold)).foregroundStyle(Ember.cream)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Ember.orange.opacity(0.2), in: Capsule())
                }
                .buttonStyle(Squish())
                .accessibilityLabel("Log \(s.name) for \(Day.title(missed))")
            }
        }
        .padding(10)
        .background(Ember.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            Button { logging = StackLogTarget(supp: s, day: day) } label: { Label("Log anyway…", systemImage: "square.and.pencil") }
            Button { sheet = .edit(s) } label: { Label("Edit item", systemImage: "slider.horizontal.3") }
        }
        .accessibilityElement(children: .contain)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Text("💊").font(.system(size: 54)).accessibilityHidden(true)
            Text("Build your stack").font(Ember.font(20, .heavy)).foregroundStyle(Ember.cream)
            Text("Add your vitamins, supplements, peptides and anything else you take, on whatever schedule you follow. Each day, tap off what's due.")
                .font(Ember.font(15, .medium)).foregroundStyle(Ember.dim).multilineTextAlignment(.center)
            Button { editing = true } label: {
                Text("Add to your stack").font(Ember.font(17, .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 26).frame(minHeight: 50)
                    .background(Ember.fire, in: Capsule())
            }
            .buttonStyle(Squish())
        }
        .padding(.top, 60)
    }

    /// Tap: uncheck if taken; injections open the log sheet (dose, time, site); everything else logs its
    /// usual dose right now.
    private func tap(_ s: Supplement, _ ix: StackIndex) {
        if let d = ix.dose(s, on: day) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { context.delete(d) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            StackHealth.unlogged(s, day: day)
            try? context.save()
        } else if s.isInjection {
            logging = StackLogTarget(supp: s, day: day)
        } else {
            log(s, day: day, dose: s.dose, at: Date(), site: "")
        }
    }

    private func log(_ s: Supplement, day: String, dose: String, at: Date, site: String) {
        let ix = StackIndex(supps: supps, doses: doses)
        guard ix.dose(s, on: day) == nil else { return }
        let dueBefore = supps.filter { ix.isDue($0, on: day) }
        let takenBefore = dueBefore.filter { ix.dose($0, on: day) != nil }.count
        let finishing = ix.isDue(s, on: day) && takenBefore + 1 == dueBefore.count
        let d = SuppDose(suppID: s.id, day: day)
        d.takenAt = at
        d.doseTaken = dose
        d.site = site
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { context.insert(d) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        StackHealth.logged(s, day: day, dose: dose)
        try? context.save()
        if finishing && day == self.day {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            celebrate += 1
        }
    }
}

/// A pulselab://stack/add link waiting for the Stack tab to show its confirm sheet.
enum StackLinkPending {
    static let note = Notification.Name("PulseLabStackLink")
    @MainActor private static var draft: StackLink.Draft?
    @MainActor static func queue(_ d: StackLink.Draft) {
        draft = d
        NotificationCenter.default.post(name: note, object: nil)
    }
    @MainActor static func take() -> StackLink.Draft? {
        defer { draft = nil }
        return draft
    }
}

/// Add, remove, reorder and edit your stack.
struct StackEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Supplement.order) private var supps: [Supplement]
    @State private var sheet: SuppSheet?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if supps.isEmpty { Text("Nothing yet. Add from below.").foregroundStyle(Ember.dim) }
                    ForEach(supps) { s in
                        Button { sheet = .edit(s) } label: {
                            HStack(spacing: 12) {
                                Text(s.emoji).font(.system(size: 24))
                                VStack(alignment: .leading) {
                                    Text(s.name).font(Ember.font(16, .bold)).foregroundStyle(Ember.cream)
                                    Text([s.dose, s.route.map { $0.short } ?? "", s.schedule().isPlainDaily ? "" : s.schedule().summary, s.time.rawValue, s.withFood ? "with food" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(Ember.font(12, .medium)).foregroundStyle(Ember.dim)
                                }
                                Spacer()
                                Image(systemName: "slider.horizontal.3").foregroundStyle(Ember.orange)
                            }
                        }
                        .accessibilityHint("Edit dose, unit and time")
                    }
                    .onDelete { idx in
                        for i in idx { context.delete(supps[i]) }
                        try? context.save()
                    }
                    .onMove { from, to in
                        var list = supps
                        list.move(fromOffsets: from, toOffset: to)
                        for (i, s) in list.enumerated() { s.order = i }
                        try? context.save()
                    }
                } header: {
                    Text("Your stack")
                } footer: {
                    Text("Tap one to change its dose, schedule or time. Tap Edit to drag them into order.")
                }
                .listRowBackground(Color.white.opacity(0.05))

                Section {
                    Button { sheet = .new } label: {
                        Label("Create your own", systemImage: "plus.circle.fill")
                            .font(Ember.font(16, .bold)).foregroundStyle(Ember.orange)
                    }
                }
                .listRowBackground(Color.white.opacity(0.05))

                Section("Quick add") {
                    ForEach(SuppPreset.all.filter { p in !supps.contains { $0.name == p.name } }, id: \.self) { p in
                        Button { sheet = .preset(p) } label: {
                            HStack {
                                Text(p.emoji)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name).foregroundStyle(Ember.cream)
                                    Text(p.dose).font(Ember.font(12, .medium)).foregroundStyle(Ember.dim)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(Ember.orange)
                            }
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.05))
            }
            .scrollContentBackground(.hidden)
            .background(Ember.bg)
            .navigationTitle("Edit stack")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton().foregroundStyle(Ember.orange) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.foregroundStyle(Ember.orange) }
            }
            .sheet(item: $sheet) { SuppEditSheet(target: $0).presentationDetents([.large]) }
        }
        .preferredColorScheme(.dark)
    }
}

/// Stack reminders (only while the Reminders switch is on, using the same permission request as before):
/// - one per part of the day for plain daily items without their own time (as before),
/// - one per item per due day at its own time (or its part of the day) for items with a time or a
///   non-daily schedule, scheduled for the next two weeks and topped up whenever the Stack opens,
/// - one "use within" reminder per tracked vial.
enum Reminders {
    static let prefix = "supps."
    private static let windowDays = 14
    private static let maxRequests = 60

    static func update(on: Bool, supps: [Supplement]) {
        let requests = on ? plan(supps, now: Date()) : []
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids + SuppTime.allCases.map { "supps.\($0.rawValue)" })
            guard on else { return }
            center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
                guard ok else { return }
                for r in requests { center.add(r) }
            }
        }
    }

    static func plan(_ supps: [Supplement], now: Date) -> [UNNotificationRequest] {
        var out: [UNNotificationRequest] = []
        let cal = Calendar.current
        let today = Day.key(now)
        func content(_ title: String, _ body: String) -> UNMutableNotificationContent {
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default
            c.userInfo = ["url": "pulselab://stack"]
            return c
        }
        func simple(_ s: Supplement) -> Bool {
            let sch = s.schedule()
            return !s.hasReminderTime && sch.isPlainDaily && sch.begin <= today
        }
        // Plain daily items, grouped by part of the day (repeats every day).
        for time in SuppTime.allCases where time != .anytime {
            let names = supps.filter { $0.time == time && simple($0) }.map(\.name)
            guard !names.isEmpty else { continue }
            var dc = DateComponents(); dc.hour = time.hour
            out.append(UNNotificationRequest(identifier: "supps.\(time.rawValue)",
                                             content: content(String(localized: "\(time.rawValue) stack"), names.joined(separator: ", ")),
                                             trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)))
        }
        // Everything else: at most one per item per due day.
        var perDay: [(Date, UNNotificationRequest)] = []
        for s in supps where !simple(s) {
            guard s.hasReminderTime || s.time != .anytime else { continue }
            let minute = s.hasReminderTime ? s.reminderMinute : s.time.hour * 60
            let body = [s.name, s.dose].filter { !$0.isEmpty }.joined(separator: " · ")
            let sch = s.schedule()
            if sch.isPlainDaily && sch.begin <= today {
                var dc = DateComponents(); dc.hour = minute / 60; dc.minute = minute % 60
                out.append(UNNotificationRequest(identifier: "supps.item.\(s.id.uuidString)",
                                                 content: content(String(localized: "Stack: \(s.name)"), body),
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)))
                continue
            }
            for k in sch.dueDays(from: today, to: StackSchedule.shift(today, by: windowDays)) {
                guard let fire = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Day.date(k)), fire > now else { continue }
                let dc = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                perDay.append((fire, UNNotificationRequest(identifier: "supps.item.\(s.id.uuidString).\(k)",
                                                           content: content(String(localized: "Stack: \(s.name)"), body),
                                                           trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: false))))
            }
        }
        // Vials: once, when the "use within" days you set have passed.
        for s in supps where s.vialUseWithinDays > 0 && StackSchedule.ordinal(s.vialOpenedDay) != nil {
            let due = Day.date(StackSchedule.shift(s.vialOpenedDay, by: s.vialUseWithinDays))
            guard let fire = cal.date(bySettingHour: 9, minute: 0, second: 0, of: due), fire > now else { continue }
            let dc = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            perDay.append((fire, UNNotificationRequest(
                identifier: "supps.vial.\(s.id.uuidString)",
                content: content(String(localized: "\(s.name) vial"),
                                 String(localized: "Opened \(s.vialUseWithinDays) days ago, the use-within time you set.")),
                trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: false))))
        }
        out += perDay.sorted { $0.0 < $1.0 }.prefix(max(0, maxRequests - out.count)).map(\.1)
        return out
    }
}

/// Burst of confetti when the whole stack is done.
struct Confetti: View {
    let trigger: Int
    @State private var pieces: [(x: Double, delay: Double, color: Color, spin: Double)] = []
    @State private var fall = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(pieces.indices, id: \.self) { i in
                    let p = pieces[i]
                    RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 8, height: 13)
                        .rotationEffect(.degrees(fall ? p.spin : 0))
                        .position(x: geo.size.width * p.x, y: fall ? geo.size.height + 40 : -20)
                        .animation(.easeIn(duration: 1.8).delay(p.delay), value: fall)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onChange(of: trigger) { _, _ in
            guard !reduce else { return }
            fall = false
            pieces = (0..<60).map { _ in (Double.random(in: 0...1), Double.random(in: 0...0.4),
                                          [Ember.orange, Ember.pink, Ember.gold, Ember.cream].randomElement()!, Double.random(in: -720...720)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fall = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { pieces = []; fall = false }
        }
    }
}
