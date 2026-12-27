import Foundation
import Testing
@testable import AudioMasterKit

/// Operates the REAL Zone 2, speakers and WiiM at volume 20, then restores them. This makes sound in every room.
/// Run with: AUDIOMASTER_LIVE_CONTROL="denon,audioflow,wiim addresses" swift test --filter LiveControl
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AUDIOMASTER_LIVE_CONTROL"] != nil))
struct LiveControlTests {
    private func step(_ name: String, _ work: () async throws -> Bool) async {
        do {
            let ok = try await work()
            print("LIVE", ok ? "ok  " : "FAIL", name)
            #expect(ok, "\(name)")
        } catch {
            print("LIVE FAIL", name, error.localizedDescription)
            Issue.record("\(name): \(error.localizedDescription)")
        }
    }

    @Test func controlAndRestore() async throws {
        let hosts = ProcessInfo.processInfo.environment["AUDIOMASTER_LIVE_CONTROL"]!.split(separator: ",").map(String.init)
        try #require(hosts.count == 3)
        let amp = DenonClient(address: try #require(DeviceAddress(hosts[0], defaultPort: 23)))
        let speakers = AudioflowClient(address: try #require(DeviceAddress(hosts[1], defaultPort: 80)))
        let wiim = WiiMClient(address: try #require(DeviceAddress(hosts[2], defaultPort: 443)))
        let pause = Duration.seconds(2)

        // Everything must be readable before anything is changed.
        let ampBefore = try await amp.status(.two)
        let on = Set(try await speakers.zones().filter(\.isOn).map(\.id))
        let musicBefore = try await wiim.nowPlaying()
        print("LIVE before:", ampBefore, on.sorted(), musicBefore.playback)

        if musicBefore.playback == .playing { await step("pause first") { try await wiim.send(.pause); return true } }
        await step("Zone 2 on") { try await amp.setPower(true, in: .two); return try await amp.status(.two).isOn }
        await step("volume 20") {
            try await amp.setVolume(20, in: .two)
            try await Task.sleep(for: .milliseconds(500))
            return try await amp.status(.two).volume == 20
        }
        // Never play anything unless the volume is confirmed low.
        if let now = try? await amp.status(.two), now.isOn, now.volume == 20 {
            await step("source CBL/SAT") { try await amp.setSource(.cblSat, in: .two); return true }
            await step("all speakers off") { try await speakers.setAll(on: []).allSatisfy { !$0.isOn } }
            await step("WiiM play") {
                try await wiim.send(.resume)
                try await Task.sleep(for: pause)
                return try await wiim.nowPlaying().playback == .playing
            }
            for id in 1...4 {
                await step("speaker \(id) on, alone") {
                    let z = try await speakers.setZone(id, on: true)
                    try await Task.sleep(for: pause)
                    return z.filter(\.isOn).map(\.id) == [id]
                }
                await step("speaker \(id) off") { try await speakers.setZone(id, on: false).allSatisfy { !$0.isOn } }
            }
            await step("WiiM pause") {
                try await wiim.send(.pause)
                try await Task.sleep(for: pause)
                return try await wiim.nowPlaying().playback == .paused
            }
            for source in [AmpSource.aux1, .cblSat] {
                await step("source \(source.rawValue)") { try await amp.setSource(source, in: .two); return true }
            }
        }

        // Put everything back.
        await step("restore speakers") { Set(try await speakers.setAll(on: on).filter(\.isOn).map(\.id)) == on }
        if let source = ampBefore.source { await step("restore source") { try await amp.setSource(source, in: .two); return true } }
        await step("restore volume") {
            try await amp.setVolume(ampBefore.volume, in: .two)
            try await Task.sleep(for: .milliseconds(500))
            return try await amp.status(.two).volume == ampBefore.volume
        }
        if !ampBefore.isOn { await step("Zone 2 off") { try await amp.setPower(false, in: .two); return true } }
        if ampBefore.isOn, musicBefore.playback == .playing { await step("resume music") { try await wiim.send(.resume); return true } }
        let ampAfter = try await amp.status(.two)
        print("LIVE after:", ampAfter, try await wiim.nowPlaying().playback)
        #expect(ampAfter == ampBefore)
        await amp.close()
    }
}
