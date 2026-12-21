import SwiftUI

#if os(iOS)
    import UIKit
#endif

struct TransactionDetail: View {
    let row: Entry
    @EnvironmentObject private var session: Session
    var body: some View {
        if let ledger = session.data, let live = ledger.transactions.first(where: { $0.id == row.id }) {
            content(live, ledger)
        } else {
            ContentUnavailableView(
                "Transaction unavailable", systemImage: "tray",
                description: Text("This record changed during sync. Check Activity for its posted replacement."))
        }
    }

    private func content(_ t: Entry, _ ledger: Ledger) -> some View {
        let account = ledger.accounts.first { $0.id == t.account }
        return List {
            Section {
                VStack(spacing: 7) {
                    Glyph(icon: categoryIcon(t.classification.category), size: 46)
                    Text(t.merchant).font(.headline).multilineTextAlignment(.center).textSelection(.enabled)
                    Text((t.amount > 0 ? "+" : "") + money(t.amount, t.currency))
                        .font(.system(.largeTitle, design: .rounded).bold()).monospacedDigit()
                        .foregroundStyle(t.amount > 0 ? Color.mintInk : Color.primary)
                        .minimumScaleFactor(0.55).lineLimit(1)
                    HStack {
                        Label(
                            t.pending ? "Pending" : "Posted", systemImage: t.pending ? "clock" : "checkmark.circle")
                        Text("·")
                        Text(Day.date(t.date).formatted(date: .abbreviated, time: .omitted))
                    }.font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.bottom, 4)
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Section {
                LabeledContent("Account", value: accountLabel(account))
                LabeledContent("Activity", value: t.activityName)
                LabeledContent("Category", value: t.classification.category)
                if t.review { Label("Needs review", systemImage: "flag.fill").foregroundStyle(Color.coral) }
                field("Counterparty", t.counterparty)
                field("Payment memo", t.memo)
                field("Note", t.note)
                if let points = t.points { LabeledContent("Rewards", value: "\(points.formatted()) points") }
                if let id = t.pair, let other = ledger.transactions.first(where: { $0.id == id }) {
                    NavigationLink {
                        TransactionDetail(row: other)
                    } label: {
                        LabeledContent("Matched entry", value: ledger.accountName(other.account))
                    }
                }
            }
            Section {
                NavigationLink {
                    BankRecord(t: t, account: account)
                } label: {
                    Label("Bank details & identifiers", systemImage: "building.columns")
                }
                NavigationLink {
                    RecordJSON(row: t)
                } label: {
                    Label("Source record", systemImage: "curlybraces")
                }
            }
            Section("Categorization") {
                field("Decision", t.decision)
                field("Confidence", t.confidence)
                field("Suggested category", t.suggestion)
                if t.correction != nil { Label("Manually corrected", systemImage: "pencil") }
                if t.decision?.isEmpty != false && t.correction == nil {
                    Text(t.source == "Plaid" ? "Provisional until your next Mac sync." : "No decision recorded.")
                        .foregroundStyle(.secondary)
                }
            }
            MerchantStats(row: t, ledger: ledger)
            if t.currency == "USD" && t.date <= ledger.today {
                Section {
                    NavigationLink {
                        MonthlyStatistics(ledger: ledger, month: String(t.date.prefix(7)))
                    } label: {
                        Label("Monthly statistics", systemImage: "chart.bar")
                    }
                }
            }
        }
        .navigationTitle("Transaction")
        .inlineTitle()
        .toolbar {
            NavigationLink("Edit") { EntryEditor(row: t) }
        }
    }

    private func accountLabel(_ a: Account?) -> String {
        guard let a else { return "Unknown account" }
        return a.name + (a.mask.isEmpty ? "" : " ••" + a.mask)
    }
    @ViewBuilder private func field(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty { LabeledContent(label, value: value).textSelection(.enabled) }
    }
}

extension View {
    @ViewBuilder fileprivate func inlineTitle() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }
}

struct BankRecord: View {
    let t: Entry
    let account: Account?

    var body: some View {
        let raw = TransactionSource(t)
        List {
            Section("Timeline") {
                if t.pending {
                    LabeledContent("Posted", value: "Pending")
                } else {
                    stamp("Posted", t.date, raw.text("datetime"))
                }
                stamp("Authorized", t.authorized ?? raw.text("authorized_date"), raw.text("authorized_datetime"))
                stamp("Bank record date", t.date, nil)
            }
            Section("Payment") {
                field("Institution", account?.institution)
                field("Account", account?.name)
                field("Original description", t.original ?? raw.text("original_description"))
                field("Payment channel", raw.text("payment_channel"))
                field("Location", raw.location)
                field("Source", t.source)
                field("Currency", t.currency)
                field("Amount in minor units", String(t.amount))
            }
            if raw.fields["personal_finance_category"] is [String: Any] {
                Section("Plaid classification") {
                    field("Primary", raw.text("primary", under: "personal_finance_category"))
                    field("Detailed", raw.text("detailed", under: "personal_finance_category"))
                    field("Confidence", raw.text("confidence_level", under: "personal_finance_category"))
                }
            }
            Section("Identifiers") {
                field("Transaction ID", t.id)
                field("Account ID", t.account)
                field("Provider transaction ID", raw.text("transaction_id"))
                field("Provider account ID", raw.text("account_id"))
                field("Pending transaction ID", raw.text("pending_transaction_id"))
                field("Linked record ID", t.pair)
                field("Merchant entity ID", raw.text("merchant_entity_id"))
                field("Merchant rule key", t.ruleKey)
            }
        }.navigationTitle("Bank details").inlineTitle()
    }
    private func stamp(_ name: String, _ date: String?, _ timestamp: String?) -> some View {
        let precise = timestamp.flatMap { $0.contains("T") ? $0 : nil }
        return field(name, precise ?? date.map { $0 + " · Date only" } ?? "Unavailable")
    }
    @ViewBuilder private func field(_ title: String, _ content: String?) -> some View {
        if let content, !content.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: content).font(.system(.subheadline, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }.padding(.vertical, 3)
        }
    }
}

struct RecordJSON: View {
    let row: Entry
    @State private var normalized = false
    @State private var copied = false
    var body: some View {
        let source = TransactionSource(row).pretty
        let showingLedger = source == nil || normalized
        let json = showingLedger ? TransactionSource.normalized(row) : source ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if source != nil {
                    Picker("Record", selection: $normalized) {
                        Text("Source").tag(false)
                        Text("Fluxline").tag(true)
                    }.pickerStyle(.segmented).onChange(of: normalized) { _, _ in copied = false }
                } else {
                    Text(
                        "No original source on this device. Sync with your Mac to check for one. Showing the Fluxline record."
                    )
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Label(showingLedger ? "Fluxline" : row.source ?? "Source", systemImage: "curlybraces")
                        .font(.headline)
                    Spacer()
                    #if os(iOS)
                        Button(copied ? "Copied" : "Copy JSON", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            UIPasteboard.general.setItems(
                                [["public.utf8-plain-text": json]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                            copied = true
                        }.font(.subheadline).frame(minHeight: 44)
                    #endif
                }
                Text(verbatim: json).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(Color.paper, in: .rect(cornerRadius: 16))
                Text(
                    showingLedger
                        ? "Fluxline stores signed amounts in minor units."
                        : "Original transaction fields. Sensitive keys are filtered. Provider amounts may use a different sign convention."
                )
                .font(.footnote).foregroundStyle(.secondary)
            }.padding(16)
        }.background(Color.canvas).navigationTitle("Source record").inlineTitle()
    }
}

struct MerchantStats: View {
    let row: Entry
    let ledger: Ledger
    var body: some View {
        let rows = row.related(in: ledger)
        let stats = AmountStats(rows)
        Section {
            NavigationLink {
                Drill(title: row.merchant, rows: rows)
            } label: {
                LabeledContent("Posted entries", value: stats.count.formatted())
            }
            if let mean = stats.mean, let median = stats.median, let p90 = stats.p90 {
                LabeledContent("Total", value: money(stats.total, row.currency))
                LabeledContent("Average", value: money(mean, row.currency))
                LabeledContent("Median", value: money(median, row.currency))
                LabeledContent("90th percentile", value: money(p90, row.currency))
            }
        } header: {
            Text("Merchant statistics")
        } footer: {
            Text(
                "All posted amounts at this merchant with the same activity, direction and currency. Totals use absolute amounts."
            )
        }
    }
}

struct MonthlyStatistics: View {
    let ledger: Ledger
    let month: String
    var body: some View {
        let report = Report(ledger, mode: .month, anchor: min(ledger.today, Day.end(month)))
        let current = report.current
        let totals = current.stats
        let purchases = current.rows.matching("expense")
        let stats = AmountStats(purchases)
        List {
            Section(current.range) {
                link("Gross purchases", stats.total, purchases)
                link("Refunds", totals.refunds, current.rows.matching("refund"))
                link("Cash rewards", totals.rewards, current.rows.matching("reward"))
                link("Net spending", totals.spend, current.rows.matching("spend"))
            }
            Section("Purchase statistics") {
                link("Mean purchase", stats.mean, purchases)
                link("Median purchase", stats.median, purchases)
                link("90th percentile", stats.p90, purchases)
                let daily = Int64(floor(Double(totals.spend) / Double(current.days) + 0.5))
                link("Daily net spending", daily, current.rows.matching("spend"))
            }
            Section {
                let prior = report.prior.stats
                let rate = totals.income > 0 ? Double(totals.net) / Double(totals.income) : nil
                LabeledContent("Savings rate", value: percent(rate))
                if let rate, prior.income > 0 {
                    let delta = (rate - Double(prior.net) / Double(prior.income)) * 100
                    LabeledContent("Change vs prior month", value: String(format: "%+.1f pp", delta))
                } else {
                    LabeledContent("Change vs prior month", value: "—")
                }
            } footer: {
                Text(
                    "Posted USD activity. Savings rate is net cash flow divided by income. Partial months compare the same elapsed days where available."
                )
            }
        }.navigationTitle("Monthly statistics").inlineTitle()
    }
    @ViewBuilder private func link(_ title: String, _ value: Int64?, _ rows: [Entry]) -> some View {
        if let value, !rows.isEmpty {
            NavigationLink {
                Drill(title: title, rows: rows)
            } label: {
                LabeledContent(title, value: money(value))
            }
        } else {
            LabeledContent(title, value: value.map { money($0) } ?? "—")
        }
    }
}
