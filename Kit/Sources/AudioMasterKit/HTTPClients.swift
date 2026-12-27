import Foundation

/// Accepts the self-signed certificate WiiM devices use, for addresses on the home network only.
final class LocalTrust: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              Self.isLocal(challenge.protectionSpace.host),
              let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    static func isLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard p.count == 4, host.split(separator: ".", omittingEmptySubsequences: false).count == 4 else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }
}

struct LocalHTTP: Sendable {
    let base: String
    let session: URLSession

    init(scheme: String, address: DeviceAddress, timeout: TimeInterval) {
        base = "\(scheme)://\(address.host):\(address.port)"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        session = URLSession(configuration: config, delegate: LocalTrust(), delegateQueue: nil)
    }

    func call(_ path: String, put body: String) async throws -> Data {
        try await call(path, method: "PUT", body: body, headers: ["Content-Type": "text/plain"])
    }

    func call(_ path: String, method: String = "GET", body: String? = nil, headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: base + path) else { throw DeviceError.badAddress }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body.map { Data($0.utf8) }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError {
            throw error.code == .timedOut ? DeviceError.noReply : DeviceError.unreachable
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DeviceError.badReply }
        return data
    }
}

/// These devices send numbers as either JSON numbers or strings.
struct Loose: Decodable {
    let text: String
    var int: Int? { Int(text) }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { text = String(i) } else { text = try c.decode(String.self) }
    }
}

func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
    do { return try JSONDecoder().decode(type, from: data) } catch { throw DeviceError.badReply }
}

public struct AudioflowClient: SpeakerSwitch {
    private let http: LocalHTTP
    public init(address: DeviceAddress, timeout: TimeInterval = 4) {
        http = LocalHTTP(scheme: "http", address: address, timeout: timeout)
    }

    public func model() async throws -> String {
        struct Info: Decodable { let model: String }
        return try decode(Info.self, await http.call("/switch")).model
    }
    public func zones() async throws -> [SpeakerZone] { try Self.parse(await http.call("/zones")) }

    public func setZone(_ id: Int, on: Bool) async throws -> [SpeakerZone] {
        let after = try Self.parse(await http.call("/zones/\(id)", put: on ? "1" : "0"))
        guard after.first(where: { $0.id == id })?.isOn == on else { throw DeviceError.refused("Speaker didn't switch") }
        return after
    }

    public func setAll(on ids: Set<Int>) async throws -> [SpeakerZone] {
        let after = try Self.parse(await http.call("/zones", put: Self.payload(ids)))
        guard Set(after.filter(\.isOn).map(\.id)) == ids else { throw DeviceError.refused("Not every speaker switched") }
        return after
    }

    static func payload(_ ids: Set<Int>) -> String {
        (1...4).map { ids.contains($0) ? "1" : "0" }.joined(separator: " ")
    }

    static func parse(_ data: Data) throws -> [SpeakerZone] {
        struct Reply: Decodable {
            struct Zone: Decodable { let id: Loose; let name: String; let enabled: Loose; let state: String }
            let zones: [Zone]
        }
        // The list counts zones from 0, but commands count from 1.
        return try decode(Reply.self, data).zones.map {
            guard let id = $0.id.int else { throw DeviceError.badReply }
            return SpeakerZone(id: id + 1, name: $0.name, isEnabled: $0.enabled.int == 1, isOn: $0.state == "on")
        }
    }
}

public struct WiiMClient: Streamer {
    private let http: LocalHTTP
    private let queue: WiiMQueue
    public init(address: DeviceAddress, timeout: TimeInterval = 4, queuePort: UInt16 = 49152) {
        http = LocalHTTP(scheme: "https", address: address, timeout: timeout)
        let queueAddress = DeviceAddress("\(address.host):\(queuePort)", defaultPort: 49152) ?? address
        queue = WiiMQueue(http: LocalHTTP(scheme: "http", address: queueAddress, timeout: 10))
    }

    public func play(playlist: String, name: String) async throws { try await queue.play(playlist: playlist, name: name) }
    public func queueContains(_ song: Song) async throws -> Bool { try await queue.contains(song) }

    private func command(_ text: String) async throws -> Data { try await http.call("/httpapi.asp?command=\(text)") }

    public func model() async throws -> String {
        struct Info: Decodable { let project: String }
        return try decode(Info.self, await command("getStatusEx")).project
    }

    public func nowPlaying() async throws -> NowPlaying {
        let status = try await command("getPlayerStatus")
        return try Self.parse(status: status, meta: try? await command("getMetaInfo"))
    }

    public func presets() async throws -> [MusicPreset] { try Self.parsePresets(await command("getPresetInfo")) }

    public func send(_ c: StreamerCommand) async throws {
        let reply = try await command(Self.wire(c))
        guard String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "OK" else {
            throw DeviceError.refused("WiiM didn't accept that")
        }
    }

    static func wire(_ c: StreamerCommand) -> String {
        switch c {
        case .pause: "setPlayerCmd:pause"
        case .resume: "setPlayerCmd:resume"
        case .next: "setPlayerCmd:next"
        case .previous: "setPlayerCmd:prev"
        case .preset(let n): "MCUKeyShortClick:\(n)"
        case .mode(let m): "setPlayerCmd:loopmode:\(m.code)"
        case .seek(let seconds): "setPlayerCmd:seek:\(max(seconds, 0))"
        }
    }

    static func parse(status: Data, meta: Data?) throws -> NowPlaying {
        struct Status: Decodable { let status: String; let Title: String?; let Artist: String?; let Album: String?; let loop: Loose?
            let curpos: Loose?; let totlen: Loose? }
        struct Meta: Decodable {
            struct Fields: Decodable { let album: String?; let title: String?; let artist: String?; let albumArtURI: String? }
            let metaData: Fields
        }
        let s = try decode(Status.self, status)
        let m = meta.flatMap { try? decode(Meta.self, $0).metaData }
        func pick(_ a: String?, _ hex: String?) -> String {
            let first = clean(a)
            return first.isEmpty ? clean(hex.map(unhex)) : first
        }
        let playback: NowPlaying.Playback = switch s.status {
        case "play": .playing
        case "pause": .paused
        case "load": .loading
        default: .stopped
        }
        return NowPlaying(playback: playback, title: pick(m?.title, s.Title), artist: pick(m?.artist, s.Artist),
                          album: pick(m?.album, s.Album), artwork: webURL(m?.albumArtURI),
                          mode: s.loop?.int.flatMap(PlayMode.init(code:)),
                          position: Double(max(s.curpos?.int ?? 0, 0)) / 1000, duration: Double(max(s.totlen?.int ?? 0, 0)) / 1000)
    }

    static func parsePresets(_ data: Data) throws -> [MusicPreset] {
        struct Reply: Decodable {
            struct Item: Decodable { let number: Loose; let name: String?; let picurl: String? }
            let preset_list: [Item]?
        }
        return try (decode(Reply.self, data).preset_list ?? []).compactMap {
            guard let n = $0.number.int else { return nil }
            let name = clean($0.name)
            return MusicPreset(id: n, name: name.isEmpty ? "Preset \(n)" : name, artwork: webURL($0.picurl))
        }
    }

    private static func webURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// WiiM writes "unknow" for missing details.
    private static func clean(_ text: String?) -> String {
        let t = plainText(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ["unknow", "unknown", "un_known"].contains(t.lowercased()) ? "" : t
    }

    static func unhex(_ hex: String) -> String {
        let chars = Array(hex)
        guard chars.count.isMultiple(of: 2) else { return hex }
        var bytes: [UInt8] = []
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let b = UInt8(String(chars[i...i + 1]), radix: 16) else { return hex }
            bytes.append(b)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
