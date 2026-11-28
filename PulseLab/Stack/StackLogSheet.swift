import SwiftUI
import SwiftData

/// Check one item off with details: the dose taken (pre-filled from the item, editable), the time, and for
/// injections an optional site with a gentle "last used" rotation hint. It records what you enter, nothing more.
struct StackLogSheet: View {
    let supp: Supplement
    let day: String
    let onLog: (_ dose: String, _ at: Date, _ site: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query private var doses: [SuppDose]

    @State private var doseText = ""
    @State private var at = Date()
    @State private var site: InjectionSite?
    @State private var loaded = false

    private var history: [(site: InjectionSite, at: Date)] {
        doses.filter { $0.suppID == supp.id }.compactMap { d in InjectionSite(rawValue: d.site).map { (site: $0, at: d.takenAt) } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        Text(supp.emoji).font(.system(size: 34))
                            .frame(width: 60, height: 60)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(supp.name).font(Ember.font(22, .heavy)).foregroundStyle(Ember.cream)
                            Text(Day.title(day)).font(Ember.font(14, .medium)).foregroundStyle(Ember.dim)
                        }
                    }
                    field("DOSE TAKEN") {
                        TextField("", text: $doseText, prompt: Text(supp.dose.isEmpty ? "Amount" : supp.dose).foregroundStyle(Ember.dim))
                            .font(Ember.font(20, .bold)).foregroundStyle(Ember.cream)
                            .padding(14)
                            .background(Ember.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    field("TIME") {
                        DatePicker("Taken at", selection: $at, displayedComponents: [.date, .hourAndMinute])
                            .font(Ember.font(15, .semibold)).foregroundStyle(Ember.cream)
                    }
                    if supp.isInjection { siteCard }
                }
                .padding(20)
                .padding(.bottom, 90)
            }
            .scrollIndicators(.hidden)
            .background(Ember.bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button {
                    let d = doseText.trimmingCharacters(in: .whitespaces)
                    onLog(d.isEmpty ? supp.dose : d, at, site?.rawValue ?? "")
                    dismiss()
                } label: {
                    Text("Log it").font(Ember.font(18, .heavy)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Ember.fire, in: Capsule())
                }
                .buttonStyle(Squish())
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
            .navigationTitle("Check off")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.foregroundStyle(Ember.dim) }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private var siteCard: some View {
        let suggested = InjectionSite.suggestion(history: history)
        let last = InjectionSite.lastUsed(history: history)
        return field("SITE (OPTIONAL)") {
            VStack(alignment: .leading, spacing: 12) {
                if let last { lastUsedHint(last.site, last.at, suggested) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(InjectionSite.allCases) { (s: InjectionSite) in
                        siteButton(s, suggested: last != nil && s == suggested)
                    }
                }
                .sensoryFeedback(.selection, trigger: site)
            }
        }
    }

    private func lastUsedHint(_ used: InjectionSite, _ when: Date, _ next: InjectionSite) -> some View {
        let ago = when.formatted(.relative(presentation: .named))
        return Label {
            Text("Last used: \(used.label), \(ago) · next in rotation: \(next.label)")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .font(Ember.font(13, .medium))
        .foregroundStyle(Ember.dim)
    }

    private func siteButton(_ s: InjectionSite, suggested: Bool) -> some View {
        let on = site == s
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { site = on ? nil : s } label: {
            HStack(spacing: 6) {
                Text(s.label).font(Ember.font(15, .bold))
                if suggested && !on {
                    Circle().fill(Ember.orange).frame(width: 6, height: 6).accessibilityHidden(true)
                }
            }
            .foregroundStyle(on ? Color.white : Ember.cream)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if on { shape.fill(Ember.fire) } else { shape.fill(Ember.card) } }
            .overlay(shape.strokeBorder(on ? Color.clear : Ember.line))
        }
        .buttonStyle(Squish())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(suggested ? Text("Used longest ago") : Text(""))
    }

    private func field<C: View>(_ label: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(Ember.font(11, .heavy)).tracking(0.4).foregroundStyle(Ember.orange)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        doseText = supp.dose
        if day != Day.key(Date()) {
            // Catching up on an earlier day: its reminder time (or the part of the day), on that day.
            let minute = supp.hasReminderTime ? supp.reminderMinute : supp.time.hour * 60
            at = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Day.date(day)) ?? Day.date(day)
        }
        if supp.isInjection, !history.isEmpty { site = InjectionSite.suggestion(history: history) }
    }
}
