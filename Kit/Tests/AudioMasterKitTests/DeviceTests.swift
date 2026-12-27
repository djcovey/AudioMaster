import Foundation
import Network
import Testing
@testable import AudioMasterKit

/// A pretend Denon that records every command it receives.
final class FakeDenon: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "fake-denon")
    private let listener: NWListener
    private var log: [String] = []
    private var tvOn = false, tvVol = 55, tvMute = false, tvSource = "TV"
    private var on = false, vol = 40, mute = false, source = "SAT/CBL"
    var received: [String] { lock.withLock { log } }

    init() throws { listener = try NWListener(using: .tcp, on: .any) }

    func start() async -> DeviceAddress {
        listener.newConnectionHandler = { [self] c in c.start(queue: queue); read(c, "") }
        let (ready, sink) = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { sink.yield() } }
        listener.start(queue: queue)
        for await _ in ready { break }
        return DeviceAddress("127.0.0.1:\(listener.port!.rawValue)", defaultPort: 23)!
    }

    private func read(_ c: NWConnection, _ pending: String) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [self] data, _, end, error in
            var text = pending + String(decoding: data ?? Data(), as: UTF8.self)
            while let i = text.firstIndex(of: "\r") {
                let out = reply(String(text[..<i]))
                text = String(text[text.index(after: i)...])
                c.send(content: Data(out.utf8), completion: .contentProcessed { _ in })
            }
            if !end && error == nil { read(c, text) }
        }
    }

    private func reply(_ command: String) -> String {
        lock.withLock {
            log.append(command)
            switch command {
            case "ZM?": return "ZM\(tvOn ? "ON" : "OFF")\r"
            case "SI?": return "SI\(tvSource)\r"
            case "MV?": return "MVMAX 80\rMV\(tvVol)\rMVMAX 80\r"
            case "MU?": return "Z2MUON\rMU\(tvMute ? "ON" : "OFF")\r"
            case "ZMON": tvOn = true
            case "ZMOFF": tvOn = false
            case "MUON": tvMute = true
            case "MUOFF": tvMute = false
            // Zone 1 chatter is mixed in, as the real amp does.
            case "Z2?": return "MV55\rZ2\(on ? "ON" : "OFF")\rSITV\rZ2\(source)\rZ2\(vol)\rSVOFF\r"
            case "Z2MU?": return "Z2MU\(mute ? "ON" : "OFF")\r"
            case "Z2ON": on = true
            case "Z2OFF": on = false
            case "Z2MUON": mute = true
            case "Z2MUOFF": mute = false
            case "SSFUN ?": return "SSFUNSAT/CBL Lounge WiiM   \rSSFUNCD CD   \rSSFUN END\r"
            case "SSSOD ?": return "SSSODCD DEL\rSSSODTV USE\rSSSODGAME USE\rSSSODNET USE\rSSSODSAT/CBL USE\rSSSOD END\r"
            case _ where command.hasPrefix("MV"): tvVol = Int(command.dropFirst(2))!
            case _ where command.hasPrefix("SI"): tvSource = String(command.dropFirst(2))
            default:
                let v = String(command.dropFirst(2))
                if let n = Int(v), v.count == 2 { vol = n } else { source = v }
            }
            return command + "\r"
        }
    }
}

@Suite struct CommandSafety {
    static let every: [DenonCommand] = [.queryInputNames, .queryInputUse] + AmpZone.allCases.flatMap { z in
        [.power(z, true), .power(z, false), .mute(z, true), .mute(z, false), .queryPower(z), .queryVolume(z), .queryMute(z), .querySource(z)]
            + (-5...120).map { .volume(z, $0) }
            + AmpSource.allCases.filter { $0.isSelectable(in: z) }.map { .source(z, $0) }
    }

    @Test func everyCommandIsPermitted() {
        for c in Self.every { #expect(DenonAllowlist.permits(c.wire), "\(c.wire)") }
    }

    @Test func zone2ChangesOnlySendZone2Text() {
        for c in Self.every {
            switch c {
            case .power(.two, _), .volume(.two, _), .mute(.two, _), .source(.two, _): #expect(c.wire.hasPrefix("Z2"))
            case .power(.one, _), .volume(.one, _), .mute(.one, _), .source(.one, _): #expect(!c.wire.hasPrefix("Z2"))
            default: #expect(c.wire.hasSuffix("?"))
            }
        }
    }

    @Test(arguments: ["PWON", "PWSTANDBY", "MVUP", "MV99", "MVMAX 98", "SISOURCE", "MSSTEREO", "SSFUNTV X", "Z2ON\rPWSTANDBY",
                      "Z299", "Z2", "", "z2on", "Z3ON", "Z2ON ", "Z2NET", "Z2TV"])
    func otherCommandsNeverReachTheAmp(_ wire: String) async throws {
        #expect(!DenonAllowlist.permits(wire))
        let fake = try FakeDenon()
        let client = DenonClient(address: await fake.start())
        await #expect(throws: DeviceError.blocked(wire)) { try await client.sendWire(wire) }
        _ = try await client.status(.two)
        #expect(fake.received == ["Z2?", "Z2MU?"])
    }
}

@Suite struct DenonTests {
    @Test func zonesAreControlledSeparately() async throws {
        let fake = try FakeDenon()
        let client = DenonClient(address: await fake.start())
        let one = ZoneState(isOn: false, volume: 55, isMuted: false, source: .tv)
        #expect(try await client.status(.one) == one)
        #expect(try await client.status(.two) == ZoneState(isOn: false, volume: 40, isMuted: false, source: .cblSat))
        try await client.setPower(true, in: .two)
        try await client.setSource(.followZone1, in: .two)
        try await client.setVolume(33, in: .two)
        try await client.setMute(true, in: .two)
        let two = ZoneState(isOn: true, volume: 33, isMuted: true, source: .followZone1)
        #expect(try await client.status(.two) == two)
        #expect(try await client.status(.one) == one)

        try await client.setPower(true, in: .one)
        try await client.setSource(.cblSat, in: .one)
        try await client.setVolume(44, in: .one)
        #expect(try await client.status(.one) == ZoneState(isOn: true, volume: 44, isMuted: false, source: .cblSat))
        #expect(try await client.status(.two) == two)
        #expect(fake.received.allSatisfy(DenonAllowlist.permits))
    }

    @Test func readsInputNames() async throws {
        let fake = try FakeDenon()
        let client = DenonClient(address: await fake.start())
        #expect(try await client.inputs() == [
            AmpInput(source: .cblSat, name: "Lounge WiiM"),
            AmpInput(source: .followZone1, name: "Source (same as TV Zone)"),
            AmpInput(source: .tv, name: "TV Audio"),
            AmpInput(source: .game, name: "Game"),
            AmpInput(source: .network, name: "HEOS Music")])
    }

    @Test func reconnectsAfterClosing() async throws {
        let fake = try FakeDenon()
        let client = DenonClient(address: await fake.start())
        _ = try await client.status(.two)
        await client.close()
        #expect(try await client.status(.two).volume == 40)
    }

    @Test func simultaneousRequestsAllFinish() async throws {
        let fake = try FakeDenon()
        let client = DenonClient(address: await fake.start())
        async let a = client.status(.two)
        async let b = client.status(.two)
        async let c = client.inputs()
        #expect(try await a == b)
        #expect(try await c.count == 5)
    }

    @Test func unreachableAmpFailsQuickly() async {
        let client = DenonClient(address: DeviceAddress("127.0.0.1:1", defaultPort: 23)!, timeout: .milliseconds(500))
        await #expect(throws: DeviceError.unreachable) { try await client.status(.two) }
    }

    @Test func halfStepVolume() {
        #expect(DenonReply.volume("Z2405", .two) == 40)
        #expect(DenonReply.volume("Z2SAT/CBL", .two) == nil && DenonReply.volume("MVMAX 80", .one) == nil)
    }
}

@Suite struct ParsingTests {
    @Test func audioflowZones() throws {
        let json = #"{"zones":[{"id":0,"name":"Living room","enabled":1,"state":"on"},{"id":"1","name":"Alfresco","enabled":0,"state":"off"}]}"#
        let z = try AudioflowClient.parse(Data(json.utf8))
        #expect(z == [SpeakerZone(id: 1, name: "Living room", isOn: true), SpeakerZone(id: 2, name: "Alfresco", isEnabled: false, isOn: false)])
        #expect(z.map(\.letter) == ["A", "B"])
        #expect(AudioflowClient.payload([1, 4]) == "1 0 0 1")
    }

    @Test func wiimStatus() throws {
        let status = Data(#"{"status":"pause","Title":"4E756D62","Artist":"4C696E6B696E205061726B","Album":""}"#.utf8)
        #expect(try WiiMClient.parse(status: status, meta: nil) == NowPlaying(playback: .paused, title: "Numb", artist: "Linkin Park"))
        let meta = Data(#"{"metaData":{"title":"Faint","artist":"unknow","album":"Meteora","albumArtURI":"un_known"}}"#.utf8)
        #expect(try WiiMClient.parse(status: status, meta: meta)
            == NowPlaying(playback: .paused, title: "Faint", artist: "Linkin Park", album: "Meteora"))
    }

    @Test func wiimPresets() throws {
        #expect(try WiiMClient.parsePresets(Data(#"{"preset_num":0,"preset_list":[]}"#.utf8)).isEmpty)
        let p = try WiiMClient.parsePresets(Data(#"{"preset_list":[{"number":2,"name":"Jazz"},{"number":"3","name":""}]}"#.utf8))
        #expect(p == [MusicPreset(id: 2, name: "Jazz"), MusicPreset(id: 3, name: "Preset 3")])
        #expect(WiiMClient.wire(.preset(2)) == "MCUKeyShortClick:2")
    }

    @Test func addresses() {
        #expect(DeviceAddress(" 10.0.0.2 ", defaultPort: 80)?.port == 80)
        #expect(DeviceAddress("10.0.0.2:99", defaultPort: 80)?.port == 99)
        for bad in ["", "a b", "x/y", "1.2.3.4:", "1.2.3.4:99999"] { #expect(DeviceAddress(bad, defaultPort: 80) == nil) }
        #expect(LocalTrust.isLocal("192.168.3.4") && LocalTrust.isLocal("172.20.1.1"))
        #expect(!LocalTrust.isLocal("8.8.8.8") && !LocalTrust.isLocal("10.evil.example.com") && !LocalTrust.isLocal("172.32.0.1"))
    }
}
