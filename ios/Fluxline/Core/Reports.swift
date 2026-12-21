import Foundation

struct Liability: Codable {
    let due, paymentDate: String?
    let minimum, statement, paid: Double?
}
struct RewardBalance: Codable, Equatable {
    let account, program, as_of: String
    let points: Int
}
struct BalancePoint: Codable, Identifiable {
    let id, name, kind: String
    let cents: Int64
    let limit: Int64?
    var net: Int64 { ["loan", "credit"].contains(kind) ? -cents : cents }
}
struct Positions: Codable {
    struct Holding: Codable, Equatable {
        let symbol, asset_class: String
        let value: Int64
    }
    let date: String
    let rows: [Holding]
}
struct Valuation: Codable, Equatable, Identifiable {
    let date: String
    let value, flow, dividends, interest: Int64
    let realized, unrealized: Int64?
    let benchmark: Double?
    var id: String { date }
}
struct PortfolioPoint: Identifiable {
    let row: Valuation
    let contribution, gain: Int64
    let growth, benchmark, drawdown: Double?
    var id: String { row.date }

    static func series(_ rows: [Valuation]) -> [Self] {
        guard let first = rows.first else { return [] }
        var deposits: Int64 = 0
        var growth = 1.0
        var peak = 1.0
        var valid = true
        var result = [Self]()
        for (i, row) in rows.enumerated() {
            if i > 0 {
                deposits += row.flow
                let previous = rows[i - 1].value
                valid = valid && previous > 0 && row.value >= row.flow
                if valid {
                    growth *= Double(row.value - row.flow) / Double(previous)
                    valid = growth.isFinite
                }
            }
            if valid { peak = max(peak, growth) }
            var benchmark: Double?
            if let start = first.benchmark, start > 0, let now = row.benchmark { benchmark = now / start - 1 }
            result.append(
                Self(
                    row: row, contribution: deposits, gain: row.value - first.value - deposits,
                    growth: valid ? growth - 1 : nil, benchmark: benchmark,
                    drawdown: valid ? growth / peak - 1 : nil))
        }
        return result
    }
    static func annualized(_ rows: [Valuation]) -> Double? {
        guard let first = rows.first, let last = rows.last, first.date < last.date else { return nil }
        let series = rows.map { row -> (Double, Double) in
            let cash = (row.date == first.date ? -row.value : -row.flow) + (row.date == last.date ? row.value : 0)
            return (Double(Day.distance(first.date, row.date)) / 365, Double(cash))
        }.filter { $0.1 != 0 }
        guard let opening = series.first, opening.1 < 0, let closing = series.last, closing.1 > 0,
            zip(series, series.dropFirst()).filter({ ($0.0.1 < 0) != ($0.1.1 < 0) }).count == 1
        else { return nil }
        func npv(_ r: Double) -> Double { series.reduce(0) { $0 + $1.1 * exp(-r * $1.0) } }
        var lo = -20.0
        var hi = 20.0
        guard npv(lo) > 0, npv(hi) < 0 else { return nil }
        for _ in 0..<90 {
            let mid = (lo + hi) / 2
            if npv(mid) > 0 { lo = mid } else { hi = mid }
        }
        return expm1((lo + hi) / 2)
    }
}

enum Day {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }
    static func date(_ s: String) -> Date {
        let a = s.split(separator: "-").compactMap { Int($0) }
        guard a.count == 3 else { return Date() }
        return calendar.date(from: DateComponents(year: a[0], month: a[1], day: a[2], hour: 12)) ?? Date()
    }
    static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 1, c.day ?? 1)
    }
    static func offset(_ s: String, _ n: Int, _ unit: Calendar.Component = .day) -> String {
        key(calendar.date(byAdding: unit, value: n, to: date(s)) ?? date(s))
    }
    static func end(_ month: String) -> String { offset(Months.shift(month, by: 1) + "-01", -1) }
    static func distance(_ a: String, _ b: String) -> Int {
        calendar.dateComponents([.day], from: date(a), to: date(b)).day ?? 0
    }
    static func short(_ s: String) -> String { date(s).formatted(.dateTime.month(.abbreviated).day()) }
    static func weekday(_ s: String) -> Int { (calendar.component(.weekday, from: date(s)) + 5) % 7 }
}
extension Ledger {
    var today: String { demo ? "2026-11-13" : Day.key(Date()) }
    func accountName(_ id: String) -> String { accounts.first { $0.id == id }?.name ?? "Account" }
    var flagged: [Entry] { transactions.filter { $0.review && !$0.pending } }
    var balances: [BalancePoint] {
        accounts.compactMap {
            guard $0.currency == "USD", let n = $0.balance else { return nil }
            return BalancePoint(id: $0.id, name: $0.name, kind: $0.type, cents: n, limit: $0.limit)
        }
    }
}
extension Array where Element == Entry {
    var totals: Totals { reduce(into: Totals()) { $0.record($1) } }
    func within(_ start: String, _ end: String) -> [Entry] { filter { $0.date >= start && $0.date <= end } }
    func matching(_ kind: String) -> [Entry] {
        filter { t in
            guard t.posted else { return false }
            switch kind {
            case "spend": return t.spending
            case "net": return t.spending || ["income", "reward"].contains(t.kindName)
            case "transfer", "payment": return t.kindName == kind && t.amount < 0
            default: return t.kindName == kind
            }
        }
    }
}

enum Period: String, CaseIterable {
    case day = "Day"
    case week = "Week"
    case month = "Month"
    case year = "Year"
    case custom = "Custom"
    var count: Int {
        switch self {
        case .day: 14
        case .week, .month: 12
        case .year: 5
        case .custom: 1
        }
    }
    func step(_ anchor: String, _ n: Int) -> String {
        switch self {
        case .day, .custom: Day.offset(anchor, n)
        case .week: Day.offset(anchor, n * 7)
        case .month: Day.offset(anchor, n, .month)
        case .year: Day.offset(anchor, n, .year)
        }
    }
    func bounds(_ anchor: String) -> (String, String) {
        let month = String(anchor.prefix(7))
        switch self {
        case .month: return (month + "-01", Day.end(month))
        case .week:
            let monday = Day.offset(anchor, -Day.weekday(anchor))
            return (monday, Day.offset(monday, 6))
        case .year: return (String(anchor.prefix(4)) + "-01-01", String(anchor.prefix(4)) + "-12-31")
        default: return (anchor, anchor)
        }
    }
}
struct Slice: Identifiable {
    let id, end, label: String
    let rows: [Entry]
    let stats: Totals
    let known: Bool
    init(_ rows: [Entry], _ start: String, _ end: String, _ mode: Period, _ first: String?) {
        self.id = start
        self.end = end
        self.rows = rows.within(start, end)
        stats = self.rows.totals
        known = first.map { end >= $0 } ?? false
        switch mode {
        case .year: label = String(start.prefix(4))
        case .month: label = String(Months.label(String(start.prefix(7))).prefix(3))
        default: label = Day.short(start)
        }
    }
    var range: String {
        if id == end { return Day.date(id).formatted(date: .abbreviated, time: .omitted) }
        let start = Day.short(id) + (id.prefix(4) == end.prefix(4) ? "" : ", " + id.prefix(4))
        return start + " – " + Day.short(end) + ", " + end.prefix(4)
    }
    var days: Int { Day.distance(id, end) + 1 }
}
struct Report {
    let current, prior, year: Slice
    let series: [Slice]
    let history: [Slice]
    let all: [Entry]
    let mode: Period
    init(_ ledger: Ledger, mode: Period, anchor: String, account: String = "", from: String? = nil) {
        let today = ledger.today
        let date = min(today, anchor)
        let rows = ledger.transactions.filter { $0.posted && (account.isEmpty || $0.account == account) }
        self.mode = mode
        all = rows
        let first = rows.map(\.date).min()
        let (a, b) = mode == .custom ? (min(from ?? date, date), date) : mode.bounds(date)
        let last = min(today, b)
        let length = Day.distance(a, last) + 1
        current = Slice(rows, a, last, mode, first)
        let (p, q) = mode == .custom ? (Day.offset(a, -length), Day.offset(a, -1)) : mode.bounds(mode.step(a, -1))
        prior = Slice(rows, p, b > today ? min(q, Day.offset(p, length - 1)) : q, mode, first)
        year = Slice(rows, Day.offset(a, -1, .year), Day.offset(last, -1, .year), mode, first)
        func periods(_ unit: Period, _ n: Int, _ through: String) -> [Slice] {
            (0..<n).reversed().map { i in
                let (start, end) = unit.bounds(unit.step(through, -i))
                return Slice(rows, start, min(end, through), unit, first)
            }
        }
        if mode == .custom {
            let step = length <= 31 ? 1 : length <= 126 ? 7 : (length + 17) / 18
            series = stride(from: 0, to: length, by: step).map {
                Slice(rows, Day.offset(a, $0), min(last, Day.offset(a, $0 + step - 1)), mode, first)
            }
        } else {
            series = periods(mode, mode.count, last)
        }
        history = periods(.month, 13, last)
    }
}

func dollars(_ cents: Int64) -> Double { Double(cents) / 100 }

// Match the Mac's income distribution. Credits and shortfalls fund the
// outgoing side, so the two sides always balance down to the cent.
struct IncomeAllocation {
    struct Part: Identifiable {
        let label: String
        let amount: Int64
        let kind: String
        let category: String?
        var id: String { kind + ":" + (category ?? "") }
        func entries(in rows: [Entry]) -> [Entry] {
            if let category {
                return rows.matching("spend").filter { $0.classification.category == category }
            }
            return rows.matching(kind)
        }
    }
    let sources, uses: [Part]
    let total: Int64

    init(_ t: Totals) {
        var incoming = [Part]()
        var outgoing = [Part]()
        if t.income > 0 {
            incoming.append(Part(label: "Income", amount: t.income, kind: "income", category: nil))
        }
        if t.rewards > 0 {
            incoming.append(Part(label: "Cash rewards", amount: t.rewards, kind: "reward", category: nil))
        }
        for (name, value) in t.categories.sorted(by: {
            abs($0.value) == abs($1.value) ? $0.key < $1.key : abs($0.value) > abs($1.value)
        }) where value != 0 {
            let part = Part(
                label: value < 0 ? name + " credits" : name,
                amount: abs(value), kind: "spend", category: name)
            if value < 0 { incoming.append(part) } else { outgoing.append(part) }
        }
        if t.rewards < 0 {
            outgoing.append(Part(label: "Reward reversals", amount: -t.rewards, kind: "reward", category: nil))
        }
        if t.net < 0 {
            incoming.append(Part(label: "Shortfall", amount: -t.net, kind: "net", category: nil))
        } else if t.net > 0 {
            outgoing.append(Part(label: "Saved", amount: t.net, kind: "net", category: nil))
        }
        sources = incoming
        uses = outgoing
        total = incoming.reduce(0) { $0 + $1.amount }
    }
}
