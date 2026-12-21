import CryptoKit
import Foundation

struct PendingLink: Codable {
    let token: String
    let bank: String?
}
struct BankLink {
    struct Command: Encodable {
        let action, ledger: String
        let id, token: String?
        var nonce = UUID().uuidString
        var time = Int(Date().timeIntervalSince1970)
    }
    struct Result: Decodable {
        let hosted_url, token, status: String?
        var checkedURL: URL? {
            guard let hosted_url, let parts = URLComponents(string: hosted_url), parts.scheme == "https",
                let host = parts.host, ["plaid.com", "secure.plaid.com", "cdn.plaid.com"].contains(host),
                parts.user == nil, parts.password == nil, parts.port == nil
            else { return nil }
            return parts.url
        }
    }
    static func request(
        _ command: Command, _ pairing: Pairing, credential: Credentials, network: Transport = PrivateSession()
    ) async throws -> Result {
        let body = try JSONEncoder().encode(command)
        let proof = HMAC<SHA256>.authenticationCode(
            for: body, using: SymmetricKey(data: Data(credential.secret.utf8)))
        var request = URLRequest(url: pairing.url.deletingLastPathComponent().appendingPathComponent("bank"))
        request.timeoutInterval = 90
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization")
        request.setValue(proof.map { String(format: "%02x", $0) }.joined(), forHTTPHeaderField: "X-Fluxline-Proof")
        let (data, status) = try await network.send(request)
        guard status == 200 else {
            throw Failure("Couldn’t manage that connection. Check the bank in Fluxline on your Mac.")
        }
        return try JSONDecoder().decode(Result.self, from: data)
    }
}
