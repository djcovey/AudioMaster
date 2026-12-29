import Foundation
import Testing
@testable import AudioMasterKit

actor Log { var items: [String] = []; func add(_ s: String) { items.append(s) } }

actor MemoryAmp: Amplifier {
    let log: Log; var state: [AmpZone: ZoneState]; let broken: Bool
    init(_ log: Log, _ state: [AmpZone: ZoneState], broken: Bool) { self.log = log; self.state = state; self.broken = broken }
    func check() throws { if broken { throw DeviceError.unreachable } }
    func status(_ z: AmpZone) throws -> ZoneState { try check(); return state[z]! }
    func inputs() throws -> [AmpInput] { try check(); return AmpSource.allCases.map { AmpInput(source: $0, name: $0.defaultName) } }
    func setPower(_ on: Bool, in z: AmpZone) async throws { try check(); await log.add("\(z) power \(on)"); state[z]!.isOn = on }
    func setVolume(_ v: Int, in z: AmpZone) async throws { try check(); await log.add("\(z) vol \(v)"); state[z]!.volume = v }
    func setMute(_ on: Bool, in z: AmpZone) async throws { try check(); await log.add("\(z) mute \(on)"); state[z]!.isMuted = on }
    func setSource(_ s: AmpSource, in z: AmpZone) async throws { try check(); await log.add("\(z) source \(s.rawValue)"); state[z]!.source = s }
}
actor MemorySwitch: SpeakerSwitch {
    let log: Log; var on: Set<Int>; let broken: Bool
    init(_ log: Log, _ on: Set<Int>, broken: Bool) { self.log = log; self.on = on; self.broken = broken }
    func zones() throws -> [SpeakerZone] {
        if broken { throw DeviceError.unreachable }
        return (1...4).map { SpeakerZone(id: $0, name: "Z\($0)", isOn: on.contains($0)) }
    }
    func setZone(_ id: Int, on value: Bool) async throws -> [SpeakerZone] {
        if broken { throw DeviceError.unreachable }
        await log.add("speaker \(id) \(value)")
        if value { on.insert(id) } else { on.remove(id) }
        return try zones()
    }
    func setAll(on ids: Set<Int>) async throws -> [SpeakerZone] {
        if broken { throw DeviceError.unreachable }
        await log.add("speakers \(ids.sorted())"); on = ids; return try zones()
    }
}
struct MemoryFinder: SongFinder {
    var found = ["a", "b", "c", "d"]
    var failure: DeviceError?
    func search(_ words: String) throws -> [Song] {
        if let failure { throw failure }
        return found.map { Song(id: $0, title: "Song \($0)", artist: "X") }
    }
    func playlist(for song: Song) -> String { "TL" + song.id }
}

actor MemoryStreamer: Streamer {
    /// Songs this pretend WiiM can play.
    var playable: Set<String> = ["TLa", "TLb", "TLc", "TLd"]
    var list = ""
    func allow(_ lists: Set<String>) { playable = lists }
    func play(playlist: String, name: String) async {
        await log.add("list \(playlist)"); list = playlist
        playback = playable.contains(playlist) || playlist.hasPrefix("RDAMVM") ? .playing : .stopped
    }
    func queueContains(_ song: Song) -> Bool { list == "TL" + song.id }
    var position = 30.0
    let log: Log; var playback: NowPlaying.Playback; var mode: PlayMode? = PlayMode(); var ignoresMode = false
    func ignoreMode() { ignoresMode = true }
    init(_ log: Log, _ p: NowPlaying.Playback) { self.log = log; playback = p }
    func nowPlaying() -> NowPlaying { NowPlaying(playback: playback, mode: mode, position: position, duration: 200) }
    func presets() -> [MusicPreset] { [] }
    func send(_ c: StreamerCommand) async { await log.add("music \(c)"); 
        if case .seek(let s) = c { position = Double(s); return }
        if case .mode(let m) = c { if !ignoresMode { mode = m } } else { playback = c == .pause ? .paused : .playing }
    }
}

@MainActor @Suite struct ModelTests {
    let log = Log()
    func make(amp: ZoneState = .init(volume: 40, source: .aux1), tv: ZoneState = .init(volume: 48, source: .tv), on: Set<Int> = [1, 3], playing: NowPlaying.Playback = .paused,
              ampBroken: Bool = false, switchBroken: Bool = false) -> AudioModel {
        AudioModel(amplifier: MemoryAmp(log, [.one: tv, .two: amp], broken: ampBroken), speakers: MemorySwitch(log, on, broken: switchBroken),
                   streamer: MemoryStreamer(log, playing), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func detailsOrderIsRemembered() {
        let d = UserDefaults(suiteName: "order-\(UUID().uuidString)")!
        let m = AudioModel(defaults: d)
        #expect(m.detailsOrder == [.subwoofer, .zone1, .zone2, .speakers])
        m.detailsOrder = [.zone2, .speakers, .subwoofer, .zone1]
        #expect(AudioModel(defaults: d).detailsOrder == [.zone2, .speakers, .subwoofer, .zone1])
        // Missing, repeated and unknown cards.
        d.set(["speakers", "bogus", "speakers"], forKey: "detailsOrder")
        #expect(AudioModel(defaults: d).detailsOrder == [.speakers, .subwoofer, .zone1, .zone2])
    }

    @Test func emptySavedAddressesUseTheStaticOnes() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        for k in DeviceKind.allCases { d.set("", forKey: "address.\(k.rawValue)") }
        d.set("192.168.3.200", forKey: "address.wiim")
        #expect(AudioModel(defaults: d).addresses
            == [.denon: "192.168.3.154", .audioflow: "192.168.3.149", .wiim: "192.168.3.200"])
    }

    @Test func eachZoneSwitchesOnItsOwn() async {
        let m = make(amp: .init(volume: 40, source: .aux1), playing: .playing)
        await m.refresh()
        await m.setPower(true, in: .two)
        #expect(m.amp[.two]?.isOn == true && m.amp[.one]?.isOn == false)
        await m.setPower(false, in: .two)
        #expect(m.amp[.two] == ZoneState(isOn: false, volume: 40, source: .aux1))
        #expect(await log.items == ["two power true", "two power false"])
        #expect(m.music?.playback == .playing && m.message == nil && !m.isBusy)
    }

    @Test func playTurnsZone2OnOnlyWhenItIsOff() async {
        let m = make(amp: .init(volume: 85, source: .cblSat))
        await m.music(.resume)
        #expect(await log.items.filter { $0 != "music resume" } == ["speakers [1]", "two power true", "two vol 60"])
        #expect(m.amp[.two]?.isOn == true && m.amp[.one]?.isOn == false && m.music?.playback == .playing)
        for c in [StreamerCommand.pause, .next, .previous, .seek(5)] { await m.music(c) }
        #expect(await log.items.filter { $0.hasPrefix("two") }.count == 2)

        // Already on and louder than the maximum, set from the amp's own remote: left alone.
        let other = Log()
        let n = AudioModel(amplifier: MemoryAmp(other, [.one: .init(), .two: .init(isOn: true, volume: 75)], broken: false),
                           speakers: MemorySwitch(other, [2], broken: false), streamer: MemoryStreamer(other, .paused), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await n.music(.resume)
        #expect(await other.items == ["music resume"])
    }

    @Test func playSetsZone2ToTheWiiMAfterLoweringIt() async {
        for old in [AmpSource.game, .followZone1] {
            let log = Log()
            let m = AudioModel(amplifier: MemoryAmp(log, [.one: .init(isOn: true, volume: 50, source: .tv), .two: .init(volume: 85, source: old)], broken: false),
                               speakers: MemorySwitch(log, [], broken: false), streamer: MemoryStreamer(log, .paused), defaults: UserDefaults(suiteName: UUID().uuidString)!)
            await m.music(.resume)
            #expect(await log.items.filter { $0 != "music resume" } == ["speakers [1]", "two power true", "two vol 60", "two source SAT/CBL"])
            #expect(m.playsWiiM(.two) && !m.playsWiiM(.one) && m.message == nil)
        }
    }

    @Test func playLeavesZone2AloneWhenItIsOnOrZone1HasTheMusic() async {
        // On with something else.
        let m = make(amp: .init(isOn: true, volume: 40, source: .game))
        await m.music(.resume)
        await m.refresh()
        #expect(m.amp[.two] == ZoneState(isOn: true, volume: 40, source: .game))
        // Off, but the TV Zone is already playing the WiiM.
        let n = make(amp: .init(volume: 40, source: .game), tv: .init(isOn: true, volume: 48, source: .cblSat))
        await n.music(.resume)
        await n.refresh()
        #expect(n.amp[.two]?.isOn == false)
        #expect(await log.items == ["music resume", "music resume"])
        // Set to the WiiM but switched off, so it can't be heard there.
        let o = make(tv: .init(isOn: false, volume: 48, source: .cblSat))
        await o.music(.resume)
        #expect(o.playsWiiM(.two) && o.amp[.one]?.isOn == false)
    }

    @Test func switchingAZoneOnByHandKeepsItsSource() async {
        let m = make()
        await m.setPower(true, in: .two)
        #expect(await log.items == ["two power true"])
    }

    @Test func otherControlsNeverTurnZone2On() async {
        let m = make(playing: .playing)
        for c in [StreamerCommand.pause, .next, .previous, .seek(5), .mode(PlayMode(shuffle: true))] { await m.music(c) }
        #expect(await log.items.allSatisfy { $0.hasPrefix("music") })
        await m.music(.preset(1))
        #expect(await log.items.contains("two power true"))
    }

    @Test func musicStillPlaysWhenTheAmpFails() async {
        let m = make(ampBroken: true)
        await m.music(.resume)
        #expect(await log.items == ["music resume"])
        #expect(m.music?.playback == .playing && m.message == "Denon: Can't be reached on the network" && !m.isBusy)
    }

    @Test func playDuringAnotherPowerChangeStillTurnsZone2On() async {
        let m = make()
        async let tv: Void = m.setPower(true, in: .one)
        async let play: Void = m.music(.resume)
        _ = await (tv, play)
        #expect(m.amp[.one]?.isOn == true && m.amp[.two]?.isOn == true && !m.isBusy)
    }

    @Test func shuffleAndRepeat() async {
        let m = make(playing: .playing)
        await m.refresh()
        await m.setPlayMode(m.music!.mode!.togglingShuffle)
        #expect(m.music?.mode == PlayMode(shuffle: true) && m.music?.playback == .playing && m.message == nil)
    }

    @Test func ignoredShuffleIsExplained() async {
        let s = MemoryStreamer(log, .playing)
        await s.ignoreMode()
        let m = AudioModel(amplifier: MemoryAmp(log, [.one: .init(), .two: .init()], broken: false),
                           speakers: MemorySwitch(log, [], broken: false), streamer: s, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await m.refresh()
        await m.setPlayMode(PlayMode(shuffle: true))
        #expect(m.music?.mode == PlayMode() && m.message?.contains("didn't accept") == true && m.health[.wiim] == .ok)
    }

    @Test func speakerButtonOrderKeepsOutputs() async {
        let m = make(on: [3])
        await m.refresh()
        #expect(m.speakerButtons.map(\.id) == [1, 2, 4, 3])
        #expect(m.speakerButtons.last?.name == "Z3" && m.speakerButtons.last?.isOn == true)
        #expect(m.zones.map(\.id) == [1, 2, 3, 4])
    }

    @Test func seekingAndPosition() async throws {
        let m = make(playing: .playing)
        await m.refresh()
        #expect(abs(m.songPosition(at: m.musicReadAt.addingTimeInterval(5)) - 35) < 0.01)
        #expect(m.songPosition(at: m.musicReadAt.addingTimeInterval(999)) == 200)
        m.seek(to: 90.7)
        #expect(m.music?.position == 90.7)
        try await Task.sleep(for: .milliseconds(700))
        #expect(await log.items == ["music seek(90)"] && m.music?.position == 90 && m.music?.playback == .playing)
        m.seek(to: 200)
        try await Task.sleep(for: .milliseconds(700))
        #expect(await log.items.last == "music seek(199)")
        await m.music(.pause)
        #expect(m.songPosition(at: m.musicReadAt.addingTimeInterval(5)) == 199)

        let s = Data(#"{"status":"play","curpos":"49504","totlen":"186496"}"#.utf8)
        let n = try WiiMClient.parse(status: s, meta: nil)
        #expect(n.position == 49.504 && n.duration == 186.496)
        #expect(WiiMClient.wire(.seek(90)) == "setPlayerCmd:seek:90")
    }

    @Test func playModeButtons() {
        for code in 0...5 { #expect(PlayMode(code: code)?.code == code) }
        #expect(PlayMode(code: -1) == nil)
        for start in (0...5).compactMap(PlayMode.init(code:)) {
            #expect(start.togglingShuffle.code != 5 && start.nextRepeat.code != 5)
            #expect(start.togglingShuffle.shuffle != start.shuffle && start.nextRepeat.repeats != start.repeats)
        }
        #expect(WiiMClient.wire(.mode(PlayMode(shuffle: true, repeats: .all))) == "setPlayerCmd:loopmode:2")
    }

    func searcher(_ finder: MemoryFinder = .init(), playable: Set<String> = ["TLa"]) async -> AudioModel {
        let s = MemoryStreamer(log, .paused)
        await s.allow(playable)
        let m = AudioModel(amplifier: MemoryAmp(log, [.one: .init(), .two: .init()], broken: false), speakers: MemorySwitch(log, [], broken: false),
                           streamer: s, finder: finder, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        m.startCheck = .milliseconds(2)
        return m
    }

    @Test func searchOnlyListsUntilOneIsChosen() async {
        let m = await searcher(playable: ["TLc"])
        await m.find("numb")
        #expect(await log.items.isEmpty && m.songs.count == 4 && m.message == nil && !m.isFindingMusic)
        await m.play(m.songs[2])
        #expect(await log.items.sorted() == ["list TLc", "speakers [1]", "two power true", "two source SAT/CBL"])
        #expect(m.songs.isEmpty && m.music?.playback == .playing && m.message == nil)
    }

    @Test func listStaysOpenWhenAChoiceWontPlay() async {
        let m = await searcher(playable: ["TLb"])
        await m.find("numb")
        await m.play(m.songs[0])
        #expect(m.songs.count == 4 && m.message?.contains("couldn't play") == true)
        #expect(await log.items.filter { $0.hasPrefix("list") } == ["list TLa"])
        await m.playSimilar(to: m.songs[1])
        #expect(await log.items.last == "list RDAMVMb")
        #expect(m.songs.isEmpty && m.message == nil)
    }

    @Test func searchProblemsLeaveTheMusicAlone() async {
        let none = await searcher(.init(found: []))
        await none.find("zzz")
        #expect(none.message == "Nothing found for “zzz”")
        let broken = await searcher(.init(failure: .refused("No quota")))
        await broken.find("zzz")
        #expect(broken.message == "No quota" && !broken.isFindingMusic)
        #expect(await log.items.isEmpty)
    }

    @Test func youTubeAndQueueFormats() throws {
        let json = #"{"items":[{"id":{"videoId":"5qZQEq_C3vc"},"snippet":{"title":"Don&#39;t &amp; Stay","channelTitle":"Linkin Park - Topic","thumbnails":{"medium":{"url":"https://i.ytimg.com/a.jpg"}}}},{"id":{"videoId":"bad\"id"},"snippet":{"title":"x","channelTitle":"y"}}]}"#
        #expect(try YouTubeFinder.parse(Data(json.utf8)) == [Song(id: "5qZQEq_C3vc", title: "Don't & Stay", artist: "Linkin Park", artwork: URL(string: "https://i.ytimg.com/a.jpg"))])
        #expect(YouTubeFinder.listID(URL(string: "https://www.youtube.com/watch?v=a&list=TLGG_x-1")!) == "TLGG_x-1")
        #expect(YouTubeFinder.listID(URL(string: "https://consent.youtube.com/m?x=1")!) == nil)
        #expect(YouTubeFinder.explain(Data(#"{"reason":"quotaExceeded"}"#.utf8)).contains("today's free"))
        let x = WiiMQueue.context(playlist: "TLa", name: "Rock & <Roll>")
        #expect(x.contains("<ListName>Rock &amp; &lt;Roll&gt;</ListName>") && x.contains("playlists/TLa:loadItems"))
        #expect(try XMLDocument(xmlString: x).rootElement()?.name == "PlayList")
    }

    @Test func namesAreRemembered() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let m = AudioModel(defaults: d)
        #expect(m.name(.one) == "TV" && m.name(.two) == "Ceiling Zone")
        m.ampZoneNames[.two] = "Patio"
        m.ampZoneNames[.one] = "  "
        let again = AudioModel(defaults: d)
        #expect(again.name(.one) == "TV" && again.name(.two) == "Patio")
        again.ampZoneNames[.one] = "TV Zone"
        #expect(AudioModel(defaults: d).name(.one) == "TV", "The old built-in name is dropped")
    }

    @Test func powerReportsAnUnreachableAmp() async {
        let m = make(ampBroken: true)
        await m.setPower(true, in: .two)
        #expect(m.message == "Denon: Can't be reached on the network")
        #expect(await log.items.isEmpty && !m.isBusy)
    }

    @Test func volumeNeverPassesMaximum() async throws {
        let m = make(amp: .init(isOn: true, volume: 40))
        m.maxVolume[.two] = 50
        await m.refresh()
        for v in 41...90 { m.setVolume(v, in: .two) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.amp[.two]?.volume == 50)
        #expect(await log.items == ["two vol 50"])
    }

    @Test func turningOnLowersVolumeAboveMaximum() async {
        let m = make(amp: .init(volume: 85))
        await m.refresh()
        await m.setPower(true, in: .two)
        #expect(m.amp[.two]?.volume == 60)
    }

    @Test func wiimCanPlayInEitherZoneOrBoth() async {
        let m = make(amp: .init(isOn: false, volume: 40, source: .cblSat))
        await m.refresh()
        #expect(!m.playsWiiM(.one) && !m.playsWiiM(.two))
        await m.setPower(true, in: .one)
        await m.setSource(.cblSat, in: .one)
        #expect(m.playsWiiM(.one) && !m.playsWiiM(.two))
        await m.setPower(true, in: .two)
        #expect(m.playsWiiM(.one) && m.playsWiiM(.two))
        await m.setPower(false, in: .one)
        #expect(!m.playsWiiM(.one) && m.playsWiiM(.two))
        #expect(await log.items == ["one power true", "one source SAT/CBL", "two power true", "one power false"])
    }

    @Test func zoneVolumesAndInputsAreSeparate() async throws {
        let m = make(amp: .init(isOn: true, volume: 40), tv: .init(isOn: true, volume: 48))
        await m.refresh()
        m.setVolume(90, in: .one)
        m.setVolume(30, in: .two)
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.amp[.one]?.volume == 70 && m.amp[.two]?.volume == 30)
        let one = m.inputs(for: .one).map(\.source), two = m.inputs(for: .two).map(\.source)
        #expect(one.contains(.tv) && one.contains(.network) && !one.contains(.followZone1))
        #expect(!two.contains(.tv) && !two.contains(.network) && two.contains(.followZone1))
    }

    // MARK: Rooms

    func rooms(_ m: AudioModel) -> [Int] { m.zones.filter(m.isRoomOn).map(\.id) }

    @Test func firstAndLastRoomSwitchTheAmp() async {
        // Outputs 1 and 3 were left selected, but nothing can be heard because Zone 2 is off.
        let m = make(amp: .init(volume: 85, source: .game), playing: .playing)
        await m.refresh()
        #expect(rooms(m) == [])
        await m.setRoom(2, on: true)
        #expect(await log.items == ["speakers [2]", "two power true", "two vol 60"])
        #expect(rooms(m) == [2] && m.amp[.two]?.source == .game && m.amp[.one]?.isOn == false)
        await m.setRoom(4, on: true)
        await m.setRoom(2, on: false)
        #expect(rooms(m) == [4] && m.amp[.two]?.isOn == true && m.music?.playback == .playing)
        await m.setRoom(4, on: false)
        #expect(await log.items.dropFirst(3) == ["speaker 4 true", "speaker 2 false", "two power false", "music pause", "speaker 4 false"])
        #expect(rooms(m) == [] && m.message == nil && !m.isBusy && !m.isAmpOnWithNoRooms)
    }

    @Test func lastRoomOffKeepsMusicForTheTV() async {
        let m = make(amp: .init(isOn: true, volume: 40), tv: .init(isOn: true, volume: 48, source: .cblSat), on: [1], playing: .playing)
        await m.setRoom(1, on: false)
        #expect(await log.items == ["two power false", "speaker 1 false"])
        #expect(m.amp[.one] == ZoneState(isOn: true, volume: 48, source: .cblSat))
    }

    @Test func tvSwitchLeavesRoomsAlone() async {
        let m = make(amp: .init(isOn: true, volume: 40))
        await m.setPower(true, in: .one)
        await m.setPower(false, in: .one)
        await m.refresh()
        #expect(rooms(m) == [1, 3])
        #expect(await log.items == ["one power true", "one power false"])
    }

    @Test func quickRoomTapsAllCount() async {
        let m = make(on: [])
        await m.refresh()
        async let a: Void = m.setRoom(1, on: true)
        async let b: Void = m.setRoom(2, on: true)
        async let c: Void = m.setRoom(3, on: true)
        _ = await (a, b, c)
        #expect(rooms(m) == [1, 2, 3] && !m.isBusy)
        #expect(await log.items.filter { $0.contains("power") } == ["two power true"])
        // On, off, on again: the last tap wins.
        let taps = [false, true, false].map { on in Task { await m.setRoom(1, on: on) } }
        for t in taps { await t.value }
        #expect(rooms(m) == [2, 3])
    }

    @Test func brokenSpeakerSwitchKeepsTheAmpOff() async {
        let m = make(switchBroken: true)
        await m.setRoom(1, on: true)
        await m.music(.resume)
        #expect(await log.items == ["music resume"])
        #expect(m.message == "Speakers: Can't be reached on the network" && m.music?.playback == .playing && !m.isBusy)
    }

    @Test func brokenAmp() async {
        let m = make(ampBroken: true)
        await m.setRoom(2, on: true)
        #expect(await log.items.isEmpty && m.message == "Denon: Can't be reached on the network")
        // Turning a room off still silences it.
        await m.setRoom(1, on: false)
        #expect(await log.items == ["speaker 1 false"])
    }

    @Test func roomsFollowChangesMadeElsewhere() async {
        // The screen thinks both rooms are on, but Zone 2 was switched off with the amp's own remote.
        let a = MemoryAmp(log, [.one: .init(), .two: .init(isOn: true, volume: 40)], broken: false)
        let m = AudioModel(amplifier: a, speakers: MemorySwitch(log, [1, 3], broken: false), streamer: MemoryStreamer(log, .paused),
                           defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await m.refresh()
        #expect(rooms(m) == [1, 3])
        try? await a.setPower(false, in: .two)
        await m.setRoom(2, on: true)
        #expect(rooms(m) == [2])
    }

    @Test func ampOnWithNoRooms() async {
        let m = make(amp: .init(isOn: true, volume: 85, source: .game), on: [])
        await m.refresh()
        #expect(m.isAmpOnWithNoRooms && !m.isWiiMHeard)
        // Lowered and set to the WiiM before a room is opened.
        await m.music(.resume)
        #expect(await log.items.filter { $0 != "music resume" } == ["two vol 60", "two source SAT/CBL", "speakers [1]"])
        #expect(!m.isAmpOnWithNoRooms && m.isWiiMHeard)
    }

    @Test func playBringsBackTheRoomsUsedLast() async {
        let m = make(on: [])
        await m.setRoom(2, on: true)
        await m.setRoom(4, on: true)
        await m.setRoom(4, on: false)
        await m.setRoom(2, on: false)
        await m.music(.resume)
        #expect(rooms(m) == [2, 4], "Switched off together, so both come back")
        m.togetherFor = 0
        await m.setRoom(4, on: false)
        await m.setRoom(2, on: false)
        await m.music(.resume)
        #expect(rooms(m) == [2], "Rumpus went off earlier, so it stays off")
    }

    @Test func directSwitchesChangeOnlyOneThing() async {
        let m = make(amp: .init(isOn: true, volume: 40), on: [1], playing: .playing)
        await m.refresh()
        await m.setSpeaker(1, on: false)
        #expect(m.isAmpOnWithNoRooms && m.amp[.two]?.isOn == true)
        await m.setSpeaker(1, on: true)
        await m.setPower(false, in: .two)
        #expect(m.zones.first?.isOn == true && rooms(m) == [])
        #expect(await log.items == ["speaker 1 false", "speaker 1 true", "two power false"])
    }

    // MARK: One volume and source

    @Test func joiningZoneTakesThePlayingVolume() async {
        // A room joins the TV, both on the WiiM.
        let m = make(amp: .init(volume: 30, isMuted: true, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .cblSat), on: [])
        await m.setRoom(1, on: true)
        #expect(await log.items == ["speakers [1]", "two power true", "two vol 48", "two mute false"])
        #expect(m.sharedVolume == 48...48 && m.isTVOn && rooms(m) == [1] && !m.isSplit)
        // The TV joins the rooms.
        let n = make(amp: .init(isOn: true, volume: 35, source: .followZone1), tv: .init(volume: 48, source: .cblSat), on: [2])
        await n.refresh()
        await n.setTV(true)
        #expect(n.sharedVolume == 35...35 && n.amp[.one]?.volume == 35)
    }

    @Test func joiningAboveAMaximumLowersBoth() async {
        let m = make(amp: .init(volume: 30, source: .cblSat), tv: .init(isOn: true, volume: 68, source: .cblSat), on: [])
        await m.setRoom(1, on: true)
        #expect(m.sharedVolume == 60...60 && m.sharedMaximum == 60)
    }

    @Test func differentSourcesKeepSeparateVolumes() async throws {
        let m = make(amp: .init(volume: 30, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .tv), on: [])
        await m.refresh()
        #expect(m.volumeZones == [.one] && m.sharedVolume == 48...48)
        await m.setRoom(1, on: true)
        #expect(m.isSplit && m.volumeZones == [.two] && m.sharedVolume == 30...30 && m.amp[.one]?.volume == 48)
        m.setSharedVolume(33)
        try await Task.sleep(for: .milliseconds(600))
        await m.toggleSharedMute()
        #expect(m.isAllMuted && m.amp[.two]?.volume == 33 && m.amp[.one] == ZoneState(isOn: true, volume: 48, source: .tv))
        await m.toggleSharedMute()
        // Joining the rooms brings the TV to their volume.
        await m.tapTV()
        #expect(!m.isSplit && m.volumeZones == [.one, .two] && m.sharedVolume == 33...33)
        // The TV has the music and the rooms don't.
        await m.setSource(.game, in: .two)
        #expect(m.volumeZones == [.one])
    }

    @Test func oneVolumeMovesEverythingOnTheSameSource() async throws {
        let m = make(amp: .init(isOn: true, volume: 40, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .cblSat))
        await m.refresh()
        #expect(m.sharedVolume == 40...48)
        for v in 41...90 { m.setSharedVolume(v) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.sharedVolume == 60...60)
        await m.toggleSharedMute()
        #expect(m.isAllMuted && m.amp[.one]?.isMuted == true && m.amp[.two]?.isMuted == true)
        await m.toggleSharedMute()
        #expect(!m.isAllMuted)
        await m.setTV(false)
        m.setSharedVolume(20)
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.amp[.two]?.volume == 20 && m.amp[.one]?.volume == 60, "Only what is on moves")
    }

    @Test func volumeButtonsMoveTheSharedVolume() async throws {
        let m = make(amp: .init(isOn: true, volume: 59, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .tv))
        await m.refresh()
        #expect(m.stepSharedVolume(1) == 60 && m.stepSharedVolume(1) == 60, "Stops at the maximum")
        #expect(m.stepSharedVolume(-1) == 59 && m.stepSharedVolume(-1) == 58)
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.amp[.two]?.volume == 58 && m.amp[.one]?.volume == 48)
        let off = make()
        await off.refresh()
        #expect(off.stepSharedVolume(1) == nil)
    }

    @Test func readsVolumeButtonPresses() {
        let step: Float = 1 / 16
        var r = VolumeButtonReader(phoneVolume: 0.5)
        #expect(r.resting == 0.5)
        #expect(r.read(0.5 + step) == 1 && r.read(0.5) == 0, "Going back isn't a press")
        #expect(r.read(0.5 - step) == -1 && r.read(0.5) == 0)
        // Two quick presses before it goes back.
        #expect(r.read(0.5 + step) == 1 && r.read(0.5 + 2 * step) == 1 && r.read(0.5) == 0)
        // If going back doesn't work, both directions are still read correctly.
        #expect(r.read(0.5 + step) == 1 && r.read(0.5 + 2 * step) == 1 && r.read(0.5 + step) == -1)
        // Headphones with their own volume.
        #expect(r.read(1) == 0 && r.resting == 0.8 && r.read(1) == 0)
        // Already at the end when the app opens: moved away without counting as a press.
        var end = VolumeButtonReader(phoneVolume: 1)
        end.willGoBack()
        #expect(end.resting == 0.8 && end.read(0.8) == 0 && end.read(0.8 + step) == 1 && end.read(0.8) == 0)
    }

    @Test func turningTheTVOffPausesOnlyWhenNobodyElseListens() async {
        let m = make(tv: .init(isOn: true, volume: 48, source: .cblSat), playing: .playing)
        await m.setTV(false)
        #expect(await log.items == ["one power false", "music pause"])
        let n = make(amp: .init(isOn: true, volume: 40, source: .cblSat), tv: .init(isOn: true, volume: 40, source: .cblSat), on: [1], playing: .playing)
        await n.refresh()
        await n.setTV(false)
        #expect(n.music?.playback != .paused && rooms(n) == [1])
    }

    @Test func tvShowsItIsSwitchingUntilDone() async {
        let m = make(amp: .init(isOn: true, volume: 35, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .tv), on: [1])
        await m.refresh()
        #expect(!m.isTVSwitching)
        let tap = Task { await m.tapTV() }
        while !m.isTVSwitching { await Task.yield() }
        #expect(m.amp[.one]?.source == .tv, "Shown before the amp has changed")
        await tap.value
        #expect(!m.isTVSwitching && m.otherTVSource == nil)
        // Also cleared when the amp can't be reached.
        let broken = make(ampBroken: true)
        await broken.tapTV()
        #expect(!broken.isTVSwitching && broken.message != nil)
    }

    @Test func tvIsMarkedWhenItPlaysSomethingElse() async {
        let m = make(tv: .init(volume: 48, source: .tv))
        await m.refresh()
        #expect(!m.isTVOn && m.otherTVSource == nil)
        await m.setTV(true)
        #expect(m.isTVOn && m.otherTVSource == "TV Audio")
        await m.setSource(.cblSat, in: .one)
        #expect(m.isTVOn && m.otherTVSource == nil)
    }

    @Test func tappingTheTVJoinsTheRooms() async {
        for tvOn in [true, false] {
            let log = Log()
            let m = AudioModel(amplifier: MemoryAmp(log, [.one: .init(isOn: tvOn, volume: 48, source: .tv), .two: .init(isOn: true, volume: 35, source: .cblSat)], broken: false),
                               speakers: MemorySwitch(log, [1], broken: false), streamer: MemoryStreamer(log, .playing), defaults: UserDefaults(suiteName: UUID().uuidString)!)
            await m.refresh()
            await m.tapTV()
            #expect(await log.items == (tvOn ? [] : ["one power true"]) + ["one vol 35", "one source SAT/CBL"])
            #expect(m.isTVOn && m.otherTVSource == nil && !m.isSplit && m.sharedVolume == 35...35)
            // The next tap puts everything back: on with TV Audio, or off.
            await m.tapTV()
            #expect(m.amp[.one] == ZoneState(isOn: tvOn, volume: 48, source: .tv) && m.isTVOn == tvOn)
            #expect(await log.items.suffix(tvOn ? 2 : 3) == ["one source TV", "one vol 48"] + (tvOn ? [] : ["one power false"]))
            #expect(m.amp[.two]?.volume == 35 && rooms(m) == [1] && m.music?.playback == .playing)
        }
        // No rooms on, so there is nothing to join.
        let alone = make(tv: .init(isOn: true, volume: 48, source: .tv))
        await alone.refresh()
        await alone.tapTV()
        #expect(!alone.isTVOn)
        await alone.tapTV()
        #expect(alone.isTVOn && alone.amp[.one] == ZoneState(isOn: true, volume: 48, source: .tv))
    }

    @Test func tvGoesBackAfterVolumeChangesAndARestart() async throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let a = MemoryAmp(log, [.one: .init(isOn: true, volume: 30, source: .tv), .two: .init(isOn: true, volume: 45, source: .cblSat)], broken: false)
        let make = { AudioModel(amplifier: a, speakers: MemorySwitch(log, [1], broken: false), streamer: MemoryStreamer(log, .playing), defaults: d) }
        let m = make()
        await m.refresh()
        await m.tapTV()
        m.setSharedVolume(50)
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.amp[.one]?.volume == 50)
        let again = make()
        await again.refresh()
        await again.tapTV()
        #expect(again.amp[.one] == ZoneState(isOn: true, volume: 30, source: .tv) && again.amp[.two]?.volume == 50)
        #expect(await log.items.suffix(2) == ["one vol 30", "one source TV"], "Turned down before the source changes")
    }

    @Test func tvChangedElsewhereIsNotPutBack() async throws {
        let a = MemoryAmp(log, [.one: .init(isOn: true, volume: 48, source: .tv), .two: .init(isOn: true, volume: 35, source: .cblSat)], broken: false)
        let m = AudioModel(amplifier: a, speakers: MemorySwitch(log, [1], broken: false), streamer: MemoryStreamer(log, .paused), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await m.refresh()
        await m.tapTV()
        try await a.setPower(false, in: .one)
        await m.refresh()
        try await a.setPower(true, in: .one)
        await m.refresh()
        await m.tapTV()
        #expect(!m.isTVOn && m.amp[.one]?.source == .cblSat)
    }

    @Test func tappingTheTVGoesByWhatTheButtonsShow() async {
        // Last room off, then straight to the TV: both end up off.
        let m = make(amp: .init(isOn: true, volume: 35, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .tv), on: [1])
        await m.refresh()
        let off = Task { await m.setRoom(1, on: false) }
        while m.isRoomOn(m.zones[0]) { await Task.yield() }
        await m.tapTV()
        await off.value
        #expect(!m.isTVOn && rooms(m) == [] && m.amp[.one]?.source == .tv)
        // First room on, then straight to the TV: it joins.
        let n = make(amp: .init(volume: 35, source: .cblSat), tv: .init(isOn: true, volume: 48, source: .tv), on: [])
        await n.refresh()
        let on = Task { await n.setRoom(1, on: true) }
        while !n.isRoomOn(n.zones[0]) { await Task.yield() }
        await n.tapTV()
        await on.value
        #expect(n.isTVOn && n.otherTVSource == nil && rooms(n) == [1] && n.sharedVolume == 35...35)
    }

    @Test func quickTapsOnTVAndRoomEndInSync() async {
        let m = make(amp: .init(volume: 30, source: .cblSat), tv: .init(volume: 48, source: .cblSat), on: [])
        async let tv: Void = m.setTV(true)
        async let room: Void = m.setRoom(3, on: true)
        _ = await (tv, room)
        #expect(m.isTVOn && rooms(m) == [3] && m.sharedVolume?.count == 1 && !m.isBusy)
    }
}
