import Foundation
import Network

public struct FoundDevices: Equatable, Sendable {
    public var denon: String?
    public var wiim: String?
    public var audioflow: String?
    public init() {}
}

/// Asks each address on the home network what it is. Every request is a read-only query.
public enum DeviceFinder {
    private enum Hit: Sendable { case denon(String), wiim(String), audioflow(String) }

    public static func find() async -> FoundDevices {
        var found = FoundDevices()
        guard let own = NetworkCheck.wifiAddress() else { return found }
        let prefix = own.split(separator: ".").dropLast().joined(separator: ".")
        let hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != own }
        await withTaskGroup(of: [Hit].self) { group in
            var remaining = hosts.makeIterator()
            for _ in 0..<40 { if let h = remaining.next() { group.addTask { await probe(h) } } }
            for await hits in group {
                for hit in hits {
                    switch hit {
                    case .denon(let h): found.denon = found.denon ?? h
                    case .wiim(let h): found.wiim = found.wiim ?? h
                    case .audioflow(let h): found.audioflow = found.audioflow ?? h
                    }
                }
                if found.denon != nil, found.wiim != nil, found.audioflow != nil { group.cancelAll(); break }
                if let h = remaining.next() { group.addTask { await probe(h) } }
            }
        }
        return found
    }

    private static func probe(_ host: String) async -> [Hit] {
        async let a = isAudioflow(host)
        async let w = isWiiM(host)
        async let d = isDenon(host)
        var hits: [Hit] = []
        if await a { hits.append(.audioflow(host)) }
        if await w { hits.append(.wiim(host)) }
        if await d { hits.append(.denon(host)) }
        return hits
    }

    /// Only devices with the right port open get a full request, which keeps the scan light on the phone.
    private static func open(_ host: String, _ port: UInt16) async -> DeviceAddress? {
        guard let address = DeviceAddress(host, defaultPort: port),
              case .open = await NetworkCheck.reach(address, timeout: .milliseconds(1500)) else { return nil }
        return address
    }
    private static func isAudioflow(_ host: String) async -> Bool {
        guard let address = await open(host, 80) else { return false }
        return (try? await AudioflowClient(address: address).model())?.hasPrefix("3S-") == true
    }
    private static func isWiiM(_ host: String) async -> Bool {
        guard let address = await open(host, 443) else { return false }
        return (try? await WiiMClient(address: address).model())?.lowercased().contains("wiim") == true
    }
    private static func isDenon(_ host: String) async -> Bool {
        guard let address = await open(host, 23) else { return false }
        let client = DenonClient(address: address)
        let ok = (try? await client.status(.two)) != nil
        await client.close()
        return ok
    }
}

/// Works out why nothing on the home network can be reached.
enum NetworkCheck {
    enum Reach: Sendable { case open, closed, denied }

    static func reach(_ address: DeviceAddress, timeout: Duration) async -> Reach {
        guard let port = NWEndpoint.Port(rawValue: address.port) else { return .closed }
        let link = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: .tcp)
        let (events, sink) = AsyncStream<Reach>.makeStream()
        link.stateUpdateHandler = { [weak link] state in
            switch state {
            case .ready: sink.yield(.open)
            case .failed, .cancelled: sink.yield(.closed)
            case .waiting: if link?.currentPath?.unsatisfiedReason == .localNetworkDenied { sink.yield(.denied) }
            default: break
            }
        }
        link.start(queue: DispatchQueue(label: "reach"))
        defer { link.cancel() }
        let timer = Task { try await Task.sleep(for: timeout); sink.yield(.closed) }
        defer { timer.cancel() }
        for await result in events { return result }
        return .closed
    }

    static func problem() async -> String? {
        guard let own = wifiAddress() else {
            return "This iPhone isn't on Wi-Fi. Connect to your home Wi-Fi and try again."
        }
        for (kind, port) in [(DeviceKind.denon, UInt16(23)), (.audioflow, 80), (.wiim, 443)] {
            guard let address = DeviceAddress(kind.defaultAddress, defaultPort: port) else { continue }
            switch await reach(address, timeout: .seconds(2)) {
            case .denied:
                return "iOS is blocking AudioMaster from your home network. Turn it on in Settings > Privacy & Security > Local Network, then reopen the app."
            case .open: return nil
            case .closed: continue
            }
        }
        return "None of your devices can be reached. This iPhone's address is \(own); your devices are on 192.168.3.x. Check that the phone is on the same Wi-Fi, that any VPN is off, and that AudioMaster is on in Settings > Privacy & Security > Local Network."
    }

    /// Prefers en0, the iPhone's Wi-Fi, over other links such as a cable to a Mac.
    static func wifiAddress() -> String? {
        var fallback: String?
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var node = list
        while let item = node {
            defer { node = item.pointee.ifa_next }
            guard let sa = item.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name).hasPrefix("en") else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !text.hasPrefix("169.254."), LocalTrust.isLocal(text) {
                if String(cString: item.pointee.ifa_name) == "en0" { return text }
                fallback = fallback ?? text
            }
        }
        return fallback
    }
}
