import Foundation
import Network

/// One-shot HTTP receiver for the OAuth redirect, bound to `127.0.0.1` only.
///
/// `waitForCode` starts the listener if needed, waits for a `/callback` request,
/// answers the browser, then stops listening. Requests to any other path
/// (e.g. `/favicon.ico`) get a 404 and the receiver keeps waiting.
///
/// Single use: once a `/callback` request, timeout, or failure has ended the
/// wait, later calls return that same outcome.
public final class LoopbackReceiver: @unchecked Sendable {
    private enum ListenerState {
        case idle
        case starting([CheckedContinuation<UInt16, any Error>])
        case ready(UInt16)
        case failed(any Error)
    }

    private let port: UInt16
    private let queue = DispatchQueue(label: "spool.loopback-receiver")

    // All mutable state below is guarded by `lock`.
    private let lock = NSLock()
    private var listener: NWListener?
    private var listenerState: ListenerState = .idle
    private var expectedState: String?
    private var waiter: CheckedContinuation<String, any Error>?
    private var outcome: Result<String, any Error>?
    private var timer: Task<Void, Never>?
    private var queued: [NWConnection] = []
    private var connections: [NWConnection] = []

    public init(port: UInt16 = AuthConfig.port) {
        self.port = port
    }

    deinit {
        listener?.cancel()
        timer?.cancel()
        connections.forEach { $0.cancel() }
    }

    /// Binds and starts listening; returns the bound port (useful with `port: 0`).
    /// Idempotent. `waitForCode` calls this itself, so production code need not.
    public func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, any Error>) in
            enum Action { case resume(Result<UInt16, any Error>), launch(NWListener), none }
            let action: Action = lock.withLock {
                if let outcome, case .failure(let error) = outcome { return .resume(.failure(error)) }
                switch listenerState {
                case .ready(let bound):
                    return .resume(.success(bound))
                case .failed(let error):
                    return .resume(.failure(error))
                case .starting(var waiters):
                    waiters.append(continuation)
                    listenerState = .starting(waiters)
                    return .none
                case .idle:
                    do {
                        let listener = try makeListener()
                        self.listener = listener
                        listenerState = .starting([continuation])
                        return .launch(listener)
                    } catch {
                        listenerState = .failed(error)
                        return .resume(.failure(error))
                    }
                }
            }
            switch action {
            case .resume(let result): continuation.resume(with: result)
            case .launch(let listener): listener.start(queue: queue)
            case .none: break
            }
        }
    }

    /// Waits for the browser to hit `/callback` and returns the authorization code.
    public func waitForCode(expectedState: String, timeout: Duration = .seconds(300)) async throws -> String {
        _ = try await start()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, any Error>) in
                let pending: [NWConnection]? = lock.withLock {
                    if outcome != nil { return nil }
                    precondition(waiter == nil, "LoopbackReceiver.waitForCode called concurrently")
                    waiter = continuation
                    self.expectedState = expectedState
                    timer = Task { [weak self] in
                        try? await Task.sleep(for: timeout)
                        guard !Task.isCancelled else { return }
                        self?.finish(.failure(SpoolError.authTimeout))
                    }
                    defer { queued = [] }
                    return queued
                }
                guard let pending else {
                    let result = lock.withLock { outcome! }
                    continuation.resume(with: result)
                    return
                }
                pending.forEach { handle($0, expectedState: expectedState) }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    // MARK: - Listener

    private func makeListener() throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = false
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port) ?? .any
        )
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            self?.listenerStateChanged(state)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        return listener
    }

    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            let (waiters, bound): ([CheckedContinuation<UInt16, any Error>], UInt16) = lock.withLock {
                let bound = listener?.port?.rawValue ?? port
                guard case .starting(let waiters) = listenerState else { return ([], bound) }
                listenerState = .ready(bound)
                return (waiters, bound)
            }
            waiters.forEach { $0.resume(returning: bound) }
        case .failed(let error), .waiting(let error):
            let mapped = map(error)
            let waiters: [CheckedContinuation<UInt16, any Error>]? = lock.withLock {
                guard case .starting(let waiters) = listenerState else { return nil }
                listenerState = .failed(mapped)
                return waiters
            }
            if let waiters {
                lock.withLock { listener }?.cancel()
                waiters.forEach { $0.resume(throwing: mapped) }
            } else {
                finish(.failure(mapped))
            }
        default:
            break
        }
    }

    private func map(_ error: NWError) -> any Error {
        if case .posix(let code) = error, code == .EADDRINUSE {
            return SpoolError.portInUse(port)
        }
        return error
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let state: String?? = lock.withLock {
            if outcome != nil { return .none }
            connections.append(connection)
            if let expectedState { return .some(expectedState) }
            queued.append(connection)
            return .some(nil)
        }
        guard let state else { connection.cancel(); return }
        connection.start(queue: queue)
        // Without an expected state yet, the connection waits in `queued` for `waitForCode`.
        if let state { handle(connection, expectedState: state) }
    }

    private func handle(_ connection: NWConnection, expectedState: String) {
        readRequestLine(connection, buffer: Data()) { [weak self] line in
            guard let self else { return }
            guard let line else { connection.cancel(); return }
            do {
                let code = try CallbackParser.parse(requestLine: line, expectedState: expectedState)
                respond(connection, status: "200 OK", html: Self.page("Signed in — you can close this tab.")) {
                    self.finish(.success(code))
                }
            } catch SpoolError.authBadCallback {
                respond(connection, status: "404 Not Found", html: Self.page("Not found.")) {}
            } catch {
                let reason = (error as? SpoolError)?.description ?? "\(error)"
                respond(connection, status: "200 OK", html: Self.page("Sign-in failed: \(reason)")) {
                    self.finish(.failure(error))
                }
            }
        }
    }

    private func readRequestLine(_ connection: NWConnection, buffer: Data, completion: @escaping @Sendable (String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.firstRange(of: Data("\r\n".utf8)) {
                completion(String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if error != nil || isComplete || buffer.count > 16_384 || self == nil {
                completion(nil)
            } else {
                self?.readRequestLine(connection, buffer: buffer, completion: completion)
            }
        }
    }

    private func respond(_ connection: NWConnection, status: String, html: String, then: @escaping @Sendable () -> Void) {
        let body = Data(html.utf8)
        let head = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in
            connection.cancel()
            then()
        })
    }

    private static func page(_ message: String) -> String {
        let escaped = message
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>spool</title></head>\
        <body style="font-family: -apple-system, sans-serif; padding: 3em;"><p>\(escaped)</p></body></html>
        """
    }

    // MARK: - Completion

    private func finish(_ result: Result<String, any Error>) {
        let taken: (CheckedContinuation<String, any Error>?, NWListener?, Task<Void, Never>?, [NWConnection], [CheckedContinuation<UInt16, any Error>])? = lock.withLock {
            guard outcome == nil else { return nil }
            outcome = result
            var startWaiters: [CheckedContinuation<UInt16, any Error>] = []
            if case .starting(let waiters) = listenerState { startWaiters = waiters }
            defer { waiter = nil; timer = nil; connections = []; queued = [] }
            return (waiter, listener, timer, connections, startWaiters)
        }
        guard let (waiter, listener, timer, connections, startWaiters) = taken else { return }
        timer?.cancel()
        listener?.cancel()
        connections.forEach { $0.cancel() }
        if case .failure(let error) = result {
            startWaiters.forEach { $0.resume(throwing: error) }
        }
        waiter?.resume(with: result)
    }
}
