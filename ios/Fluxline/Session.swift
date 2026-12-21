import Foundation
import LocalAuthentication
import Network
import SwiftUI

@MainActor final class Session: ObservableObject {
    @Published private(set) var book: Notebook?
    private(set) var bills = [Bill]()
    @Published private(set) var data: Ledger?
    @Published private(set) var busy = false
    @Published private(set) var setup = false
    @Published private(set) var canRetryAuthentication = false
    private var authentication: LAContext?
    @Published var message: String?
    @Published var offerBankImport = false
    @Published var month = Months.key(Date())
    @Published var status = "Saved on this iPhone"
    private var vault: Vault?
    private var epoch = UUID()
    private var lastAttempt: Date?
    private var pendingSync: Task<Void, Never>?
    private let monitor = NWPathMonitor()
    init() {
        #if os(iOS)
            if CommandLine.arguments.contains("prepare-bank-import") {
                do { try BankInbox.prepare() } catch {
                    message = "Couldn’t prepare bank import. Unlock this phone and retry from the Mac."
                }
            }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in await self?.automatic() }
        }
        monitor.start(queue: DispatchQueue(label: "Fluxline.connectivity"))
    }
    deinit { monitor.cancel() }
    var host: String { vault?.pairing.url.host ?? "" }
    var macAuto: Bool { vault?.automaticMacSync ?? true }
    var bankAuto: Bool { vault?.automaticBankRefresh ?? false }
    func configured(_ id: String) -> Bool { vault?.banks[id] != nil }

    func lock(background: Bool = false) {
        pendingSync?.cancel()
        epoch = UUID()
        authentication?.invalidate()
        authentication = nil
        canRetryAuthentication = !background
        busy = false
        vault = nil
        data = nil
        book = nil
        bills = []
        setup = false
        offerBankImport = false
        message = nil
        status = "Saved on this iPhone"
    }

    private func display(_ next: Notebook) {
        if book == nil { month = next.base.currentMonth }
        book = next
        let snapshot = next.visible
        bills = Bill.detect(snapshot)
        data = snapshot
    }
    private func commit(_ next: Notebook) throws {
        guard let vault else { throw Failure("Unlock first.") }
        try Database.local().save(next, key: vault.key)
        display(next)
    }

    func becameActive() {
        // Face ID itself can briefly make the scene inactive. Only a real
        // background transition should rearm a cancelled or manual lock.
        if data != nil {
            Task { await automatic() }
        } else if !canRetryAuthentication {
            authenticate()
        }
    }

    func authenticate() {
        guard !busy, !setup, data == nil else { return }
        let stamp = epoch
        let context = LAContext()
        authentication = context
        canRetryAuthentication = false
        busy = true
        Task { await unlock(context, stamp: stamp) }
    }

    private func unlock(_ context: LAContext, stamp: UUID) async {
        guard stamp == epoch else { return }
        do {
            let unlocked = try await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: "Unlock your private Fluxline ledger.")
            guard stamp == epoch else { return }
            if unlocked {
                vault = try Keychain.load()
                if let vault, let saved = try Database.local().read(key: vault.key) {
                    display(saved)
                } else {
                    setup = true
                }
            }
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            // Leave the ledger locked until the user retries or reopens the app.
        } catch {
            if stamp == epoch { message = "Couldn’t open Fluxline. \(error.localizedDescription)" }
        }
        guard stamp == epoch else { return }
        authentication = nil
        canRetryAuthentication = data == nil && !setup
        if canRetryAuthentication { vault = nil }
        busy = false
        if data != nil {
            #if os(iOS)
                if BankInbox.pending {
                    offerBankImport = true
                    return
                }
            #endif
            await automatic()
        }
    }

    #if os(iOS)
        func importBanks(automatic: Bool) async {
            guard !busy, let ledger = data, let pairing = vault?.pairing else { return }
            let stamp = epoch
            do {
                let packet = try BankInbox.read(ledger: ledger.ledger, token: pairing.token)
                let banks = ledger.banks.filter {
                    $0.environment == packet.environment && packet.tokens[$0.id] != nil
                }
                guard banks.count == packet.tokens.count else {
                    throw Failure("Sync the bank list with your Mac first.")
                }
                var saved = 0
                var existing = 0
                for bank in banks {
                    if configured(bank.id) {
                        existing += 1
                        continue
                    }
                    guard let token = packet.tokens[bank.id] else { continue }
                    status = "Verifying bank \(saved + existing + 1) of \(banks.count)"
                    let credentials = Credentials(
                        clientID: packet.clientID, secret: packet.secret, accessToken: token)
                    if await enroll(bank, credentials: credentials) { saved += 1 }
                    guard stamp == epoch else { return }
                }
                if automatic && saved + existing > 0 { configure { $0.automaticBankRefresh = true } }
                let failed = banks.count - saved - existing
                BankInbox.finish("verified=\(saved) existing=\(existing) failed=\(failed) auto=\(bankAuto)")
                status = "Direct fetch enabled for \(saved + existing) of \(banks.count) bank connections."
                message =
                    status
                    + (failed > 0 ? " Check Bank connections under Sync for any remaining Mac-only banks." : "")
            } catch {
                BankInbox.finish("rejected")
                message =
                    "Bank import expired or didn’t match this phone and ledger. Sync with your Mac and request a new import."
            }
        }
    #endif

    func pair(link: String, key: String) async -> Bool {
        guard !busy, setup || data != nil else { return false }
        let stamp = epoch
        busy = true
        defer { if stamp == epoch { busy = false } }
        do {
            let pairing = try Pairing(link: link, key: key)
            let reply = try await exchange(pairing, Exchange(ledger: nil, edits: [], refresh: []))
            guard stamp == epoch else { return false }
            guard data == nil || data?.ledger == reply.state.ledger else {
                throw Failure(
                    "This is a different ledger. Keep the original link or erase this phone’s data first.")
            }
            var next = Vault(pairing: pairing)
            if let current = vault, book != nil {
                next = current
                next.pairing = pairing
            }
            try Keychain.save(next)
            vault = next
            if book == nil {
                var fresh = Notebook(base: reply.state)
                fresh.base.sortRows()
                try commit(fresh)
            }
            setup = false
            status = "Paired with Mac"
            return true
        } catch {
            if epoch == stamp {
                message =
                    (error as? Failure)?.message ?? "Pairing failed. Check Tailscale and the native sync key."
            }
            return false
        }
    }

    func update(_ operation: (inout Notebook) throws -> Void) -> Bool {
        guard !busy, var next = book else {
            if busy && data != nil { message = "Sync in progress. Wait for it to finish and save again." }
            return false
        }
        do {
            try operation(&next)
            try commit(next)
            status = "Saved on this iPhone"
            pendingSync?.cancel()
            if macAuto && !next.edits.isEmpty {
                pendingSync = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled, let self, self.macAuto else { return }
                    await self.refresh(banks: false, manual: false)
                }
            }
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
    func configure(_ operation: (inout Vault) -> Void) {
        guard !busy, var next = vault else { return }
        operation(&next)
        do {
            try Keychain.save(next)
            vault = next
            objectWillChange.send()
        } catch { message = error.localizedDescription }
    }
    func erase() {
        guard !busy else { return }
        do {
            try Database.local().clear()
            try Keychain.clear()
            lock()
        } catch { message = error.localizedDescription }
    }
    func checkForMacChanges() async {
        guard !busy, !offerBankImport, book != nil, macAuto else { return }
        await refresh(banks: false, manual: false)
    }
    func automatic() async {
        guard !busy, !offerBankImport, book != nil, macAuto || bankAuto,
            lastAttempt.map({ Date().timeIntervalSince($0) > 60 }) ?? true
        else { return }
        lastAttempt = Date()
        await refresh(banks: bankAuto, mac: macAuto, manual: false)
    }
    var canManageBanks: Bool {
        data?.banks.contains(where: { $0.environment == "production" && configured($0.id) }) == true
    }
    var hasLink: Bool { vault?.pendingLink != nil }

    func bankAction(_ action: String, bank: String? = nil) async -> URL? {
        guard !busy, var next = vault, let ledger = data,
            let source = ledger.banks.first(where: { $0.environment == "production" && configured($0.id) }),
            let credential = next.banks[source.id]
        else { return nil }
        let stamp = epoch
        busy = true
        defer { if stamp == epoch { busy = false } }
        do {
            let link = action == "finish" ? next.pendingLink : nil
            if action == "disconnect" && (book?.fetched.isEmpty == false || book?.edits.isEmpty == false) {
                throw Failure("Sync pending changes before disconnecting a bank.")
            }
            let command = BankLink.Command(
                action: action, ledger: ledger.ledger, id: link?.bank ?? bank, token: link?.token)
            let result = try await BankLink.request(command, next.pairing, credential: credential)
            guard stamp == epoch else { return nil }
            if action == "link" {
                guard let url = result.checkedURL, let token = result.token, token.hasPrefix("link-") else {
                    throw Failure("Plaid didn’t return a valid secure link.")
                }
                next.pendingLink = PendingLink(token: token, bank: bank)
                try Keychain.save(next)
                vault = next
                return url
            }
            if action == "finish" && result.status == "waiting" {
                throw Failure("Finish signing in with Plaid, then try again.")
            }
            next.pendingLink = nil
            if action == "disconnect", let bank { next.banks[bank] = nil }
            try Keychain.save(next)
            vault = next
            if action == "finish" && result.status != "ready" {
                throw Failure("The bank link closed. Start a new connection.")
            }
            busy = false
            await refresh(banks: false)
        } catch {
            if stamp == epoch {
                message =
                    (error as? Failure)?.message
                    ?? "Connect to your Mac through Tailscale to manage shared bank links."
            }
        }
        return nil
    }
    func enroll(_ bank: Bank, credentials: Credentials) async -> Bool {
        guard !busy, let book, var nextVault = vault else { return false }
        let stamp = epoch
        busy = true
        defer { if stamp == epoch { busy = false } }
        do {
            let next = try await BankFeed(bank: bank, credentials: credentials).pull(into: book)
            guard epoch == stamp else { return false }
            nextVault.banks[bank.id] = credentials
            try Keychain.save(nextVault)
            vault = nextVault
            try commit(next)
            status = "Bank downloaded on this iPhone"
            return true
        } catch {
            if epoch == stamp {
                message = (error as? Failure)?.message ?? "Bank download failed. Nothing was sent to the Mac."
            }
            return false
        }
    }

    // Serialize local edits and network commits. A reply from a prior unlocked
    // session cannot restore the ledger after the user locks or erases it.
    func refresh(banks: Bool = true, mac: Bool = true, manual: Bool = true, preferMac: Bool = false) async {
        guard !busy, let vault, var local = book else { return }
        let stamp = epoch
        busy = true
        defer { if epoch == stamp { busy = false } }
        var failures = [String]()
        var completed = [String]()
        if banks {
            for bank in local.base.banks {
                guard let credentials = vault.banks[bank.id] else { continue }
                status = "Fetching " + bank.institution
                do {
                    let result = try await BankFeed(bank: bank, credentials: credentials).pull(into: local)
                    guard epoch == stamp else { return }
                    try commit(result)
                    local = result
                    completed.append(bank.institution)
                } catch {
                    guard epoch == stamp else { return }
                    failures.append(
                        bank.institution + ": " + ((error as? Failure)?.message ?? "Download or save failed."))
                }
            }
        }
        if mac {
            status = "Syncing with Mac"
            do {
                // Only an explicit recovery can discard unconfirmed bank data
                // (e.g. a disconnected Item). Keep all owner edits queued.
                if preferMac {
                    for id in local.fetched { local.cursors[id] = nil }
                    local.fetched = []
                }
                let reply = try await exchange(vault.pairing, local.outgoing)
                guard epoch == stamp else { return }
                try local.accept(reply)
                try commit(local)
                var retained = vault
                retained.banks = retained.banks.filter { key, _ in local.base.banks.contains { $0.id == key } }
                if retained.banks.count != vault.banks.count {
                    try Keychain.save(retained)
                    self.vault = retained
                }
                completed.append("Mac")
                if !local.fetched.isEmpty {
                    failures.append("Edits synced. Bank updates are waiting for verification on your Mac.")
                }
            } catch {
                guard epoch == stamp else { return }
                failures.append((error as? Failure)?.message ?? "Mac unavailable. Check Tailscale and try again.")
            }
        }
        status = completed.isEmpty ? "Using local data" : "Updated " + completed.joined(separator: ", ")
        if !failures.isEmpty {
            status += " · " + failures.joined(separator: " ")
            if manual { message = failures.joined(separator: "\n") }
        }
    }
}
