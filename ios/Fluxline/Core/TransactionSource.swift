import Foundation

// Keep each source object separate from the typed financial fields. Parse
// the stored string only on demand, not every time a ledger is opened.
struct TransactionSource {
    let fields: [String: Any]
    private static let excluded = [
        "routing", "accountnumber", "cardnumber", "checknumber", "secret", "token", "password", "clientid",
        "apikey", "cursor", "authorizationheader", "securitycode", "cvv", "iban", "privatekey",
    ]
    static func allowed(_ key: String) -> Bool {
        let normalized = key.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return !excluded.contains(where: { normalized.contains($0) })
    }
    private static func clean(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            return object.filter { allowed($0.key) }.mapValues(clean)
        }
        if let list = value as? [Any] { return list.map(clean) }
        return value
    }
    static func encode(_ fields: [String: Any], pretty: Bool = false) -> String? {
        guard !fields.isEmpty else { return nil }
        let options: JSONSerialization.WritingOptions =
            pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? JSONSerialization.data(withJSONObject: clean(fields), options: options) else {
            return nil
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    init(_ row: Entry) {
        if let json = row.sourceJSON,
            let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        {
            fields = object
        } else {
            fields = [:]
        }
    }
    func text(_ key: String, under parent: String? = nil) -> String? {
        let object = parent.map { fields[$0] as? [String: Any] ?? [:] } ?? fields
        guard let value = object[key] as? String, !value.isEmpty else { return nil }
        return value
    }
    var location: String {
        ["address", "city", "region", "postal_code", "country"].compactMap {
            text($0, under: "location")
        }.joined(separator: ", ")
    }
    var pretty: String? { Self.encode(fields, pretty: true) }
    static func normalized(_ row: Entry) -> String {
        var copy = row
        copy.sourceJSON = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(copy) else { return "{}" }
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension Entry {
    var activityName: String {
        switch kindName {
        case "expense": "Purchase"
        case "payment": "Card payment"
        case "reward": "Cash back"
        case "unresolved": "Unresolved movement"
        default: kindName.capitalized
        }
    }
    // Compare like-for-like entries. Refunds, pending rows and currencies
    // must not distort a merchant's purchase statistics.
    func related(in ledger: Ledger) -> [Entry] {
        let end = ledger.today
        let target = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        return ledger.transactions.filter {
            !$0.pending && $0.date <= end && $0.currency == currency && $0.kindName == kindName
                && ($0.amount < 0) == (amount < 0)
                && $0.merchant.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(target)
                    == .orderedSame
        }.sorted { $0.date > $1.date }
    }
}

struct AmountStats {
    let count: Int
    let total: Int64
    let mean, median, p90: Int64?
    init(_ rows: [Entry]) {
        let amounts = rows.map { abs($0.amount) }.sorted()
        let n = amounts.count
        count = n
        total = amounts.reduce(0, +)
        mean = n > 0 ? (total + Int64(n / 2)) / Int64(n) : nil
        median = n > 0 ? (amounts[(n - 1) / 2] + amounts[n / 2] + 1) / 2 : nil
        p90 = n > 0 ? amounts[(9 * n - 1) / 10] : nil
    }
}
