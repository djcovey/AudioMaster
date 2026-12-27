import Foundation

/// What the app needs from each device. The real clients and the test fakes both implement these.
public protocol Amplifier: Sendable {
    func status(_ zone: AmpZone) async throws -> ZoneState
    func inputs() async throws -> [AmpInput]
    func setPower(_ on: Bool, in zone: AmpZone) async throws
    func setVolume(_ volume: Int, in zone: AmpZone) async throws
    func setMute(_ on: Bool, in zone: AmpZone) async throws
    func setSource(_ source: AmpSource, in zone: AmpZone) async throws
}

public protocol SpeakerSwitch: Sendable {
    func zones() async throws -> [SpeakerZone]
    func setZone(_ id: Int, on: Bool) async throws -> [SpeakerZone]
    func setAll(on ids: Set<Int>) async throws -> [SpeakerZone]
}

public protocol Streamer: Sendable {
    func nowPlaying() async throws -> NowPlaying
    func presets() async throws -> [MusicPreset]
    func send(_ command: StreamerCommand) async throws
    /// Replaces the queue with a YouTube Music playlist and starts it.
    func play(playlist: String, name: String) async throws
    func queueContains(_ song: Song) async throws -> Bool
}

public enum AmpZone: Int, CaseIterable, Sendable {
    /// The TV.
    case one = 1
    /// The speakers behind the Audioflow.
    case two = 2
    public var defaultName: String { self == .one ? "TV Zone" : "Ceiling Zone" }
}

public struct ZoneState: Equatable, Sendable {
    public var isOn = false
    public var volume = 0
    public var isMuted = false
    public var source: AmpSource?
    public init(isOn: Bool = false, volume: Int = 0, isMuted: Bool = false, source: AmpSource? = nil) {
        self.isOn = isOn; self.volume = volume; self.isMuted = isMuted; self.source = source
    }
}

public struct AmpInput: Equatable, Identifiable, Sendable {
    public let source: AmpSource
    public let name: String
    public var id: String { source.rawValue }
    public init(source: AmpSource, name: String) { self.source = source; self.name = name }
}

public struct SpeakerZone: Equatable, Identifiable, Sendable {
    /// 1-4, matching outputs A-D.
    public let id: Int
    public let name: String
    public let isEnabled: Bool
    public var isOn: Bool
    public init(id: Int, name: String, isEnabled: Bool = true, isOn: Bool) {
        self.id = id; self.name = name; self.isEnabled = isEnabled; self.isOn = isOn
    }
    public var letter: String { String(UnicodeScalar(UInt8(64 + min(max(id, 1), 26)))) }
}

/// Shuffle and repeat, as the one number the WiiM uses for both.
public struct PlayMode: Equatable, Sendable {
    public enum Repeat: Equatable, Sendable { case off, all, one }
    public var shuffle: Bool
    public var repeats: Repeat
    public init(shuffle: Bool = false, repeats: Repeat = .off) { self.shuffle = shuffle; self.repeats = repeats }

    init?(code: Int) {
        switch code {
        case 0: self.init(repeats: .all)
        case 1: self.init(repeats: .one)
        case 2: self.init(shuffle: true, repeats: .all)
        case 3: self.init(shuffle: true)
        case 4: self.init()
        case 5: self.init(shuffle: true, repeats: .one)
        default: return nil
        }
    }
    var code: Int {
        switch (shuffle, repeats) {
        case (false, .all): 0
        case (false, .one): 1
        case (true, .all): 2
        case (true, .off): 3
        case (false, .off): 4
        case (true, .one): 5
        }
    }

    // Shuffle with repeat-one (5) is reported not to work when set, so neither button leads to it.
    public var togglingShuffle: PlayMode { PlayMode(shuffle: !shuffle, repeats: !shuffle && repeats == .one ? .all : repeats) }
    public var nextRepeat: PlayMode {
        switch repeats {
        case .off: PlayMode(shuffle: shuffle, repeats: .all)
        case .all: PlayMode(shuffle: shuffle, repeats: shuffle ? .off : .one)
        case .one: PlayMode(shuffle: shuffle, repeats: .off)
        }
    }
}

public struct NowPlaying: Equatable, Sendable {
    public enum Playback: Equatable, Sendable { case playing, paused, stopped, loading }
    public var playback: Playback
    public var title = ""
    public var artist = ""
    public var album = ""
    public var artwork: URL?
    /// Nil when the current source doesn't report one.
    public var mode: PlayMode?
    /// Seconds into the song when this was read, and its length. A length of 0 means it can't be moved, as with live radio.
    public var position: Double
    public var duration: Double
    public init(playback: Playback, title: String = "", artist: String = "", album: String = "", artwork: URL? = nil, mode: PlayMode? = nil,
                position: Double = 0, duration: Double = 0) {
        self.position = position; self.duration = duration
        self.mode = mode
        self.playback = playback; self.title = title; self.artist = artist; self.album = album; self.artwork = artwork
    }
}

public struct MusicPreset: Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let artwork: URL?
    public init(id: Int, name: String, artwork: URL? = nil) { self.id = id; self.name = name; self.artwork = artwork }
}

public enum StreamerCommand: Equatable, Sendable {
    case pause, resume, next, previous
    case preset(Int)
    case mode(PlayMode)
    /// Seconds from the start.
    case seek(Int)
}

public enum DeviceError: LocalizedError, Equatable {
    case badAddress, unreachable, noReply, badReply, refused(String), blocked(String)
    public var errorDescription: String? {
        switch self {
        case .badAddress: "No valid address set"
        case .unreachable: "Can't be reached on the network"
        case .noReply: "Didn't reply"
        case .badReply: "Sent a reply the app didn't understand"
        case .refused(let what): what
        case .blocked(let command): "Blocked an unexpected amp command: \(command)"
        }
    }
}

/// "192.168.1.20" or "192.168.1.20:8080".
public struct DeviceAddress: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public init?(_ text: String, defaultPort: UInt16) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, !first.isEmpty, parts.count <= 2,
              first.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        host = String(first)
        if parts.count == 2 {
            guard let value = UInt16(parts[1]), value > 0 else { return nil }
            port = value
        } else { port = defaultPort }
    }
}
