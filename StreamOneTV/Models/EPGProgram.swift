import Foundation

struct EPGProgram: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let startDate: Date?
    let endDate: Date?
    let summary: String?

    private enum CodingKeys: String, CodingKey {
        case id, epgID = "epg_id", title, name
        case start = "start", startTimestamp = "start_timestamp", startDate = "start_date"
        case end = "end", endTimestamp = "stop_timestamp", endDate = "end_date"
        case summary = "description", plot, text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawStart = flexibleString(container, forKey: .startTimestamp)
            ?? flexibleString(container, forKey: .startDate)
            ?? flexibleString(container, forKey: .start)
        let rawEnd = flexibleString(container, forKey: .endTimestamp)
            ?? flexibleString(container, forKey: .endDate)
            ?? flexibleString(container, forKey: .end)
        startDate = Self.parseDate(rawStart)
        endDate = Self.parseDate(rawEnd)
        title = [flexibleString(container, forKey: .title), flexibleString(container, forKey: .name)]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .first ?? "Programme information unavailable"
        summary = flexibleString(container, forKey: .summary)
            ?? flexibleString(container, forKey: .plot)
            ?? flexibleString(container, forKey: .text)
        id = flexibleString(container, forKey: .epgID)
            ?? flexibleString(container, forKey: .id)
            ?? "\(rawStart ?? "unknown")-\(title)"
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        if let timestamp = TimeInterval(raw) { return Date(timeIntervalSince1970: timestamp) }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: raw)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
