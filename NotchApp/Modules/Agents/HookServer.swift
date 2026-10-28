import Foundation
import Network
import os

/// A parsed HTTP/1.1 request (only what the bridge sends). Pure parsing — unit-tested.
struct HTTPRequest: Equatable, Sendable {
    let method: String
    let path: String
    let query: [String: String]
    /// Lower-cased names.
    let headers: [String: String]
    let body: Data

    enum ParseResult: Equatable, Sendable { case incomplete, invalid, complete(HTTPRequest) }

    static let maxBytes = 1_048_576

    static func parse(_ data: Data) -> ParseResult {
        guard data.count <= maxBytes + 16_384 else { return .invalid }
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else { return data.count > 16_384 ? .invalid : .incomplete }
        guard let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard (0...maxBytes).contains(length) else { return .invalid }
        let bodyStart = headerEnd.upperBound
        guard data.count - bodyStart >= length else { return .incomplete }

        let target = String(requestLine[1])
        let components = URLComponents(string: target)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return .complete(HTTPRequest(method: String(requestLine[0]), path: components?.path ?? target, query: query,
                                     headers: headers, body: data[bodyStart..<(bodyStart + length)]))
    }
}

/// Replies to one request exactly once; `onClose` fires if the client goes away first
/// (Claude stopped waiting for a held PermissionRequest).
@MainActor
final class HookResponder {
    private let connection: NWConnection
    private var answered = false
    var onClose: (() -> Void)?

    init(connection: NWConnection) {
        self.connection = connection
    }

    var isOpen: Bool { !answered }

    func respond(status: Int = 200, body: Data = Data()) {
        guard !answered else { return }
        answered = true
        let reason = status == 200 ? "OK" : status == 401 ? "Unauthorized" : status == 404 ? "Not Found" : "Bad Request"
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        if !body.isEmpty { head += "Content-Type: application/json\r\n" }
        let connection = connection
        connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    fileprivate func clientClosed() {
        guard !answered else { return }
        answered = true
        connection.cancel()
        onClose?()
    }
}

/// Localhost-only HTTP listener for the `notch-hook` bridge. Writes its (random) port and a
/// persistent secret token to Notch's Application Support folder (owner-only) where the bridge
/// reads them; rejects anything without the token and anything from a browser (Origin header).
@MainActor
final class HookServer {
    private let directory: URL
    private let handler: (HTTPRequest, HookResponder) -> Void
    private var listener: NWListener?
    private(set) var token = ""

    init(directory: URL = HookInstaller.directory(), handler: @escaping (HTTPRequest, HookResponder) -> Void) {
        self.directory = directory
        self.handler = handler
    }

    private var portURL: URL { directory.appendingPathComponent("port") }
    private var tokenURL: URL { directory.appendingPathComponent("token") }

    func start() throws {
        guard listener == nil else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        token = try loadOrCreateToken()

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener?.port?.rawValue { self.writePort(port) }
                case .failed(let error):
                    Logger.agents.error("Hook listener failed: \(error.localizedDescription)")
                    self.stop()
                default:
                    break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        try? FileManager.default.removeItem(at: portURL) // the bridge then no-ops
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                var buffer = buffer
                if let data { buffer.append(data) }
                switch HTTPRequest.parse(buffer) {
                case .incomplete:
                    if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
                case .invalid:
                    HookResponder(connection: connection).respond(status: 400)
                case .complete(let request):
                    self.route(request, on: connection)
                }
            }
        }
    }

    private func route(_ request: HTTPRequest, on connection: NWConnection) {
        let responder = HookResponder(connection: connection)
        guard request.headers["origin"] == nil, Self.constantTimeEqual(request.headers["authorization"] ?? "", "Bearer \(token)") else {
            return responder.respond(status: 401)
        }
        guard request.method == "POST", request.path == "/hook" else { return responder.respond(status: 404) }
        watchForClose(connection, responder: responder)
        handler(request, responder)
    }

    /// The bridge sends nothing more after the request; EOF means it gave up waiting.
    private func watchForClose(_ connection: NWConnection, responder: HookResponder) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            MainActor.assumeIsolated {
                if isComplete || error != nil { responder.clientClosed() }
            }
        }
    }

    private func loadOrCreateToken() throws -> String {
        if let existing = try? String(contentsOf: tokenURL, encoding: .utf8), existing.count >= 32 {
            return existing.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try token.write(to: tokenURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
        return token
    }

    private func writePort(_ port: UInt16) {
        do {
            try String(port).write(to: portURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: portURL.path)
        } catch {
            Logger.agents.error("Writing the hook port failed: \(error.localizedDescription)")
        }
    }

    nonisolated static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

extension Logger {
    static let agents = Logger(subsystem: "com.brobertiello.notch", category: "agents")
}
