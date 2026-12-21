import CryptoKit
import Foundation

// Separate from sync. The Mac can seal a package only for a device public key.
// Decryption also requires the same paired ledger and high-entropy sync token.
struct BankTransfer: Codable {
    let environment: String
    let clientID: String
    let secret: String
    let tokens: [String: String]
    var created = Date()

    private static func key(_ shared: SharedSecret, ledger: String, pairingHash: String) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(pairingHash.utf8),
            sharedInfo: Data(("Fluxline.bank-import.v1/" + ledger).utf8), outputByteCount: 32)
    }

    #if os(macOS)
    func seal(for recipient: Data, ledger: String, pairingHash: String) throws -> Data {
        let sender = P256.KeyAgreement.PrivateKey()
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: recipient)
        let shared = try sender.sharedSecretFromKeyAgreement(with: peer)
        let key = Self.key(shared, ledger: ledger, pairingHash: pairingHash)
        let box = try AES.GCM.seal(JSONEncoder().encode(self), using: key)
        guard let bytes = box.combined else { throw Failure("Encryption failed.") }
        return sender.publicKey.x963Representation + bytes
    }
    #endif

    static func open(_ bytes: Data, ledger: String, pairingToken: String,
                     agree: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) throws -> BankTransfer {
        guard (94...262144).contains(bytes.count) else { throw Failure("Invalid bank import.") }
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: bytes.prefix(65))
        let hash = SHA256.hash(data: Data(pairingToken.utf8)).map { String(format: "%02x", $0) }.joined()
        let key = key(try agree(sender), ledger: ledger, pairingHash: hash)
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes.dropFirst(65)), using: key)
        let packet = try JSONDecoder().decode(Self.self, from: clear)
        guard (-900...60).contains(packet.created.timeIntervalSinceNow),
            ["production", "sandbox"].contains(packet.environment),
            !packet.tokens.isEmpty, !packet.clientID.isEmpty, !packet.secret.isEmpty,
            packet.tokens.values.allSatisfy({ !$0.isEmpty })
        else { throw Failure("Expired or invalid bank import.") }
        return packet
    }
}

#if os(iOS)
enum BankInbox {
    private static let tmp = FileManager.default.temporaryDirectory
    private static let wrapped = tmp.appendingPathComponent("bank-import.wrapped")
    private static let recipient = tmp.appendingPathComponent("bank-import.public")
    private static let packet = tmp.appendingPathComponent("bank-import.sealed")
    private static let receipt = tmp.appendingPathComponent("bank-import.result")
    static var pending: Bool { FileManager.default.fileExists(atPath: packet.path) }

    static func prepare() throws {
        guard !pending else { throw Failure("Finish the pending bank import first.") }
        // Only the Secure Enclave on this device can unwrap dataRepresentation.
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        try key.dataRepresentation.write(to: wrapped, options: [.atomic, .completeFileProtection])
        try key.publicKey.x963Representation.write(to: recipient, options: .atomic)
        try? FileManager.default.removeItem(at: receipt)
    }
    static func read(ledger: String, token: String) throws -> BankTransfer {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(contentsOf: wrapped))
        return try BankTransfer.open(Data(contentsOf: packet), ledger: ledger, pairingToken: token) {
            try key.sharedSecretFromKeyAgreement(with: $0)
        }
    }
    static func finish(_ result: String) {
        for file in [wrapped, packet, recipient] { try? FileManager.default.removeItem(at: file) }
        // Only counts, never credentials, bank identifiers, or financial data.
        try? Data(result.utf8).write(to: receipt, options: [.atomic, .completeFileProtection])
    }
}
#endif
