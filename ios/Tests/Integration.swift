import CryptoKit
import Foundation

// This adapter exists only in the test executable. Production accepts HTTPS
// tailnet origins. The test starts its own child process with a fresh demo DB.
struct Loopback: Transport {
    let port: Int
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        var req = request
        req.url = URL(string: "http://127.0.0.1:\(port+1)/api/native/sync")!
        return try await PrivateSession().send(req)
    }
    func post(_ path: String, _ body: [String: Any] = [:]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/" + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, code) = try await PrivateSession().send(req)
        guard code == 200 else { throw Failure("Demo endpoint \(path) returned \(code).") }
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}

final class Fixture: Transport {
    var calls = [String]()
    var responses: [(String, Int)]
    init(_ responses: [(String, Int)]) { self.responses = responses }
    func send(_ r: URLRequest) async throws -> (Data, Int) {
        precondition(r.url?.host == "sandbox.plaid.com" && r.url?.scheme == "https")
        precondition(r.value(forHTTPHeaderField: "PLAID-SECRET") == "mock")
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        precondition(body["access_token"] as? String == "dummy")
        if r.url?.path == "/transactions/sync" {
            precondition((body["options"] as? [String: Bool])?["include_original_description"] == true)
        }
        calls.append(body["cursor"] as? String ?? r.url!.path)
        let first = responses.removeFirst()
        return (Data(first.0.utf8), first.1)
    }
}

@main enum Integration {
    static func main() async throws {
        allocationTests()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mac = Loopback(port: Int.random(in: 21000...40000))
        let server = Process()
        server.executableURL = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath + "/../target/release/fluxline")
        server.currentDirectoryURL = dir
        server.environment = [
            "LEDGER_PROFILE": "demo", "LEDGER_DATA_DIR": dir.path, "PORT": String(mac.port),
            "PHONE_PORT": String(mac.port + 1),
        ]
        try server.run()
        defer {
            if server.isRunning {
                server.terminate()
                server.waitUntilExit()
            }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        guard server.isRunning else { throw Failure("Demo server unavailable") }
        let link = "https://demo.private.ts.net/"
        let empty = Exchange(ledger: nil, edits: [], refresh: [])
        let key = try await mac.post("native/pair")["key"] as! String
        let pair = try Pairing(link: link, key: key)
        try transferTests(key)
        for url in [
            "https://example.com", "http://demo.private.ts.net", "https://demo.private.ts.net@evil.com",
            "https://demo.private.ts.net/api", "https://demo.private.ts.net/?url=x",
        ] {
            let bad = try? Pairing(link: url, key: key)
            precondition(bad == nil)
        }
        let readKey = try await mac.post("pair")["key"] as! String
        let read = try Pairing(link: link, key: readKey)
        let blocked = try? await exchange(read, empty, via: mac)
        precondition(blocked == nil)
        let initial = try await exchange(pair, empty, via: mac)
        precondition(initial.state.transactions.contains { TransactionSource($0).text("payment_channel") != nil })
        var book = Notebook(base: initial.state)
        precondition(book.base.demo && book.base.worth == 3_088_997)
        let row = book.base.transactions.first { $0.amount < 0 && !$0.pending && $0.correction == nil }!
        let note = "Swift private note"
        try book.queue(.note(id: row.id, before: "", after: "first"))
        try book.queue(.note(id: row.id, before: "", after: note))
        try book.queue(.category(id: row.id, before: nil, after: Rule(kind: "expense", category: "Dining")))
        try book.queue(.budget(id: "Dining", month: "2030-01", before: nil, after: 13500))
        precondition(book.edits.count == 3)
        let database = Database(file: dir.appendingPathComponent("phone.sqlite"))
        let vault = Vault(pairing: pair)
        try database.save(book, key: vault.key)
        let bytes = try Data(contentsOf: database.file)
        precondition(bytes.range(of: Data(note.utf8)) == nil)
        let wrong = try? database.read(key: Data(repeating: 0, count: 32))
        precondition(wrong == nil)
        var restored = try database.read(key: vault.key)!
        precondition(restored.edits == book.edits)
        print("PASS encrypted SQLite restart, offline queue, wrong-key failure, read-only isolation")
        let write = restored.outgoing
        _ = try await exchange(pair, write, via: mac)
        let replay = try await exchange(pair, write, via: mac)
        try restored.accept(replay)
        let saved = restored.base.transactions.first { $0.id == row.id }!
        precondition(saved.note == note && saved.classification.category == "Dining")
        precondition(restored.conflicts.isEmpty && restored.base.budgets["2030-01"]?["Dining"] == 13500)
        try restored.queue(.budget(id: "Dining", month: "2030-01", before: nil, after: 14500))
        _ = try await mac.post("budget", ["month": "2030-01", "category": "Dining", "amount": 15500])
        _ = try await mac.post("budget", ["month": "2030-02", "category": "Dining", "amount": 99])
        try restored.accept(try await exchange(pair, restored.outgoing, via: mac))
        precondition(restored.conflicts.count == 1 && restored.base.budgets["2030-01"]?["Dining"] == 15500)
        precondition(restored.base.budgets["2030-02"]?["Dining"] == 99)
        try restored.resolve(restored.conflicts[0], usePhone: true)
        try restored.accept(try await exchange(pair, restored.outgoing, via: mac))
        precondition(restored.base.budgets["2030-01"]?["Dining"] == 14500)
        try restored.queue(.budget(id: "Dining", month: "2030-01", before: nil, after: nil))
        try restored.accept(try await exchange(pair, restored.outgoing, via: mac))
        precondition(restored.base.budgets["2030-01"]?["Dining"] == nil)
        try await testWorkspace(restored, mac, pair)
        _ = try await mac.post("native/revoke")
        let revoked = try? await exchange(pair, empty, via: mac)
        precondition(revoked == nil)
        print("PASS Swift ↔ Rust notes, categories, budgets, replay, conflicts, deletion, revocation")
        try await bankTests(book)
        try database.clear()
        let wiped = try database.read(key: vault.key)
        precondition(wiped == nil)
        print("PASS local erase")
    }

    static func allocationTests() {
        func entry(
            _ kind: String, _ amount: Int64, _ category: String = "Dining",
            pending: Bool = false, currency: String = "USD"
        ) -> Entry {
            Entry(
                id: UUID().uuidString, account: "a", date: "2026-11-01", merchant: "Sample",
                amount: amount, currency: currency, pending: pending, kind: kind, category: category,
                note: "", review: false)
        }
        let ignored = [
            entry("expense", -300, pending: true), entry("income", 500, currency: "EUR"),
            entry("transfer", -500), entry("payment", -100),
        ]
        let empty = IncomeAllocation(ignored.totals)
        precondition(empty.total == 0 && empty.sources.isEmpty && empty.uses.isEmpty)
        let rows =
            ignored + [
                entry("income", 50000, "Paycheck"), entry("expense", -1050),
                entry("refund", 250), entry("reward", 50),
            ]
        let flow = IncomeAllocation(rows.totals)
        precondition(flow.total == 50050 && flow.uses.map(\.amount) == [800, 49250])
        precondition(flow.uses[0].entries(in: rows).count == 2)
        precondition(flow.uses[1].entries(in: rows).totals.net == 49250)
        let deficit = IncomeAllocation(
            [
                entry("expense", -1000), entry("refund", 300, "Travel"),
                entry("reward", -50),
            ].totals)
        precondition(deficit.sources.map(\.amount) == [300, 750])
        precondition(deficit.uses.map(\.amount) == [1000, 50])
        let refund = IncomeAllocation([entry("refund", 105)].totals)
        precondition(refund.total == 105 && refund.uses.first?.label == "Saved")
        let even = IncomeAllocation([entry("income", 1), entry("expense", -1)].totals)
        for allocation in [empty, flow, deficit, refund, even] {
            precondition(allocation.total == allocation.uses.reduce(0) { $0 + $1.amount })
            precondition((allocation.uses + allocation.sources).allSatisfy { $0.amount > 0 })
        }
        let year = Slice([], "2025-12-30", "2026-01-01", .custom, nil)
        precondition(year.range.contains("2025") && year.range.contains("2026"))
        print("PASS balanced income allocation, shortfalls, credits, reversals, empty ranges and drill-downs")
    }

    static func testWorkspace(_ source: Notebook, _ mac: Loopback, _ pair: Pairing) async throws {
        var book = source
        let a = Account(
            id: "local:hold", name: "Test", institution: "Test", type: "investment", mask: "", currency: "USD",
            balance: 10000)
        let card = Account(
            id: "local:card", name: "Card", institution: "Test", type: "credit", mask: "", currency: "USD",
            balance: 200, limit: 3000)
        try book.put(a.id, .account(value: Manual(a)))
        try book.put(card.id, .account(value: Manual(card)))
        try book.put(
            card.id,
            .reward(value: RewardBalance(account: card.id, program: "Test", as_of: "2026-11-01", points: 500)))
        try book.put("test", .goal(value: Goal(id: "test", name: "Trip", target: 10500, saved: 2000)))
        try book.put("Dining", .rollover(value: "2026-11"))
        try book.put("store", .rule(value: Rule(kind: "expense", category: "Dining")))
        let csv =
            "date,description,amount,order,card number\n2026-11-11,\"Lunch, etc / cafe\",-10.59,first,redact-me\n2026-11-11,\"Lunch, etc / cafe\",-10.59,second,redact-me"
        precondition(cents("($1,222.30)", signed: true) == -122230)
        precondition(cents("12,34") == 1234)
        precondition(cents("1$2") == nil && cents("1,23,456") == nil)
        for row in ["2026-11-11,Cafe,12,34", "11/bad/11/2026,Cafe,12", "11//11/2026,Cafe,12"] {
            let invalid = try? CSVPreview(
                "date,description,amount\n" + row, account: a, ledger: book.visible,
                kind: "Statement", date: "2026-01-01", invert: false)
            precondition(invalid == nil)
        }
        let values = "date,value,flow,benchmark\n2025-01-01,100,0,100\n2026-01-01,115,5,102"
        let holdings = "symbol,asset_class,value\nABC,Stock,115"
        for (kind, input) in [("Statement", csv), ("Valuations", values), ("Holdings", holdings)] {
            try CSVPreview(input, account: a, ledger: book.visible, kind: kind, date: "2026-01-01", invert: false)
                .commit(&book)
        }
        let entry = book.visible.transactions.first { $0.account == a.id }!
        precondition(
            TransactionSource(entry).text("order") != nil && entry.sourceJSON?.contains("redact-me") == false)
        try book.queue(.note(id: entry.id, before: "", after: "Test"))
        let report = Report(book.visible, mode: .month, anchor: "2026-11-13", account: a.id)
        precondition(report.current.stats.spend == 2118 && report.prior.end == "2026-10-13")
        precondition(Report(book.visible, mode: .week, anchor: "2026-11-13").current.id == "2026-11-09")
        precondition(!Bill.detect(book.visible).isEmpty)
        let request = book.outgoing
        try book.accept(try await exchange(pair, request, via: mac))
        try book.accept(try await exchange(pair, request, via: mac))
        precondition(
            book.conflicts.isEmpty && book.base.rewards?.first(where: { $0.account == card.id })?.points == 500)
        let csvEntry = book.visible.transactions.first { $0.id == entry.id }!
        precondition(TransactionSource(csvEntry).text("order") == TransactionSource(entry).text("order"))
        precondition(csvEntry.sourceJSON?.contains("redact-me") == false)
        let latest = book.visible.goals.first { $0.id == "test" }!
        do {
            try book.saveForm(
                "test", .goal(value: Goal(id: "test", name: "Trip", target: 10500, saved: 100)),
                replacing: nil)
            preconditionFailure("A stale form overwrote a newer goal")
        } catch is Failure {}
        try book.saveForm("test", .goal(value: latest), replacing: nil)
        precondition(book.edits.isEmpty)
        print("PASS stale form protection and idempotent saves")
        let imported = try await mac.post("import/preview", ["csv": csv, "account": a.id])
        precondition(imported["duplicates"] as? Int == 2)
        let points = book.base.investments![a.id]!
        precondition(abs(PortfolioPoint.annualized(points)! - 0.1) < 0.0001)
        precondition(abs(PortfolioPoint.series(points).last!.growth! - 0.1) < 0.0001)
        precondition(book.base.holdings?[a.id]?.rows.count == 1 && book.base.rollover["Dining"] == "2026-11")
        precondition(book.base.transactions.first { $0.id == entry.id }?.note == "Test")
        try book.put("test", .goal(value: Goal(id: "test", name: "Trip", target: 10500, saved: 7000)))
        try book.remove("store", .rule(value: Rule(kind: "expense", category: "Dining")))
        _ = try await mac.post("goal", ["id": "test", "name": "Trip", "target": 10500, "saved": 9000])
        try book.accept(try await exchange(pair, book.outgoing, via: mac))
        precondition(book.conflicts.count == 1 && book.base.rules?["store"] == nil)
        try book.resolve(book.conflicts[0], usePhone: true)
        try book.accept(try await exchange(pair, book.outgoing, via: mac))
        precondition(book.base.goals.first { $0.id == "test" }?.saved == 7000)
        print(
            "PASS accounts, rewards, goals, rollover, rule removal, CSV identity, investments, reports, conflicts and replay"
        )
    }

    static func transferTests(_ token: String) throws {
        let device = P256.KeyAgreement.PrivateKey()
        let hash = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        var packet = BankTransfer(
            environment: "sandbox", clientID: "test", secret: "not-a-real-secret",
            tokens: ["abc": "dummy-bank-token"])
        func seal() throws -> Data {
            try packet.seal(for: device.publicKey.x963Representation, ledger: "one", pairingHash: hash)
        }
        func open(_ data: Data, _ phone: P256.KeyAgreement.PrivateKey, _ id: String, _ key: String) -> BankTransfer?
        {
            try? BankTransfer.open(data, ledger: id, pairingToken: key) {
                try phone.sharedSecretFromKeyAgreement(with: $0)
            }
        }
        var data = try seal()
        precondition(data.range(of: Data("dummy-bank-token".utf8)) == nil)
        precondition(open(data, device, "one", token)?.tokens == packet.tokens)
        precondition(open(data, .init(), "one", token) == nil)
        precondition(open(data, device, "two", token) == nil)
        precondition(open(data, device, "one", token + "x") == nil)
        data[data.count - 1] ^= 1
        precondition(open(data, device, "one", token) == nil)
        packet.created = Date().addingTimeInterval(-1000)
        data = try seal()
        precondition(open(data, device, "one", token) == nil)
        print("PASS encrypted bank transfer, recipient, pairing, ledger, tampering and expiry")
    }

    static func bankTests(_ source: Notebook) async throws {
        let bank = Bank(id: "item", institution: "Demo", environment: "sandbox")
        let secret = Credentials(clientID: "fake", secret: "mock", accessToken: "dummy")
        var book = source
        book.base.banks = [bank]
        book.cursors["item"] = "old"
        let pending = "plaid:item:p"
        book.base.transactions.append(
            Entry(
                id: pending, account: "plaid:item:a", date: "2026-11-10", merchant: "Shop", amount: -999,
                currency: "USD", pending: true, kind: "expense", category: "Other", note: "", review: true))
        try book.queue(.note(id: pending, before: "", after: "Carry note"))
        let accounts =
            #"{"item":{"item_id":"item"},"accounts":[{"account_id":"a","name":"Checking","type":"depository","subtype":"checking","balances":{"current":135.51,"iso_currency_code":"USD"}}]}"#
        let page =
            #"{"added":[],"modified":[],"removed":[{"transaction_id":"p"}],"next_cursor":"middle","has_more":true}"#
        let end =
            #"{"added":[{"transaction_id":"posted","account_id":"a","datetime":"2026-11-11T21:14:55Z","location":{"city":"New York","secret":"redact-me"},"counterparties":[{"name":"Shop","check_number":"redact-me"}],"personal_finance_category":{"primary":"FOOD_AND_DRINK","detailed":"FOOD_AND_DRINK_GROCERIES","confidence_level":"HIGH"},"name":"Shop","date":"2026-11-11","amount":10.01,"iso_currency_code":"USD","pending_transaction_id":"p","pending":false}],"modified":[],"removed":[],"next_cursor":"done","has_more":false}"#
        let retry = #"{"error_code":"TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION"}"#
        let fixture = Fixture([(accounts, 200), (page, 200), (retry, 400), (page, 200), (end, 200)])
        let next = try await BankFeed(bank: bank, credentials: secret, network: fixture).pull(into: book)
        precondition(fixture.calls == ["/accounts/get", "old", "middle", "old", "middle"])
        precondition(next.cursors["item"] == "done" && next.fetched.contains("item"))
        precondition(next.base.accounts.contains { $0.id == "plaid:item:a" && $0.balance == 13551 })
        precondition(!next.visible.transactions.contains { $0.id == pending })
        let posted = next.visible.transactions.first { $0.id == "plaid:item:posted" }!
        precondition(posted.amount == -1001 && posted.note == "Carry note")
        let detail = TransactionSource(posted)
        precondition(detail.text("datetime") == "2026-11-11T21:14:55Z" && detail.location == "New York")
        precondition(detail.text("confidence_level", under: "personal_finance_category") == "HIGH")
        precondition(
            detail.pretty?.contains("redact-me") == false && detail.pretty?.contains("counterparties") == true)
        precondition(!TransactionSource.normalized(posted).contains("sourceJSON"))
        precondition(posted.related(in: next.visible).contains { $0.id == posted.id })
        let stats = AmountStats([posted, posted])
        precondition(stats.total == 2002 && stats.mean == 1001 && stats.median == 1001 && stats.p90 == 1001)
        print("PASS source records, CSV round trip, provider fields, redaction and transaction stats")
        var offline = next
        var macCopy = source.base
        macCopy.banks = [bank]
        macCopy.budgets["2026-11", default: [:]]["Dining"] = 11111
        let missingIndex = offline.edits.firstIndex { $0.id == "note:" + posted.id }!
        try offline.accept(Reply(state: macCopy, conflicts: [missingIndex], deferred: ["item"]))
        precondition(offline.visible.transactions.first { $0.id == posted.id }?.note == "Carry note")
        precondition(offline.edits.count == 1 && offline.conflicts.isEmpty && offline.fetched.contains("item"))
        precondition(offline.visible.budgets["2026-11"]?["Dining"] == 11111)
        var updated = next.visible
        updated.budgets = macCopy.budgets
        try offline.accept(Reply(state: updated, conflicts: [], deferred: []))
        precondition(
            offline.edits.isEmpty && offline.fetched.isEmpty
                && offline.visible.transactions.filter { $0.id == posted.id }.count == 1)
        print("PASS bank outage preserves local rows and pending edits while other updates sync")
        let failed = Fixture([(accounts, 200), (page, 200), ("{}", 500)])
        let broken = try? await BankFeed(bank: bank, credentials: secret, network: failed).pull(into: book)
        precondition(broken == nil && book.cursors["item"] == "old")
        let wrong = Fixture([(accounts.replacingOccurrences(of: "\":\"item\"", with: "\":\"wrong\""), 200)])
        let rejected = try? await BankFeed(bank: bank, credentials: secret, network: wrong).pull(into: book)
        precondition(rejected == nil)
        print(
            "PASS isolated Plaid fixtures, identity check, pagination restart, removal, pending transition, signed cents, atomic failure"
        )
    }
}
