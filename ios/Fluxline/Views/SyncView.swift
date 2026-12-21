import SwiftUI

extension View {
    @ViewBuilder func literalText() -> some View {
        #if os(iOS)
            self.textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
            self.autocorrectionDisabled()
        #endif
    }
}
struct PairView: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var link = ""
    @State private var token = ""
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image("Brand").resizable().frame(width: 54, height: 54)
                    Text("Connect to your Mac over Tailscale. Your ledger stays available offline.").font(
                        .subheadline)
                }
            }
            Section("Private link") {
                TextField("https://your-mac.your-network.ts.net", text: $link).literalText()
                    #if os(iOS)
                        .keyboardType(.URL)
                    #endif
                SecureField("Native sync key", text: $token).literalText()
            }
            Section {
                Button {
                    let changing = session.data != nil
                    Task {
                        if await session.pair(link: link, key: token) {
                            token = ""
                            if changing { dismiss() }
                        }
                    }
                } label: {
                    HStack {
                        if session.busy { ProgressView() }
                        Text("Pair with Mac").frame(maxWidth: .infinity)
                    }
                }.prominentGlass().disabled(session.busy || token.isEmpty || link.isEmpty)
            } footer: {
                Text(
                    "On your Mac, open Fluxline → Settings → iPhone companion. Copy the private link, then choose Create native sync key. The web app’s pairing key is read-only and won’t work here."
                )
            }
        }.navigationTitle("Pair Fluxline")
            .onAppear { if !session.host.isEmpty { link = "https://" + session.host } }
    }
}

struct SyncView: View {
    @Environment(\.openURL) private var openURL
    let ledger: Ledger
    @EnvironmentObject var session: Session
    @State private var erasing = false
    @State private var recovering = false
    var hasBank: Bool { (session.data ?? ledger).banks.contains { session.configured($0.id) } }
    var body: some View {
        List {
            Section {
                Label(session.status, systemImage: "arrow.triangle.2.circlepath").font(.subheadline)
                if session.busy { ProgressView().progressViewStyle(.linear) }
                if let book = session.book {
                    LabeledContent(
                        "Last Mac sync", value: book.lastMacSync.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Queued edits", value: String(book.edits.count))
                    if !book.fetched.isEmpty {
                        Text("Bank changes are local until the Mac checks Plaid.").font(.footnote)
                    }
                }
                Button {
                    Task { await session.refresh(banks: false) }
                } label: {
                    Label("Sync with Mac", systemImage: "laptopcomputer")
                }
                if hasBank {
                    Button {
                        Task { await session.refresh(mac: false) }
                    } label: {
                        Label("Fetch banks on iPhone", systemImage: "building.columns")
                    }
                }
                if session.book?.fetched.isEmpty == false {
                    Button("Use Mac bank records…") { recovering = true }
                        .confirmationDialog(
                            "If a bank was disconnected or cannot refresh, replace phone bank downloads with the Mac’s copy. Your edits will still sync.",
                            isPresented: $recovering, titleVisibility: .visible
                        ) {
                            Button("Use Mac records", role: .destructive) {
                                Task { await session.refresh(banks: false, preferMac: true) }
                            }
                        }
                }
            } header: {
                Text("Local ledger")
            } footer: {
                Text(
                    "Saving on this phone works offline. Sync sends edits to your Mac and downloads its latest ledger."
                )
            }
            if let book = session.book, !book.conflicts.isEmpty {
                Section("Resolve changes") {
                    ForEach(book.conflicts) { edit in ConflictView(edit: edit, base: book.base) }
                }
            }
            Section {
                Toggle(
                    "Auto-sync with Mac",
                    isOn: Binding(
                        get: { session.macAuto },
                        set: { value in session.configure { $0.automaticMacSync = value } }))
                if hasBank {
                    Toggle(
                        "Fetch banks on unlock",
                        isOn: Binding(
                            get: { session.bankAuto },
                            set: { value in session.configure { $0.automaticBankRefresh = value } }))
                }
                Text(session.host).font(.footnote).foregroundStyle(.secondary)
                NavigationLink("Update Mac pairing") { PairView() }
            } header: {
                Text("Connection")
            } footer: {
                Text(
                    "Auto-sync runs on unlock and after edits. Automatic updates can retry when connectivity returns while Fluxline is open."
                )
            }
            Section {
                #if os(iOS)
                    if BankInbox.pending {
                        Button("Import bank access from Mac") { session.offerBankImport = true }
                    }
                #endif
                if session.canManageBanks {
                    if session.hasLink {
                        Button("Finish connection") { Task { _ = await session.bankAction("finish") } }
                        Button("Cancel setup", role: .cancel) { session.configure { $0.pendingLink = nil } }
                    } else {
                        Button("Connect a bank", systemImage: "plus.circle") {
                            Task { if let url = await session.bankAction("link") { openURL(url) } }
                        }
                    }
                    Text(
                        "Shared bank setup uses your Mac over Tailscale. After Plaid opens, complete sign-in and return here to finish. New banks start in Mac-only mode."
                    ).font(.caption).foregroundStyle(.secondary)
                }
                ForEach((session.data ?? ledger).banks) { bank in
                    NavigationLink {
                        BankSetup(bank: bank)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(bank.institution.isEmpty ? "Bank" : bank.institution)
                            Text(
                                (session.configured(bank.id) ? "Direct fetch · " : "Mac only · ")
                                    + bank.environment
                            ).font(.caption).foregroundStyle(.secondary)
                            if bank.needsAttention == true {
                                Label("Check connection on Mac", systemImage: "exclamationmark.triangle").font(
                                    .caption
                                ).foregroundStyle(.orange)
                            }
                            if let date = bank.lastSync {
                                Text(
                                    "Updated " + date.prefix(16).replacingOccurrences(of: "T", with: " ") + " UTC"
                                ).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if ledger.banks.isEmpty {
                    Text("Connect a bank on your Mac to set up independent fetching here.").foregroundStyle(
                        .secondary)
                }
            } header: {
                Text("Bank connections")
            } footer: {
                Text("A direct fetch contacts Plaid from this device. Mac sync never transfers bank credentials.")
            }
            Section {
                Button("Lock Fluxline") { session.lock() }
                Button("Erase iPhone data", role: .destructive) { erasing = true }
                    .confirmationDialog(
                        "Delete the local ledger, all unsynced changes and device keys? The Mac will keep its own data.",
                        isPresented: $erasing, titleVisibility: .visible
                    ) {
                        Button("Erase this iPhone’s copy", role: .destructive) { session.erase() }
                    }
            }
        }.disabled(session.busy).navigationTitle("Sync")
    }
}

struct BankSetup: View {
    @Environment(\.openURL) private var openURL
    @State private var disconnect = false
    let bank: Bank
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) var dismiss
    @State private var client = ""
    @State private var secret = ""
    @State private var token = ""
    @State private var consent = false
    @State private var removing = false
    var body: some View {
        Form {
            Section {
                Text(
                    "Direct access is optional. Plaid advises keeping long-lived credentials off client devices. Enabling this puts a second copy in this phone’s Keychain. Anyone able to use those credentials may access bank data."
                )
                Text(
                    "Use only your own authorized credentials for this existing connection. Never enter your bank password. Revoking Mac sync does not revoke direct access."
                ).font(.footnote)
                LabeledContent("Environment", value: bank.environment)
                Text("Item · " + bank.id).font(.caption.monospaced()).textSelection(.enabled)
            }
            if session.canManageBanks && bank.environment == "production" {
                Section("Shared connection") {
                    if !session.hasLink {
                        Button("Reconnect with Plaid") {
                            Task { if let url = await session.bankAction("link", bank: bank.id) { openURL(url) } }
                        }
                    }
                    Button("Disconnect from both devices", role: .destructive) { disconnect = true }
                        .confirmationDialog(
                            "Disconnect this bank from Plaid? Existing history stays in the ledger. You will need to link the bank again to fetch updates.",
                            isPresented: $disconnect, titleVisibility: .visible
                        ) {
                            Button("Disconnect bank", role: .destructive) {
                                Task {
                                    _ = await session.bankAction("disconnect", bank: bank.id)
                                    if session.data?.banks.contains(where: { $0.id == bank.id }) == false {
                                        dismiss()
                                    }
                                }
                            }
                        }
                    Text("Requires the paired Mac. Return to Sync to finish reconnecting.").font(.caption)
                }
            }
            Section("Private device setup") {
                SecureField("Plaid client ID", text: $client).literalText()
                SecureField("Plaid secret", text: $secret).literalText()
                SecureField("Item access token", text: $token).literalText()
                Toggle("I understand the device risk", isOn: $consent)
                Button("Verify and fetch") {
                    let credentials = Credentials(clientID: client, secret: secret, accessToken: token)
                    Task {
                        if await session.enroll(bank, credentials: credentials) {
                            client = ""
                            secret = ""
                            token = ""
                            dismiss()
                        }
                    }
                }.disabled(
                    !consent
                        || [client, secret, token].contains(where: {
                            $0.isEmpty || $0.contains(where: { $0.isWhitespace })
                        }))
            }
            if session.busy { ProgressView("Verifying this bank…") }
            if session.configured(bank.id) {
                Button("Remove direct credentials", role: .destructive) { removing = true }
                    .confirmationDialog("Remove this bank’s credentials from Keychain?", isPresented: $removing) {
                        Button("Remove credentials", role: .destructive) {
                            session.configure { $0.banks[bank.id] = nil }
                        }
                    }
            }
        }.disabled(session.busy).navigationTitle(bank.institution)
    }
}

struct ConflictView: View {
    let edit: Edit
    let base: Ledger
    @EnvironmentObject var session: Session
    private var values: (String, String, String) {
        switch edit {
        case .record(let id, let a, let b):
            let template = a ?? b
            return (
                (template?.kind ?? "Change") + " · "
                    + (base.accounts.first { $0.id == id }?.name ?? String(id.prefix(24))),
                template?.current(id, base)?.summary ?? "Unset", b?.summary ?? "Remove"
            )
        case .note(let id, _, let after):
            let row = base.transactions.first { $0.id == id }
            return ("Note · " + (row?.merchant ?? "Removed record"), row?.note ?? "Unavailable", after)
        case .category(let id, _, let after):
            let row = base.transactions.first { $0.id == id }
            return (
                "Category · " + (row?.merchant ?? "Removed record"), row?.classification.label ?? "Unavailable",
                after.label
            )
        case .budget(let id, let month, _, let after):
            return (
                budgetName(id) + " · " + (month == "*" ? "Recurring" : month),
                base.budgets[month]?[id].map { money($0) } ?? "Unset", after.map { money($0) } ?? "Unset"
            )
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(values.0).font(.headline)
            Text("Mac · " + values.1)
            Text("iPhone · " + values.2).textSelection(.enabled)
            HStack {
                Button("Keep Mac") { _ = session.update { try $0.resolve(edit, usePhone: false) } }
                if edit.based(on: base) != nil {
                    Button("Queue iPhone edit") { _ = session.update { try $0.resolve(edit, usePhone: true) } }
                }
            }.buttonStyle(.bordered)
        }.font(.subheadline)
    }
}
