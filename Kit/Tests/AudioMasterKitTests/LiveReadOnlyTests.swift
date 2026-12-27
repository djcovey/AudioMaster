import Foundation
import Testing
@testable import AudioMasterKit

/// Finds and reads the real devices without changing anything. Run with: AUDIOMASTER_LIVE=1 swift test --filter Live
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AUDIOMASTER_LIVE"] == "1"))
struct LiveReadOnlyTests {
    @Test func findAndRead() async throws {
        let start = Date.now
        let found = await DeviceFinder.find()
        print("LIVE found in \(Date.now.timeIntervalSince(start))s:", found)
        let denon = DenonClient(address: try #require(DeviceAddress(found.denon ?? "", defaultPort: 23)))
        print("LIVE zone 1", try await denon.status(.one), "zone 2", try await denon.status(.two))
        print("LIVE", try await denon.inputs().map(\.name))
        await denon.close()
        print("LIVE", try await AudioflowClient(address: try #require(DeviceAddress(found.audioflow ?? "", defaultPort: 80))).zones())
        let wiim = WiiMClient(address: try #require(DeviceAddress(found.wiim ?? "", defaultPort: 443)))
        print("LIVE", try await wiim.nowPlaying(), try await wiim.presets())
    }

    @Test func makesAOneSongPlaylist() async throws {
        let list = try await YouTubeFinder(key: "").playlist(for: Song(id: "5qZQEq_C3vc", title: "Numb", artist: "Linkin Park"))
        print("LIVE zone-less playlist", list.prefix(6))
        #expect(list.hasPrefix("TL"))
    }

    @Test func badKeyIsExplained() async throws {
        await #expect(throws: DeviceError.refused("Google didn't accept the search key. Check it in Settings.")) {
            try await YouTubeFinder(key: "not-a-key").search("numb")
        }
    }
}
