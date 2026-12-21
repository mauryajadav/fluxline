import CryptoKit
import Foundation
import SQLite3
import Security

struct Pairing: Codable {
    let url: URL
    let token: String
    init(link: String, key: String) throws {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme == "https", let host = parts.host?.lowercased(),
            host.hasSuffix(".ts.net"), host.split(separator: ".").count >= 4,
            host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
            parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil,
            parts.fragment == nil, ["", "/", "/phone.html"].contains(parts.path),
            let url = URL(string: "https://" + host + "/api/native/sync")
        else {
            throw Failure("Use the Mac’s private https://…ts.net link from Settings.")
        }
        guard token.count == 64, token.allSatisfy({ $0.isHexDigit }) else {
            throw Failure("Enter the 64-character native sync key from your Mac.")
        }
        self.url = url
        self.token = token
    }
}

struct Credentials: Codable {
    let clientID, secret, accessToken: String
}
struct Vault: Codable {
    var pairing: Pairing
    var key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    var banks: [String: Credentials] = [:]
    var pendingLink:PendingLink?
    var automaticBankRefresh = false
    var automaticMacSync = true
}

// Device-only credentials. Updating the existing record avoids deleting the
// database key if iOS rejects a replacement.
enum Keychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Fluxline") + ".private",
            kSecAttrAccount as String: "vault-v1",
            kSecAttrSynchronizable as String: false,
        ]
    }
    static func load() throws -> Vault? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw Failure("Unlock your device to read Keychain.")
        }
        return try JSONDecoder().decode(Vault.self, from: data)
    }
    static func save(_ vault: Vault) throws {
        let payload = [kSecValueData as String: try JSONEncoder().encode(vault)]
        var status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = payload[kSecValueData as String]
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw Failure("Keychain save failed. Set a device passcode and try again.")
        }
    }
    static func clear() throws {
        let code = SecItemDelete(query as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else {
            throw Failure("Could not clear Keychain.")
        }
    }
}

// Like the Mac ledger, a single SQLite commit saves records, cursors and the
// offline edit queue together. Neither plaintext nor keys go in SQLite journals.
struct Database {
    let file: URL
    static func local() throws -> Database {
        let fm = FileManager.default
        var dir = try fm.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent("FluxlineNative", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        #if os(iOS)
            try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dir.path)
        #endif
        return Database(file: dir.appendingPathComponent("ledger.sqlite"))
    }
    private func statement<T>(_ sql: String, run: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer?
        let status = sqlite3_open(file.path, &handle)
        defer { sqlite3_close(handle) }
        let error = Failure("Unable to open or save the local database. Check device storage.")
        guard status == SQLITE_OK, let db = handle,
            sqlite3_exec(
                db,
                "PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS ledger(id INTEGER PRIMARY KEY CHECK(id=1), sealed BLOB NOT NULL)",
                nil, nil, nil) == SQLITE_OK
        else { throw error }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        defer { sqlite3_finalize(stmt) }
        return try run(stmt)
    }
    func save(_ book: Notebook, key: Data) throws {
        let plain = try JSONEncoder().encode(book)
        guard let data = try AES.GCM.seal(plain, using: SymmetricKey(data: key)).combined else {
            throw Failure("Encryption failed.")
        }
        try statement("INSERT OR REPLACE INTO ledger VALUES(1,?)") { stmt in
            try data.withUnsafeBytes { raw in
                guard
                    sqlite3_bind_blob64(
                        stmt, 1, raw.baseAddress, UInt64(raw.count),
                        unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                    sqlite3_step(stmt) == SQLITE_DONE
                else { throw Failure("Your edit couldn’t be saved. Check available storage.") }
            }
        }
    }
    func read(key: Data) throws -> Notebook? {
        try statement("SELECT sealed FROM ledger WHERE id=1") { stmt in
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return nil }
            guard rc == SQLITE_ROW, let p = sqlite3_column_blob(stmt, 0) else {
                throw Failure("Couldn’t read the local ledger.")
            }
            let bytes = Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, 0)))
            let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: SymmetricKey(data: key))
            return try JSONDecoder().decode(Notebook.self, from: clear)
        }
    }
    func clear() throws {
        try statement("DELETE FROM ledger") { stmt in
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure("Could not erase local records.") }
        }
    }
}
