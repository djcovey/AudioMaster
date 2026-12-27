import Foundation
import Observation

public enum DeviceKind: String, CaseIterable, Sendable {
    case denon, audioflow, wiim
    public var label: String {
        switch self { case .denon: "Denon"; case .audioflow: "Speakers"; case .wiim: "WiiM" }
    }
    /// The static addresses these devices have on the home network. Used whenever a box is left empty.
    public var defaultAddress: String {
        switch self {
        case .denon: "192.168.3.154"
        case .audioflow: "192.168.3.149"
        case .wiim: "192.168.3.155"
        }
    }
}

public enum DeviceHealth: Equatable, Sendable {
    case unknown, ok
    case problem(String)
}

/// The cards on the Zones tab, in their starting order.
public enum HomeCard: String, CaseIterable, Identifiable, Sendable {
    case zone1, zone2, speakers
    public var id: String { rawValue }
}

/// Everything the screen shows and does.
@MainActor @Observable
public final class AudioModel {
    public private(set) var amp: [AmpZone: ZoneState] = [:]
    public private(set) var inputs: [AmpInput] = []
    public private(set) var zones: [SpeakerZone] = []
    public private(set) var music: NowPlaying? { didSet { musicReadAt = .now } }
    public private(set) var musicReadAt = Date.now
    public private(set) var presets: [MusicPreset] = []
    public private(set) var health: [DeviceKind: DeviceHealth] = [:]
    public private(set) var isBusy = false
    public private(set) var isFindingMusic = false
    /// What the last search found, best match first.
    public private(set) var songs: [Song] = []
    public private(set) var isSearching = false
    public var message: String?

    public var addresses: [DeviceKind: String] { didSet { saveAddresses() } }
    public var zoneNames: [String: String] { didSet { defaults.set(zoneNames, forKey: "zoneNames") } }
    /// The owner's own Google key for YouTube search.
    public var searchKey: String { didSet { defaults.set(searchKey, forKey: "youtubeKey") } }
    private var trimmedKey: String { searchKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var canFindMusic: Bool { fixedFinder != nil || !trimmedKey.isEmpty }

    public var ampZoneNames: [AmpZone: String] {
        didSet { for (zone, name) in ampZoneNames { defaults.set(name, forKey: Self.nameKey(zone)) } }
    }
    private static func nameKey(_ zone: AmpZone) -> String { "ampZoneName\(zone.rawValue)" }
    public func name(_ zone: AmpZone) -> String {
        let custom = ampZoneNames[zone]?.trimmingCharacters(in: .whitespaces) ?? ""
        return custom.isEmpty ? zone.defaultName : custom
    }

    public var cardOrder: [HomeCard] { didSet { defaults.set(cardOrder.map(\.rawValue), forKey: "cardOrder") } }
    /// Keeps every card on screen even if the saved order is missing some.
    private static func loadOrder(_ d: UserDefaults) -> [HomeCard] {
        var order: [HomeCard] = []
        for card in (d.stringArray(forKey: "cardOrder") ?? []).compactMap(HomeCard.init) + HomeCard.allCases where !order.contains(card) {
            order.append(card)
        }
        return order
    }

    /// The loudest the app will set each zone.
    public var maxVolume: [AmpZone: Int] {
        didSet { for (zone, value) in maxVolume { defaults.set(value, forKey: Self.maxKey(zone)) } }
    }
    private static func maxKey(_ zone: AmpZone) -> String { zone == .two ? "maxVolume" : "maxVolumeZone1" }
    private static let defaultMax: [AmpZone: Int] = [.one: 70, .two: 60]
    public func maximum(_ zone: AmpZone) -> Int { maxVolume[zone] ?? Self.defaultMax[zone]! }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var amplifier: (any Amplifier)?
    @ObservationIgnored private var speakers: (any SpeakerSwitch)?
    @ObservationIgnored private var streamer: (any Streamer)?
    @ObservationIgnored private let usesFixedDevices: Bool
    @ObservationIgnored private let fixedFinder: (any SongFinder)?
    /// Raised by each user action, so an older status reply can't overwrite what was just tapped.
    @ObservationIgnored private var revision: [DeviceKind: Int] = [:]
    @ObservationIgnored private var volumeTarget: [AmpZone: Int] = [:]
    @ObservationIgnored private var explainedOutage = false
    @ObservationIgnored private var volumeTask: [AmpZone: Task<Void, Never>] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesFixedDevices = false
        fixedFinder = nil
        searchKey = defaults.string(forKey: "youtubeKey") ?? ""
        addresses = Self.loadAddresses(defaults)
        zoneNames = defaults.dictionary(forKey: "zoneNames") as? [String: String] ?? [:]
        ampZoneNames = AmpZone.allCases.reduce(into: [:]) { $0[$1] = defaults.string(forKey: Self.nameKey($1)) }
        cardOrder = Self.loadOrder(defaults)
        maxVolume = Self.defaultMax.reduce(into: [:]) { $0[$1.key] = defaults.object(forKey: Self.maxKey($1.key)) as? Int ?? $1.value }
        connect()
    }

    init(amplifier: any Amplifier, speakers: any SpeakerSwitch, streamer: any Streamer, finder: (any SongFinder)? = nil, defaults: UserDefaults) {
        self.defaults = defaults
        usesFixedDevices = true
        fixedFinder = finder
        searchKey = ""
        addresses = [:]
        zoneNames = [:]
        ampZoneNames = [:]
        cardOrder = HomeCard.allCases
        maxVolume = Self.defaultMax
        self.amplifier = amplifier; self.speakers = speakers; self.streamer = streamer
    }

    // MARK: Addresses

    private static func loadAddresses(_ d: UserDefaults) -> [DeviceKind: String] {
        Dictionary(uniqueKeysWithValues: DeviceKind.allCases.map {
            let saved = d.string(forKey: "address.\($0.rawValue)")?.trimmingCharacters(in: .whitespaces) ?? ""
            return ($0, saved.isEmpty ? $0.defaultAddress : saved)
        })
    }
    private func saveAddresses() {
        for (kind, text) in addresses { defaults.set(text, forKey: "address.\(kind.rawValue)") }
    }
    private func address(_ kind: DeviceKind, port: UInt16) -> DeviceAddress? {
        let text = addresses[kind]?.trimmingCharacters(in: .whitespaces) ?? ""
        return DeviceAddress(text.isEmpty ? kind.defaultAddress : text, defaultPort: port)
    }

    /// Applies the current addresses.
    public func connect() {
        guard !usesFixedDevices else { return }
        disconnect()
        amplifier = address(.denon, port: 23).map { DenonClient(address: $0) }
        speakers = address(.audioflow, port: 80).map { AudioflowClient(address: $0) }
        streamer = address(.wiim, port: 443).map {
            // The other port is only for the pretend WiiM.
            WiiMClient(address: $0, queuePort: UInt16(exactly: defaults.integer(forKey: "wiimQueuePort")).flatMap { $0 == 0 ? nil : $0 } ?? 49152)
        }
        for kind in DeviceKind.allCases { bump(kind) }
        amp = [:]; inputs = []; zones = []; music = nil; presets = []; health = [:]
    }

    /// Frees the amp's control connection, for example when the app goes to the background.
    public func disconnect() {
        if let denon = amplifier as? DenonClient { Task { await denon.close() } }
    }

    public func findDevices() async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        disconnect()
        let found = await DeviceFinder.find()
        var next = addresses
        if let a = found.denon { next[.denon] = a }
        if let a = found.audioflow { next[.audioflow] = a }
        if let a = found.wiim { next[.wiim] = a }
        addresses = next
        connect()
        let missing = [found.denon == nil ? "Denon" : nil, found.audioflow == nil ? "Audioflow" : nil,
                       found.wiim == nil ? "WiiM" : nil].compactMap { $0 }
        if !missing.isEmpty {
            let reason = missing.count == 3 ? await NetworkCheck.problem() : nil
            message = reason ?? "Couldn't find: \(missing.joined(separator: ", ")). Its address is unchanged. Check that it has power and is on the same network."
        } else { message = nil }
        await refresh()
    }

    // MARK: Status

    public func refresh() async {
        async let a: Void = refreshAmp()
        async let s: Void = refreshSpeakers()
        async let m: Void = refreshMusic()
        _ = await (a, s, m)
        await explainIfNothingAnswers()
    }

    /// When all three fail, the cause is almost always the phone's network or permission, so say which. Once per outage.
    private func explainIfNothingAnswers() async {
        let allFailed = DeviceKind.allCases.allSatisfy { if case .problem = health[$0] { true } else { false } }
        guard allFailed else { explainedOutage = false; return }
        guard !explainedOutage, !usesFixedDevices, !isSearching else { return }
        explainedOutage = true
        if let reason = await NetworkCheck.problem() { message = reason }
    }

    private func bump(_ kind: DeviceKind) { revision[kind, default: 0] += 1 }

    private func refreshAmp() async {
        guard let amplifier else { health[.denon] = .problem(DeviceError.badAddress.localizedDescription); return }
        let start = revision[.denon]
        do {
            let state = [AmpZone.one: try await amplifier.status(.one), .two: try await amplifier.status(.two)]
            if inputs.isEmpty { inputs = (try? await amplifier.inputs()) ?? [] }
            guard start == revision[.denon] else { return }
            amp = state
            health[.denon] = .ok
        } catch { if start == revision[.denon] { fail(.denon, error) } }
    }

    private func refreshSpeakers() async {
        guard let speakers else { health[.audioflow] = .problem(DeviceError.badAddress.localizedDescription); return }
        let start = revision[.audioflow]
        do {
            let state = try await speakers.zones()
            guard start == revision[.audioflow] else { return }
            show(state)
        } catch { if start == revision[.audioflow] { fail(.audioflow, error) } }
    }

    private func refreshMusic() async {
        guard let streamer else { health[.wiim] = .problem(DeviceError.badAddress.localizedDescription); return }
        let start = revision[.wiim]
        do {
            let state = try await streamer.nowPlaying()
            let list = try? await streamer.presets()
            guard start == revision[.wiim] else { return }
            music = state
            if let list { presets = list }
            health[.wiim] = .ok
        } catch { if start == revision[.wiim] { fail(.wiim, error) } }
    }

    private func show(_ state: [SpeakerZone]) {
        zones = state.filter(\.isEnabled)
        health[.audioflow] = .ok
    }

    private func fail(_ kind: DeviceKind, _ error: Error) { health[kind] = .problem(error.localizedDescription) }

    /// The speakers in the order their buttons appear: Living room, Alfresco, Rumpus, Garage.
    /// Only the position changes. Each button still controls its own output.
    public var speakerButtons: [SpeakerZone] {
        let order = [1, 2, 4, 3]
        return zones.sorted { (order.firstIndex(of: $0.id) ?? $0.id) < (order.firstIndex(of: $1.id) ?? $1.id) }
    }

    public func displayName(_ zone: SpeakerZone) -> String {
        let custom = zoneNames[String(zone.id)]?.trimmingCharacters(in: .whitespaces) ?? ""
        return custom.isEmpty ? zone.name : custom
    }

    public func inputs(for zone: AmpZone) -> [AmpInput] {
        inputs.filter { $0.source.isSelectable(in: zone) }.map {
            $0.source == .followZone1 ? AmpInput(source: .followZone1, name: "Source (same as \(name(.one)))") : $0
        }
    }

    /// Whether this zone is on and set to the WiiM, directly or by following Zone 1.
    public func playsWiiM(_ zone: AmpZone) -> Bool {
        guard let state = amp[zone], state.isOn else { return false }
        return state.source == .cblSat || (state.source == .followZone1 && amp[.one]?.source == .cblSat)
    }

    // MARK: Single controls

    /// Runs one action, reports a failure, then reads back what the device actually did.
    private func act(_ kind: DeviceKind, _ work: () async throws -> Void) async {
        bump(kind)
        do { try await work() } catch {
            fail(kind, error)
            message = "\(kind.label): \(error.localizedDescription)"
        }
        bump(kind)
        switch kind {
        case .denon: await refreshAmp()
        case .audioflow: await refreshSpeakers()
        case .wiim: await refreshMusic()
        }
    }

    public func setPower(_ on: Bool, in zone: AmpZone) async {
        guard !isBusy else { return }
        message = nil
        await switchPower(on, in: zone)
    }

    private func switchPower(_ on: Bool, in zone: AmpZone, thenPlay source: AmpSource? = nil) async {
        guard let amplifier, !isBusy else { return }
        isBusy = true
        volumeTarget[zone] = nil
        await act(.denon) {
            try await amplifier.setPower(on, in: zone)
            if on, zone == .two { try await lowerToMaximum(zone, amplifier) }
            if let source, try await amplifier.status(zone).source != source { try await amplifier.setSource(source, in: zone) }
        }
        isBusy = false
    }

    /// Starting music turns Zone 2 on and sets it to the WiiM, so the music can be heard. If Zone 2 is already on,
    /// someone may be listening to something else, so it's left alone. The same goes if Zone 1 already has the music.
    private func wakeZone2() async {
        guard let amplifier else { return }
        // Another power change may be under way. Give it time to finish.
        for _ in 1...40 where isBusy { try? await Task.sleep(for: .milliseconds(250)) }
        // Asked fresh, because what's on screen can be a few seconds old.
        if let now = try? await amplifier.status(.two), now.isOn { return }
        if let tv = try? await amplifier.status(.one), tv.isOn, tv.source == .cblSat { return }
        await switchPower(true, in: .two, thenPlay: .cblSat)
    }

    private func lowerToMaximum(_ zone: AmpZone, _ amplifier: any Amplifier) async throws {
        // Checked each time, because the amp can ignore a volume command just after waking.
        for _ in 1...4 {
            if try await amplifier.status(zone).volume <= maximum(zone) { return }
            try await amplifier.setVolume(maximum(zone), in: zone)
            try await Task.sleep(for: .milliseconds(500))
        }
        throw DeviceError.refused("Couldn't lower the volume to your maximum")
    }

    public func setSource(_ source: AmpSource, in zone: AmpZone) async {
        guard let amplifier else { return }
        await act(.denon) { try await amplifier.setSource(source, in: zone) }
    }

    public func toggleMute(_ zone: AmpZone) async {
        guard let amplifier, let muted = amp[zone]?.isMuted else { return }
        await act(.denon) { try await amplifier.setMute(!muted, in: zone) }
    }

    public func setSpeaker(_ id: Int, on: Bool) async {
        guard let speakers else { return }
        if let i = zones.firstIndex(where: { $0.id == id }) { zones[i].isOn = on }
        await act(.audioflow) { _ = try await speakers.setZone(id, on: on) }
    }

    /// Play and presets also turn Zone 2 on. Each happens even if the other fails.
    public func music(_ command: StreamerCommand) async {
        switch command {
        case .resume, .preset:
            async let zone: Void = wakeZone2()
            async let sent: Void = send(command)
            _ = await (zone, sent)
        default: await send(command)
        }
    }

    private func send(_ command: StreamerCommand) async {
        guard let streamer else { return }
        await act(.wiim) {
            try await streamer.send(command)
            try await Task.sleep(for: .milliseconds(400))
        }
    }

    /// Where the song should be by now, so the bar moves smoothly between status checks.
    public func songPosition(at time: Date) -> Double {
        guard let music else { return 0 }
        let moved = music.playback == .playing ? max(time.timeIntervalSince(musicReadAt), 0) : 0
        return min(music.position + moved, music.duration)
    }

    /// Jumps to a point in the song. The bar moves straight away, then follows what the WiiM reports.
    public func seek(to seconds: Double) {
        guard let duration = music?.duration, duration > 0 else { return }
        // Stop just short of the end, so letting go there doesn't skip the song.
        let target = min(max(seconds, 0), max(duration - 1, 0))
        music?.position = target
        Task { await music(.seek(Int(target))) }
    }

    // MARK: Finding music

    private var finder: (any SongFinder)? {
        if let fixedFinder { return fixedFinder }
        guard !trimmedKey.isEmpty else { return nil }
        var real = YouTubeFinder(key: trimmedKey)
        if let pretend = defaults.string(forKey: "pretendYouTube") { real.searchBase = pretend; real.listBase = pretend }
        return real
    }

    /// Lists matching songs. Nothing plays until one is chosen.
    public func find(_ words: String) async {
        guard let finder, !isFindingMusic else { return }
        isFindingMusic = true
        defer { isFindingMusic = false }
        message = nil
        do {
            songs = try await finder.search(words)
            guard !songs.isEmpty else { throw DeviceError.refused("Nothing found for “\(words)”") }
        } catch { message = error.localizedDescription }
    }

    /// Plays a chosen match and closes the list. If it won't play, the list stays so another can be tried.
    public func play(_ song: Song) async {
        guard let finder, !isFindingMusic else { return }
        isFindingMusic = true
        defer { isFindingMusic = false }
        message = nil
        async let zone: Void = wakeZone2()
        do {
            if try await start(song, finder) { songs = [] } else { message = "The WiiM couldn't play “\(song.title)”. Try another version." }
        } catch { message = error.localizedDescription }
        await zone
    }

    /// Plays a mix of songs like this one.
    public func playSimilar(to song: Song) async {
        guard let streamer, !isFindingMusic else { return }
        isFindingMusic = true
        defer { isFindingMusic = false }
        message = nil
        async let zone: Void = wakeZone2()
        await act(.wiim) {
            try await streamer.play(playlist: "RDAMVM\(song.id)", name: "Like \(song.title)")
            try await waitUntilPlaying(streamer) { true }
            songs = []
        }
        await zone
    }

    public func clearSongs() { songs = [] }

    /// False when the WiiM took the request but couldn't play that version of the song.
    private func start(_ song: Song, _ finder: any SongFinder) async throws -> Bool {
        guard let streamer else { throw DeviceError.badAddress }
        let list = try await finder.playlist(for: song)
        bump(.wiim)
        defer { bump(.wiim) }
        do {
            try await streamer.play(playlist: list, name: song.title)
            try await waitUntilPlaying(streamer) { try await streamer.queueContains(song) }
        } catch DeviceError.refused { return false }
        await refreshMusic()
        return true
    }

    private func waitUntilPlaying(_ streamer: any Streamer, _ isRight: () async throws -> Bool) async throws {
        for _ in 1...12 {
            try await Task.sleep(for: startCheck)
            if try await streamer.nowPlaying().playback == .playing, try await isRight() { return }
        }
        throw DeviceError.refused("The WiiM didn't start playing")
    }
    @ObservationIgnored var startCheck = Duration.milliseconds(800)

    /// Changes shuffle or repeat, then checks it took effect, because some casting apps keep control of it themselves.
    public func setPlayMode(_ mode: PlayMode) async {
        guard let streamer else { return }
        await act(.wiim) {
            try await streamer.send(.mode(mode))
            for _ in 1...4 {
                try await Task.sleep(for: .milliseconds(400))
                if try await streamer.nowPlaying().mode == mode { return }
            }
            throw DeviceError.refused("The music app didn't accept that. Change shuffle or repeat in the app you're playing from.")
        }
    }

    /// Sends only the latest position while the slider moves, never above the maximum.
    public func setVolume(_ value: Int, in zone: AmpZone) {
        guard let amplifier, amp[zone] != nil else { return }
        let target = min(max(value, 0), maximum(zone))
        amp[zone]?.volume = target
        bump(.denon)
        volumeTarget[zone] = target
        guard volumeTask[zone] == nil else { return }
        volumeTask[zone] = Task {
            while let next = volumeTarget[zone] {
                volumeTarget[zone] = nil
                do {
                    try await amplifier.setVolume(next, in: zone)
                    try await Task.sleep(for: .milliseconds(120))
                } catch {
                    volumeTarget[zone] = nil
                    fail(.denon, error)
                    message = "Denon: \(error.localizedDescription)"
                }
            }
            bump(.denon)
            volumeTask[zone] = nil
            await refreshAmp()
        }
    }
}
