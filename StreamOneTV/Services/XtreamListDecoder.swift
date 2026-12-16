import Foundation

/// Decodes Xtream list endpoints in one JSONDecoder pass. Bad individual rows are
/// skipped safely without serializing each row back into JSON data.
enum XtreamListDecoder {
    static func decode<Model: Decodable>(_ model: Model.Type, from data: Data, wrapperKeys: [String], timeZone: TimeZone? = nil) throws -> [Model] {
        do {
            let decoder = JSONDecoder()
            decoder.userInfo[.xtreamWrapperKeys] = wrapperKeys
            decoder.userInfo[.xtreamEPGTimeZone] = timeZone
            return try decoder.decode(LossyList<Model>.self, from: data).values
        } catch {
            throw XtreamAPIError.invalidResponse
        }
    }
}

private struct LossyList<Element: Decodable>: Decodable {
    let values: [Element]

    init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer() {
            var decoded: [Element] = []
            decoded.reserveCapacity(array.count ?? 0)
            while !array.isAtEnd {
                if let item = try array.decode(LossyValue<Element>.self).value {
                    decoded.append(item)
                }
            }
            values = decoded
            return
        }

        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        let wrapperKeys = decoder.userInfo[.xtreamWrapperKeys] as? [String] ?? ["categories", "streams", "channels", "data", "results"]
        for name in wrapperKeys {
            guard let key = DynamicCodingKey(stringValue: name),
                  let nested = try? container.decode(LossyList<Element>.self, forKey: key) else { continue }
            values = nested.values
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No supported Xtream list field was found."))
    }

}

extension CodingUserInfoKey {
    static let xtreamEPGTimeZone = CodingUserInfoKey(rawValue: "StreamOneTV.XtreamEPGTimeZone")!
}

private extension CodingUserInfoKey {
    static let xtreamWrapperKeys = CodingUserInfoKey(rawValue: "StreamOneTV.XtreamListDecoder.wrapperKeys")!
}

private struct LossyValue<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        if let decoded = try? Value(from: decoder) {
            value = decoded
        } else {
            _ = try DiscardedJSON(from: decoder)
            value = nil
        }
    }
}

private struct DiscardedJSON: Decodable {
    init(from decoder: Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            for key in keyed.allKeys { _ = try keyed.decode(DiscardedJSON.self, forKey: key) }
            return
        }
        if var unkeyed = try? decoder.unkeyedContainer() {
            while !unkeyed.isAtEnd { _ = try unkeyed.decode(DiscardedJSON.self) }
            return
        }
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { return }
        if (try? value.decode(String.self)) != nil { return }
        if (try? value.decode(Bool.self)) != nil { return }
        if (try? value.decode(Double.self)) != nil { return }
        throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unsupported JSON value.")
    }
}

private struct DynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}
