import SwiftUI

struct Upcoming: View {
    let ledger: Ledger
    let bills: [Bill]
    @State private var window = 30
    var body: some View {
        let today = ledger.today
        let end = Day.offset(today, window - 1)
        let cards = ledger.accounts.filter { a in
            guard a.type == "credit", let d = a.liability?.due else { return false }
            return d >= today && d <= end
        }
        let estimates = bills.filter {
            guard let d = $0.next else { return false }
            return d >= today && d <= end
        }.sorted { ($0.next ?? "") < ($1.next ?? "") }
        Panel("Upcoming payments", "calendar.badge.clock") {
            Picker("Look ahead", selection: $window) {
                ForEach([7, 14, 30, 60], id: \.self) { Text("\($0) days").tag($0) }
            }.pickerStyle(.segmented)
            if cards.isEmpty && estimates.isEmpty {
                Text("No upcoming payments detected").foregroundStyle(.secondary)
            }
            if !estimates.isEmpty {
                let possible = estimates.filter { $0.section == Bill.groups[1] || $0.cycles == 2 }.reduce(0) {
                    $0 + $1.amount
                }
                let total = estimates.reduce(0) { $0 + $1.amount }
                LabeledContent("Estimated charges", value: money(total - possible)).font(.subheadline)
                if possible > 0 { LabeledContent("Possible charges", value: money(possible)).font(.subheadline) }
            }
            ForEach(cards) { a in
                NavigationLink {
                    AccountDetail(account: a, ledger: ledger)
                } label: {
                    let card = a.liability
                    due(
                        a.name, card?.due ?? "", card?.minimum?.formatted(.currency(code: a.currency)) ?? "—",
                        "Minimum due", "creditcard")
                }.buttonStyle(.plain)
            }
            ForEach(estimates) { b in
                NavigationLink {
                    GroupReview(rows: b.rows)
                } label: {
                    due(b.name, b.next ?? "", money(b.amount), "Estimate", "repeat")
                }.buttonStyle(.plain)
            }
        }
    }
    func due(_ name: String, _ day: String, _ value: String, _ label: String, _ icon: String) -> some View {
        HStack {
            Glyph(icon: icon)
            VStack(alignment: .leading) {
                Text(name).lineLimit(1)
                Text(label + " · " + Day.short(day)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(value).fontWeight(.medium)
        }.font(.subheadline).contentShape(Rectangle())
    }
}
struct Recurring: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    var body: some View {
        let live = session.data ?? ledger
        let bills = session.bills
        let active = bills.filter { [Bill.groups[0], Bill.groups[2]].contains($0.section) }
        let total = active.reduce(0) { $0 + $1.amount }
        let annual = active.filter { $0.section == Bill.groups[0] }.reduce(0) { $0 + $1.amount * 12 }
        CardScroll {
            HStack {
                Tile(name: "Monthly bills", value: money(total), icon: "calendar", caption: "Incl. subscriptions")
                Tile(
                    name: "Subscriptions", value: money(annual), icon: "repeat", tint: .mintInk,
                    caption: "Annualized")
            }
            Upcoming(ledger: live, bills: bills)
            ForEach(Bill.groups, id: \.self) { section in
                let items = bills.filter { $0.section == section }
                if !items.isEmpty {
                    Panel(section, "repeat.circle.fill") {
                        ForEach(items) { bill in
                            NavigationLink {
                                GroupReview(rows: bill.rows)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(bill.name).fontWeight(.medium)
                                        Spacer()
                                        Text(money(bill.amount)).monospacedDigit()
                                        Image(systemName: "chevron.right").font(.caption2)
                                    }
                                    Text(
                                        "\(bill.rows.count) charges · "
                                            + (bill.next.map { "Estimated " + Day.short($0) }
                                                ?? ("Last " + Day.short(bill.rows[0].date)))
                                    ).font(.caption).foregroundStyle(.secondary)
                                    if bill.increase > 0 {
                                        Text("Last charge up " + money(bill.increase)).font(.caption)
                                            .foregroundStyle(Color.coral)
                                    }
                                    if total > 0 {
                                        ProgressView(value: min(1, Double(bill.amount) / Double(total)))
                                    }
                                }.font(.subheadline)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Text(
                "Estimates use recent posted USD purchases and matching billing cycles. Card minimums come from reported due dates."
            ).font(.caption).foregroundStyle(.secondary)
        }.navigationTitle("Recurring")
    }
}
struct Movement: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    struct Route: Identifiable {
        let id: String, from: String, to: String, rows: [Entry]
        var total: Int64 { -rows.reduce(0) { $0 + $1.amount } }
    }
    func routes(_ rows: [Entry]) -> [Route] {
        let lookup = Dictionary(uniqueKeysWithValues: ledger.transactions.map { ($0.id, $0) })
        var grouped = [String: [Entry]]()
        for t in rows where t.amount < 0 && t.posted && ["payment", "transfer"].contains(t.kindName) {
            if let pair = t.pair, let other = lookup[pair], other.amount > 0 {
                grouped[t.account + "\0" + other.account, default: []].append(t)
            }
        }
        return grouped.map { key, items in
            let names = key.components(separatedBy: "\0")
            return Route(id: key, from: ledger.accountName(names[0]), to: ledger.accountName(names[1]), rows: items)
        }.sorted { $0.total > $1.total }
    }
    var body: some View {
        let rows = ledger.transactions.filter {
            $0.date.hasPrefix(session.month) && $0.date <= ledger.today
                && ["transfer", "payment", "unresolved"].contains($0.kindName)
        }
        let stats = rows.totals
        let matches = routes(rows)
        CardScroll {
            MonthPicker(latest: ledger.currentMonth)
            HStack {
                Tile(name: "Cards paid", value: money(stats.payments), icon: "creditcard.fill")
                Tile(name: "Transfers out", value: money(stats.transfers), icon: "arrow.up.right", tint: .mintInk)
            }
            Panel("Matched account flows", "arrow.triangle.branch") {
                if matches.isEmpty { Text("No matched transfers this month").foregroundStyle(.secondary) }
                ForEach(matches) { r in
                    NavigationLink {
                        Drill(title: "Matched transfers", rows: r.rows)
                    } label: {
                        VStack(spacing: 7) {
                            HStack {
                                Text(r.from)
                                Image(systemName: "arrow.right").foregroundStyle(Color.flux)
                                Text(r.to)
                                Spacer()
                                Text(money(r.total)).fontWeight(.semibold)
                            }
                            ProgressView(value: Double(r.total), total: Double(max(1, matches[0].total))).tint(
                                Color.flux)
                        }.font(.caption)
                    }.buttonStyle(.plain)
                }
                Text("Each posted USD transfer is counted once on the outgoing side.").foregroundStyle(.secondary)
                    .font(.caption)
            }
            ForEach(["payment", "transfer", "unresolved"], id: \.self) { k in
                let group = rows.filter { $0.kindName == k }
                Panel(
                    (k == "payment" ? "Card payments" : k == "transfer" ? "Transfers" : "Unresolved")
                        + " · \(group.count)", k == "payment" ? "creditcard" : "arrow.left.arrow.right"
                ) {
                    ForEach(group) { RowLink(row: $0) }
                }
            }
        }.navigationTitle("Money movement")
    }
}
struct More: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @AppStorage("appearance") var appearance = "System"
    var body: some View {
        List {
            Section {
                NavigationLink {
                    SyncView(ledger: ledger)
                } label: {
                    Label("Sync & bank connections", systemImage: "arrow.triangle.2.circlepath")
                }.badge((session.book?.conflicts.count ?? 0) + (session.book?.edits.count ?? 0))
                NavigationLink {
                    ReviewInbox(ledger: ledger)
                } label: {
                    Label("Review inbox", systemImage: "tray.full.fill")
                }.badge(ledger.flagged.count)
            }
            Section("Explore") {
                NavigationLink {
                    Accounts(ledger: ledger)
                } label: {
                    Label("Accounts & goals", systemImage: "wallet.bifold.fill")
                }
                NavigationLink {
                    Movement(ledger: ledger)
                } label: {
                    Label("Money movement", systemImage: "arrow.left.arrow.right")
                }
                NavigationLink {
                    Recurring(ledger: ledger)
                } label: {
                    Label("Recurring", systemImage: "repeat")
                }
                NavigationLink {
                    Investments(ledger: ledger)
                } label: {
                    Label("Investments", systemImage: "chart.line.uptrend.xyaxis")
                }
            }
            Section("Settings") {
                Picker(selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                NavigationLink {
                    ImportScreen(ledger: ledger)
                } label: {
                    Label("Import CSV", systemImage: "square.and.arrow.down")
                }
                NavigationLink {
                    MerchantRules()
                } label: {
                    Label("Merchant rules", systemImage: "wand.and.stars")
                }
                Button {
                    session.lock()
                } label: {
                    Label("Lock Fluxline", systemImage: "lock.fill")
                }
            }
        }.navigationTitle("More")
    }
}
struct MerchantRules: View {
    @EnvironmentObject var session: Session
    var body: some View {
        let rules = session.data?.rules ?? [:]
        List {
            Section("Swipe to remove a learned rule") {
                ForEach(rules.keys.sorted(), id: \.self) { key in
                    if let rule = rules[key] {
                        VStack(alignment: .leading) {
                            Text(rule.label).font(.headline)
                            Text(key).font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) {
                                _ = session.update { try $0.remove(key, .rule(value: rule)) }
                            }
                        }
                    }
                }
            }
        }.overlay { if rules.isEmpty { ContentUnavailableView("No learned rules", systemImage: "wand.and.stars") } }
            .navigationTitle("Merchant rules")
    }
}
