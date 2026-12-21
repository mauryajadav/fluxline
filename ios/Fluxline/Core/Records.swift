import Foundation

struct Manual: Codable, Equatable {
    var name, institution, kind, mask, currency: String
    var balance, limit: Int64?
    init(_ a: Account) {
        name = a.name
        institution = a.institution
        kind = a.type
        mask = a.mask
        currency = a.currency
        balance = a.balance
        limit = a.limit
    }
}
struct Imported: Codable, Equatable {
    let account, merchant, date: String
    let amount: Int64
    let currency: String
    let hint: String?
    let points: Int64?
    var columns: [String: String]?
}
enum Record: Codable, Equatable {
    case goal(value: Goal)
    case reward(value: RewardBalance)
    case rule(value: Rule)
    case rollover(value: String)
    case account(value: Manual)
    case csv(value: Imported)
    case valuation(account: String, value: Valuation)
    case holdings(date: String, rows: [Positions.Holding])
    case points(value: Int64)
    var kind: String {
        switch self {
        case .goal: "Goal"
        case .reward: "Rewards"
        case .rule: "Rule"
        case .rollover: "Carryover"
        case .account: "Account"
        case .csv: "Statement"
        case .valuation: "Valuation"
        case .holdings: "Holdings"
        case .points: "Points"
        }
    }
    var summary: String {
        switch self {
        case .goal(let g):
            "\(g.name) · $\(dollars(g.saved)) / $\(dollars(g.target))" + (g.due.map { " by " + $0 } ?? "")
        case .reward(let r): "\(r.program) · \(r.points) points, \(r.as_of)"
        case .rule(let r): r.label
        case .rollover(let start): Months.label(start)
        case .account(let a):
            [
                a.name, a.institution, a.kind, a.mask, a.currency,
                a.balance.map { String(Double($0) / 100) } ?? "—", a.limit.map { "Limit \(Double($0)/100)" } ?? "",
            ].joined(separator: " ")
        case .csv(let r): "\(r.merchant) · \(r.date) · \(r.currency) \(Double(r.amount)/100)"
        case .valuation(_, let v): "\(v.date) · $\(Double(v.value)/100) · flow $\(Double(v.flow)/100)"
        case .holdings(let date, let rows):
            "\(date) · \(rows.count) positions · $\(Double(rows.reduce(0){$0+$1.value})/100)"
        case .points(let v): "\(v) points"
        }
    }
    func current(_ id: String, _ l: Ledger) -> Record? {
        switch self {
        case .goal: return l.goals.first { $0.id == id }.map { .goal(value: $0) }
        case .reward: return l.rewards?.first { $0.account == id }.map { .reward(value: $0) }
        case .rule: return l.rules?[id].map { .rule(value: $0) }
        case .rollover: return l.rollover[id].map { .rollover(value: $0) }
        case .account: return l.accounts.first { $0.id == id }.map { .account(value: Manual($0)) }
        case .valuation(let account, let v):
            return l.investments?[account]?.first { $0.date == v.date }.map {
                .valuation(account: account, value: $0)
            }
        case .holdings: return l.holdings?[id].map { .holdings(date: $0.date, rows: $0.rows) }
        case .points: return l.transactions.first { $0.id == id }?.points.map { .points(value: $0) }
        case .csv:
            guard let t = l.transactions.first(where: { $0.id == id }) else { return nil }
            return .csv(
                value: Imported(
                    account: t.account, merchant: t.merchant, date: t.date, amount: t.amount, currency: t.currency,
                    hint: t.category, points: t.points))
        }
    }
    func apply(_ id: String, _ l: inout Ledger) {
        switch self {
        case .goal(let g):
            l.goals.removeAll { $0.id == id }
            l.goals.append(g)
        case .reward(let r):
            if l.rewards == nil { l.rewards = [] }
            l.rewards?.removeAll { $0.account == id }
            l.rewards?.append(r)
        case .rule(let r):
            if l.rules == nil { l.rules = [:] }
            l.rules?[id] = r
        case .rollover(let m): l.rollover[id] = m
        case .account(let a):
            l.accounts.removeAll { $0.id == id }
            l.accounts.append(
                Account(
                    id: id, name: a.name, institution: a.institution, type: a.kind, mask: a.mask,
                    currency: a.currency, balance: a.balance, limit: a.limit))
        case .csv(let t):
            let incoming = t.amount > 0
            let kind =
                !incoming ? "expense" : t.hint.map { Rule.spending.contains($0) } == true ? "refund" : "income"
            l.transactions.append(
                Entry(
                    id: id, account: t.account, date: t.date, merchant: t.merchant, amount: t.amount,
                    currency: t.currency, pending: false, kind: kind,
                    category: t.hint ?? (incoming ? "Income" : "Uncategorized"), note: "", review: t.hint == nil,
                    original: t.merchant, source: "CSV", points: t.points,
                    sourceJSON: t.columns.flatMap { TransactionSource.encode($0) }))
        case .valuation(let acct, let v):
            if l.investments == nil { l.investments = [:] }
            if let i = l.investments?[acct]?.firstIndex(where: { $0.date == v.date }) {
                l.investments?[acct]?[i] = v
            } else {
                l.investments?[acct, default: []].append(v)
            }
        case .holdings(let date, let rows):
            if l.holdings == nil { l.holdings = [:] }
            l.holdings?[id] = Positions(date: date, rows: rows)
        case .points(let value):
            if let i = l.transactions.firstIndex(where: { $0.id == id }) { l.transactions[i].points = value }
        }
    }
}
extension Notebook {
    // Keep the value seen when an editor opened even if a sync arrives mid-edit.
    mutating func saveForm(_ id: String, _ value: Record, replacing original: Record?) throws {
        let current = value.current(id, visible)
        if current == value { return }
        guard current == original else {
            throw Failure("This record changed during sync. Reopen it to review the latest version before saving.")
        }
        try put(id, value)
    }
    mutating func put(_ id: String, _ value: Record) throws {
        try queue(.record(id: id, before: nil, after: value))
    }
    mutating func remove(_ id: String, _ value: Record) throws {
        try queue(.record(id: id, before: value, after: nil))
    }
}
