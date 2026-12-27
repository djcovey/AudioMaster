import Foundation

/// Amp inputs, by the name the Denon uses on the wire.
public enum AmpSource: String, Codable, CaseIterable, Sendable {
    case cblSat = "SAT/CBL"
    /// Plays whatever Zone 1 is playing.
    case followZone1 = "SOURCE"
    case tv = "TV", bluray = "BD", dvd = "DVD", game = "GAME", mediaPlayer = "MPLAY"
    case aux1 = "AUX1", cd = "CD", eightK = "8K", phono = "PHONO", tuner = "TUNER"
    case network = "NET", bluetooth = "BT"

    public func isSelectable(in zone: AmpZone) -> Bool {
        switch zone {
        case .one: self != .followZone1
        // HEOS (NET): on the AVR-X2700H, Zone 1 turned on and changed input after Zone 2 was switched to NET and
        // then SOURCE. TV Audio: the amp ignores it for Zone 2.
        case .two: self != .network && self != .tv
        }
    }

    public var defaultName: String {
        switch self {
        case .cblSat: "CBL/SAT"
        case .followZone1: "Source (same as TV Zone)"
        case .tv: "TV Audio"
        case .bluray: "Blu-ray"
        case .game: "Game"
        case .mediaPlayer: "Media Player"
        case .aux1: "AUX"
        case .phono: "Phono"
        case .tuner: "Tuner"
        case .network: "HEOS Music"
        case .bluetooth: "Bluetooth"
        case .dvd, .cd, .eightK: rawValue
        }
    }
}

/// Every command the app is able to send to the Denon. There is deliberately no case for
/// whole-amp power (PW), because it would switch both zones at once.
public enum DenonCommand: Equatable, Sendable {
    case power(AmpZone, Bool), volume(AmpZone, Int), mute(AmpZone, Bool), source(AmpZone, AmpSource)
    case queryPower(AmpZone), queryVolume(AmpZone), queryMute(AmpZone), querySource(AmpZone)
    case queryInputNames, queryInputUse

    public var wire: String {
        switch self {
        case .power(let z, let on): (z == .one ? "ZM" : "Z2") + (on ? "ON" : "OFF")
        case .volume(let z, let v): (z == .one ? "MV" : "Z2") + String(format: "%02d", min(max(v, 0), 98))
        case .mute(let z, let on): (z == .one ? "MU" : "Z2MU") + (on ? "ON" : "OFF")
        case .source(let z, let s): (z == .one ? "SI" : "Z2") + s.rawValue
        case .queryPower(let z): z == .one ? "ZM?" : "Z2?"
        case .queryVolume(let z): z == .one ? "MV?" : "Z2?"
        case .querySource(let z): z == .one ? "SI?" : "Z2?"
        case .queryMute(let z): z == .one ? "MU?" : "Z2MU?"
        case .queryInputNames: "SSFUN ?"
        case .queryInputUse: "SSSOD ?"
        }
    }
}

/// Second line of defence: the connection checks the final text here before any byte is sent.
public enum DenonAllowlist {
    private static let exact: Set<String> = {
        var all: Set<String> = ["SSFUN ?", "SSSOD ?", "ZM?", "MV?", "SI?", "MU?", "Z2?", "Z2MU?",
                                "ZMON", "ZMOFF", "MUON", "MUOFF", "Z2ON", "Z2OFF", "Z2MUON", "Z2MUOFF"]
        for source in AmpSource.allCases {
            if source.isSelectable(in: .one) { all.insert("SI" + source.rawValue) }
            if source.isSelectable(in: .two) { all.insert("Z2" + source.rawValue) }
        }
        for v in 0...98 {
            all.insert(String(format: "MV%02d", v))
            all.insert(String(format: "Z2%02d", v))
        }
        return all
    }()
    public static func permits(_ wire: String) -> Bool { exact.contains(wire) }
}

enum DenonReply {
    /// Updates one zone from a line of amp chatter. Lines about the other zone are ignored.
    static func apply(_ line: String, to state: inout ZoneState, zone: AmpZone) {
        if let v = volume(line, zone) { state.volume = v; return }
        switch (zone, line) {
        case (.one, "ZMON"), (.two, "Z2ON"): state.isOn = true
        case (.one, "ZMOFF"), (.two, "Z2OFF"): state.isOn = false
        case (.one, "MUON"), (.two, "Z2MUON"): state.isMuted = true
        case (.one, "MUOFF"), (.two, "Z2MUOFF"): state.isMuted = false
        default:
            if line.hasPrefix(zone == .one ? "SI" : "Z2"), let s = AmpSource(rawValue: String(line.dropFirst(2))) {
                state.source = s
            }
        }
    }

    /// "Z240" is 40; half steps arrive as three digits, so "MV405" is 40.5. "MVMAX 80" is not a volume.
    static func volume(_ line: String, _ zone: AmpZone) -> Int? {
        guard line.hasPrefix(zone == .one ? "MV" : "Z2") else { return nil }
        let digits = line.dropFirst(2)
        guard (2...3).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits.prefix(2))
    }

    /// Inputs marked in use on the amp, with the names set there, plus "Source".
    static func inputs(names: [String], use: [String]) -> [AmpInput] {
        var custom: [AmpSource: String] = [:]
        for line in names where line.hasPrefix("SSFUN") {
            let parts = line.dropFirst(5).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let s = AmpSource(rawValue: String(parts[0])) {
                custom[s] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        var active: Set<AmpSource> = [.cblSat, .followZone1]
        for line in use where line.hasPrefix("SSSOD") {
            let parts = line.dropFirst(5).split(separator: " ")
            if parts.count == 2, parts[1] == "USE", let s = AmpSource(rawValue: String(parts[0])) { active.insert(s) }
        }
        return AmpSource.allCases.filter(active.contains).map { AmpInput(source: $0, name: custom[$0] ?? $0.defaultName) }
    }
}
