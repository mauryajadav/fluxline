import Foundation

protocol Transport {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

final class PrivateSession: NSObject, URLSessionTaskDelegate, Transport, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure("Unexpected response.") }
        return (data, response.statusCode)
    }
}

func exchange(_ pairing: Pairing, _ change: Exchange, via network: Transport = PrivateSession()) async throws
    -> Reply
{
    var request = URLRequest(url: pairing.url)
    request.timeoutInterval = change.refresh.isEmpty ? 12 : 120
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization")
    request.httpBody = try JSONEncoder().encode(change)
    let (data, status) = try await network.send(request)
    switch status {
    case 200: return try JSONDecoder().decode(Reply.self, from: data)
    case 401: throw Failure("Native key rejected. Pair again from your Mac’s Settings.")
    case 400: throw Failure("The Mac rejected this ledger or change. Local edits are safe.")
    case 502: throw Failure("The Mac couldn’t confirm bank updates. Retry when it’s online.")
    default: throw Failure("Mac sync failed (HTTP \(status)). Check your private link.")
    }
}
