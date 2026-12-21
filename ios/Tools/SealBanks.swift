import Foundation
import SQLite3

// Local Mac companion for an explicitly requested import. No HTTP endpoint,
// plaintext output, credentials in arguments, or copies of the whole ledger.
@main enum SealBanks {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure("Expected a staging directory.") }
            let stage = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            ).appendingPathComponent("Fluxline")
            try run(root: root, stage: stage)
        } catch {
            print("Could not seal bank connections. Check the paired ledger, environment and recipient key.")
            exit(1)
        }
    }

    static func run(root: URL, stage: URL) throws {
        let invalid = Failure("Invalid bank configuration.")
        let recipient = try Data(contentsOf: stage.appendingPathComponent("bank-import.public"))
        var env = [String: String]()
        let source = try String(contentsOf: root.appendingPathComponent(".env"), encoding: .utf8)
        for line in source.split(whereSeparator: \.isNewline) {
            let kv = line.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name = kv[0].trimmingCharacters(in: .whitespaces)
            guard ["LEDGER_PROFILE", "PLAID_CLIENT_ID", "PLAID_SECRET", "PLAID_ENV"].contains(name) else { continue }
            env[name] = kv[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        guard env["LEDGER_PROFILE"] == "personal", let environment = env["PLAID_ENV"],
            ["production", "sandbox"].contains(environment), let client = env["PLAID_CLIENT_ID"],
            let secret = env["PLAID_SECRET"], !client.isEmpty, !secret.isEmpty else { throw invalid }

        let file = root.appendingPathComponent("data/personal/ledger.sqlite")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw invalid }
        let sql = """
            SELECT json_extract(body, '$.native_id'), json_extract(body, '$.native_hash'),
                   json_extract(i.value, '$.environment'), json_extract(i.value, '$.id'),
                   json_extract(i.value, '$.access')
              FROM ledger, json_each(body, '$.items') AS i WHERE ledger.id = 1
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw invalid }
        func field(_ n: Int32) throws -> String {
            guard let bytes = sqlite3_column_text(statement, n), bytes.pointee != 0 else { throw invalid }
            return String(cString: bytes)
        }
        var tokens = [String: String]()
        var ledger = "", hash = ""
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW, try field(2) == environment else { throw invalid }
            ledger = try field(0)
            hash = try field(1)
            let id = try field(3)
            guard tokens[id] == nil else { throw invalid }
            tokens[id] = try field(4)
        }
        guard !tokens.isEmpty, hash.count == 64, UUID(uuidString: ledger) != nil else { throw invalid }
        let packet = BankTransfer(environment: environment, clientID: client, secret: secret, tokens: tokens)
        let sealed = try packet.seal(for: recipient, ledger: ledger, pairingHash: hash)
        try sealed.write(to: stage.appendingPathComponent("bank-import.sealed"), options: .withoutOverwriting)
        print("Sealed \(tokens.count) bank connections for the paired iPhone.")
    }
}
