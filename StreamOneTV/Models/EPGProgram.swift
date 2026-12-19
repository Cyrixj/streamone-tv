import Foundation

struct EPGProgram: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let startDate: Date?
    let endDate: Date?
    let summary: String?
    let streamID: String?

    private enum CodingKeys: String, CodingKey {
        case id, epgID = "epg_id", title, name
        case start = "start", startTimestamp = "start_timestamp", startDate = "start_date"
        case end = "end", endTimestamp = "stop_timestamp", endDate = "end_date"
        case summary = "description", plot, text
        case streamID = "stream_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawStart = flexibleString(container, forKey: .startTimestamp)
            ?? flexibleString(container, forKey: .startDate)
            ?? flexibleString(container, forKey: .start)
        let rawEnd = flexibleString(container, forKey: .endTimestamp)
            ?? flexibleString(container, forKey: .endDate)
            ?? flexibleString(container, forKey: .end)
        let zone = decoder.userInfo[.xtreamEPGTimeZone] as? TimeZone
        startDate = Self.parseDate(rawStart, timeZone: zone)
        endDate = Self.parseDate(rawEnd, timeZone: zone)
        streamID = flexibleString(container, forKey: .streamID)
        title = [Self.decodeText(flexibleString(container, forKey: .title)), Self.decodeText(flexibleString(container, forKey: .name))]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .first ?? "Programme information unavailable"
        summary = Self.decodeText(flexibleString(container, forKey: .summary)
            ?? flexibleString(container, forKey: .plot)
            ?? flexibleString(container, forKey: .text))
        id = flexibleString(container, forKey: .epgID)
            ?? flexibleString(container, forKey: .id)
            ?? "\(rawStart ?? "unknown")-\(title)"
    }

    static func decodeText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.count.isMultiple(of: 4),
              let bytes = Data(base64Encoded: trimmed),
              let decoded = String(data: bytes, encoding: .utf8),
              !decoded.isEmpty,
              decoded.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\n" }) else {
            return raw
        }
        return decoded
    }

    static func parseDate(_ raw: String?, timeZone: TimeZone?) -> Date? {
        guard let raw else { return nil }
        if let timestamp = TimeInterval(raw), timestamp > 0 {
            return Date(timeIntervalSince1970: timestamp > 10_000_000_000 ? timestamp / 1_000 : timestamp)
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: raw)
    }
}

extension Array where Element == EPGProgram {
    func current(at date: Date = Date()) -> EPGProgram? {
        filter { program in
            guard let start = program.startDate, let end = program.endDate else { return false }
            return start <= date && date < end
        }
        .min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }

    func next(at date: Date = Date()) -> EPGProgram? {
        let boundary = current(at: date)?.endDate ?? date
        return filter { ($0.startDate ?? .distantPast) >= boundary }
            .min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
