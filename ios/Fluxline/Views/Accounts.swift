import Charts
import SwiftUI

struct Accounts: View {
    let ledger: Ledger
    @State private var selected = ""
    @State private var metric = "Balances"
    @EnvironmentObject var session: Session
    var body: some View {
        let live = session.data ?? ledger
        let entries = live.balances
        let assets = entries.reduce(0) { $0 + max(0, $1.net) }
        let debt = entries.reduce(0) { $0 - min(0, $1.net) }
        CardScroll {
            HStack {
                Tile(name: "Assets", value: money(assets), icon: "building.columns", tint: .mintInk)
                Tile(name: "Debt", value: money(debt), icon: "creditcard", tint: .coral)
            }
            Panel("Net worth", "wallet.bifold.fill") {
                Text(money(entries.filter { selected.isEmpty || $0.id == selected }.reduce(0) { $0 + $1.net }))
                    .font(.system(.largeTitle, design: .rounded).bold()).minimumScaleFactor(0.6)
                    .lineLimit(1)
                Picker("Account", selection: $selected) {
                    Text("All USD accounts").tag("")
                    ForEach(entries) { Text($0.name).tag($0.id) }
                }.labelsHidden()
                Picker("Metric", selection: $metric) {
                    ForEach(["Balances", "Change", "Utilization"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                let points = history(live)
                Plot(
                    points: points, series: metric == "Balances" ? ["Net worth", "Debt", "Assets"] : [metric],
                    ratios: metric == "Utilization")
                if metric != "Change", let last = points.last?.values.first ?? nil,
                    let first = points.first?.values.first ?? nil, points.count > 1
                {
                    LabeledContent(
                        "Change",
                        value: metric == "Utilization"
                            ? String(format: "%+.1f pp", (last - first) * 100)
                            : (last - first).formatted(.currency(code: "USD")))
                }
                DisclosureGroup("Balance snapshots") {
                    ForEach((live.history ?? [:]).keys.sorted(by: >), id: \.self) { d in
                        let balances = (live.history?[d] ?? []).filter { selected.isEmpty || $0.id == selected }
                        if !balances.isEmpty {
                            NavigationLink {
                                List(balances) { a in LabeledContent(a.name, value: money(a.net)) }.navigationTitle(
                                    d)
                            } label: {
                                LabeledContent(d, value: money(balances.reduce(0) { $0 + $1.net }))
                            }.font(.subheadline)
                        }
                    }
                }
            }
            ForEach([true, false], id: \.self) { positive in
                let group = entries.filter { positive ? $0.net > 0 : $0.net < 0 }
                if !group.isEmpty {
                    Allocation(
                        title: positive ? "Asset allocation" : "Debt mix",
                        rows: group.map { ($0.name, abs($0.net)) })
                }
            }
            ForEach(["Bank accounts", "Credit cards"], id: \.self) { title in
                let rows = live.accounts.filter { ($0.type == "credit") == (title == "Credit cards") }
                if !rows.isEmpty {
                    Panel(title, title == "Credit cards" ? "creditcard.fill" : "building.columns.fill") {
                        ForEach(rows) { a in
                            NavigationLink {
                                AccountDetail(account: a, ledger: live)
                            } label: {
                                HStack {
                                    Glyph(icon: accountIcon(a.type), tint: a.type == "credit" ? .coral : .flux)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(a.name).font(.subheadline.bold()).lineLimit(2)
                                        Text(a.institution + (a.mask.isEmpty ? "" : " ••" + a.mask)).font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(a.balance == nil ? "—" : money(a.net, a.currency)).font(
                                        .subheadline.monospacedDigit()
                                    ).minimumScaleFactor(0.7).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if a.type == "credit", let limit = a.limit, limit > 0, let balance = a.balance {
                                ProgressView(value: min(1, max(0, Double(balance) / Double(limit)))) {
                                    Text(percent(Double(balance) / Double(limit)) + " used")
                                }.font(.caption)
                            }
                        }
                    }
                }
            }
            Panel("Savings goals", "target") {
                ForEach(live.goals) { g in
                    NavigationLink {
                        GoalForm(goal: g)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(g.name, value: money(g.saved) + " / " + money(g.target)).font(
                                .subheadline)
                            ProgressView(value: min(1, Double(g.saved) / Double(max(1, g.target))))
                            if let due = g.due { Text("Due " + due).font(.caption).foregroundStyle(.secondary) }
                        }
                    }.buttonStyle(.plain)
                }
                NavigationLink("Add goal") { GoalForm() }
            }
            NavigationLink("View investments") { Investments(ledger: live) }
            NavigationLink("Card payments") {
                Drill(title: "Card payments", rows: live.transactions.filter { $0.kindName == "payment" })
            }
        }.navigationTitle("Accounts")
            .onChange(of: entries.map(\.id)) { _, ids in
                if !ids.contains(selected) { selected = "" }
            }.toolbar {
                NavigationLink {
                    AccountForm()
                } label: {
                    Label("Add account", systemImage: "plus")
                }
                RefreshButton()
            }
    }
    func history(_ ledger: Ledger) -> [PlotValue] {
        var history = ledger.history ?? [:]
        if !ledger.balances.isEmpty { history[ledger.today] = ledger.balances }
        var dates = [String: String]()
        for d in history.keys.sorted() where d <= ledger.today { dates[String(d.prefix(7))] = d }
        var prior: Int64?
        var cohort = [String]()
        var points = [PlotValue]()
        for n in (0..<12).reversed() {
            let month = Months.shift(ledger.currentMonth, by: -n)
            let key = dates[month] ?? ""
            let rows = (history[key] ?? []).filter { selected.isEmpty || $0.id == selected }
            let net = rows.reduce(0) { $0 + $1.net }
            let ids = rows.map { $0.id + ":" + $0.kind }.sorted()
            let label = String(Months.label(month).prefix(3))
            var values = [Double?]()
            switch metric {
            case "Change":
                if let prior, ids == cohort, !rows.isEmpty {
                    values = [dollars(net - prior)]
                } else {
                    values = [nil]
                }
            case "Utilization":
                let cards = rows.filter { $0.kind == "credit" && ($0.limit ?? 0) > 0 }
                let limit = cards.reduce(Int64(0)) { $0 + ($1.limit ?? 0) }
                values = [
                    limit > 0 ? Double(cards.reduce(Int64(0)) { $0 + max(0, $1.cents) }) / Double(limit) : nil
                ]
            default:
                let assets = rows.reduce(0) { $0 + max(0, $1.net) }
                values = rows.isEmpty ? [nil, nil, nil] : [dollars(net), dollars(assets - net), dollars(assets)]
            }
            prior = rows.isEmpty ? nil : net
            cohort = ids
            points.append(PlotValue(key.isEmpty ? month : key, label, values))
        }
        return points
    }
}
func accountIcon(_ type: String) -> String {
    switch type {
    case "credit": "creditcard.fill"
    case "loan": "doc.text.fill"
    case "investment": "chart.line.uptrend.xyaxis"
    case "savings": "banknote.fill"
    default: "building.columns.fill"
    }
}
struct Allocation: View {
    let title: String, rows: [(String, Int64)]
    var body: some View {
        let total = rows.reduce(Int64(0)) { $0 + $1.1 }
        Panel(title, "chart.pie.fill") {
            if total > 0 {
                Chart(rows.indices, id: \.self) { i in
                    SectorMark(
                        angle: .value("Amount", dollars(rows[i].1)), innerRadius: .ratio(0.73), angularInset: 1.3
                    )
                    .cornerRadius(4).foregroundStyle(Color.tones[i % Color.tones.count])
                }.frame(height: 175).overlay {
                    Text(money(total)).font(.headline).frame(maxWidth: 110).minimumScaleFactor(0.5).lineLimit(1)
                }
                ForEach(rows.indices, id: \.self) { i in
                    HStack {
                        Circle().fill(Color.tones[i % Color.tones.count]).frame(width: 9, height: 9)
                        Text(rows[i].0).lineLimit(2)
                        Spacer()
                        Text(percent(Double(rows[i].1) / Double(total))).foregroundStyle(.secondary)
                        Text(money(rows[i].1))
                    }.font(.caption)
                }
            }
        }
    }
}
struct AccountDetail: View {
    let account: Account, ledger: Ledger
    @EnvironmentObject var session: Session
    var body: some View {
        let l = session.data ?? ledger
        let a = l.accounts.first { $0.id == account.id } ?? account
        List {
            Section(a.institution) {
                if let n = a.balance { LabeledContent("Balance", value: money(n, a.currency)) }
                if let n = a.available { LabeledContent("Available", value: money(n, a.currency)) }
                if let n = a.limit { LabeledContent("Limit", value: money(n, a.currency)) }
                if let d = a.balanceAt { LabeledContent("Received", value: String(d.prefix(10))) }
                if let card = a.liability {
                    if let d = card.due { LabeledContent("Next due", value: d) }
                    if let n = card.minimum {
                        LabeledContent("Minimum", value: n.formatted(.currency(code: a.currency)))
                    }
                    if let n = card.statement {
                        LabeledContent("Statement", value: n.formatted(.currency(code: a.currency)))
                    }
                    if let n = card.paid {
                        LabeledContent(
                            "Paid " + (card.paymentDate ?? ""), value: n.formatted(.currency(code: a.currency)))
                    }
                }
            }
            Section {
                if a.id.hasPrefix("local:") { NavigationLink("Edit account") { AccountForm(original: a) } }
                NavigationLink("Transactions") {
                    Drill(title: a.name, rows: l.transactions.filter { $0.account == a.id })
                }
                NavigationLink("Import statement") { ImportScreen(ledger: l, account: a.id) }
                if a.type == "investment" {
                    NavigationLink("Investments") { Investments(ledger: l, account: a.id) }
                }
                if a.type == "credit" {
                    let r = l.rewards?.first { $0.account == a.id }
                    NavigationLink(r.map { "\($0.program) · \($0.points) points" } ?? "Track reward points") {
                        RewardsForm(account: a.id, reward: r)
                    }
                }
            }
        }.navigationTitle(a.name)
    }
}
struct AccountForm: View {
    @State private var initial: Account?
    var original: Account?
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var institution = ""
    @State private var type = "checking"
    @State private var mask = ""
    @State private var currency = "USD"
    @State private var balance = ""
    @State private var limit = ""
    var body: some View {
        Form {
            TextField("Account name", text: $name)
            TextField("Institution", text: $institution)
            Picker("Type", selection: $type) {
                ForEach(["checking", "savings", "credit", "loan", "investment", "other"], id: \.self) {
                    Text($0.capitalized).tag($0)
                }
            }
            TextField("Last four digits", text: $mask)
            TextField("Currency", text: $currency).disabled(original != nil)
            TextField("Balance", text: $balance)
            if type == "credit" { TextField("Credit limit", text: $limit) }
            Button("Save account") {
                let id = original?.id ?? "local:" + UUID().uuidString.lowercased()
                let money = cents(balance, signed: true, maximum: 100_000_000_000_000)
                let credit = cents(limit, maximum: 100_000_000_000_000)
                guard !name.trimmingCharacters(in: .whitespaces).isEmpty, name.utf8.count <= 100,
                    institution.utf8.count <= 100,
                    mask.utf8.count <= 4, mask.utf8.allSatisfy({ (48...57).contains($0) }),
                    currency.uppercased().range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
                    balance.isEmpty || money != nil, type != "credit" || limit.isEmpty || credit != nil
                else {
                    session.message = "Check the name, currency, last four digits and balance."
                    return
                }
                let a = Account(
                    id: id, name: name, institution: institution, type: type, mask: mask,
                    currency: currency.uppercased(), balance: money, limit: type == "credit" ? credit : nil)
                if session.update({
                    try $0.saveForm(
                        id, .account(value: Manual(a)), replacing: initial.map { .account(value: Manual($0)) })
                }) {
                    dismiss()
                }
            }.disabled(session.busy)
        }.navigationTitle(original == nil ? "Add account" : "Edit account").onAppear {
            initial = original
            if let a = original {
                name = a.name
                institution = a.institution
                type = a.type
                mask = a.mask
                currency = a.currency
                balance = decimalInput(a.balance)
                limit = decimalInput(a.limit)
            }
        }
    }
}
struct GoalForm: View {
    @State private var initial: Goal?
    var goal: Goal?
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var target = ""
    @State private var saved = "0"
    @State private var due = false
    @State private var date = Date()
    var body: some View {
        Form {
            TextField("Goal name", text: $name)
            TextField("Target in USD", text: $target)
            TextField("Saved in USD", text: $saved)
            Toggle("Set due date", isOn: $due)
            if due { DatePicker("Due", selection: $date, displayedComponents: .date) }
            Button("Save goal") {
                guard let target = cents(target), target > 0, let saved = cents(saved),
                    !name.trimmingCharacters(in: .whitespaces).isEmpty, name.utf8.count <= 100
                else {
                    session.message = "Check your goal name and amounts."
                    return
                }
                let id = goal?.id ?? UUID().uuidString
                let value = Goal(id: id, name: name, target: target, saved: saved, due: due ? Day.key(date) : nil)
                if session.update({
                    try $0.saveForm(id, .goal(value: value), replacing: initial.map { .goal(value: $0) })
                }) {
                    dismiss()
                }
            }.disabled(session.busy)
        }.navigationTitle("Savings goal").onAppear {
            initial = goal
            if let goal {
                name = goal.name
                target = decimalInput(goal.target)
                saved = decimalInput(goal.saved)
                if let d = goal.due {
                    date = Day.date(d)
                    due = true
                }
            }
        }
    }
}
struct RewardsForm: View {
    @State private var initial: RewardBalance?
    let account: String, reward: RewardBalance?
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var points = ""
    @State private var date = Date()
    var body: some View {
        Form {
            TextField("Program", text: $name)
            TextField("Points", text: $points)
            DatePicker("As of", selection: $date, displayedComponents: .date)
            Button("Save rewards") {
                guard let n = Int(points), (0...1_000_000_000).contains(n),
                    !name.trimmingCharacters(in: .whitespaces).isEmpty, name.utf8.count <= 100
                else {
                    session.message = "Enter a program and valid points."
                    return
                }
                let r = RewardBalance(account: account, program: name, as_of: Day.key(date), points: n)
                if session.update({
                    try $0.saveForm(account, .reward(value: r), replacing: initial.map { .reward(value: $0) })
                }) {
                    dismiss()
                }
            }.disabled(session.busy)
        }.navigationTitle("Rewards").onAppear {
            initial = reward
            if let r = reward {
                name = r.program
                points = String(r.points)
                date = Day.date(r.as_of)
            }
        }
    }
}
