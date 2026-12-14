// Reads Oura's daily readiness, sleep score and overnight HRV / resting heart rate (Oura API v2).
// Nothing is sent anywhere except Oura's own API.

import Foundation

@MainActor
final class OuraClient {
    static let shared = OuraClient()

    private static let base = URL(string: "https://api.ouraring.com/v2/usercollection/")!

    struct DayScore: Identifiable, Equatable {
        var id: String { day }
        let day: String      // yyyy-MM-dd, as Oura reports it
        let score: Double?
    }

    struct NightVitals: Identifiable, Equatable {
        var id: String { day }
        let day: String
        let hrv: Double?          // average HRV over the sleep period (ms)
        let restingHR: Double?    // lowest heart rate over the sleep period (bpm)
        var asleepHours: Double? = nil
        var resp: Double? = nil   // average breaths per minute
        // Stages, minutes, and the night's window.
        var deepMin: Double? = nil
        var remMin: Double? = nil
        var lightMin: Double? = nil
        var awakeMin: Double? = nil
        var inBedMin: Double? = nil
        var bedStart: Date? = nil
        var bedEnd: Date? = nil
    }

    enum ClientError: LocalizedError {
        case http(Int)
        var errorDescription: String? {
            switch self {
            case .http(let code): return "Oura returned an error (\(code)). Try again later."
            }
        }
    }

    private struct Page<T: Decodable>: Decodable {
        let data: [T]
        let next_token: String?
    }

    private struct ScoreRow: Decodable { let day: String; let score: Double? }

    private struct SleepRow: Decodable {
        let day: String
        let average_hrv: Double?
        let lowest_heart_rate: Double?
        let total_sleep_duration: Double?
        let average_breath: Double?
        let type: String?
        let deep_sleep_duration: Double?
        let rem_sleep_duration: Double?
        let light_sleep_duration: Double?
        let awake_time: Double?
        let time_in_bed: Double?
        let bedtime_start: String?
        let bedtime_end: String?
    }
    private static func isoDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    struct Readiness: Identifiable { var id: String { day }; let day: String; let score: Double?; let tempDev: Double? }
    struct Activity: Identifiable { var id: String { day }; let day: String; let steps: Double?; let activeKcal: Double?; let totalKcal: Double? }
    struct Oxygen: Identifiable { var id: String { day }; let day: String; let spo2: Double? }

    private struct ReadinessRow: Decodable { let day: String; let score: Double?; let temperature_deviation: Double? }
    private struct ActivityRow: Decodable { let day: String; let steps: Double?; let active_calories: Double?; let total_calories: Double? }
    private struct Spo2Avg: Decodable { let average: Double? }
    private struct Spo2Row: Decodable { let day: String; let spo2_percentage: Spo2Avg? }

    /// Readiness with Oura's temperature deviation (°C vs your baseline).
    func readinessFull(from start: Date, to end: Date) async throws -> [Readiness] {
        try await fetch("daily_readiness", from: start, to: end, as: ReadinessRow.self)
            .map { Readiness(day: $0.day, score: $0.score, tempDev: $0.temperature_deviation) }
    }

    /// Steps and calories.
    func activity(from start: Date, to end: Date) async throws -> [Activity] {
        try await fetch("daily_activity", from: start, to: end, as: ActivityRow.self)
            .map { Activity(day: $0.day, steps: $0.steps, activeKcal: $0.active_calories, totalKcal: $0.total_calories) }
    }

    /// Average overnight blood oxygen (needs the spo2 scope; Gen 3 rings and newer).
    func oxygen(from start: Date, to end: Date) async throws -> [Oxygen] {
        try await fetch("daily_spo2", from: start, to: end, as: Spo2Row.self)
            .map { Oxygen(day: $0.day, spo2: $0.spo2_percentage?.average) }
    }

    /// Daily readiness score for the date range (inclusive).
    func readiness(from start: Date, to end: Date) async throws -> [DayScore] {
        try await fetch("daily_readiness", from: start, to: end, as: ScoreRow.self)
            .map { DayScore(day: $0.day, score: $0.score) }
    }

    /// Daily sleep score for the date range (inclusive).
    func sleepScore(from start: Date, to end: Date) async throws -> [DayScore] {
        try await fetch("daily_sleep", from: start, to: end, as: ScoreRow.self)
            .map { DayScore(day: $0.day, score: $0.score) }
    }

    /// HRV and resting heart rate from the main overnight sleep (naps skipped).
    func nightVitals(from start: Date, to end: Date) async throws -> [NightVitals] {
        try await fetch("sleep", from: start, to: end, as: SleepRow.self)
            .filter { ($0.type ?? "long_sleep") == "long_sleep" }
            .map { NightVitals(day: $0.day, hrv: $0.average_hrv, restingHR: $0.lowest_heart_rate,
                              asleepHours: $0.total_sleep_duration.map { $0 / 3600 }, resp: $0.average_breath,
                              deepMin: $0.deep_sleep_duration.map { $0 / 60 }, remMin: $0.rem_sleep_duration.map { $0 / 60 },
                              lightMin: $0.light_sleep_duration.map { $0 / 60 }, awakeMin: $0.awake_time.map { $0 / 60 },
                              inBedMin: $0.time_in_bed.map { $0 / 60 },
                              bedStart: Self.isoDate($0.bedtime_start), bedEnd: Self.isoDate($0.bedtime_end)) }
    }

    // MARK: request

    private func fetch<T: Decodable>(_ path: String, from start: Date, to end: Date, as: T.Type) async throws -> [T] {
        let token = try await OuraAuth.shared.validAccessToken()
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.timeZone = .current
        fmt.dateFormat = "yyyy-MM-dd"

        var comps = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        // Oura's end_date is exclusive, so ask for one day past the end.
        let endPlusOne = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end
        comps.queryItems = [
            URLQueryItem(name: "start_date", value: fmt.string(from: start)),
            URLQueryItem(name: "end_date", value: fmt.string(from: endPlusOne)),
        ]

        var all: [T] = []
        var nextToken: String?
        repeat {
            var pageComps = comps
            if let nextToken {
                pageComps.queryItems = (comps.queryItems ?? []) + [URLQueryItem(name: "next_token", value: nextToken)]
            }
            var req = URLRequest(url: pageComps.url!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ClientError.http((resp as? HTTPURLResponse)?.statusCode ?? 0)
            }
            let page = try JSONDecoder().decode(Page<T>.self, from: data)
            all += page.data
            nextToken = page.next_token
        } while nextToken != nil
        return all
    }
}
