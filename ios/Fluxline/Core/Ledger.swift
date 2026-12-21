import CryptoKit
import Foundation

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Account: Codable, Identifiable {
    let id, name, institution, type, mask, currency: String
    var balance: Int64?
    var limit, available: Int64?
    var balanceAt: String?
    var liability: Liability?
    var net: Int64 { (["credit", "loan"].contains(type) ? -1 : 1) * (balance ?? 0) }
}

struct Bank: Codable, Identifiable {
    let id, institution, environment: String
    var lastSync: String?
    var needsAttention: Bool?
}

struct Goal: Codable, Equatable, Identifiable {
    let id, name: String
    let target, saved: Int64
    var due: String?
}

struct Rule: Codable, Equatable, Hashable {
    let kind, category: String
    static let spending = [
        "Housing", "Groceries", "Dining", "Social", "Shopping", "Transport", "Entertainment", "Utilities",
        "Health", "Travel", "Subscriptions", "Education", "Fees", "Insurance", "Personal care",
        "Gifts & donations", "Taxes", "Loan payments", "Other", "Uncategorized",
    ]
    static let income = [
        "Income", "Paycheck", "Freelance", "Interest", "Dividends", "Benefits", "Retirement", "Gifts received",
        "Other income",
    ]
    static func choices(for amount: Int64) -> [Rule] {
        var result = [Rule]()
        if amount != 0 {
            result += spending.map { Rule(kind: amount < 0 ? "expense" : "refund", category: $0) }
        }
        if amount > 0 { result += income.map { Rule(kind: "income", category: $0) } }
        return result + [
            Rule(kind: "transfer", category: "Transfer"), Rule(kind: "payment", category: "Card payment"),
            Rule(kind: "reward", category: "Rewards"),
        ]
    }
    var label: String { kind == "refund" ? "Refund · \(category)" : category }
}

struct Entry: Codable, Identifiable {
    let id, account, date, merchant: String
    let amount: Int64
    let currency: String
    let pending: Bool
    var kind, category: String
    var correction: Rule?
    var note: String
    var review: Bool
    var original, authorized, decision, confidence, pair, suggestion, suggestedKind: String?
    var ruleKey, counterparty, memo, source: String?
    var points: Int64?
    var sourceJSON: String?
    var posted: Bool { !pending && currency == "USD" }
    var kindName: String { classification.kind }
    var group: String { ruleKey.flatMap { $0.isEmpty ? nil : $0 } ?? merchant }
    var spending: Bool { ["expense", "refund"].contains(kindName) }
    var classification: Rule { correction ?? Rule(kind: kind, category: category) }
}

struct Totals {
    var income: Int64 = 0, spend: Int64 = 0, rewards: Int64 = 0
    var payments: Int64 = 0, transfers: Int64 = 0, refunds: Int64 = 0
    var sources: [String: Int64] = [:]
    var net: Int64 { income - spend + rewards }
    var categories: [String: Int64] = [:]
    mutating func record(_ row: Entry) {
        guard !row.pending && row.currency == "USD" else { return }
        let rule = row.classification
        switch rule.kind {
        case "income":
            income += abs(row.amount)
            sources[rule.category, default: 0] += abs(row.amount)
        case "payment": payments += max(0, -row.amount)
        case "transfer": transfers += max(0, -row.amount)
        case "expense", "refund":
            if rule.kind == "refund" { refunds += row.amount }
            spend -= row.amount
            categories[row.classification.category, default: 0] -= row.amount
        case "reward": rewards += row.amount
        default: break
        }
    }
}

enum Months {
    static func key(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
    static func shift(_ month: String, by offset: Int) -> String {
        let index = (Int(month.prefix(4)) ?? 0) * 12 + (Int(month.suffix(2)) ?? 1) - 1 + offset
        return String(format: "%04d-%02d", index / 12, index % 12 + 1)
    }
    static func label(_ month: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        let names = calendar.monthSymbols
        guard let n = Int(month.suffix(2)), (1...12).contains(n) else { return month }
        return names[n - 1] + " " + month.prefix(4)
    }
}

struct Ledger: Codable {
    var ledger: String
    var demo: Bool
    var accounts: [Account]
    var transactions: [Entry]
    var banks: [Bank]
    var budgets: [String: [String: Int64]]
    var rollover: [String: String]
    var goals: [Goal]
    // Additive fields keep previously encrypted notebooks readable.
    var history: [String: [BalancePoint]]?
    var investments: [String: [Valuation]]?
    var holdings: [String: Positions]?
    var rewards: [RewardBalance]?
    var rules: [String: Rule]?

    var currentMonth: String { demo ? "2026-11" : Months.key(Date()) }
    var worth: Int64 { accounts.filter { $0.currency == "USD" }.reduce(0) { $0 + $1.net } }
    var monthly: [String: Totals] {
        var result = [String: Totals]()
        let end = today
        for row in transactions where row.date <= end {
            result[String(row.date.prefix(7)), default: Totals()].record(row)
        }
        return result
    }

    func limit(_ category: String, month: String) -> Int64? {
        budgets[month]?[category] ?? budgets["*"]?[category]
    }
    func carried(_ category: String, month: String, totals: [String: Totals]) -> Int64 {
        guard var cursor = rollover[category], cursor < month, (limit(category, month: month) ?? 0) > 0 else {
            return 0
        }
        var carry: Int64 = 0
        while cursor < month {
            let base = limit(category, month: cursor) ?? 0
            let used = totals[cursor]?.categories[category] ?? 0
            carry = base > 0 ? max(0, base + carry - used) : 0
            let next = Months.shift(cursor, by: 1)
            guard next > cursor else { break }
            cursor = next
        }
        return carry
    }
    mutating func sortRows() {
        transactions.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
}

// The unmodified field is the precondition for applying a queued change.
// Keep this wire format aligned with src/native.rs.
enum Edit: Codable, Equatable, Identifiable {
    case record(id: String, before: Record?, after: Record?)
    case note(id: String, before: String, after: String)
    case category(id: String, before: Rule?, after: Rule)
    case budget(id: String, month: String, before: Int64?, after: Int64?)

    var id: String {
        switch self {
        case .record(let id, let a, let b): return ((a ?? b)?.kind ?? "") + ":" + id
        case .note(let id, _, _): return "note:" + id
        case .category(let id, _, _): return "category:" + id
        case .budget(let id, let month, _, _): return "budget:" + month + ":" + id
        }
    }
    var unchanged: Bool {
        switch self {
        case .record(_, let a, let b): return a == b
        case .note(_, let a, let b): return a == b
        case .category(_, let a, let b): return a == b
        case .budget(_, _, let a, let b): return a == b
        }
    }
    func based(on ledger: Ledger) -> Edit? {
        switch self {
        case .record(let id, let a, let b):
            guard let template = a ?? b else { return nil }
            let original = template.current(id, ledger)
            if case .csv = template, original != nil { return nil }
            if case .holdings(let date, _) = template, let old = ledger.holdings?[id], old.date > date {
                return nil
            }
            return .record(id: id, before: original, after: b)
        case .note(let id, _, let value):
            guard let row = ledger.transactions.first(where: { $0.id == id }) else { return nil }
            return .note(id: id, before: row.note, after: value)
        case .category(let id, _, let value):
            guard let row = ledger.transactions.first(where: { $0.id == id }),
                Rule.choices(for: row.amount).contains(value)
            else { return nil }
            return .category(id: id, before: row.correction, after: value)
        case .budget(let id, let month, _, let value):
            return .budget(id: id, month: month, before: ledger.budgets[month]?[id], after: value)
        }
    }
    mutating func remap(from old: String, to new: String) {
        switch self {
        case .record(let id, let before, .points(let amount)) where id == old:
            self = .record(id: new, before: before, after: .points(value: amount))
        case .note(let id, let a, let b) where id == old: self = .note(id: new, before: a, after: b)
        case .category(let id, let a, let b) where id == old: self = .category(id: new, before: a, after: b)
        default: break
        }
    }
    func apply(to ledger: inout Ledger) {
        switch self {
        case .record(let id, let a, let b):
            if let b {
                b.apply(id, &ledger)
            } else if case .rollover = a {
                ledger.rollover[id] = nil
            } else if case .rule = a {
                ledger.rules?[id] = nil
            }
        case .note(let id, _, let after):
            if let index = ledger.transactions.firstIndex(where: { $0.id == id }) {
                ledger.transactions[index].note = after
            }
        case .category(let id, _, let after):
            if let index = ledger.transactions.firstIndex(where: { $0.id == id }) {
                ledger.transactions[index].correction = after
                ledger.transactions[index].review = false
            }
        case .budget(let id, let month, _, let after):
            ledger.budgets[month, default: [:]][id] = after
        }
    }
}

struct Exchange: Encodable {
    let ledger: String?
    let edits: [Edit]
    let refresh: [String]
    var checkpoints: [String: String]?
}
struct Reply: Decodable {
    var state: Ledger
    let conflicts: [Int]
    var deferred: [String]?
}

struct Notebook: Codable {
    var base: Ledger
    var edits: [Edit] = []
    var conflicts: [Edit] = []
    var cursors: [String: String] = [:]
    var fetched: Set<String> = []
    var lastMacSync = Date()
    var visible: Ledger {
        var snapshot = base
        for change in edits { change.apply(to: &snapshot) }
        if !edits.isEmpty { snapshot.sortRows() }
        if let rules = snapshot.rules, !rules.isEmpty {
            for i in snapshot.transactions.indices {
                let row = snapshot.transactions[i]
                if row.correction == nil, let key = row.ruleKey, let rule = rules[key],
                    Rule.choices(for: row.amount).contains(rule)
                {
                    snapshot.transactions[i].kind = rule.kind
                    snapshot.transactions[i].category = rule.category
                    snapshot.transactions[i].review = false
                }
            }
        }
        return snapshot
    }
    func checkpoint(_ bank: String) -> String {
        let prefix = "plaid:" + bank + ":"
        var lines = [String]()
        for a in base.accounts where a.id.hasPrefix(prefix) {
            lines.append("a|\(a.id)|\(a.currency)|" + (a.balance.map { String($0) } ?? ""))
        }
        for t in base.transactions where t.id.hasPrefix(prefix) {
            lines.append("t|\(t.id)|\(t.account)|\(t.date)|\(t.currency)|\(t.amount)|\(t.pending ? 1:0)")
        }
        let bytes = Data(lines.sorted().joined(separator: "\n").utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    var outgoing: Exchange {
        Exchange(
            ledger: base.ledger, edits: edits, refresh: fetched.sorted(),
            checkpoints: Dictionary(uniqueKeysWithValues: fetched.map { ($0, checkpoint($0)) }))
    }
    mutating func queue(_ edit: Edit) throws {
        guard let change = edit.based(on: base) ?? edit.based(on: visible) else {
            throw Failure("This record is no longer available.")
        }
        guard !conflicts.contains(where: { $0.id == change.id }) else {
            throw Failure("Resolve the conflicting edit in Sync first.")
        }
        edits.removeAll { $0.id == change.id }
        if !change.unchanged { edits.append(change) }
        guard edits.count <= 50000 else { throw Failure("Sync these changes before adding more.") }
    }
    mutating func resolve(_ edit: Edit, usePhone: Bool) throws {
        conflicts.removeAll { $0.id == edit.id }
        if usePhone { try queue(edit) }
    }
    mutating func accept(_ reply: Reply) throws {
        guard base.ledger == reply.state.ledger, reply.conflicts.allSatisfy(edits.indices.contains) else {
            throw Failure("This response belongs to a different ledger or sync request.")
        }
        let frozen = Set(reply.deferred ?? []).intersection(fetched)
        var incoming = reply.state
        let macRows = Dictionary(uniqueKeysWithValues: incoming.transactions.map { ($0.id, $0) })
        var retry = [Edit]()
        for index in reply.conflicts {
            let edit = edits[index]
            let transactionID: String?
            switch edit {
            case .note(let id, _, _), .category(let id, _, _), .record(let id, _, .points): transactionID = id
            default: transactionID = nil
            }
            if let id = transactionID, macRows[id] == nil,
                frozen.contains(where: { id.hasPrefix("plaid:" + $0 + ":") })
            {
                retry.append(edit)
            } else {
                conflicts.append(edit)
            }
        }
        // A bank outage must not block ordinary edits or discard newer local observations.
        for bank in frozen {
            let prefix = "plaid:" + bank + ":"
            incoming.transactions.removeAll { $0.id.hasPrefix(prefix) }
            for var row in base.transactions where row.id.hasPrefix(prefix) {
                if let mac = macRows[row.id] {
                    row.note = mac.note
                    row.correction = mac.correction
                    row.points = mac.points
                }
                incoming.transactions.append(row)
            }
            incoming.accounts.removeAll { $0.id.hasPrefix(prefix) }
            incoming.accounts += base.accounts.filter { $0.id.hasPrefix(prefix) }
            if let i = incoming.banks.firstIndex(where: { $0.id == bank }) {
                incoming.banks[i].lastSync = base.banks.first { $0.id == bank }?.lastSync
            }
        }
        edits = retry
        base = incoming
        base.sortRows()
        fetched = frozen
        cursors = cursors.filter { key, _ in base.banks.contains { $0.id == key } }
        lastMacSync = Date()
    }
}
