import Foundation

struct Bill: Identifiable {
    let name: String
    let rows: [Entry]
    let cycles: Int
    let next: String?
    let amount: Int64
    let increase: Int64
    let section: String
    var id: String { rows[0].id }
    static let groups = [
        "Subscriptions", "Possible subscriptions", "Recurring bills", "Past patterns", "Unverified cadence",
    ]
    static let providers: [(String, NSRegularExpression, String)] = [
        ("Apple billing", #"apple\.com/bill|itunes\.com/bill|apple services|icloud"#, "platform"),
        ("Verizon", "verizon|vzw", "bill"), ("Xfinity", "xfinity|comcast", "bill"),
        ("AT&T", "at[ &]t", "bill"), ("T-Mobile", "t[ -]mobile", "bill"),
        ("YouTube", "youtube (premium|music|tv)", "service"), ("Disney+", "disney(plus| *\\+)", "service"),
        ("Microsoft 365", "microsoft *365", "service"),
        ("Netflix", "netflix", "service"), ("Hulu", "hulu", "service"), ("Spotify", "spotify", "service"),
        ("Dropbox", "dropbox", "service"), ("Audible", "audible", "service"), ("Adobe", "adobe", "service"),
        ("Patreon", "patreon", "service"), ("OpenAI", "openai|chatgpt", "service"),
    ].map { ($0.0, try! NSRegularExpression(pattern: "\\b(?:" + $0.1 + ")", options: .caseInsensitive), $0.2) }

    struct Cycle {
        let date: String, rows: [Entry]
        var amount: Int64 { -rows.reduce(0) { $0 + $1.amount } }
    }
    struct Key: Hashable {
        let name, type, account: String
        let known: Bool
    }

    static func detect(_ ledger: Ledger) -> [Bill] {
        let today = ledger.today
        let inputs = ledger.transactions.within(Day.offset(today, -179), today).matching("expense").filter {
            $0.amount < 0
        }
        let grouped = Dictionary(grouping: inputs) { t -> Key in
            let text = t.merchant + " " + (t.original ?? "")
            let provider = providers.first {
                $0.1.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            }
            let type =
                provider?.2
                ?? (["Housing", "Utilities", "Insurance", "Loan payments"].contains(t.classification.category)
                    ? "bill" : "generic")
            return Key(
                name: provider?.0 ?? t.group, type: type,
                account: ["bill", "generic"].contains(type) ? t.account : "", known: provider != nil)
        }
        var result = [Bill]()
        for (key, entries) in grouped {
            let bill = key.type == "bill"
            let generic = key.type == "generic"
            let name = key.known ? key.name : entries[0].merchant
            var cycles = Dictionary(grouping: entries) { bill ? $0.date : $0.id }.values.map {
                Cycle(date: $0[0].date, rows: $0)
            }.sorted { $0.date > $1.date }
            while cycles.count >= 2 {
                var best = [Cycle]()
                for anchor in cycles {
                    var matches = [anchor]
                    func similar(_ c: Cycle) -> Bool {
                        abs(anchor.amount - c.amount) <= max(100, min(anchor.amount, c.amount) * 8 / 100)
                    }
                    for n in 1...5 {
                        let day = Day.offset(anchor.date, -n, .month)
                        let low = Day.offset(day, -5)
                        let high = Day.offset(day, 5)
                        let nearby = cycles.filter {
                            $0.date >= low && $0.date <= high && (!generic || similar($0))
                        }
                        if let closest = nearby.min(by: { a, b in
                            let x = abs(Day.distance(a.date, day))
                            let y = abs(Day.distance(b.date, day))
                            return x == y ? abs(a.amount - anchor.amount) < abs(b.amount - anchor.amount) : x < y
                        }) {
                            matches.append(closest)
                        }
                        if matches.count == 4 { break }
                    }
                    if matches.count < 2 || matches.count <= best.count { continue }
                    if matches.count == 2
                        && (!key.known
                            || abs(Day.distance(matches[1].date, Day.offset(anchor.date, -1, .month))) > 5)
                    {
                        continue
                    }
                    if generic {
                        guard
                            zip(matches, matches.dropFirst()).allSatisfy({
                                (24...38).contains(Day.distance($1.date, $0.date))
                            }),
                            cycles.filter({ $0.date >= matches.last!.date && $0.date <= anchor.date && similar($0) }
                            ).count == matches.count
                        else { continue }
                    }
                    best = matches
                    if best.count == 4 { break }
                }
                guard let latest = best.first else { break }
                let ids = Set(best.map { $0.rows[0].id })
                cycles.removeAll { ids.contains($0.rows[0].id) }
                let rows = best.flatMap(\.rows)
                let next = Day.offset(latest.date, 1, .month)
                let stale = Day.distance(next, today) >= 14
                let sub = key.type == "service" || rows.allSatisfy { $0.classification.category == "Subscriptions" }
                let possible = rows.allSatisfy { $0.correction == nil && $0.decision != "Merchant rule" }
                let group = stale ? 3 : bill ? 2 : sub && best.count > 2 ? 0 : possible || sub ? 1 : 2
                result.append(
                    Bill(
                        name: name, rows: rows, cycles: best.count, next: stale ? nil : next,
                        amount: (best.reduce(0) { $0 + $1.amount } + Int64(best.count / 2)) / Int64(best.count),
                        increase: latest.amount - best[1].amount, section: groups[group]))
            }
            let rest = cycles.flatMap(\.rows).filter { $0.classification.category == "Subscriptions" }
            if let row = rest.first {
                result.append(
                    Bill(
                        name: name, rows: rest, cycles: 0, next: nil, amount: abs(row.amount), increase: 0,
                        section: groups[4]))
            }
        }
        return result.sorted { $0.amount > $1.amount }
    }
}
