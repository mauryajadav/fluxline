import Charts
import SwiftUI

struct BudgetOverview: View {
    let ledger: Ledger
    let month: String
    @EnvironmentObject var session: Session
    @State private var category = "__overall"
    @State private var months = 6
    @State private var confirm = false
    private func spent(_ key: String, _ t: Totals) -> Int64 {
        if category == "__overall" { return t.spend }
        if category == "__other" {
            return t.categories.reduce(0) { $0 + ((ledger.limit($1.key, month: key) ?? 0) > 0 ? 0 : $1.value) }
        }
        return t.categories[category] ?? 0
    }
    private func points(_ history: [String: Totals]) -> [PlotValue] {
        let grouped = Dictionary(grouping: ledger.transactions.filter { $0.posted && $0.spending }) {
            String($0.date.prefix(7))
        }
        let first = history.keys.min() ?? month
        return (0..<months).reversed().map { n in
            let key = Months.shift(month, by: -n)
            let limit = ledger.limit(category, month: key) ?? 0
            let cap = limit + ledger.carried(category, month: key, totals: history)
            let amounts = (1...3).compactMap { i -> Double? in
                let prev = Months.shift(key, by: -i)
                if prev < first { return nil }
                let t =
                    key == ledger.currentMonth
                    ? (grouped[prev] ?? []).filter { $0.date.suffix(2) <= ledger.today.suffix(2) }.totals
                    : history[prev] ?? Totals()
                return dollars(spent(prev, t))
            }
            let rows = (grouped[key] ?? []).filter {
                category == "__overall"
                    || (category == "__other"
                        ? (ledger.limit($0.classification.category, month: key) ?? 0) == 0
                        : $0.classification.category == category)
            }
            let average = amounts.count < 2 ? nil : amounts.reduce(0, +) / Double(amounts.count)
            return PlotValue(
                Months.label(key), String(Months.label(key).prefix(3)),
                [
                    key >= first ? dollars(spent(key, history[key] ?? Totals())) : nil,
                    limit > 0 ? dollars(cap) : nil, average,
                ], rows)
        }
    }
    var body: some View {
        let history = ledger.monthly
        let current = history[month] ?? Totals()
        let overall = ledger.limit("__overall", month: month) ?? 0
        let prior = Months.shift(month, by: -1)
        VStack(alignment: .leading, spacing: 14) {
            Text("Budget history").font(.headline)
            HStack {
                Picker("Category", selection: $category) {
                    Text("All spending").tag("__overall")
                    Text("Outside plan").tag("__other")
                    ForEach(Rule.spending, id: \.self) { Text($0) }
                }.labelsHidden()
                Spacer()
                Picker("Range", selection: $months) { ForEach([3, 6, 12], id: \.self) { Text("\($0)M").tag($0) } }
                    .pickerStyle(.segmented).frame(maxWidth: 150)
            }
            Plot(
                points: points(history), series: ["Spent", "Limit", "3M average"],
                inList: true, colors: [.coral, .flux, .mintInk])
            if overall > 0 {
                LabeledContent(
                    overall >= current.spend ? "Remaining" : "Over budget",
                    value: money(abs(overall - current.spend))
                ).font(.headline)
            }
            let outside = current.categories.filter { (ledger.limit($0.key, month: month) ?? 0) <= 0 }.values
                .reduce(0, +)
            LabeledContent("Outside category limits", value: money(outside)).font(.subheadline)
            NavigationLink("Edit monthly plan") { PlanEditor(ledger: ledger, month: month) }.buttonStyle(
                .borderless)
            Button("Copy previous month") { confirm = true }.buttonStyle(.borderless)
                .confirmationDialog(
                    "Replace limits with the plan from \(Months.label(prior))?", isPresented: $confirm,
                    titleVisibility: .visible
                ) {
                    Button("Copy limits") {
                        _ = session.update { book in
                            for name in ["__overall", "__income"] + Rule.spending {
                                let old = ledger.budgets[month]?[name]
                                let new = ledger.limit(name, month: prior)
                                if old != new {
                                    try book.queue(.budget(id: name, month: month, before: old, after: new))
                                }
                            }
                        }
                    }
                }
        }.padding(.vertical, 6)
    }
}
struct PlanEditor: View {
    let ledger: Ledger, month: String
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var original: [String: Int64] = [:]
    @State private var fields: [String: String] = [:]
    @State private var recurring = false
    var scope: String { recurring ? "*" : month }
    let keys = ["__overall", "__income"] + Rule.spending
    var body: some View {
        Form {
            Picker("Scope", selection: $recurring) {
                Text(Months.label(month)).tag(false)
                Text("Recurring").tag(true)
            }.pickerStyle(.segmented)
            Text("Leave blank to remove an override. Use zero to skip a limit.").font(.caption)
            ForEach(keys, id: \.self) { key in
                LabeledContent(budgetName(key)) {
                    TextField("USD", text: Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 }))
                        .multilineTextAlignment(.trailing)
                }
            }
        }.navigationTitle("Edit plan").toolbar {
            Button("Save") {
                if session.update({ book in
                    let current = book.visible.budgets[scope] ?? [:]
                    for k in keys {
                        let field = fields[k] ?? ""
                        let old = original[k]
                        let new = cents(field)
                        guard field.isEmpty || new != nil else {
                            throw Failure("Check the amount for " + budgetName(k))
                        }
                        if old != new && current[k] != new {
                            guard current[k] == old else {
                                throw Failure(budgetName(k) + " changed. Reopen the plan before saving.")
                            }
                            try book.queue(.budget(id: k, month: scope, before: old, after: new))
                        }
                    }
                }) {
                    dismiss()
                }
            }.disabled(session.busy)
        }.onChange(of: scope, initial: true) { _, _ in
            original = ledger.budgets[scope] ?? [:]
            fields = original.mapValues { decimalInput($0) }
        }
    }
}
