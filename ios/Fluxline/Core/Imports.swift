import CryptoKit
import Foundation

struct CSVPreview {
    let changes: [Edit]
    let duplicates: Int
    let count: Int

    static func parse(_ text: String) throws -> [[String]] {
        guard text.utf8.count <= 10_000_000 else { throw Failure("Choose a CSV smaller than 10 MB.") }
        var output = [[String]]()
        var row = [String]()
        var field = ""
        var quoted = false
        var iterator = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .makeIterator()
        var current = iterator.next()
        while let c = current {
            current = iterator.next()
            if c == "\"" {
                if quoted && current == "\"" {
                    field.append("\"")
                    current = iterator.next()
                } else {
                    quoted.toggle()
                }
            } else if !quoted && (c == "," || c == "\n") {
                row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
                field = ""
                if c == "\n" {
                    if row.count > 1 || row[0] != "" { output.append(row) }
                    row = []
                }
            } else {
                field.append(c)
            }
        }
        guard !quoted else { throw Failure("Unclosed quote in CSV.") }
        if !row.isEmpty || !field.isEmpty {
            row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            output.append(row)
        }
        guard output.count >= 2 && output.count <= 50001 else {
            throw Failure("Include column names and 1–50,000 rows.")
        }
        return output
    }

    init(_ text: String, account: Account, ledger: Ledger, kind: String, date: String, invert: Bool) throws {
        let contents = try Self.parse(text)
        let header = contents[0].map {
            $0.lowercased().replacingOccurrences(of: "\u{feff}", with: "").replacingOccurrences(of: " ", with: "_")
                .replacingOccurrences(of: "-", with: "_")
        }
        let id = account.id
        var changes = [Edit]()
        var seen = Set(ledger.transactions.map(\.id))
        var occurrences = [String: Int]()
        var duplicates = 0
        var holdings = [Positions.Holding]()
        var dates = Set<String>()
        let previous = Dictionary(uniqueKeysWithValues: (ledger.investments?[id] ?? []).map { ($0.date, $0) })
        let maximum: Int64 = 100_000_000_000_000
        for (index, row) in contents.dropFirst().enumerated() {
            let error = Failure("Check the columns, dates and amounts on row \(index+2).")
            guard row.count == header.count else { throw error }
            func field(_ choices: String...) -> String? {
                for name in choices {
                    if let i = header.firstIndex(of: name), i < row.count, !row[i].isEmpty { return row[i] }
                }
                return nil
            }
            func amount(_ name: String) throws -> Int64? {
                guard let raw = field(name) else { return nil }
                guard let value = cents(raw, signed: true, maximum: maximum) else { throw error }
                return value
            }
            if kind == "Holdings" {
                guard let symbol = field("symbol"), let group = field("asset_class"), symbol.utf8.count <= 100,
                    group.utf8.count <= 100,
                    let value = try amount("value"), value >= 0, index < 10000
                else { throw error }
                holdings.append(.init(symbol: symbol, asset_class: group, value: value))
                continue
            }
            guard var day = field("date", "posting_date", "transaction_date", "post_date") else { throw error }
            if day.contains("/") {
                guard day.range(of: "^[0-9]{1,2}/[0-9]{1,2}/[0-9]{4}$", options: .regularExpression) != nil
                else { throw error }
                let parts = day.split(separator: "/")
                guard let month = Int(parts[0]), let number = Int(parts[1]), let year = Int(parts[2])
                else { throw error }
                day = String(format: "%04d-%02d-%02d", year, month, number)
            }
            guard day.count == 10, Day.key(Day.date(day)) == day else { throw error }
            if kind == "Valuations" {
                guard dates.insert(day).inserted, day <= Day.key(Date()), index < 20000,
                    let value = try amount("value"), value >= 0, let flow = try amount("flow")
                else { throw error }
                let benchmark = field("benchmark").flatMap(Double.init)
                if field("benchmark") != nil && (!(benchmark?.isFinite ?? false) || (benchmark ?? 0) <= 0) {
                    throw error
                }
                let v = try Valuation(
                    date: day, value: value, flow: flow, dividends: amount("dividends") ?? 0,
                    interest: amount("interest") ?? 0,
                    realized: amount("realized"), unrealized: amount("unrealized"), benchmark: benchmark)
                if previous[day] == v {
                    duplicates += 1
                    continue
                }
                changes.append(
                    .record(
                        id: id + ":" + day, before: previous[day].map { .valuation(account: id, value: $0) },
                        after: .valuation(account: id, value: v)))
                continue
            }
            guard let merchant = field("description", "merchant", "name", "payee"), merchant.utf8.count <= 500
            else { throw error }
            let n: Int64
            if let raw = field("amount", "transaction_amount") {
                guard let value = cents(raw, signed: true, maximum: maximum) else { throw error }
                n = invert ? -value : value
            } else {
                let credit = try amount("credit") ?? amount("deposit") ?? 0
                let debit = try amount("debit") ?? amount("withdrawal") ?? 0
                n = abs(credit) - abs(debit)
            }
            let currency = (field("currency") ?? account.currency).uppercased()
            guard n != 0, currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }) else {
                throw error
            }
            let signature: String
            if let reference = field("transaction_id", "id", "reference") {
                signature = "id:" + reference
            } else {
                let data = try JSONSerialization.data(
                    withJSONObject: [day, merchant, n, currency], options: .withoutEscapingSlashes)
                let raw = String(decoding: data, as: UTF8.self)
                occurrences[raw, default: 0] += 1
                signature = "entry:\(raw):\(occurrences[raw]!)"
            }
            let digest = SHA256.hash(data: Data((id + "\0" + signature).utf8)).map { String(format: "%02x", $0) }
                .joined()
            let key = "csv:" + digest
            guard seen.insert(key).inserted else {
                duplicates += 1
                continue
            }
            let hint = (Rule.spending + (n > 0 ? Rule.income : [])).first {
                $0.lowercased() == field("category")?.lowercased()
            }
            let points = field("points", "reward_points")
            if let points, Int64(points) == nil { throw error }
            let columns = Dictionary(
                zip(contents[0], row).filter { TransactionSource.allowed($0.0) },
                uniquingKeysWith: { _, last in last })
            let record = Imported(
                account: id, merchant: merchant, date: day, amount: n, currency: currency, hint: hint,
                points: points.flatMap(Int64.init), columns: columns)
            changes.append(.record(id: key, before: nil, after: .csv(value: record)))
        }
        if !holdings.isEmpty {
            if let old = ledger.holdings?[id], old.date > date {
                throw Failure("Newer positions are already saved.")
            }
            let record = Record.holdings(date: date, rows: holdings)
            changes = [.record(id: id, before: record.current(id, ledger), after: record)]
        }
        self.changes = changes
        self.duplicates = duplicates
        self.count = contents.count - 1 - duplicates
    }
    func commit(_ book: inout Notebook) throws {
        let blocked = Set(book.conflicts.map(\.id))
        let keys = Set(changes.map(\.id))
        guard keys.isDisjoint(with: blocked), keys.count == changes.count else {
            throw Failure("Resolve overlapping changes before importing.")
        }
        var previous = [String: Edit]()
        book.edits.removeAll { e in
            if keys.contains(e.id) {
                previous[e.id] = e
                return true
            }
            return false
        }
        for change in changes {
            if case .record(let id, let base, _) = previous[change.id], case .record(_, _, let value) = change {
                let next = Edit.record(id: id, before: base, after: value)
                if !next.unchanged { book.edits.append(next) }
            } else if !change.unchanged {
                book.edits.append(change)
            }
        }
        guard book.edits.count <= 50000, try JSONEncoder().encode(book.outgoing).count < 32 * 1024 * 1024 else {
            throw Failure("Sync pending edits first or split this CSV.")
        }
    }
}

func decimalInput(_ value: Int64?) -> String { value.map { String(format: "%.2f", dollars($0)) } ?? "" }
func cents(_ value: String, signed: Bool = false, maximum: Int64 = 100_000_000_000) -> Int64? {
    var input = value.trimmingCharacters(in: .whitespaces)
    let leadingDollar = input.hasPrefix("$")
    if leadingDollar { input.removeFirst() }
    if input.hasPrefix("(") && input.hasSuffix(")") { input = "-" + input.dropFirst().dropLast() }
    if !leadingDollar, let first = input.first, first == "-" || first == "+",
        input.dropFirst().first == "$" {
        input.remove(at: input.index(after: input.startIndex))
    }
    if input.contains(",") {
        if input.range(of: "^[+-]?[0-9]{1,3}(,[0-9]{3})+([.][0-9]{1,2})?$", options: .regularExpression) != nil {
            input = input.replacingOccurrences(of: ",", with: "")
        } else if input.range(of: "^[+-]?[0-9]+,[0-9]{1,2}$", options: .regularExpression) != nil {
            input = input.replacingOccurrences(of: ",", with: ".")
        } else {
            return nil
        }
    }
    guard input.range(of: "^[+-]?[0-9]{1,13}([.][0-9]{1,2})?$", options: .regularExpression) != nil,
        let n = Decimal(string: input, locale: Locale(identifier: "en_US_POSIX")), signed || n >= 0,
        abs(n) * 100 <= Decimal(maximum)
    else { return nil }
    return NSDecimalNumber(decimal: n * 100).int64Value
}
