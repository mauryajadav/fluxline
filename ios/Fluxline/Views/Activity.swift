import SwiftUI

struct EntryLine: View {
    let row: Entry
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing: 12) {
            CategoryGlyph(name: row.classification.category)
                .overlay(alignment: .topTrailing) {
                    if row.review { Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.orange) }
                }
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.merchant).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text(
                        row.classification.category + " · " + row.date.suffix(5) + (row.pending ? " · Pending" : "")
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                if !size.isAccessibilitySize { Spacer(minLength: 4) }
                Text(money(row.amount, row.currency)).font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(row.amount > 0 ? Color.mintInk : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
            }
        }.frame(minHeight: 44).contentShape(Rectangle())
    }
}
struct EntryEditor: View {
    @State private var row: Entry
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var note: String
    @State private var rule: Rule
    @State private var learn = false
    @State private var points = ""
    init(row: Entry) {
        _row = State(initialValue: row)
        _note = State(initialValue: row.note)
        _points = State(initialValue: row.points.map { String($0) } ?? "")
        _rule = State(initialValue: row.classification)
    }
    var body: some View {
        let options = Rule.choices(for: row.amount)
        Form {
            Section {
                Text(row.merchant).font(.title3.bold())
                Text(money(row.amount, row.currency)).font(.largeTitle.bold())
                LabeledContent(row.pending ? "Pending" : "Posted", value: row.date)
                if let account = session.data?.accounts.first(where: { $0.id == row.account }) {
                    LabeledContent("Account", value: account.name)
                }
            }
            Section("Classification") {
                if let suggestion = row.suggestion,
                    let choice = options.first(where: {
                        $0.category == suggestion && $0.kind == (row.suggestedKind ?? $0.kind)
                    })
                {
                    Button("Use suggestion · " + choice.label) { rule = choice }
                }
                if let key = row.ruleKey, !key.isEmpty { Toggle("Remember for this merchant", isOn: $learn) }
                TextField("Reward points", text: $points)
                if row.points != nil && points.isEmpty {
                    Text("Enter 0 to reset points.").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Category", selection: $rule) {
                    if !options.contains(row.classification) {
                        Text(row.classification.label).tag(row.classification)
                    }
                    ForEach(options, id: \.self) { item in Text(item.label).tag(item) }
                }
                TextField("Add a note", text: $note, axis: .vertical).lineLimit(3...8)
                if note.utf8.count > 2000 { Text("Shorten the note to 2,000 bytes.").foregroundStyle(.red) }
            }
            Button("Save on iPhone") {
                if session.update({ book in
                    guard let current = book.visible.transactions.first(where: { $0.id == row.id }),
                        note == row.note || current.note == row.note,
                        (rule == row.classification && !learn && !row.review)
                            || current.classification == row.classification
                    else { throw Failure("This transaction changed. Reopen it before saving.") }
                    if !points.isEmpty, let n = Int64(points), n != row.points {
                        guard current.points == row.points else {
                            throw Failure("Points changed. Reopen this entry.")
                        }
                        try book.put(row.id, .points(value: n))
                    }
                    if learn, let key = row.ruleKey, options.contains(rule) {
                        try book.put(key, .rule(value: rule))
                    }
                    if note != row.note { try book.queue(.note(id: row.id, before: row.note, after: note)) }
                    if rule != row.classification || learn || (row.review && options.contains(rule)) {
                        try book.queue(.category(id: row.id, before: row.correction, after: rule))
                    }
                }) {
                    dismiss()
                }
            }.disabled(
                session.busy || note.utf8.count > 2000 || (row.points != nil && points.isEmpty)
                    || (!points.isEmpty && !(-1_000_000_000...1_000_000_000).contains(Int64(points) ?? Int64.max))
                    || ((learn || rule != row.classification) && !options.contains(rule)))
        }.navigationTitle("Edit transaction")
    }
}

struct Budgets: View {
    let ledger: Ledger
    @EnvironmentObject var session: Session
    private let categories = ["__overall", "__income"] + Rule.spending
    var body: some View {
        let month = session.month
        let history = ledger.monthly
        let current = history[month] ?? Totals()
        List {
            MonthPicker(latest: ledger.currentMonth).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Section {
                BudgetOverview(ledger: ledger, month: month)
            }
            Section("Monthly plan · USD") {
                ForEach(categories, id: \.self) { category in
                    let total = ledger.limit(category, month: month) ?? 0
                    let carry = ledger.carried(category, month: month, totals: history)
                    let used =
                        category == "__overall"
                        ? current.spend
                        : category == "__income" ? current.income : current.categories[category] ?? 0
                    NavigationLink {
                        LimitEditor(category: category, month: month, ledger: ledger)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                CategoryGlyph(name: category)
                                LabeledContent(
                                    budgetName(category),
                                    value: money(used) + (total > 0 ? " / " + money(total + carry) : "")
                                ).font(.subheadline)
                            }
                            if total > 0 {
                                ProgressView(value: max(0, min(1, Double(used) / Double(total + carry))))
                                    .tint(used > total + carry && category != "__income" ? .red : Color.flux)
                            }
                            if carry > 0 {
                                Text(money(carry) + " carried forward").font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 3)
                    }
                }
            }
        }.navigationTitle("Budgets")
    }
}

func budgetName(_ key: String) -> String {
    key == "__overall" ? "Total spending" : key == "__income" ? "Income target" : key
}
struct LimitEditor: View {
    let category, month: String
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var recurring = false
    @State private var carry = false
    @State private var text = ""
    private var scope: String { recurring ? "*" : month }
    @State private var existing: Int64?
    @State private var originalCarry: String?
    private var amount: Int64? { cents(text) }
    var body: some View {
        Form {
            Picker("Applies to", selection: $recurring) {
                Text(Months.label(month)).tag(false)
                Text("Recurring").tag(true)
            }.pickerStyle(.segmented)
            Section {
                TextField("USD amount", text: $text)
                    #if os(iOS)
                        .keyboardType(.decimalPad)
                    #endif
                if !recurring && Rule.spending.contains(category) {
                    Toggle("Carry unused funds forward", isOn: $carry)
                }
                Button("Save limit") { save(amount) }.disabled(
                    (carry && !recurring && amount == 0) || amount == nil || session.busy)
                if existing != nil {
                    Button(recurring ? "Remove recurring limit" : "Remove month override", role: .destructive) {
                        save(nil)
                    }.disabled(session.busy)
                }
            } footer: {
                Text("A month override replaces the recurring limit. Enter 0 to skip a month.")
            }
        }.navigationTitle(budgetName(category))
            .onChange(of: recurring, initial: true) { _, _ in
                existing = ledger.budgets[scope]?[category]
                originalCarry = ledger.rollover[category]
                carry = originalCarry.map { $0 <= month } ?? false
                text = existing.map { String(format: "%.2f", Double($0) / 100) } ?? ""
            }
    }
    func save(_ value: Int64?) {
        if session.update({ book in
            guard book.visible.budgets[scope]?[category] == existing,
                recurring || book.visible.rollover[category] == originalCarry
            else {
                throw Failure("This budget changed. Reopen it before saving.")
            }
            if !recurring && Rule.spending.contains(category) {
                if carry && (value ?? 0) > 0 && !(ledger.rollover[category].map { $0 <= month } ?? false) {
                    try book.put(category, .rollover(value: month))
                } else if !carry, let start = ledger.rollover[category], start <= month {
                    try book.remove(category, .rollover(value: start))
                }
            }
            try book.queue(.budget(id: category, month: scope, before: existing, after: value))
        }) {
            dismiss()
        }
    }
}
