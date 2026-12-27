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
        #expect(await log.items.sorted() == ["music resume", "two power true", "two vol 60"])
        #expect(m.amp[.two]?.isOn == true && m.amp[.one]?.isOn == false && m.music?.playback == .playing)
        for c in [StreamerCommand.pause, .next, .previous, .seek(5)] { await m.music(c) }
        #expect(await log.items.filter { $0.hasPrefix("two") }.count == 2)

        // Already on and louder than the maximum, set from the amp's own remote: left alone.
        let other = Log()
        let n = AudioModel(amplifier: MemoryAmp(other, [.one: .init(), .two: .init(isOn: true, volume: 75)], broken: false),
                           speakers: MemorySwitch(other, [], broken: false), streamer: MemoryStreamer(other, .paused), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await n.music(.resume)
        #expect(await other.items == ["music resume"])
    }

    @Test func playSetsZone2ToTheWiiMAfterLoweringIt() async {
        for old in [AmpSource.game, .followZone1] {
            let log = Log()
            let m = AudioModel(amplifier: MemoryAmp(log, [.one: .init(isOn: true, source: .tv), .two: .init(volume: 85, source: old)], broken: false),
                               speakers: MemorySwitch(log, [], broken: false), streamer: MemoryStreamer(log, .paused), defaults: UserDefaults(suiteName: UUID().uuidString)!)
            await m.music(.resume)
            #expect(await log.items.filter { $0 != "music resume" } == ["two power true", "two vol 60", "two source SAT/CBL"])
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
        #expect(await log.items.sorted() == ["list TLc", "two power true", "two source SAT/CBL"])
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

    @Test func namesAndCardOrderAreRemembered() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let m = AudioModel(defaults: d)
        #expect(m.name(.one) == "TV Zone" && m.name(.two) == "Ceiling Zone")
        #expect(m.cardOrder == [.zone1, .zone2, .speakers])
        m.ampZoneNames[.two] = "Patio"
        m.ampZoneNames[.one] = "  "
        m.cardOrder = [.zone2, .speakers, .zone1]
        let again = AudioModel(defaults: d)
        #expect(again.name(.one) == "TV Zone" && again.name(.two) == "Patio")
        #expect(again.cardOrder == [.zone2, .speakers, .zone1])
        // "power" was the All On and All Off card, saved by earlier versions.
        d.set(["speakers", "power", "bogus", "speakers"], forKey: "cardOrder")
        #expect(AudioModel(defaults: d).cardOrder == [.speakers, .zone1, .zone2])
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
}
