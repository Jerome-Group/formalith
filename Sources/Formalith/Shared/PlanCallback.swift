import Foundation
import Network

/// One short-lived callback on this installation. No Bonjour service, workspace or network peer participates.
@MainActor
final class PlanCallback {
    typealias Browser = (_ page: URL, _ cancel: @escaping @Sendable () -> Void) throws -> Void
    private enum Event: Sendable {
        case ready(UInt16)
        case accepted(PlanAuthorization.Grant)
    }

    func receive(host: UUID, prior: PlanRegistration?, timeout: Duration = .seconds(300),
                 open: Browser) async throws -> (PlanAuthorization, PlanAuthorization.Grant) {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let (events, stream) = AsyncThrowingStream<Event, Error>.makeStream()
        var attempt: PlanAuthorization?
        let timer = Task {
            try await Task.sleep(for: timeout)
            stream.finish(throwing: PlanError.callback)
        }
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                guard let port = listener?.port else { stream.finish(throwing: PlanError.callback); return }
                stream.yield(.ready(port.rawValue))
            case .failed: stream.finish(throwing: PlanError.callback)
            default: break
            }
        }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                guard let attempt else { connection.cancel(); return }
                await Self.handle(connection, attempt: attempt, stream: stream)
            }
        }
        defer {
            attempt = nil
            timer.cancel()
            listener.cancel()
            stream.finish()
        }
        listener.start(queue: .main)
        for try await event in events {
            try Task.checkCancellation()
            switch event {
            case .ready(let port):
                guard attempt == nil else { continue }
                let next = try PlanAuthorization(host: host, port: port, prior: prior)
                attempt = next
                try open(next.start()) { stream.finish(throwing: CancellationError()) }
            case .accepted(let grant):
                guard let attempt else { throw PlanError.callback }
                return (attempt, grant)
            }
        }
        throw CancellationError()
    }

    private static func handle(_ connection: NWConnection, attempt: PlanAuthorization,
                               stream: AsyncThrowingStream<Event, Error>.Continuation) async {
        connection.start(queue: .global(qos: .userInitiated))
        defer { connection.cancel() }
        do {
            let url = try await connection.withDeadline(.seconds(4)) {
                var data = Data()
                while data.range(of: Data("\r\n\r\n".utf8)) == nil {
                    guard data.count < 16_384 else { throw PlanError.callback }
                    let block: Data = try await withCheckedThrowingContinuation { pending in
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { bytes, _, _, _ in
                            if let bytes, !bytes.isEmpty { pending.resume(returning: bytes) }
                            else { pending.resume(throwing: PlanError.callback) }
                        }
                    }
                    data += block
                }
                let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
                let fields = lines.first?.split(separator: " ") ?? []
                let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
                guard fields.count == 3, fields[0] == "GET", fields[1].hasPrefix("/auth/callback?"),
                      fields[2] == "HTTP/1.1", hosts.count == 1,
                      let host = hosts.first?.dropFirst(5).trimmingCharacters(in: .whitespaces),
                      "http://" + host + "/auth/callback" == attempt.redirect,
                      let url = URL(string: "http://" + host + fields[1]) else { throw PlanError.callback }
                return url
            }
            let grant = try attempt.grant(url)
            try? await reply("Return to Formalith to finish signing in.", to: connection)
            stream.yield(.accepted(grant))
        } catch {
            try? await reply("Return to Formalith and restart sign-in.", to: connection)
            if let failure = error as? PlanError, failure == .declined || failure == .permission {
                stream.finish(throwing: failure)
            }
        }
    }

    private static func reply(_ text: String, to connection: NWConnection) async throws {
        let header = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n"
        try await connection.writeBytes(Data((header + text).utf8))
    }
}
