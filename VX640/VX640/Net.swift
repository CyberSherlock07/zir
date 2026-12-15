import Foundation
import Network

enum VXError: LocalizedError {
    case msg(String)
    case timeout
    case closed

    var errorDescription: String? {
        switch self {
        case .msg(let s): return s
        case .timeout: return "прилад не відповів вчасно"
        case .closed: return "з'єднання закрито"
        }
    }
}

final class Flag: @unchecked Sendable {
    var v = false
}

/// Просте TCP-з'єднання поверх Network.framework.
/// Якщо задано `onData` (до connect), вхідні дані йдуть туди (відео); інакше накопичуються і читаються через `receive`.
final class TCPClient: @unchecked Sendable {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var inbox = Data()
    private var failure: Error?
    var onData: ((Data) -> Void)?
    var onClose: ((Error) -> Void)?

    init(host: String, port: UInt16, queue: DispatchQueue? = nil) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 4
        let params = NWParameters(tls: nil, tcp: tcp)
        self.queue = queue ?? DispatchQueue(label: "vx.tcp")
        conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: params)
    }

    func connect(timeout: TimeInterval = 4) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let done = Flag()           // змінюється лише в черзі з'єднання
            conn.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    if !done.v { done.v = true; self.pump(); c.resume() }
                case .failed(let e):
                    if !done.v { done.v = true; c.resume(throwing: e) } else { self.fail(e) }
                case .waiting(let e):
                    if !done.v { done.v = true; self.conn.cancel(); c.resume(throwing: e) }
                case .cancelled:
                    if !done.v { done.v = true; c.resume(throwing: VXError.closed) } else { self.fail(VXError.closed) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if !done.v {
                    done.v = true
                    self?.conn.cancel()
                    c.resume(throwing: VXError.msg("таймаут під'єднання"))
                }
            }
        }
    }

    private func pump() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let d = data, !d.isEmpty {
                if let h = self.onData { h(d) } else { self.push(d) }
            }
            if let error = error { self.fail(error); return }
            if isComplete { self.fail(VXError.closed); return }
            self.pump()
        }
    }

    private func push(_ d: Data) {
        lock.lock(); inbox.append(d); lock.unlock()
    }

    private func fail(_ e: Error) {
        lock.lock()
        let first = failure == nil
        if first { failure = e }
        lock.unlock()
        if first { onClose?(e) }
    }

    private func take() -> (Data, Error?) {
        lock.lock()
        let d = inbox
        inbox = Data()
        let e = failure
        lock.unlock()
        return (d, e)
    }

    /// Чекає на дані не довше `timeout`. Кидає `.timeout`, а після закриття з'єднання — `.closed` або помилку мережі.
    func receive(timeout: TimeInterval) async throws -> Data {
        let end = Date().addingTimeInterval(timeout)
        while true {
            let (d, e) = take()
            if !d.isEmpty { return d }
            if let e = e { throw e }
            if Date() > end { throw VXError.timeout }
            try await Task.sleep(nanoseconds: 4_000_000)
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { e in
                if let e = e { c.resume(throwing: e) } else { c.resume() }
            })
        }
    }

    /// Надіслати без очікування результату (для черги з'єднання).
    func sendNow(_ data: Data) {
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    func close() {
        conn.cancel()
    }

    deinit {
        conn.cancel()
    }
}

/// Сирий /bin/sh на приладі (socat на порту 8643): команда -> вивід до маркера.
actor DeviceShell {
    private let tcp: TCPClient
    private var buf = Data()
    private var counter = 0
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(host: String) {
        tcp = TCPClient(host: host, port: FW.shellPort)
    }

    func open(timeout: TimeInterval = 3) async throws {
        try await tcp.connect(timeout: timeout)
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in waiters.append(c) }
        } else {
            busy = true
        }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    func run(_ cmd: String, timeout: TimeInterval = 8) async throws -> String {
        await acquire()
        defer { release() }
        counter += 1
        let mark = Data("__VXE\(counter)__".utf8)
        try await tcp.send(Data((cmd + "\necho; echo __VXE\(counter)__\n").utf8))
        let end = Date().addingTimeInterval(timeout)
        while true {
            if let r = buf.range(of: mark) {
                var out = buf.subdata(in: buf.startIndex..<r.lowerBound)
                // залишки від попередньої команди, що не вклалася в час, відкидаємо
                if let stale = out.range(of: Data("__VXE".utf8), options: .backwards),
                   let snl = out.range(of: Data([10]), options: [], in: stale.upperBound..<out.endIndex) {
                    out = out.subdata(in: snl.upperBound..<out.endIndex)
                }
                if let nl = buf.range(of: Data([10]), options: [], in: r.upperBound..<buf.endIndex) {
                    buf = buf.subdata(in: nl.upperBound..<buf.endIndex)
                } else {
                    buf = Data()
                }
                return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .newlines)
            }
            let left = end.timeIntervalSinceNow
            if left <= 0 { throw VXError.timeout }
            let chunk = try await tcp.receive(timeout: left)
            buf.append(chunk)
        }
    }

    nonisolated func close() {
        tcp.close()
    }
}

/// Мінімальний telnet: увійти як root і виконати один рядок. Потрібен лише, щоб запустити socat на приладі.
func telnetExec(host: String, command: String) async throws {
    let t = TCPClient(host: host, port: 23)
    try await t.connect(timeout: 3)
    defer { t.close() }

    func pump(_ seconds: TimeInterval) async throws -> Data {
        var text = Data()
        let end = Date().addingTimeInterval(seconds)
        while end.timeIntervalSinceNow > 0 {
            let chunk: Data
            do {
                chunk = try await t.receive(timeout: end.timeIntervalSinceNow)
            } catch VXError.timeout {
                break
            }
            // відмовляємося від усіх опцій telnet
            let b = [UInt8](chunk)
            var reply = [UInt8]()
            var i = 0
            while i < b.count {
                if b[i] == 255, i + 2 < b.count, (251...254).contains(b[i + 1]) {
                    let answer: UInt8 = (b[i + 1] == 251 || b[i + 1] == 252) ? 254 : 252
                    reply.append(contentsOf: [255, answer, b[i + 2]])
                    i += 3
                } else {
                    text.append(b[i])
                    i += 1
                }
            }
            if !reply.isEmpty { try await t.send(Data(reply)) }
        }
        return text
    }

    let banner = try await pump(1.5)
    if String(decoding: banner, as: UTF8.self).lowercased().contains("login") {
        try await t.send(Data("root\n".utf8))
        _ = try await pump(1.2)
    }
    try await t.send(Data((command + "\n").utf8))
    _ = try await pump(1.2)
}
