import SwiftUI
import UniformTypeIdentifiers

struct ImportScreen: View {
    let ledger: Ledger
    @State var account = ""
    @State var kind = "Statement"
    @State private var date = Date()
    @State private var picking = false
    @State private var invert = false
    @State private var input = ""
    @State private var preview: CSVPreview?
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    var choices: [Account] {
        (session.data ?? ledger).accounts.filter {
            kind == "Statement" || $0.type == "investment" && $0.currency == "USD"
        }
    }
    var body: some View {
        Form {
            Section("Destination") {
                Picker("Import", selection: $kind) {
                    ForEach(["Statement", "Valuations", "Holdings"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                Picker("Account", selection: $account) {
                    Text("Choose…").tag("")
                    ForEach(choices) { Text($0.name).tag($0.id) }
                }
                if kind == "Holdings" {
                    DatePicker("As of", selection: $date, in: ...Date(), displayedComponents: .date)
                }
                if kind == "Statement" { Toggle("Positive amounts are purchases", isOn: $invert) }
                if choices.isEmpty { NavigationLink("Add account") { AccountForm() } }
            }
            Section {
                Button("Choose CSV", systemImage: "doc.badge.plus") { picking = true }
                TextField("Or paste CSV here", text: $input, axis: .vertical).lineLimit(3...6).literalText().font(
                    .caption.monospaced())
            } footer: {
                Text(
                    kind == "Holdings"
                        ? "Columns • symbol, asset_class, value"
                        : kind == "Valuations"
                            ? "Columns • date, value, flow. Optional benchmark, dividends, interest, realized, unrealized."
                            : "Include date, description and amount or debit and credit. Use YYYY-MM-DD or MM/DD/YYYY."
                )
            }
            Button("Preview import") {
                guard let account = choices.first(where: { $0.id == account }) else { return }
                do {
                    preview = try CSVPreview(
                        input, account: account, ledger: session.data ?? ledger, kind: kind, date: Day.key(date),
                        invert: invert)
                } catch { session.message = error.localizedDescription }
            }.disabled(input.isEmpty || !choices.contains { $0.id == account })
            if let preview {
                Section("Preview") {
                    LabeledContent("Rows", value: "\(preview.count)")
                    LabeledContent("Duplicates skipped", value: "\(preview.duplicates)")
                    ForEach(preview.changes.prefix(5)) { edit in
                        if case .record(_, _, let record) = edit { Text(record?.summary ?? "").font(.caption) }
                    }
                    Button("Import on iPhone") {
                        if session.update({ book in try preview.commit(&book) }) { dismiss() }
                    }.disabled(session.busy || preview.changes.isEmpty)
                }
            }
        }.navigationTitle("Import CSV")
            .onChange(of: kind) { _, _ in
                account = ""
                preview = nil
            }
            .onChange(of: input) { _, _ in preview = nil }
            .onChange(of: account) { _, _ in preview = nil }
            .onChange(of: invert) { _, _ in preview = nil }
            .onChange(of: date) { _, _ in preview = nil }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                do {
                    let url = try result.get()
                    let scope = url.startAccessingSecurityScopedResource()
                    defer { if scope { url.stopAccessingSecurityScopedResource() } }
                    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 10_000_000 else {
                        throw Failure("Too large")
                    }
                    input = try String(contentsOf: url, encoding: .utf8)
                } catch { session.message = "Choose a UTF-8 CSV smaller than 10 MB." }
            }
    }
}
