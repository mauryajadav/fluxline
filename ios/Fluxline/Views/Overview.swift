import Charts
import SwiftUI

struct MonthPicker: View {
    @EnvironmentObject var session: Session
    @Environment(\.colorScheme) private var scheme
    let latest: String
    var body: some View {
        HStack(spacing: 4) {
            Button {
                session.month = Months.shift(session.month, by: -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(session.month <= "1900-01").accessibilityLabel("Previous month")
            Button {
                session.month = latest
            } label: {
                Text(Months.label(session.month)).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .foregroundStyle(scheme == .dark ? Color.white : Color.black)
            }.accessibilityHint("Return to current month")
            Button {
                session.month = Months.shift(session.month, by: 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(session.month >= latest).accessibilityLabel("Next month")
        }.buttonStyle(.plain).foregroundStyle(.primary).padding(.horizontal, 3).capsuleGlass()
    }
}

struct RefreshButton: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Button {
            Task { await session.refresh() }
        } label: {
            if session.busy { ProgressView() } else { Label("Refresh", systemImage: "arrow.clockwise") }
        }.disabled(session.busy)
    }
}

struct Home: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @AppStorage("hideOverview") private var hidden = false
    @State private var months = 6
    var title: String { ledger.demo ? "Sample ledger" : "Overview" }
    var body: some View {
        let totals = ledger.monthly
        let current = totals[session.month] ?? Totals()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack {
                    MonthPicker(latest: ledger.currentMonth)
                    Spacer()
                    if !hidden {
                        NavigationLink {
                            MonthlyStatistics(ledger: ledger, month: session.month)
                        } label: {
                            ViewThatFits(in: .horizontal) {
                                Text("Stats").font(.subheadline.weight(.medium)).padding(.horizontal, 12)
                                Image(systemName: "chart.bar")
                            }.frame(minWidth: 44, minHeight: 44)
                        }.capsuleGlass().accessibilityLabel("Monthly statistics")
                    }
                    Button {
                        hidden.toggle()
                    } label: {
                        Image(systemName: hidden ? "eye.slash" : "eye").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).foregroundStyle(.primary).capsuleGlass().accessibilityLabel(
                        hidden ? "Show overview amounts" : "Hide overview amounts")
                }
                NavigationLink {
                    Accounts(ledger: ledger)
                } label: {
                    ZStack(alignment: .leading) {
                        LinearGradient(
                            colors: [
                                Color(red: 0.23, green: 0.20, blue: 0.68),
                                Color(red: 0.39, green: 0.36, blue: 0.90),
                            ], startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                        Canvas { ctx, size in
                            for i in 0..<22 {
                                let offset = CGFloat(i) * 5.0
                                var line = Path()
                                line.move(to: CGPoint(x: size.width * 0.27, y: size.height + offset))
                                line.addCurve(
                                    to: CGPoint(x: size.width + 5, y: offset + 8),
                                    control1: CGPoint(x: size.width * 0.63, y: size.height + offset - 22),
                                    control2: CGPoint(x: size.width * 0.78, y: offset - 44))
                                ctx.stroke(line, with: .color(.white.opacity(0.17)), lineWidth: 0.65)
                            }
                        }.allowsHitTesting(false).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Net worth · USD", systemImage: "wallet.bifold").font(
                                    .subheadline.weight(.medium))
                                Spacer()
                                Image(systemName: "arrow.up.right.circle").font(.title3)
                            }
                            Text(hidden ? "••••" : money(ledger.worth)).font(
                                .system(.largeTitle, design: .rounded).bold()
                            ).minimumScaleFactor(0.6).lineLimit(1)
                            Divider().overlay(.white.opacity(0.45))
                            HStack {
                                metric("Income", current.income, "arrow.down.left")
                                Spacer()
                                metric("Spending", current.spend, "arrow.up.right")
                            }
                        }.foregroundStyle(.white).padding(21)
                    }.clipShape(.rect(cornerRadius: 26))
                }.buttonStyle(.plain).disabled(hidden)
                if !hidden {
                    HStack {
                        NavigationLink {
                            Drill(
                                title: "Net cash flow",
                                rows: ledger.transactions.filter {
                                    $0.date <= ledger.today && $0.date.hasPrefix(session.month)
                                }.matching(
                                    "net"))
                        } label: {
                            Tile(
                                name: "Net cash flow", value: money(current.net), icon: "waveform.path.ecg",
                                tint: current.net < 0 ? .coral : .mintInk)
                        }.buttonStyle(.plain)
                        NavigationLink {
                            ReviewInbox(ledger: ledger)
                        } label: {
                            Tile(
                                name: "Review inbox", value: "\(ledger.flagged.count) entries",
                                icon: "tray.full.fill", tint: .flux)
                        }.buttonStyle(.plain)
                    }
                    cashFlow()
                    spending(current)
                    Panel("Budget watch", "chart.pie.fill") {
                        let cap = ledger.limit("__overall", month: session.month) ?? 0
                        if cap > 0 {
                            LabeledContent(
                                current.spend > cap ? "Over limit" : "Remaining",
                                value: money(abs(cap - current.spend)))
                            ProgressView(value: min(1, max(0, Double(current.spend) / Double(cap))))
                        }
                        ForEach(
                            Rule.spending.filter { (ledger.limit($0, month: session.month) ?? 0) > 0 }.sorted {
                                (current.categories[$0] ?? 0) > (current.categories[$1] ?? 0)
                            }.prefix(4), id: \.self
                        ) { k in
                            let limit =
                                (ledger.limit(k, month: session.month) ?? 0)
                                + ledger.carried(k, month: session.month, totals: totals)
                            let used = current.categories[k] ?? 0
                            LabeledContent(k, value: money(used) + " / " + money(limit)).foregroundStyle(
                                used > limit ? Color.coral : .primary
                            ).font(.subheadline)
                        }
                        NavigationLink("Open budgets") { Budgets(ledger: ledger) }
                    }
                    Upcoming(ledger: ledger, bills: session.bills)
                    NavigationLink("All recurring payments") { Recurring(ledger: ledger) }.padding(.horizontal)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Recent activity").font(.headline)
                            Spacer()
                            NavigationLink("View all") { Activity(ledger: ledger) }.font(.subheadline)
                        }
                        let recent = ledger.transactions.filter { $0.date.hasPrefix(session.month) }
                        if recent.isEmpty { Text("No activity this month").foregroundStyle(.secondary) }
                        ForEach(recent.prefix(5)) { row in
                            NavigationLink {
                                TransactionDetail(row: row)
                            } label: {
                                EntryLine(row: row)
                            }.buttonStyle(.plain)
                        }
                    }.panel()
                }
                Text(session.status).font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Color.canvas).navigationTitle(title)
        .toolbar {
            NavigationLink {
                SyncView(ledger: ledger)
            } label: {
                Label("Sync", systemImage: "arrow.triangle.2.circlepath")
            }
            RefreshButton()
        }
        .refreshable { await session.refresh() }
    }
    func metric(_ name: String, _ value: Int64, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: icon).font(.caption).opacity(0.9)
            Text(hidden ? "••••" : money(value)).font(.headline).minimumScaleFactor(0.65).lineLimit(1)
        }
    }
    func cashFlow() -> some View {
        let points = Report(ledger, mode: .month, anchor: min(Day.end(session.month), ledger.today)).series
            .cashPoints
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Cash flow").font(.headline)
                Spacer()
                Picker("History", selection: $months) {
                    ForEach([3, 6, 12], id: \.self) { Text("\($0)M").tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 160)
            }
            Plot(points: Array(points.suffix(months)), series: ["Income", "Net spending"])
        }.panel()
    }
    @ViewBuilder func spending(_ totals: Totals) -> some View {
        let groups = totals.categories.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Spending mix").font(.headline)
                    Spacer()
                    NavigationLink("All categories") {
                        let rows = ledger.transactions.filter {
                            $0.date <= ledger.today && $0.date.hasPrefix(session.month)
                        }.matching("spend")
                        List { Ranked(rows: rows, key: { $0.classification.category }, net: true, limit: 100) }
                            .navigationTitle("Spending mix")
                    }.font(.subheadline)
                }
                HStack(spacing: 18) {
                    Chart(groups, id: \.key) { group in
                        SectorMark(
                            angle: .value("Amount", dollars(group.value)), innerRadius: .ratio(0.69),
                            angularInset: 1.3
                        )
                        .cornerRadius(3).foregroundStyle(by: .value("Category", group.key))
                    }.chartLegend(.hidden).chartForegroundStyleScale(range: palette).frame(width: 102, height: 102)
                    VStack(spacing: 9) {
                        ForEach(Array(groups.prefix(4).enumerated()), id: \.element.key) { index, g in
                            HStack {
                                Circle().fill(palette[index]).frame(width: 8, height: 8)
                                Text(g.key).lineLimit(1)
                                Spacer()
                                Text(money(g.value)).fontWeight(.medium).monospacedDigit()
                            }.font(.caption)
                        }
                    }
                }
            }.panel()
        }
    }
    private let palette: [Color] = [.flux, .mintInk, .orange, .blue, .pink, .purple, .teal, .yellow, .gray]
}
