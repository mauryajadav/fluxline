import Charts
import SwiftUI

struct Trends: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @State private var mode = Period.month
    @State private var account = ""
    @State private var page = "Flow"
    @State private var anchor = ""
    @State private var from = ""
    @State private var category = "Groceries"
    @State private var history = "Savings rate"
    var date: String { anchor.isEmpty ? min(Day.end(session.month), ledger.today) : anchor }
    var first: String { from.isEmpty ? String(date.prefix(4)) + "-01-01" : min(date, from) }
    var body: some View {
        let report = Report(ledger, mode: mode, anchor: date, account: account, from: first)
        CardScroll {
            controls(report)
            Picker("Report", selection: $page) {
                ForEach(["Flow", "Spending", "Income", "Ledger"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            if page != "Income" {
                HStack {
                    tile("Income", "income", "arrow.down.left", .mintInk, report, \.income)
                    tile("Spending", "spend", "arrow.up.right", .coral, report, \.spend)
                }
                HStack {
                    tile("Net cash flow", "net", "waveform.path.ecg", .flux, report, \.net)
                    let t = report.current.stats
                    Tile(
                        name: "Savings rate", value: percent(t.income > 0 ? Double(t.net) / Double(t.income) : nil),
                        icon: "percent", tint: .blue, caption: "Net ÷ income")
                }
            }
            switch page {
            case "Flow": flow(report)
            case "Spending": spending(report)
            case "Income": income(report)
            default:
                ForEach(report.series.reversed()) { s in
                    Panel(s.range, "calendar") {
                        if s.known {
                            ledgerDetails(s)
                        } else {
                            Text("Before imported history").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if report.year.known {
                Panel("Year over year", "calendar.badge.clock") {
                    Text("Change from " + report.year.range).font(.caption).foregroundStyle(.secondary)
                    comparison("Income", "income", report, \.income)
                    comparison("Spending", "spend", report, \.spend)
                    comparison("Net cash flow", "net", report, \.net)
                }
            }
            Text(
                "Posted USD activity only. Refunds reduce spending. Cash rewards count toward net cash flow. Transfers and card payments are shown separately."
            ).font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Trends")
            .onChange(of: ledger.accounts.filter { $0.currency == "USD" }.map(\.id)) { _, ids in
                if !ids.contains(account) { account = "" }
            }.toolbar {
                Button("Today") {
                    anchor = ledger.today
                    from = ""
                }
            }
    }
    func controls(_ r: Report) -> some View {
        VStack(spacing: 12) {
            Picker("Period", selection: $mode) {
                ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            if mode == .custom {
                DatePicker(
                    "From", selection: Binding(get: { Day.date(first) }, set: { from = Day.key($0) }),
                    in: ...Day.date(date), displayedComponents: .date)
                DatePicker(
                    "Through", selection: Binding(get: { Day.date(date) }, set: { anchor = Day.key($0) }),
                    in: Day.date(first)...Day.date(ledger.today), displayedComponents: .date)
            } else {
                HStack {
                    Button {
                        anchor = mode.step(date, -1)
                    } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.capsuleGlass().accessibilityLabel("Previous period")
                    Spacer()
                    DatePicker(
                        "Report date", selection: Binding(get: { Day.date(date) }, set: { anchor = Day.key($0) }),
                        in: ...Day.date(ledger.today), displayedComponents: .date
                    ).labelsHidden()
                    Spacer()
                    Button {
                        anchor = min(mode.step(date, 1), ledger.today)
                    } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }
                    .capsuleGlass().disabled(r.current.end >= ledger.today).accessibilityLabel("Next period")
                }
            }
            HStack {
                Text(r.current.range).font(.subheadline.bold())
                Spacer()
                Picker("Account", selection: $account) {
                    Text("All accounts").tag("")
                    ForEach(ledger.accounts.filter { $0.currency == "USD" }) { Text($0.name).tag($0.id) }
                }.labelsHidden().fixedSize(horizontal: false, vertical: true)
            }
            if r.prior.known && page != "Income" {
                Text("Compared with " + r.prior.range).font(.caption).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    func tile(
        _ title: String, _ kind: String, _ icon: String, _ color: Color, _ r: Report, _ key: KeyPath<Totals, Int64>
    ) -> some View {
        let now = r.current.stats[keyPath: key]
        let delta = now - r.prior.stats[keyPath: key]
        return NavigationLink {
            Drill(title: title, rows: r.current.rows.matching(kind))
        } label: {
            Tile(
                name: title, value: money(now), icon: icon, tint: color,
                caption: r.prior.known ? (delta > 0 ? "+" : "") + money(delta) + " vs prior" : "No prior history")
        }.buttonStyle(.plain)
    }
    func comparison(_ name: String, _ kind: String, _ report: Report, _ key: KeyPath<Totals, Int64>) -> some View {
        let delta = report.current.stats[keyPath: key] - report.year.stats[keyPath: key]
        return NavigationLink {
            List {
                ForEach([report.current, report.year]) { period in
                    Section(period.range) {
                        LabeledContent(name, value: money(period.stats[keyPath: key])).fontWeight(.medium)
                        ForEach(period.rows.matching(kind)) { RowLink(row: $0) }
                    }
                }
            }.navigationTitle("Year over year")
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text((delta > 0 ? "+" : "") + money(delta)).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func detail(_ name: String, _ value: Int64, _ rows: [Entry]) -> some View {
        NavigationLink {
            Drill(title: name, rows: rows)
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text(money(value)).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    @ViewBuilder func ledgerDetails(_ s: Slice) -> some View {
        detail("Income", s.stats.income, s.rows.matching("income"))
        detail("Net spending", s.stats.spend, s.rows.matching("spend"))
        detail("Net cash flow", s.stats.net, s.rows.matching("net"))
        detail("Card payments", s.stats.payments, s.rows.matching("payment"))
        detail("Transfers out", s.stats.transfers, s.rows.matching("transfer"))
    }
    func historyPoints(_ r: Report) -> [PlotValue] {
        var running: Int64 = 0
        var cumulative = [Entry]()
        return r.history.suffix(12).map { s in
            let t = s.stats
            running += t.net
            cumulative += s.rows.matching("net")
            let v: Double?
            switch history {
            case "Savings rate": v = t.income > 0 ? Double(t.net) / Double(t.income) : nil
            case "Paycheck": v = dollars(t.sources["Paycheck"] ?? 0)
            case "Cumulative": v = dollars(running)
            default: v = dollars(t.net)
            }
            let rows =
                history == "Cumulative"
                ? cumulative
                : history == "Paycheck"
                    ? s.rows.filter { $0.classification.category == "Paycheck" } : s.rows.matching("net")
            return PlotValue(s.range, s.label, [s.known ? v : nil], rows)
        }
    }
    @ViewBuilder func flow(_ r: Report) -> some View {
        Panel("Cash flow", "waveform.path.ecg") {
            Plot(points: r.series.cashPoints, series: ["Income", "Net spending"])
        }
        Panel("Income & savings", "chart.line.uptrend.xyaxis") {
            Picker("Metric", selection: $history) {
                ForEach(["Savings rate", "Net cash flow", "Paycheck", "Cumulative"], id: \.self) { Text($0) }
            }.labelsHidden()
            Plot(points: historyPoints(r), series: [history], ratios: history == "Savings rate", colors: [.mintInk])
            let full = r.history.filter { $0.known && $0.end == Day.end(String($0.id.prefix(7))) }
            ForEach([3, 6, 12], id: \.self) { count in
                if full.count >= count {
                    LabeledContent(
                        "\(count)-month average net",
                        value: money(full.suffix(count).reduce(0) { $0 + $1.stats.net } / Int64(count))
                    ).font(.caption)
                }
            }
        }
        Panel("Period summary", "list.bullet.rectangle") { ledgerDetails(r.current) }
    }
    @ViewBuilder func income(_ r: Report) -> some View {
        let s = r.current
        IncomeAllocationView(slice: s)
        Panel("Period summary", "list.bullet.rectangle") {
            ledgerDetails(s)
            detail("Cash rewards", s.stats.rewards, s.rows.matching("reward"))
        }
        Panel("Income categories", "tray.and.arrow.down.fill") {
            Ranked(rows: s.rows.matching("income"), key: { $0.classification.category })
        }
        Panel("Sources", "building.2.fill") { Ranked(rows: s.rows.matching("income"), key: { $0.merchant }) }
    }
    func pace(_ r: Report) -> [PlotValue] {
        let days = r.current.days
        let count = min(days, 32)
        let priorMonths = r.history.dropLast().suffix(3).filter(\.known)
        return (0..<count).map { n in
            let offset = n * (days - 1) / max(1, count - 1)
            let end = Day.offset(r.current.id, offset)
            let rows = r.current.rows.filter { $0.date <= end && $0.spending }
            var baseline: Double?
            if r.mode == .month {
                let amounts = priorMonths.map { s in
                    s.rows.filter { $0.date.suffix(2) <= end.suffix(2) }.totals.spend
                }
                if amounts.count >= 2 { baseline = dollars(amounts.reduce(0, +)) / Double(amounts.count) }
            } else if r.prior.known && offset < r.prior.days {
                baseline = dollars(r.prior.rows.within(r.prior.id, Day.offset(r.prior.id, offset)).totals.spend)
            }
            return PlotValue(Day.short(end), "\(offset+1)", [dollars(rows.totals.spend), baseline], rows)
        }
    }
    @ViewBuilder func spending(_ r: Report) -> some View {
        let s = r.current
        let spend = s.rows.matching("spend")
        let keys = Set(s.stats.categories.keys).union(r.prior.stats.categories.keys)
        let leaders = Array(
            s.stats.categories.sorted {
                abs($0.value) == abs($1.value) ? $0.key < $1.key : abs($0.value) > abs($1.value)
            }.prefix(3).map(\.key))
        Panel("Category trend", "chart.line.uptrend.xyaxis") {
            Picker("Category", selection: $category) {
                ForEach(Rule.spending + Rule.income, id: \.self) { Text($0) }
            }.labelsHidden()
            Plot(
                points: r.series.map { p in
                    let n = p.stats.categories[category] ?? p.stats.sources[category] ?? 0
                    return PlotValue(
                        p.range, p.label, [p.known ? dollars(n) : nil],
                        p.rows.filter { $0.classification.category == category })
                }, series: [category])
        }
        if s.days > 1 {
            Panel("Spending pace", "speedometer") {
                Plot(
                    points: pace(r),
                    series: ["Cumulative", r.mode == .month ? "Prior months avg." : "Prior period"],
                    colors: [.coral, .gray])
            }
        }
        if !leaders.isEmpty {
            Panel("Top category trends", "chart.xyaxis.line") {
                Plot(
                    points: r.series.map { p in
                        PlotValue(
                            p.range, p.label, leaders.map { p.known ? dollars(p.stats.categories[$0] ?? 0) : nil },
                            p.rows.matching("spend").filter { leaders.contains($0.classification.category) })
                    }, series: leaders)
            }
        }
        if !keys.isEmpty {
            Panel("Spending drivers", "arrow.up.arrow.down") {
                ForEach(keys.sorted { abs(change($0, r)) > abs(change($1, r)) }, id: \.self) { key in
                    NavigationLink {
                        List {
                            Section(s.range) {
                                ForEach(spend.filter { $0.classification.category == key }) { RowLink(row: $0) }
                            }
                            Section(r.prior.range) {
                                ForEach(r.prior.rows.filter { $0.classification.category == key }) {
                                    RowLink(row: $0)
                                }
                            }
                        }.navigationTitle(key)
                    } label: {
                        HStack {
                            CategoryGlyph(name: key)
                            VStack(alignment: .leading) {
                                Text(key)
                                if r.prior.known {
                                    Text("Prior " + money(r.prior.stats.categories[key] ?? 0)).foregroundStyle(
                                        .secondary
                                    ).font(.caption)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(money(s.stats.categories[key] ?? 0))
                                if r.prior.known {
                                    let diff = change(key, r)
                                    Text((diff > 0 ? "+" : "") + money(diff)).foregroundStyle(
                                        diff > 0 ? Color.coral : .mintInk
                                    ).font(.caption)
                                }
                            }
                        }.font(.subheadline)
                    }.buttonStyle(.plain)
                }
            }
        }
        purchaseStats(s)
        Panel("Top merchants", "storefront.fill") { Ranked(rows: s.rows.matching("expense"), key: { $0.merchant }) }
        Panel("Spending by account", "wallet.bifold") {
            Ranked(rows: spend, key: { $0.account }, label: ledger.accountName, net: true)
        }
        Panel("Spending by weekday", "calendar") {
            Ranked(
                rows: spend,
                key: { Day.calendar.weekdaySymbols[Day.calendar.component(.weekday, from: Day.date($0.date)) - 1] },
                net: true)
        }
        Panel("Spending mix", "chart.pie") {
            Ranked(
                rows: spend,
                key: { row in
                    switch row.classification.category {
                    case "Housing", "Groceries", "Utilities", "Health", "Insurance", "Loan payments", "Taxes":
                        "Essential"
                    case "Dining", "Shopping", "Entertainment", "Travel", "Social", "Subscriptions",
                        "Gifts & donations":
                        "Discretionary"
                    default: "Other"
                    }
                }, net: true)
        }
    }
    func change(_ k: String, _ r: Report) -> Int64 {
        (r.current.stats.categories[k] ?? 0) - (r.prior.stats.categories[k] ?? 0)
    }
    func purchaseStats(_ s: Slice) -> some View {
        let purchases = s.rows.matching("expense").sorted { $0.amount > $1.amount }
        let stats = AmountStats(purchases)
        let n = stats.count
        let gross = stats.total
        return Panel("Purchase statistics", "chart.bar.xaxis") {
            LabeledContent("Posted purchases", value: "\(n)")
            detail("Gross purchases", gross, purchases)
            detail("Refunds", s.stats.refunds, s.rows.matching("refund"))
            if let mean = stats.mean, let median = stats.median, let p90 = stats.p90 {
                LabeledContent("Average", value: money(mean))
                LabeledContent("Median", value: money(median))
                LabeledContent("90th percentile", value: money(p90))
            }
            LabeledContent("Net per day", value: money(Int64(floor(Double(s.stats.spend) / Double(s.days) + 0.5))))
            detail("Cash rewards", s.stats.rewards, s.rows.matching("reward"))
            let unresolved = s.rows.matching("unresolved")
            if !unresolved.isEmpty {
                NavigationLink("Unresolved activity (\(unresolved.count))") {
                    Drill(title: "Unresolved", rows: unresolved)
                }
            }
            if n > 0 {
                Divider()
                Text("Largest purchases").font(.headline)
                ForEach(purchases.suffix(5).reversed()) { RowLink(row: $0) }
            }
        }.font(.subheadline)
    }
}
