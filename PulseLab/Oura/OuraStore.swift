// Oura numbers for the last 14 days: readiness, sleep score, overnight HRV and resting heart rate.
// Fetched from Oura on every Pulse Lab refresh (launch, foreground, pull to refresh) and cached in its own
// UserDefaults key so the hero shows instantly. Nothing else in Pulse Lab's stored data changes.

import Foundation
import Observation

@MainActor @Observable
final class OuraStore {
    static let shared = OuraStore()

    struct Day: Codable, Identifiable, Equatable {
        var id: String { day }
        let day: String          // yyyy-MM-dd
        var readiness: Double?
        var sleep: Double?
        var hrv: Double?
        var restingHR: Double?
        var asleepHours: Double?
        var resp: Double?
        var spo2: Double?
        var tempDev: Double?      // °C vs Oura's baseline
        var steps: Double?
        var activeKcal: Double?
        var totalKcal: Double?
    }

    private(set) var days: [Day] = []
    private(set) var loading = false
    private(set) var lastSync: Date?
    private(set) var error: String?

    var connected: Bool { OuraAuth.shared.isConnected }

    /// Today's row, or the latest one when Oura hasn't scored today yet.
    var latest: Day? { days.last }
    var isToday: Bool { latest?.day == Self.key(Date()) }

    /// Newest value of one stat from today or yesterday (each stat on its own, since Oura fills them at different times).
    func recentValue(_ kp: KeyPath<Day, Double?>) -> Double? {
        let y = Self.key(Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        guard let d = days.last(where: { $0[keyPath: kp] != nil }), d.day >= y else { return nil }
        return d[keyPath: kp]
    }

    /// The Oura stat that matches a Pulse Lab stat id, if Oura measures it.
    static func keyPath(forStat id: String) -> KeyPath<Day, Double?>? {
        switch id {
        case "readiness": \Day.readiness
        case "asleep": \Day.asleepHours
        case "rhr": \Day.restingHR
        case "hrv": \Day.hrv
        case "resp": \Day.resp
        case "spo2": \Day.spo2
        case "tempDev": \Day.tempDev
        case "steps": \Day.steps
        case "activeKcal": \Day.activeKcal
        case "totalKcal": \Day.totalKcal
        default: nil
        }
    }

    /// Oura's newest row if it's from today or yesterday (older numbers are not shown as current).
    var recent: Day? {
        guard let l = latest else { return nil }
        let y = Self.key(Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        return l.day >= y ? l : nil
    }

    private static let cacheKey = "oura.days.v1"
    private static let syncKey = "oura.lastSync.v1"

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode([Day].self, from: d) { days = cached }
        let t = UserDefaults.standard.double(forKey: Self.syncKey)
        if t > 0 { lastSync = Date(timeIntervalSince1970: t) }
    }

    func refresh() async {
        guard connected, !loading else { return }
        loading = true
        defer { loading = false }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -13, to: end) ?? end
        do {
            async let r = OuraClient.shared.readinessFull(from: start, to: end)
            async let s = OuraClient.shared.sleepScore(from: start, to: end)
            async let v = OuraClient.shared.nightVitals(from: start, to: end)
            let (ready, sleep, vitals) = try await (r, s, v)
            var byDay: [String: Day] = [:]
            func row(_ k: String) -> Day { byDay[k] ?? Day(day: k) }
            for x in ready { var d = row(x.day); d.readiness = x.score; d.tempDev = x.tempDev; byDay[x.day] = d }
            // Extras: a missing scope or an older ring must not stop the core numbers.
            if let act = try? await OuraClient.shared.activity(from: start, to: end) {
                for x in act {
                    var d = row(x.day); d.steps = x.steps; d.activeKcal = x.activeKcal; d.totalKcal = x.totalKcal
                    byDay[x.day] = d
                }
            }
            if let ox = try? await OuraClient.shared.oxygen(from: start, to: end) {
                for x in ox where x.spo2 != nil { var d = row(x.day); d.spo2 = x.spo2; byDay[x.day] = d }
            }
            for x in sleep { var d = row(x.day); d.sleep = x.score; byDay[x.day] = d }
            for x in vitals { var d = row(x.day); d.hrv = x.hrv ?? d.hrv; d.restingHR = x.restingHR ?? d.restingHR
                d.asleepHours = x.asleepHours ?? d.asleepHours; d.resp = x.resp ?? d.resp; byDay[x.day] = d }
            days = byDay.values.sorted { $0.day < $1.day }
            lastSync = Date()
            error = nil
            if let data = try? JSONEncoder().encode(days) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
            UserDefaults.standard.set(lastSync!.timeIntervalSince1970, forKey: Self.syncKey)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func clear() {
        days = []; lastSync = nil
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
        UserDefaults.standard.removeObject(forKey: Self.syncKey)
    }

    static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
