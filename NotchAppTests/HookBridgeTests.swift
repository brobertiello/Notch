import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents + CLAUDE.md ("never block Claude"). The `notch-hook` bridge script must
/// ALWAYS exit 0 and print nothing but Notch's reply — whether Notch is running or not — and
/// `HookServer` must only accept POST /hook with the bearer token and no browser `Origin`.
/// Everything runs in temporary directories; nothing touches ~/.claude or Application Support.

// MARK: - Helpers

private struct BridgeRun: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: Data
    let elapsed: TimeInterval
    var output: String { String(decoding: stdout, as: UTF8.self) }
}

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("NotchHookBridgeTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Writes the bridge for `directory` into `scriptDir` (0755) and returns its URL.
private func writeBridge(for directory: URL, in scriptDir: URL, permissionWait: Int = 2) throws -> URL {
    let url = scriptDir.appendingPathComponent("notch-hook")
    try HookInstaller.bridgeScript(directory: directory, permissionWait: permissionWait)
        .write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

/// Runs `/bin/sh <script> <event>` with `stdin` off the main thread (the server runs on main).
private func runBridge(_ script: URL, event: String, stdin: String) async throws -> BridgeRun {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<BridgeRun, any Error>) in
        DispatchQueue.global().async {
            do {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = [script.path, event]
                process.environment = ["PATH": "/usr/bin:/bin", "TERM_PROGRAM": "NotchTestTerm"]
                let input = Pipe(), output = Pipe(), errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                let start = Date()
                try process.run()
                input.fileHandleForWriting.write(Data(stdin.utf8))
                try input.fileHandleForWriting.close()
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: BridgeRun(status: process.terminationStatus, stdout: out, stderr: err,
                                                         elapsed: Date().timeIntervalSince(start)))
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

/// A TCP port on 127.0.0.1 that nothing listens on (bound, then closed).
private func closedPort() throws -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    #expect(fd >= 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
            bind(fd, generic, length) == 0 && getsockname(fd, generic, &length) == 0
        }
    }
    try #require(bound)
    return UInt16(bigEndian: address.sin_port)
}

private let preToolUse = """
{"session_id":"abc123","transcript_path":"/tmp/abc123.jsonl","cwd":"/Users/me/Developer/Notch",\
"permission_mode":"default","hook_event_name":"PreToolUse","tool_name":"Bash",\
"tool_input":{"command":"npm test","description":"Run tests"},"tool_use_id":"toolu_01"}
"""

@MainActor
private final class Received {
    var requests: [HTTPRequest] = []
}

// MARK: - Bridge without Notch

@Suite("notch-hook bridge without Notch")
struct HookBridgeOfflineTests {
    @Test(arguments: ["PreToolUse", "PermissionRequest", "SessionEnd", "statusline"])
    func noPortOrTokenFile(_ event: String) async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = try writeBridge(for: dir.appendingPathComponent("agents"), in: dir)
        let run = try await runBridge(script, event: event, stdin: preToolUse)
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
        #expect(run.stderr.isEmpty)
    }

    @Test func portButNoToken() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "\(try closedPort())".write(to: dir.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        try "\(ProcessInfo.processInfo.processIdentifier)".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        let script = try writeBridge(for: dir, in: dir)
        let run = try await runBridge(script, event: "Stop", stdin: "{}")
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
    }

    @Test(arguments: ["PreToolUse", "PermissionRequest"])
    func closedPortReturnsQuickly(_ event: String) async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "\(try closedPort())".write(to: dir.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        try "\(ProcessInfo.processInfo.processIdentifier)".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        try String(repeating: "ab", count: 32).write(to: dir.appendingPathComponent("token"), atomically: true, encoding: .utf8)
        let script = try writeBridge(for: dir, in: dir)
        let run = try await runBridge(script, event: event, stdin: preToolUse)
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
        #expect(run.stderr.isEmpty)
        #expect(run.elapsed < 3)
    }

    @Test func garbagePortFile() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "not-a-port".write(to: dir.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        try "\(ProcessInfo.processInfo.processIdentifier)".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        try "token".write(to: dir.appendingPathComponent("token"), atomically: true, encoding: .utf8)
        let script = try writeBridge(for: dir, in: dir)
        let run = try await runBridge(script, event: "Stop", stdin: "{}")
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
        #expect(run.elapsed < 3)
    }
}

// MARK: - Bridge ↔ HookServer

@MainActor
@Suite("notch-hook bridge with HookServer", .serialized)
struct HookBridgeServerTests {
    /// Waits for the listener to publish its port.
    private func waitForPort(in directory: URL) async throws -> UInt16 {
        let url = directory.appendingPathComponent("port")
        for _ in 0..<250 {
            if let text = try? String(contentsOf: url, encoding: .utf8), let port = UInt16(text) { return port }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("HookServer never wrote its port")
        throw CancellationError()
    }

    private func status(_ request: URLRequest) async throws -> Int {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (_, response) = try await session.data(for: request)
        return try #require(response as? HTTPURLResponse).statusCode
    }

    private func request(port: UInt16, path: String = "/hook?event=Stop", method: String = "POST",
                         headers: [String: String]) throws -> URLRequest {
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = method
        if method == "POST" { request.httpBody = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8) }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    @Test func endToEnd() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        let received = Received()
        let reply = #"{"hookSpecificOutput":{"hookEventName":"PreToolUse"}}"#
        let server = HookServer(directory: dir) { request, responder in
            received.requests.append(request)
            responder.respond(body: Data(reply.utf8))
        }
        try server.start()
        defer { server.stop() }
        let port = try await waitForPort(in: dir)
        #expect(port > 0)

        // Files the bridge reads: owner-only.
        let token = server.token
        #expect(token.count == 64)
        #expect(try String(contentsOf: dir.appendingPathComponent("token"), encoding: .utf8) == token)
        #expect(try String(contentsOf: dir.appendingPathComponent("pid"), encoding: .utf8) == String(ProcessInfo.processInfo.processIdentifier))
        for name in ["port", "token", "pid"] {
            let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)[.posixPermissions] as? Int
            #expect(mode == 0o600, "\(name)")
        }
        #expect(try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int == 0o700)

        let script = try writeBridge(for: dir, in: root)
        let run = try await runBridge(script, event: "PreToolUse", stdin: preToolUse)
        #expect(run.status == 0)
        #expect(run.output == reply)
        #expect(run.stderr.isEmpty)

        let request = try #require(received.requests.first)
        #expect(received.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.path == "/hook")
        #expect(request.query["event"] == "PreToolUse")
        #expect(request.headers["authorization"] == "Bearer \(token)")
        #expect(request.headers["origin"] == nil)
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.headers["x-notch-parent-pid"] == String(ProcessInfo.processInfo.processIdentifier))
        #expect(request.headers["x-notch-term"] == "NotchTestTerm")
        #expect(request.body == Data(preToolUse.utf8))

        let event = try #require(HookDecoding.event(from: request, now: Date()))
        #expect(event.name == .preToolUse)
        #expect(event.toolSummary == "npm test")
        #expect(event.claudePID == ProcessInfo.processInfo.processIdentifier)
        #expect(event.termProgram == "NotchTestTerm")

        // Stopping removes the port and pid files, so the bridge goes back to a silent no-op.
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("port").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("pid").path))
        let after = try await runBridge(script, event: "PreToolUse", stdin: preToolUse)
        #expect(after.status == 0)
        #expect(after.stdout.isEmpty)
        #expect(received.requests.count == 1)
    }

    @Test func emptyReplyPrintsNothing() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        let server = HookServer(directory: dir) { _, responder in responder.respond() }
        try server.start()
        defer { server.stop() }
        _ = try await waitForPort(in: dir)
        let run = try await runBridge(try writeBridge(for: dir, in: root), event: "Stop", stdin: #"{"session_id":"s"}"#)
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
    }

    /// A process id that is no longer running (a child that has exited and been reaped).
    private func deadPID() throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        return process.processIdentifier
    }

    @Test("Every launch gets a new token, and the previous one stops working")
    func tokenRotatesOnEveryStart() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        let first = HookServer(directory: dir) { _, responder in responder.respond() }
        try first.start()
        _ = try await waitForPort(in: dir)
        let oldToken = first.token
        first.stop()

        let second = HookServer(directory: dir) { _, responder in responder.respond() }
        try second.start()
        defer { second.stop() }
        let port = try await waitForPort(in: dir)

        #expect(second.token.count == 64)
        #expect(second.token != oldToken)
        #expect(try String(contentsOf: dir.appendingPathComponent("token"), encoding: .utf8) == second.token)
        #expect(try await status(request(port: port, headers: ["Authorization": "Bearer \(oldToken)"])) == 401)
        #expect(try await status(request(port: port, headers: ["Authorization": "Bearer \(second.token)"])) == 200)
    }

    @Test("After a crash the bridge sends nothing: not the token, not the payload")
    func bridgeSendsNothingToADeadNotch() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        let received = Received()
        // Stands in for whatever else is listening on the port a crashed Notch left in its file.
        let server = HookServer(directory: dir) { request, responder in
            received.requests.append(request)
            responder.respond()
        }
        try server.start()
        defer { server.stop() }
        _ = try await waitForPort(in: dir)
        let script = try writeBridge(for: dir, in: root)

        // A crash leaves port, token and pid behind; the pid is no longer a running process.
        try "\(try deadPID())".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        let run = try await runBridge(script, event: "PreToolUse", stdin: preToolUse)

        #expect(run.status == 0)
        #expect(run.stdout.isEmpty)
        #expect(received.requests.isEmpty)

        // Control: with Notch's own (running) pid the same bridge gets through.
        try "\(ProcessInfo.processInfo.processIdentifier)".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        _ = try await runBridge(script, event: "PreToolUse", stdin: preToolUse)
        #expect(received.requests.count == 1)
    }

    @Test("Starting clears what a crashed launch left behind before listening")
    func startClearsStaleFiles() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stalePort = try closedPort()
        try "\(stalePort)".write(to: dir.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        try "\(try deadPID())".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)

        let server = HookServer(directory: dir) { _, responder in responder.respond() }
        try server.start()
        defer { server.stop() }

        // Right after start(), before the listener is ready, the stale port is already gone.
        let portNow = try? String(contentsOf: dir.appendingPathComponent("port"), encoding: .utf8)
        #expect(portNow != "\(stalePort)")
        #expect(try await waitForPort(in: dir) != stalePort)
        #expect(try String(contentsOf: dir.appendingPathComponent("pid"), encoding: .utf8) == String(ProcessInfo.processInfo.processIdentifier))
    }

    @Test func rejectsWrongTokenOriginAndOtherRoutes() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("agents")
        let received = Received()
        let server = HookServer(directory: dir) { request, responder in
            received.requests.append(request)
            responder.respond()
        }
        try server.start()
        defer { server.stop() }
        let port = try await waitForPort(in: dir)
        let bearer = "Bearer \(server.token)"

        #expect(try await status(request(port: port, headers: ["Authorization": "Bearer wrong"])) == 401)
        #expect(try await status(request(port: port, headers: ["Authorization": "Bearer \(server.token)x"])) == 401)
        #expect(try await status(request(port: port, headers: [:])) == 401)
        #expect(try await status(request(port: port, headers: ["Authorization": bearer,
                                                               "Origin": "https://evil.example"])) == 401)
        #expect(try await status(request(port: port, headers: ["Authorization": bearer, "Origin": "null"])) == 401)
        #expect(received.requests.isEmpty)

        // Control: the same client with the right token and no Origin gets through the auth check.
        #expect(try await status(request(port: port, method: "GET", headers: ["Authorization": bearer])) == 404)
        #expect(try await status(request(port: port, path: "/other", headers: ["Authorization": bearer])) == 404)
        #expect(received.requests.isEmpty)
        #expect(try await status(request(port: port, headers: ["Authorization": bearer])) == 200)
        #expect(received.requests.count == 1)
    }
}
