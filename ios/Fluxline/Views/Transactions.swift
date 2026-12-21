import SwiftUI
import UniformTypeIdentifiers

struct StatementFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let text: String
    init(rows: [Entry], ledger: Ledger) {
        func quote(_ s: String) -> String {
            let prefix =
                s.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) } == true
                ? "'" : ""
            return "\"" + prefix + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var content = "Date,Merchant,Amount,Currency,Account,Kind,Category,Status,Note,Points,Transaction ID\r\n"
        for t in rows {
            let fields = [
                t.date, quote(t.merchant), String(format: "%.2f", dollars(t.amount)), quote(t.currency),
                quote(ledger.accountName(t.account)), quote(t.kindName), quote(t.classification.category),
                t.pending ? "Pending" : "Posted", quote(t.note), t.points.map { String($0) } ?? "", quote(t.id),
            ]
            content += fields.joined(separator: ",") + "\r\n"
        }
        text = content
    }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
struct Activity: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @State private var query = ""
    @State private var account = ""
    @State private var kind = ""
    @State private var category = ""
    @State private var status = ""
    @State private var order = "Newest"
    @State private var day = ""
    @State private var all = false
    @State private var calendar = false
    @State private var filter = false
    @State private var exporting = false
    @State private var file: StatementFile?
    var active: Bool {
        !account.isEmpty || !kind.isEmpty || !category.isEmpty || !status.isEmpty || order != "Newest"
    }
    var rows: [Entry] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let items = ledger.transactions.filter { t in
            guard all && !calendar || t.date.hasPrefix(session.month), account.isEmpty || t.account == account,
                category.isEmpty || t.classification.category == category,
                kind.isEmpty || t.kindName == kind || kind == "spend" && t.spending
            else { return false }
            if status == "Posted" && t.pending || status == "Pending" && !t.pending
                || status == "Needs review" && !t.review
            {
                return false
            }
            if needle.isEmpty { return true }
            return [
                t.merchant, t.original, t.note, t.id, t.counterparty, t.memo, t.date, t.classification.category,
            ].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
        switch order {
        case "Largest": return items.sorted { abs($0.amount) > abs($1.amount) }
        case "Oldest": return items.reversed()
        default: return items
        }
    }
    var body: some View {
        let items = rows
        let focus = day.hasPrefix(session.month) ? day : items.first?.date ?? session.month + "-01"
        let visible = calendar ? items.filter { $0.date == focus } : items
        List {
            Section {
                Picker("View", selection: $calendar) {
                    Text("List").tag(false)
                    Text("Calendar").tag(true)
                }.pickerStyle(.segmented)
                HStack {
                    if !all || calendar { MonthPicker(latest: ledger.currentMonth) }
                    if !calendar {
                        Spacer()
                        Button(all ? "This month" : "All months") { all.toggle() }.font(.subheadline)
                    }
                }.buttonStyle(.borderless)
                if active {
                    HStack {
                        Text(
                            [
                                account.isEmpty ? "" : ledger.accountName(account), category, kind.capitalized,
                                status, order == "Newest" ? "" : order,
                            ].filter { !$0.isEmpty }.joined(separator: " · ")
                        ).font(.caption)
                        Spacer()
                        Button("Reset") { reset() }
                    }
                }
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
            if calendar {
                CalendarGrid(month: session.month, rows: items, selected: focus) { day = $0 }
                    .listRowInsets(EdgeInsets(top: 10, leading: 5, bottom: 10, trailing: 5))
            }
            Section((calendar ? Day.short(focus) + " · " : "") + "\(visible.count) entries") {
                if visible.isEmpty {
                    ContentUnavailableView("No matching activity", systemImage: "magnifyingglass")
                }
                ForEach(visible) { RowLink(row: $0) }
            }
        }.navigationTitle("Activity").searchable(text: $query, prompt: "Merchant, category, note or memo")
            .toolbar {
                Button {
                    filter = true
                } label: {
                    Label(
                        "Filters",
                        systemImage: active
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                Menu {
                    NavigationLink("Review inbox") { ReviewInbox(ledger: ledger) }
                    NavigationLink("Import CSV") { ImportScreen(ledger: ledger) }
                    Button("Export displayed entries") {
                        file = StatementFile(rows: visible, ledger: ledger)
                        exporting = true
                    }.disabled(visible.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
            .sheet(isPresented: $filter) { filters }
            .fileExporter(
                isPresented: $exporting, document: file, contentType: .commaSeparatedText,
                defaultFilename: "Fluxline-transactions"
            ) { result in
                if case .failure = result { session.message = "Couldn’t export transactions." }
                file = nil
            }.refreshable { await session.refresh() }
    }
    func reset() {
        account = ""
        kind = ""
        category = ""
        status = ""
        order = "Newest"
        query = ""
    }
    var filters: some View {
        NavigationStack {
            Form {
                Picker("Order", selection: $order) {
                    ForEach(["Newest", "Oldest", "Largest"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                Picker("Account", selection: $account) {
                    Text("All").tag("")
                    ForEach(ledger.accounts) { Text($0.name).tag($0.id) }
                }
                Picker("Category", selection: $category) {
                    Text("All").tag("")
                    ForEach(Set(ledger.transactions.map { $0.classification.category }).sorted(), id: \.self) {
                        Text($0)
                    }
                }
                Picker("Type", selection: $kind) {
                    Text("All").tag("")
                    Text("Purchases & refunds").tag("spend")
                    ForEach(
                        ["expense", "refund", "income", "reward", "transfer", "payment", "unresolved"], id: \.self
                    ) { Text($0.capitalized).tag($0) }
                }
                Picker("Status", selection: $status) {
                    Text("All").tag("")
                    ForEach(["Posted", "Pending", "Needs review"], id: \.self) { Text($0) }
                }
                Button("Reset filters") { reset() }
            }.navigationTitle("Filters").toolbar { Button("Done") { filter = false } }
        }.presentationDetents([.medium, .large])
    }
}
struct CalendarGrid: View {
    let month: String, rows: [Entry], selected: String
    let choose: (String) -> Void
    var body: some View {
        let start = month + "-01"
        let offset = Day.weekday(start)
        let totals = Dictionary(grouping: rows, by: \.date).mapValues { $0.totals }
        let peak = max(1, totals.values.map { abs($0.net) }.max() ?? 0)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 5) {
            ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) {
                Text($0).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(1...(Int(Day.end(month).suffix(2)) ?? 31), id: \.self) { n in
                let date = month + String(format: "-%02d", n)
                let value = totals[date]?.net ?? 0
                let ink: Color = value < 0 ? .coral : .mintInk
                Button {
                    choose(date)
                } label: {
                    VStack(spacing: 4) {
                        Text("\(n)").font(.subheadline.bold())
                        Text(
                            totals[date] == nil
                                ? " "
                                : dollars(value).formatted(
                                    .number.notation(.compactName).precision(.fractionLength(0)))
                        )
                        .lineLimit(1).minimumScaleFactor(0.55).font(.caption2.monospacedDigit())
                    }.frame(maxWidth: .infinity, minHeight: 47)
                        .background(
                            ink.opacity(value == 0 ? 0 : 0.09 + 0.32 * sqrt(Double(abs(value)) / Double(peak))),
                            in: .rect(cornerRadius: 10)
                        )
                        .overlay {
                            if selected == date {
                                RoundedRectangle(cornerRadius: 10).stroke(Color.flux, lineWidth: 2)
                            }
                        }
                }.buttonStyle(.plain).accessibilityLabel("\(date), \(money(value)) net")
            }
        }
        LabeledContent("Posted net · " + Day.short(selected), value: money(totals[selected]?.net ?? 0)).font(
            .caption.bold()
        ).padding(8)
    }
}

struct ReviewInbox: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @State private var filter = "All"
    var body: some View {
        let flagged = (session.data ?? ledger).flagged.filter {
            filter == "All" || (filter == "Suggestions" ? $0.suggestion != nil : $0.kindName == "unresolved")
        }
        let groups = Dictionary(grouping: flagged) { t in
            [
                t.ruleKey?.isEmpty == false ? t.group : t.id, t.amount > 0 ? "+" : "-", t.currency,
                t.suggestedKind ?? t.kind, t.suggestion ?? "",
            ].joined(separator: "|")
        }.values.sorted { $0.count > $1.count }
        List {
            Picker("Review", selection: $filter) {
                ForEach(["All", "Suggestions", "Movement"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Section("\(flagged.count) to review") {
                if groups.isEmpty { ContentUnavailableView("All caught up", systemImage: "checkmark.seal") }
                ForEach(groups, id: \.first?.id) { rows in
                    let t = rows[0]
                    NavigationLink {
                        GroupReview(rows: rows)
                    } label: {
                        HStack {
                            CategoryGlyph(name: t.suggestion ?? t.category)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(t.counterparty ?? t.merchant).font(.subheadline.bold())
                                Text(t.suggestion ?? t.memo ?? t.decision ?? t.category).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(money(rows.reduce(0) { $0 + $1.amount }, t.currency)).font(
                                    .subheadline.monospacedDigit())
                                Text("\(rows.count) entries").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Review inbox")
    }
}
struct GroupReview: View {
    let rows: [Entry]
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var selected: Set<String>
    @State private var choice: Rule
    @State private var learn = false
    init(rows: [Entry]) {
        self.rows = rows
        let sample = rows[0]
        let options = Rule.choices(for: sample.amount)
        _selected = State(initialValue: Set(rows.map(\.id)))
        _choice = State(
            initialValue: options.first {
                $0.category == sample.suggestion && $0.kind == (sample.suggestedKind ?? sample.kind)
            }
                ?? (options.contains(sample.classification)
                    ? sample.classification : Rule(kind: "", category: "Choose a classification")))
    }
    var body: some View {
        Form {
            Section {
                Picker("Classification", selection: $choice) {
                    if choice.kind.isEmpty { Text("Choose…").tag(choice) }
                    ForEach(Rule.choices(for: rows[0].amount), id: \.self) { Text($0.label).tag($0) }
                }
                if rows.contains(where: { $0.ruleKey?.isEmpty == false }) {
                    Toggle("Remember merchant rules", isOn: $learn)
                }
                Button("Apply to \(selected.count) entries") {
                    if session.update({ book in
                        let lookup = Dictionary(uniqueKeysWithValues: book.visible.transactions.map { ($0.id, $0) })
                        for t in rows where selected.contains(t.id) {
                            guard let current = lookup[t.id], current.correction == t.correction,
                                Rule.choices(for: current.amount).contains(choice)
                            else { throw Failure("Activity changed. Reopen this group.") }
                            try book.queue(.category(id: t.id, before: t.correction, after: choice))
                            if learn, let key = t.ruleKey, !key.isEmpty { try book.put(key, .rule(value: choice)) }
                        }
                    }) {
                        dismiss()
                    }
                }.disabled(selected.isEmpty || choice.kind.isEmpty || session.busy)
            }
            ForEach(rows) { t in
                HStack {
                    Button {
                        if !selected.insert(t.id).inserted { selected.remove(t.id) }
                    } label: {
                        Image(systemName: selected.contains(t.id) ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.borderless).accessibilityLabel("Include entry")
                    RowLink(row: t)
                }
            }
        }.navigationTitle("Review entries")
    }
}
