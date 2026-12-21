import Foundation
import LocalAuthentication

// Linked only into the macOS test executable. Hold each simulated system
// prompt open until the test explicitly cancels it. Never access Keychain.
final class LAContext {
    static var prompts = [LAContext]()
    var pending: CheckedContinuation<Bool, Error>?
    var invalidated = false
    func invalidate() { invalidated = true }
    @MainActor func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws -> Bool {
        precondition(policy == .deviceOwnerAuthentication)
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            Self.prompts.append(self)
        }
    }
    func cancel() {
        pending?.resume(throwing: LAError(.userCancel))
        pending = nil
    }
}

@main enum AuthenticationTests {
    @MainActor static func main() async throws {
        let session = Session()
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw Failure("Timed out waiting for simulated authentication.")
        }
        session.becameActive()
        session.becameActive()
        try await waitUntil { LAContext.prompts.count == 1 }
        precondition(session.busy && !session.canRetryAuthentication)
        LAContext.prompts[0].cancel()
        try await waitUntil { !session.busy }
        session.becameActive()
        precondition(session.canRetryAuthentication && !session.busy && session.message == nil)
        precondition(session.data == nil && !session.setup)

        session.authenticate()
        try await waitUntil { LAContext.prompts.count == 2 }
        session.lock(background: true)
        precondition(LAContext.prompts[1].invalidated)
        session.becameActive()
        try await waitUntil { LAContext.prompts.count == 3 }
        LAContext.prompts[1].cancel()
        try await Task.sleep(for: .milliseconds(50))
        precondition(session.busy && !session.canRetryAuthentication)
        LAContext.prompts[2].cancel()
        try await waitUntil { !session.busy }

        session.lock()
        session.becameActive()
        precondition(!session.busy && session.canRetryAuthentication)
        session.lock(background: true)
        session.becameActive()
        try await waitUntil { LAContext.prompts.count == 4 }
        LAContext.prompts[3].cancel()
        try await waitUntil { !session.busy }
        precondition(session.data == nil && !session.setup && session.message == nil)
        print("PASS automatic authentication, cancellation, retry, manual lock and stale prompt isolation")
    }
}
