import Foundation
import Testing
@testable import AudioMasterKit

private func bytes(_ hex: String) -> Data {
    Data(stride(from: 0, to: hex.count, by: 2).map { i in
        let start = hex.index(hex.startIndex, offsetBy: i)
        return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
    })
}

struct SubwooferMessageTests {
    // Replies recorded from an SB-2000 Pro.
    let settings = "aaf200470000000000040000000000340000006400140014000000200378000a007602140018000a0076020a0014000000f40100000a000000fa00780060ff00000000c800b95e"
    let standby = "aaf2001700c40000200400000004000200140000008f3d"
    let name = "aaf2002300c40000200900000000000800" + "4d55534943000000000000000000000068b7"

    @Test func readsRecordedReplies() throws {
        var reader = SubwooferReader()
        // The second reply starts in the last packet of the first.
        let all = Array(bytes(settings) + bytes(standby) + bytes(name))
        var replies: [SubwooferReply] = []
        for start in stride(from: 0, to: all.count, by: 20) { replies += reader.read(Data(all[start..<min(start + 20, all.count)])) }
        #expect(replies.map(\.area) == [4, 4, 9])
        let current = try #require(SubwooferSettings(replies[0].bytes))
        #expect(current.volume == -16)
        #expect(current.isUsable)
        #expect(replies[1] == SubwooferReply(area: 4, offset: 4, bytes: [20, 0]))
        #expect(replies[2].bytes == Array("MUSIC".utf8) + [0, 0, 0])
    }

    @Test func skipsDamagedReplies() {
        var reader = SubwooferReader()
        var damaged = bytes(settings)
        damaged[30] ^= 1
        #expect(reader.read(damaged + bytes(standby)).map(\.offset) == [4])
        #expect(reader.read(Data([1, 2, 3])).isEmpty)
        #expect(reader.read(bytes(standby)).count == 1)
    }

    @Test func buildsMessages() {
        #expect(SubwooferMessage.checksum(Array("123456789".utf8)) == 0x31C3)
        #expect(SubwooferMessage.read(4, size: 52).dropLast(2) == bytes("aaf11f0f00040000000000" + "3400"))
        #expect(SubwooferMessage.volume(-16).dropLast(2) == bytes("aaf01f1100040000002c00020060ff"))
        #expect(SubwooferMessage.volume(5).dropLast(2) == bytes("aaf01f1100040000002c0002000000"))
        #expect(SubwooferMessage.load(1).dropLast(2) == bytes("aa07040f00180000000100" + "0000"))
        #expect(SubwooferMessage.load(4)[5] == 0x1B)
        #expect(SubwooferMessage.save(1).dropLast(2) == bytes("aa07040f001c0000000100" + "0000"))
        #expect(SubwooferMessage.save(3)[5] == 0x1E)
    }

    @Test func blankMemoryIsNotUsable() {
        #expect(SubwooferSettings(Array(repeating: 0xFF, count: 52))?.isUsable == false)
        #expect(SubwooferSettings([1, 2]) == nil)
    }
}

@MainActor
struct SubwooferTests {
    let link = PretendSubwoofer()
    let defaults = UserDefaults(suiteName: "sub-\(UUID().uuidString)")!
    private func make(_ link: PretendSubwoofer? = nil) -> Subwoofer {
        Subwoofer(link: link ?? self.link, defaults: defaults, replyLimit: .milliseconds(300), settle: .milliseconds(20))
    }
    private func until(_ what: Comment, _ check: () -> Bool) async {
        for _ in 0..<500 where !check() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(check(), what)
    }

    @Test func readsWithoutChangingAnything() async {
        let sub = make()
        #expect(sub.volume == nil)
        sub.open()
        await until("connected") { sub.health == .ok }
        #expect(sub.volume == -16)
        #expect(sub.presets.map(\.name) == ["MOVIE", "MUSIC", "CUSTOM", "Default"])
        #expect(sub.presets.map(\.isUsable) == [true, true, true, true])
        #expect(sub.activePreset == 2, "Its sound matches, though the volume was changed since")
        #expect(!sub.hasUnsavedSettings)
        await sub.refresh()
        #expect(link.changes.isEmpty)
        sub.close()
        #expect(!link.isOpen)
        #expect(sub.volume == nil && sub.presets.isEmpty, "No old values")
    }

    @Test func volumeStaysWithinLimits() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        sub.setVolume(0)
        #expect(sub.volume == -10)
        await until("set") { link.memory[4]![22] == -100 }
        sub.setVolume(-99)
        await until("quietest") { link.memory[4]![22] == -600 }
        sub.maximum = -20
        sub.setVolume(-5)
        await until("lower limit") { link.memory[4]![22] == -200 }
        #expect(sub.volume == -20)
        #expect(sub.message == nil)
        #expect(make().maximum == -20, "Remembered")
    }

    @Test func draggingSendsTheLatest() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        for v in -40 ... -21 { sub.setVolume(v) }
        #expect(sub.volume == -21)
        await until("last one") { link.memory[4]![22] == -210 }
        #expect(link.changes.count <= 2)
    }

    @Test func loadsPresets() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        await sub.load(3)
        #expect(sub.message == nil)
        #expect(sub.activePreset == 3, "Movie is identical, but this was the one chosen")
        #expect(sub.volume == -10, "A preset has its own volume")
        await sub.load(1)
        #expect(sub.activePreset == 1)
        await sub.load(SubwooferPreset.factory)
        #expect(sub.activePreset == nil || sub.activePreset == 4)
        #expect(sub.volume == -20)
        #expect(link.changes == ["load 3", "load 1", "load 4"])
        #expect(sub.loading == nil)
    }

    @Test func loudPresetIsBroughtDown() async {
        link.memory[5] = PretendSubwoofer.values(volume: -2)
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        await sub.load(1)
        #expect(sub.volume == -10)
        #expect(link.changes == ["load 1", "volume -10"])
        #expect(sub.activePreset == 1)
        #expect(sub.message == nil)
    }

    @Test func savesOnlyTheVolume() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        let before = link.memory
        #expect(sub.savedVolume(2) == -10)
        await sub.saveVolume(to: 2)
        #expect(sub.message == nil)
        #expect(link.changes == ["save 2"])
        #expect(sub.savedVolume(2) == -16)
        var expected = before
        expected[6]![22] = -160
        #expect(link.memory == expected, "Only Music's volume changed")
        #expect(sub.activePreset == 2)
        // A volume change still being sent is included.
        sub.setVolume(-22)
        await sub.saveVolume(to: 2)
        #expect(sub.savedVolume(2) == -22)
        #expect(sub.loading == nil)
    }

    @Test func refusesToSaveOverADifferentSound() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        await sub.saveVolume(to: 1)
        #expect(sub.message == SubwooferError.otherSound("MOVIE").localizedDescription)
        await sub.saveVolume(to: SubwooferPreset.factory)
        // Changed elsewhere since the app last looked.
        link.memory[6]![5] = 900
        await sub.saveVolume(to: 2)
        #expect(sub.message == SubwooferError.otherSound("MUSIC").localizedDescription)
        #expect(!link.changes.contains { $0.hasPrefix("save") })
    }

    @Test func saysWhenASaveIsIgnored() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        link.ignoresChanges = true
        await sub.saveVolume(to: 2)
        #expect(sub.message == SubwooferError.notSaved.localizedDescription)
        #expect(sub.savedVolume(2) == -10)
    }

    @Test func neverLoadsAnEmptyPreset() async {
        let link = PretendSubwoofer(emptyPreset: 1)
        let sub = make(link)
        sub.open()
        await until("connected") { sub.health == .ok }
        #expect(sub.presets.map(\.isUsable) == [false, true, true, true])
        await sub.load(1)
        #expect(sub.message == SubwooferError.emptyPreset.localizedDescription)
        // It's checked again each time, in case it changed since the last look.
        link.memory[7] = PretendSubwoofer.blank
        await sub.load(3)
        #expect(sub.message == SubwooferError.emptyPreset.localizedDescription)
        #expect(link.changes.isEmpty)
        #expect(sub.volume == -16)
    }

    @Test func noticesUnsavedSettingsAndIdenticalPresets() async {
        link.memory[4]![5] = 900
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        #expect(sub.hasUnsavedSettings)
        #expect(sub.activePreset == nil)
        link.memory[4] = PretendSubwoofer.values(volume: -30)
        await sub.refresh()
        #expect(!sub.hasUnsavedSettings)
        #expect(sub.activePreset == nil, "Movie and Custom both match")
    }

    @Test func saysWhenAChangeIsIgnored() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        link.ignoresChanges = true
        sub.setVolume(-30)
        await until("message") { sub.message != nil }
        await until("back to the real volume") { sub.volume == -16 }
        await sub.load(1)
        #expect(sub.message == SubwooferError.ignored("preset").localizedDescription)
        #expect(sub.activePreset == 2)
    }

    @Test func followsTheSubsOwnPanel() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        link.turnKnob(to: -25)
        await until("followed") { sub.volume == -25 }
    }

    @Test func recoversFromSleep() async {
        let sub = make()
        sub.open()
        await until("connected") { sub.health == .ok }
        link.fallAsleep()
        await until("lost") { if case .problem = sub.health { true } else { false } }
        #expect(sub.volume == nil)
        sub.setVolume(-20)
        await sub.load(1)
        #expect(link.changes.isEmpty)
        link.isAwake = true
        await until("back") { sub.health == .ok }
        #expect(sub.volume == -16)
        #expect(link.opened == 2)
    }

    @Test func saysWhenItDoesNotReplyOrIsMissing() async {
        link.isSilent = true
        let sub = make()
        sub.open()
        await until("silent") { sub.health == .problem(SubwooferError.noReply.localizedDescription) }
        sub.close()
        link.isSilent = false
        link.isAwake = false
        sub.open()
        await until("missing") { sub.health == .problem(SubwooferError.notFound.localizedDescription) }
        sub.close()
        #expect(sub.health == .unknown)
    }

    @Test func closingAndReopeningQuicklyWorks() async {
        let sub = make()
        for _ in 0..<5 {
            sub.open()
            try? await Task.sleep(for: .milliseconds(15))
            sub.close()
        }
        #expect(!link.isOpen)
        sub.open()
        await until("connected") { sub.health == .ok }
        #expect(link.isOpen)
        #expect(sub.volume == -16)
    }
}
