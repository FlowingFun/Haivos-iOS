import Foundation

// The profile response combines lifetime counters with a dated series.
// Derive every selected period from that series, never from the counters.
struct TokenUsage {
    struct Bucket: Identifiable {
        let id: String
        let tokens: Int

        var label: String {
            if id.count == 7 { return String(Int(id.suffix(2)) ?? 0) + "月" }
            return String(id.suffix(5)).replacingOccurrences(of: "-", with: "/")
        }
    }

    struct Period {
        let dates: String
        let bars: [Bucket]
        let total: Int

        init(_ rows: ArraySlice<Bucket>, monthly: Bool) {
            dates = [rows.first, rows.last].compactMap { $0?.id.replacingOccurrences(of: "-", with: ".") }
                .joined(separator: " – ")
            total = rows.reduce(0) { $0 + $1.tokens }
            if monthly {
                let months = Dictionary(grouping: rows) { String($0.id.prefix(7)) }
                bars = months.keys.sorted().map { key in
                    Bucket(id: key, tokens: (months[key] ?? []).reduce(0) { $0 + $1.tokens })
                }
            } else {
                bars = Array(rows)
            }
        }
    }

    let total: Int
    let input: Int
    let output: Int
    let cached: Int?
    let activeDays: Int
    let week: Period
    let month: Period
    let year: Period

    init(_ response: JSON) throws {
        let items = try response.days.rows()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate]
        iso.timeZone = TimeZone(secondsFromGMT: 0)
        guard let end = iso.date(from: response.range_end.string),
              let start = iso.date(from: response.range_start.string), start <= end else {
            throw Failure("未能读取用量统计的日期范围。")
        }
        var daily: [String: Int] = [:]
        for item in items {
            daily[item.date.string] = max(0, item.total_tokens.number)
        }
        // Treat these as server calendar days, independent of local DST and time zone.
        var rows: [Bucket] = []
        for ago in (0..<365).reversed() {
            let date = end.addingTimeInterval(-86400 * Double(ago))
            guard date >= start else { continue }
            let key = iso.string(from: date)
            rows.append(Bucket(id: key, tokens: daily[key] ?? 0))
        }
        week = Period(rows.suffix(7), monthly: false)
        month = Period(rows.suffix(30), monthly: false)
        year = Period(rows[...], monthly: true)
        total = response.total_tokens.number
        input = response.prompt_tokens.number
        output = response.completion_tokens.number
        cached = response.cache_read_tokens.raw as? Int
        activeDays = response.active_days.number
    }
}
