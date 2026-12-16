import Foundation

struct XtreamAccount: Equatable {
    let status: String?
    let expirationDate: Date?
    let serverInfo: XtreamServerInfo?
    let allowedOutputFormats: [String]

    init(status: String?, expirationDate: Date?, serverInfo: XtreamServerInfo?, allowedOutputFormats: [String] = []) {
        self.status = status
        self.expirationDate = expirationDate
        self.serverInfo = serverInfo
        self.allowedOutputFormats = allowedOutputFormats
    }
}

struct XtreamServerInfo: Equatable {
    let host: String?
    let port: String?
    let scheme: String?
    let timeZone: String?
}

enum XtreamAuthenticationParser {
    static func parse(_ data: Data, now: Date = Date()) throws -> XtreamAccount {
        guard
            let root = try? JSONSerialization.jsonObject(with: data),
            let object = root as? [String: Any]
        else {
            throw XtreamAPIError.invalidResponse
        }

        let userInfo = object["user_info"] as? [String: Any] ?? object
        let authValue = userInfo["auth"] ?? object["auth"]
        let auth = parseBoolean(authValue)
        let status = firstString(userInfo["status"], userInfo["account_status"], object["status"])
        let normalizedStatus = status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if auth == false {
            throw XtreamAPIError.authenticationRejected
        }
        if let normalizedStatus, ["expired", "disabled", "banned", "blocked", "inactive"].contains(normalizedStatus) {
            if normalizedStatus == "expired" {
                throw XtreamAPIError.accountExpired
            }
            throw XtreamAPIError.authenticationRejected
        }
        guard auth == true || normalizedStatus == "active" || normalizedStatus == "trial" else {
            throw XtreamAPIError.invalidResponse
        }

        let expiration = parseExpiration(userInfo["exp_date"] ?? userInfo["expiration_date"])
        if let expiration, expiration <= now {
            throw XtreamAPIError.accountExpired
        }

        let serverObject = object["server_info"] as? [String: Any]
        let serverInfo = serverObject.map {
            XtreamServerInfo(
                host: firstString($0["url"], $0["server_url"]),
                port: firstString($0["port"]),
                scheme: firstString($0["server_protocol"], $0["protocol"]),
                timeZone: firstString($0["timezone"], $0["time_zone"])
            )
        }

        let formats = parseFormats(userInfo["allowed_output_formats"] ?? object["allowed_output_formats"])
        return XtreamAccount(status: status, expirationDate: expiration, serverInfo: serverInfo, allowedOutputFormats: formats)
    }

    private static func parseFormats(_ value: Any?) -> [String] {
        let values: [String]
        if let array = value as? [String] {
            values = array
        } else if let string = value as? String {
            values = string.split(separator: ",").map(String.init)
        } else {
            return []
        }
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    private static func parseBoolean(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "active": return true
            case "0", "false", "no", "inactive": return false
            default: return nil
            }
        }
        if let number = value as? NSNumber {
            return number.intValue != 0
        }
        return nil
    }

    private static func parseExpiration(_ value: Any?) -> Date? {
        guard let value else { return nil }
        let raw: String
        if let number = value as? NSNumber {
            raw = number.stringValue
        } else if let string = value as? String {
            raw = string.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            return nil
        }

        guard !raw.isEmpty, raw != "0" else { return nil }
        if let timestamp = Double(raw), timestamp > 0 {
            return Date(timeIntervalSince1970: timestamp)
        }
        if let date = ISO8601DateFormatter().date(from: raw) {
            return date
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    private static func firstString(_ values: Any?...) -> String? {
        for value in values {
            if let string = value as? String, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return string
            }
            if let number = value as? NSNumber {
                return number.stringValue
            }
        }
        return nil
    }
}
