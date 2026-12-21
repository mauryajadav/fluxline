import Foundation

// Private, owner-provisioned builds only. Bank requests never use the Mac URL.
// Only filtered transaction objects are retained locally. Credentials, page metadata and cursors stay out of sync.
struct BankFeed {
    let bank: Bank
    let credentials: Credentials
    var network: Transport = PrivateSession()

    private struct ProviderError: Decodable { let error_code: String }
    private enum Retry: Error { case restart }
    private struct Item: Decodable { let item_id: String }
    private struct Balances: Decodable {
        let current, available, limit: Decimal?
        let iso_currency_code: String?
    }
    private struct SourceAccount: Decodable {
        let account_id, name, type: String
        let mask, subtype: String?
        let balances: Balances
    }
    private struct Identity: Decodable {
        let item: Item
        let accounts: [SourceAccount]
    }
    private struct Category: Decodable {
        let primary: String
        let detailed: String?
    }
    private struct Record: Decodable {
        let transaction_id, account_id, date, name: String
        let merchant_entity_id, authorized_date, original_description: String?
        let pending_transaction_id, merchant_name, iso_currency_code, unofficial_currency_code: String?
        let pending: Bool
        let amount: Decimal
        let personal_finance_category: Category?
    }
    private struct Removal: Decodable { let transaction_id: String }
    private struct Page: Decodable {
        let added, modified: [Record]
        let removed: [Removal]
        let next_cursor: String
        let has_more: Bool
    }

    private func request(_ path: String, cursor: String? = nil) async throws -> Data {
        guard ["sandbox", "production"].contains(bank.environment),
            let url = URL(string: "https://" + bank.environment + ".plaid.com/" + path)
        else { throw Failure("Unsupported bank environment.") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 40
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(credentials.clientID, forHTTPHeaderField: "PLAID-CLIENT-ID")
        req.setValue(credentials.secret, forHTTPHeaderField: "PLAID-SECRET")
        var body: [String: Any] = ["access_token": credentials.accessToken]
        if path == "transactions/sync" { body["options"] = ["include_original_description": true] }
        if let cursor { body["cursor"] = cursor }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, status) = try await network.send(req)
        guard status == 200 else {
            if (try? JSONDecoder().decode(ProviderError.self, from: data))?.error_code
                == "TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION"
            {
                throw Retry.restart
            }
            throw Failure("Bank request failed (HTTP \(status)). Verify credentials and connection on your Mac.")
        }
        return data
    }

    private func cents(_ raw: Decimal) throws -> Int64 {
        guard raw >= -1_000_000_000_000, raw <= 1_000_000_000_000 else { throw Failure("Invalid bank amount.") }
        var value = raw * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    // Provisional classifications until the Mac applies its full categorizer.
    private func suggested(_ record: Record, amount: Int64) -> Rule {
        let primary = record.personal_finance_category?.primary ?? ""
        let detail = record.personal_finance_category?.detailed ?? ""
        if detail == "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT" { return Rule(kind: "payment", category: "Card payment") }
        switch primary {
        case "TRANSFER_IN", "TRANSFER_OUT":
            return Rule(kind: "unresolved", category: "Uncategorized")
        case "INCOME" where amount > 0:
            let names = [
                "INCOME_WAGES": "Paycheck", "INCOME_INTEREST_EARNED": "Interest", "INCOME_DIVIDENDS": "Dividends",
                "INCOME_RETIREMENT_PENSION": "Retirement", "INCOME_UNEMPLOYMENT": "Benefits",
            ]
            return Rule(kind: "income", category: names[detail] ?? "Income")
        default: break
        }
        let specific = [
            "FOOD_AND_DRINK_GROCERIES": "Groceries", "RENT_AND_UTILITIES_RENT": "Housing",
            "RENT_AND_UTILITIES_RENT_AND_UTILITIES": "Housing", "GENERAL_SERVICES_INSURANCE": "Insurance",
            "GENERAL_SERVICES_EDUCATION": "Education", "GOVERNMENT_AND_NON_PROFIT_TAX_PAYMENT": "Taxes",
            "GOVERNMENT_AND_NON_PROFIT_DONATIONS": "Gifts & donations",
        ]
        let labels = [
            "LOAN_PAYMENTS": "Loan payments", "HOME_IMPROVEMENT": "Housing", "GENERAL_SERVICES": "Other",
            "GOVERNMENT_AND_NON_PROFIT": "Other",
            "FOOD_AND_DRINK": "Dining", "TRANSPORTATION": "Transport", "TRAVEL": "Travel", "MEDICAL": "Health",
            "GENERAL_MERCHANDISE": "Shopping", "BANK_FEES": "Fees", "ENTERTAINMENT": "Entertainment",
            "PERSONAL_CARE": "Personal care",
        ]
        return Rule(
            kind: amount > 0 ? "refund" : "expense",
            category: specific[detail] ?? labels[primary] ?? "Uncategorized")
    }

    func pull(into original: Notebook) async throws -> Notebook {
        let identity = try await JSONDecoder().decode(Identity.self, from: request("accounts/get"))
        guard identity.item.item_id == bank.id,
            original.base.banks.contains(where: { $0.id == bank.id && $0.environment == bank.environment })
        else {
            throw Failure("These credentials belong to a different bank connection.")
        }
        for _ in 0..<3 {
            do { return try await pages(identity, original) } catch Retry.restart { continue }
        }
        throw Failure("The bank changed during download. Try again.")
    }

    private func pages(_ identity: Identity, _ original: Notebook) async throws -> Notebook {
        let prefix = "plaid:" + bank.id + ":"
        var result = original
        var cursor = original.cursors[bank.id]
        var rows = Dictionary(uniqueKeysWithValues: original.base.transactions.map { ($0.id, $0) })
        var accounts = Dictionary(uniqueKeysWithValues: original.base.accounts.map { ($0.id, $0) })
        for a in identity.accounts {
            let id = prefix + a.account_id
            let kind = ["credit", "loan", "investment"].contains(a.type) ? a.type : a.subtype ?? "other"
            accounts[id] = Account(
                id: id, name: a.name, institution: bank.institution, type: kind, mask: a.mask ?? "",
                currency: a.balances.iso_currency_code ?? "UNKNOWN", balance: try a.balances.current.map(cents),
                limit: try a.balances.limit.map(cents), available: try a.balances.available.map(cents),
                balanceAt: ISO8601DateFormatter().string(from: Date()), liability: accounts[id]?.liability)
        }
        var removed = Set<String>()
        for _ in 0..<1000 {
            try Task.checkCancellation()
            let data = try await request("transactions/sync", cursor: cursor)
            let page = try JSONDecoder().decode(Page.self, from: data)
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let objects =
                (payload?["added"] as? [[String: Any]] ?? []) + (payload?["modified"] as? [[String: Any]] ?? [])
            let records = page.added + page.modified
            guard objects.count == records.count else { throw Failure("Incomplete bank transaction data.") }
            for (t, object) in zip(records, objects) {
                let id = prefix + t.transaction_id
                let previousID = t.pending_transaction_id.map { prefix + $0 }
                let old = rows[id] ?? previousID.flatMap { rows[$0] }
                let amount = -(try cents(t.amount))
                let rule = suggested(t, amount: amount)
                let sameSign = old?.amount.signum() == amount.signum()
                let correction = sameSign ? old?.correction : nil
                let established = sameSign && old?.pending == t.pending
                rows[id] = Entry(
                    id: id, account: prefix + t.account_id, date: t.date, merchant: t.merchant_name ?? t.name,
                    amount: amount,
                    currency: t.iso_currency_code ?? t.unofficial_currency_code ?? "UNKNOWN", pending: t.pending,
                    kind: established ? old?.kind ?? rule.kind : rule.kind,
                    category: established ? old?.category ?? rule.category : rule.category,
                    correction: correction, note: old?.note ?? "",
                    review: established ? old?.review ?? true : correction == nil,
                    original: t.original_description ?? old?.original ?? t.name,
                    authorized: t.authorized_date ?? old?.authorized,
                    decision: old?.decision, pair: old?.pair, suggestion: old?.suggestion,
                    suggestedKind: old?.suggestedKind,
                    ruleKey: old?.ruleKey ?? t.merchant_entity_id.map { "entity:" + $0 },
                    counterparty: old?.counterparty, memo: old?.memo, source: "Plaid", points: old?.points,
                    sourceJSON: TransactionSource.encode(object))
                if let previousID, previousID != id {
                    for i in result.edits.indices { result.edits[i].remap(from: previousID, to: id) }
                    for i in result.conflicts.indices { result.conflicts[i].remap(from: previousID, to: id) }
                }
            }
            removed.formUnion(page.removed.map { prefix + $0.transaction_id })
            guard !page.has_more || page.next_cursor != cursor else { throw Failure("Bank pagination stalled.") }
            cursor = page.next_cursor
            if !page.has_more {
                for id in removed { rows.removeValue(forKey: id) }
                result.base.transactions = Array(rows.values)
                result.base.sortRows()
                result.base.accounts = accounts.values.sorted { $0.id < $1.id }
                if result.base.history == nil { result.base.history = [:] }
                let balances = result.base.balances
                let day = result.base.today
                if !balances.isEmpty { result.base.history?[day] = balances }
                result.cursors[bank.id] = cursor
                result.fetched.insert(bank.id)
                if let index = result.base.banks.firstIndex(where: { $0.id == bank.id }) {
                    result.base.banks[index].lastSync = ISO8601DateFormatter().string(from: Date())
                }
                return result
            }
        }
        throw Failure("Too many pages from bank.")
    }
}
