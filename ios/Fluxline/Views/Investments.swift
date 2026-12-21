import SwiftUI

struct Investments: View {
    let ledger: Ledger
    @State var account = ""
    @EnvironmentObject var session: Session
    @State private var metric = "Value"
    @State private var dates = false
    @State private var from = Day.date("2000-01-01")
    @State private var through = Date()
    var body: some View {
        let live = session.data ?? ledger
        let accounts = live.accounts.filter { $0.type == "investment" && $0.currency == "USD" }
        let id =
            accounts.first { $0.id == account }?.id ?? accounts.first {
                live.investments?[$0.id]?.isEmpty == false
            }?.id ?? accounts.first?.id ?? ""
        let rows = (live.investments?[id] ?? []).filter {
            !dates || ($0.date >= Day.key(from) && $0.date <= Day.key(through))
        }.sorted { $0.date < $1.date }
        CardScroll {
            if id.isEmpty {
                ContentUnavailableView(
                    "No USD investment account", systemImage: "chart.line.uptrend.xyaxis",
                    description: Text("Add an investment account to import portfolio values and holdings."))
                NavigationLink("Add account") { AccountForm() }.prominentGlass().frame(maxWidth: .infinity)
            } else {
                Panel("Portfolio", "chart.line.uptrend.xyaxis") {
                    Picker("Account", selection: Binding(get: { id }, set: { account = $0 })) {
                        ForEach(accounts) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Filter by date", isOn: $dates)
                    if dates {
                        DatePicker("From", selection: $from, in: ...through, displayedComponents: .date)
                        DatePicker("Through", selection: $through, in: from...Date(), displayedComponents: .date)
                    }
                    HStack {
                        NavigationLink("Import valuations") {
                            ImportScreen(ledger: live, account: id, kind: "Valuations")
                        }
                        Spacer()
                        NavigationLink("Import holdings") {
                            ImportScreen(ledger: live, account: id, kind: "Holdings")
                        }
                    }.font(.subheadline)
                }
                performance(rows)
                if let h = live.holdings?[id] {
                    let classes = Dictionary(grouping: h.rows, by: \.asset_class).map {
                        ($0.key, $0.value.reduce(Int64(0)) { $0 + $1.value })
                    }.sorted { $0.1 > $1.1 }
                    Allocation(title: "Asset classes", rows: classes)
                    Panel("Positions · " + h.date, "square.stack.3d.up.fill") {
                        ForEach(h.rows.indices, id: \.self) { i in
                            let row = h.rows[i]
                            LabeledContent(row.symbol + " · " + row.asset_class, value: money(row.value)).font(
                                .subheadline)
                        }
                    }
                }
            }
        }.navigationTitle("Investments")
    }
    @ViewBuilder func performance(_ rows: [Valuation]) -> some View {
        let points = PortfolioPoint.series(rows)
        if let last = points.last, let first = points.first {
            let ratio = metric == "Returns" || metric == "Drawdown"
            Panel("Performance", "chart.xyaxis.line") {
                Picker("Metric", selection: $metric) {
                    ForEach(["Value", "Contributions", "Returns", "Drawdown", "Income"], id: \.self) { Text($0) }
                }.labelsHidden()
                let series = labels
                Plot(
                    points: points.enumerated().compactMap { i, p in
                        guard i % max(1, (rows.count + 59) / 60) == 0 || i == rows.count - 1 else { return nil }
                        return PlotValue(p.id, Day.short(p.id), values(p, first.row.value))
                    }, series: series, ratios: ratio)
                LabeledContent("Time-weighted return", value: percent(points.count > 1 ? last.growth : nil))
                LabeledContent("Annualized XIRR", value: percent(PortfolioPoint.annualized(rows)))
                LabeledContent("Net contributions", value: money(last.contribution))
                LabeledContent("Gain", value: money(last.gain))
                LabeledContent("Dividends", value: money(rows.reduce(0) { $0 + $1.dividends }))
                LabeledContent("Interest", value: money(rows.reduce(0) { $0 + $1.interest }))
                if rows.contains(where: { $0.realized != nil }) {
                    LabeledContent("Realized gains", value: money(rows.reduce(0) { $0 + ($1.realized ?? 0) }))
                }
                if let v = last.row.unrealized { LabeledContent("Unrealized gains", value: money(v)) }
                Text("Closing values include external flows. Returns remove each period’s closing contribution.")
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink("View \(rows.count) observations") {
                    List(rows.reversed()) { v in
                        Section(v.date) {
                            LabeledContent("Value", value: money(v.value))
                            LabeledContent("Flow", value: money(v.flow))
                            if let b = v.benchmark { LabeledContent("Benchmark", value: b.formatted()) }
                            LabeledContent("Dividends", value: money(v.dividends))
                            LabeledContent("Interest", value: money(v.interest))
                        }
                    }.navigationTitle("Observations")
                }
            }
        } else {
            Text("No valuations for this range.").foregroundStyle(.secondary).panel()
        }
    }
    var labels: [String] {
        switch metric {
        case "Contributions": ["Contributions", "Gain"]
        case "Returns": ["Portfolio", "Benchmark"]
        case "Drawdown": ["Drawdown"]
        case "Income": ["Dividends", "Interest"]
        default: ["Value", "Opening + flows"]
        }
    }
    func values(_ p: PortfolioPoint, _ first: Int64) -> [Double?] {
        switch metric {
        case "Contributions": [dollars(p.contribution), dollars(p.gain)]
        case "Returns": [p.growth, p.benchmark]
        case "Drawdown": [p.drawdown]
        case "Income": [dollars(p.row.dividends), dollars(p.row.interest)]
        default: [dollars(p.row.value), dollars(first + p.contribution)]
        }
    }
}
