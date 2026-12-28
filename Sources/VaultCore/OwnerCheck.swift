import Foundation
// A context belongs to one worker. Its only cross-thread operation is invalidate().
@preconcurrency import LocalAuthentication

/// Only one hardware check may be live. Complete on the main actor, including when
/// the framework never returns. A late reply cannot complete a subsequent request.
@MainActor public final class OwnerCheck {
    private var current: UUID?
    private var cancelHandler: ((VaultFailure) -> Void)?
    public var running: Bool { current != nil }
    public init() {}
    public func cancel() { cancelHandler?(.cancelled) }

    public func start<T>(timeout: TimeInterval = 90,
                         work: @escaping (LAContext) throws -> T,
                         completion: @escaping (Result<T, Error>) -> Void) {
        guard current == nil else { completion(.failure(VaultFailure.unavailable)); return }
        let token = UUID()
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        let duration = min(90, max(0.01, timeout))
        let limit = DispatchTime.now() + duration
        let expiry = Date().addingTimeInterval(duration)
        current = token
        // Keep the UI continuation here, separate from a potentially blocked worker.
        let reply = CheckReply(completion)
        cancelHandler = { [weak self] failure in
            guard let self, self.current == token else { return }
            self.current = nil
            self.cancelHandler = nil
            context.invalidate()
            reply.finish(.failure(failure))
        }
        DispatchQueue.main.asyncAfter(deadline: limit) { [weak self] in
            guard self?.current == token else { return }
            self?.cancelHandler?(.timedOut)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak reply] in
            let result = Result { try work(context) }
            DispatchQueue.main.async { [weak self, weak reply] in
                guard let self, self.current == token else { return }
                if DispatchTime.now() >= limit || Date() >= expiry {
                    self.cancelHandler?(.timedOut)
                    return
                }
                guard let reply else { return }
                self.current = nil
                self.cancelHandler = nil
                context.invalidate()
                reply.finish(result)
            }
        }
    }
}

@MainActor private final class CheckReply<T> {
    private var handler: ((Result<T, Error>) -> Void)?
    init(_ handler: @escaping (Result<T, Error>) -> Void) { self.handler = handler }
    func finish(_ result: Result<T, Error>) {
        let callback = handler
        handler = nil
        callback?(result)
    }
}
