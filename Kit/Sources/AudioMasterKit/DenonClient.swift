import Foundation
import Network

/// Talks to the Denon's text control port. Keeps one connection open, because the amp accepts very few.
public actor DenonClient: Amplifier {
    private struct Waiter {
        var lines: [String] = []
        let isDone: @Sendable ([String]) -> Bool
        let continuation: CheckedContinuation<[String], Error>
    }

    private let address: DeviceAddress
    private let timeout: Duration
    private let queue = DispatchQueue(label: "denon")
    private var connection: NWConnection?
    private var connecting: Task<NWConnection, Error>?
    private var buffer = Data()
    private var waiters: [UUID: Waiter] = [:]
    private var nextSend = ContinuousClock.now

    public init(address: DeviceAddress, timeout: Duration = .seconds(3)) {
        self.address = address
        self.timeout = timeout
    }

    public func close() { drop(connection) }

    // MARK: Amplifier

    public func status(_ zone: AmpZone) async throws -> ZoneState {
        var lines: [String] = []
        switch zone {
        case .one:
            lines += try await ask(.queryPower(.one)) { $0.contains { $0 == "ZMON" || $0 == "ZMOFF" } }
            lines += try await ask(.querySource(.one)) { $0.contains { $0.hasPrefix("SI") } }
            lines += try await ask(.queryVolume(.one)) { $0.contains { DenonReply.volume($0, .one) != nil } }
            lines += try await ask(.queryMute(.one)) { $0.contains { $0 == "MUON" || $0 == "MUOFF" } }
        case .two:
            // One query answers power, source and volume together.
            lines += try await ask(.queryPower(.two)) { lines in
                lines.contains { $0 == "Z2ON" || $0 == "Z2OFF" } && lines.contains { DenonReply.volume($0, .two) != nil }
            }
            lines += try await ask(.queryMute(.two)) { $0.contains { $0 == "Z2MUON" || $0 == "Z2MUOFF" } }
        }
        var state = ZoneState()
        for line in lines { DenonReply.apply(line, to: &state, zone: zone) }
        return state
    }

    public func inputs() async throws -> [AmpInput] {
        let names = try await ask(.queryInputNames) { $0.contains("SSFUN END") }
        let use = try await ask(.queryInputUse) { $0.contains("SSSOD END") }
        return DenonReply.inputs(names: names, use: use)
    }

    public func setPower(_ on: Bool, in zone: AmpZone) async throws {
        try await send(.power(zone, on))
        // Denon asks for a one second gap after a power command.
        nextSend = max(nextSend, .now + .seconds(1))
        guard try await status(zone).isOn == on else {
            throw DeviceError.refused("The zone didn't turn \(on ? "on" : "off")")
        }
    }

    public func setVolume(_ volume: Int, in zone: AmpZone) async throws { try await send(.volume(zone, volume)) }
    public func setMute(_ on: Bool, in zone: AmpZone) async throws { try await send(.mute(zone, on)) }

    public func setSource(_ source: AmpSource, in zone: AmpZone) async throws {
        // The amp ignores commands for a few seconds after waking, so try more than once.
        for attempt in 1...3 {
            try await send(.source(zone, source))
            try await Task.sleep(for: .milliseconds(attempt == 1 ? 300 : 1000))
            if try await status(zone).source == source { return }
        }
        throw DeviceError.refused("The amp won't play \(source.defaultName) in that zone")
    }

    // MARK: Connection

    private func send(_ command: DenonCommand) async throws { try await sendWire(command.wire) }

    /// The only place bytes leave for the amp.
    func sendWire(_ wire: String) async throws {
        guard DenonAllowlist.permits(wire) else { throw DeviceError.blocked(wire) }
        let link = try await open()
        let slot = max(nextSend, .now)
        nextSend = slot + .milliseconds(60)
        try await Task.sleep(until: slot, clock: .continuous)
        do {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                link.send(content: Data((wire + "\r").utf8), completion: .contentProcessed { error in
                    if error == nil { c.resume() } else { c.resume(throwing: DeviceError.unreachable) }
                })
            }
        } catch {
            drop(link)
            throw error
        }
    }

    private func ask(_ command: DenonCommand, until isDone: @escaping @Sendable ([String]) -> Bool) async throws -> [String] {
        _ = try await open()
        let id = UUID()
        let limit = timeout
        return try await withCheckedThrowingContinuation { continuation in
            waiters[id] = Waiter(isDone: isDone, continuation: continuation)
            Task {
                do { try await self.send(command) } catch { self.finish(id, .failure(error)); return }
                try? await Task.sleep(for: limit)
                self.expire(id)
            }
        }
    }

    private func expire(_ id: UUID) {
        guard waiters[id] != nil else { return }
        finish(id, .failure(DeviceError.noReply))
        drop(connection)
    }

    private func finish(_ id: UUID, _ result: Result<[String], Error>) {
        waiters.removeValue(forKey: id)?.continuation.resume(with: result)
    }

    private func open() async throws -> NWConnection {
        if let connection { return connection }
        if let connecting { return try await connecting.value }
        let address = address, queue = queue, limit = timeout
        let task = Task { try await Self.dial(address, queue: queue, timeout: limit) }
        connecting = task
        defer { connecting = nil }
        let link = try await task.value
        connection = link
        buffer = Data()
        link.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: Task { await self?.drop(link) }
            default: break
            }
        }
        receive(on: link)
        return link
    }

    private static func dial(_ address: DeviceAddress, queue: DispatchQueue, timeout: Duration) async throws -> NWConnection {
        guard let port = NWEndpoint.Port(rawValue: address.port) else { throw DeviceError.badAddress }
        let link = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: .tcp)
        let (events, sink) = AsyncStream<Bool>.makeStream()
        link.stateUpdateHandler = { state in
            switch state {
            case .ready: sink.yield(true)
            case .failed, .cancelled: sink.yield(false)
            default: break
            }
        }
        link.start(queue: queue)
        let timer = Task { try await Task.sleep(for: timeout); sink.yield(false) }
        defer { timer.cancel() }
        for await ready in events {
            if ready { return link }
            break
        }
        link.cancel()
        throw DeviceError.unreachable
    }

    private func receive(on link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            Task { await self?.received(data, closed: ended || error != nil, on: link) }
        }
    }

    private func received(_ data: Data?, closed: Bool, on link: NWConnection) {
        guard link === connection else { return }
        if let data { buffer.append(data) }
        while let end = buffer.firstIndex(of: 0x0D) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = Data(buffer[buffer.index(after: end)...])
            if !line.isEmpty { deliver(line) }
        }
        if closed { drop(link) } else { receive(on: link) }
    }

    private func deliver(_ line: String) {
        for id in Array(waiters.keys) {
            waiters[id]?.lines.append(line)
            if let w = waiters[id], w.isDone(w.lines) { finish(id, .success(w.lines)) }
        }
    }

    private func drop(_ link: NWConnection?) {
        guard let link, link === connection else { return }
        connection = nil
        link.cancel()
        for id in Array(waiters.keys) { finish(id, .failure(DeviceError.unreachable)) }
    }
}
