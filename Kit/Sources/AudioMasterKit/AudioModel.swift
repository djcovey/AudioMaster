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

/// The cards on the Details tab, in their starting order.
public enum DetailsCard: String, CaseIterable, Identifiable, Sendable {
    case subwoofer, zone1, zone2, speakers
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
    /// What each tapped room is changing to, shown until its change finishes. The TV is number 0.
    private var pendingRooms: [Int: (on: Bool, tap: Int)] = [:]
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
        // "TV Zone" was the built-in name in earlier versions.
        return custom.isEmpty || (zone == .one && custom == "TV Zone") ? zone.defaultName : custom
    }

    public var detailsOrder: [DetailsCard] { didSet { defaults.set(detailsOrder.map(\.rawValue), forKey: "detailsOrder") } }
    /// Keeps every card on screen even if the saved order is missing some.
    private static func loadOrder(_ d: UserDefaults) -> [DetailsCard] {
        var order: [DetailsCard] = []
        for card in (d.stringArray(forKey: "detailsOrder") ?? []).compactMap(DetailsCard.init) + DetailsCard.allCases where !order.contains(card) {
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
    /// What the TV is going back to while it leaves the music.
    private var tvReturning: ZoneState?
    @ObservationIgnored private var roomQueue: Task<Void, Never>?
    @ObservationIgnored private var taps = 0
    /// The rooms that were on when the current run of switching off began.
    @ObservationIgnored private var switchingOff: (rooms: Set<Int>, at: Date)?
    @ObservationIgnored private var volumeTask: [AmpZone: Task<Void, Never>] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesFixedDevices = false
        fixedFinder = nil
        searchKey = defaults.string(forKey: "youtubeKey") ?? ""
        addresses = Self.loadAddresses(defaults)
        detailsOrder = Self.loadOrder(defaults)
        zoneNames = defaults.dictionary(forKey: "zoneNames") as? [String: String] ?? [:]
        ampZoneNames = AmpZone.allCases.reduce(into: [:]) { $0[$1] = defaults.string(forKey: Self.nameKey($1)) }
        maxVolume = Self.defaultMax.reduce(into: [:]) { $0[$1.key] = defaults.object(forKey: Self.maxKey($1.key)) as? Int ?? $1.value }
        connect()
    }

    init(amplifier: any Amplifier, speakers: any SpeakerSwitch, streamer: any Streamer, finder: (any SongFinder)? = nil, defaults: UserDefaults) {
        self.defaults = defaults
        usesFixedDevices = true
        fixedFinder = finder
        searchKey = ""
        addresses = [:]
        detailsOrder = DetailsCard.allCases
        zoneNames = [:]
        ampZoneNames = [:]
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
            // Switched or changed outside the app since it joined, so there's nothing to put back.
            if !isBusy, let before = tvBefore, let tv = state[.one], !tv.isOn || tv.source != before.joined { tvBefore = nil }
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
    @discardableResult private func act(_ kind: DeviceKind, _ work: () async throws -> Void) async -> Bool {
        var worked = true
        bump(kind)
        do { try await work() } catch {
            worked = false
            report(kind, error)
        }
        bump(kind)
        switch kind {
        case .denon: await refreshAmp()
        case .audioflow: await refreshSpeakers()
        case .wiim: await refreshMusic()
        }
        return worked
    }

    private func report(_ kind: DeviceKind, _ error: Error) {
        fail(kind, error)
        message = "\(kind.label): \(error.localizedDescription)"
    }

    /// Switches one amp zone and nothing else, for the Details tab. The Zones tab uses `setTV` and `setRoom`.
    public func setPower(_ on: Bool, in zone: AmpZone) async {
        guard !isBusy else { return }
        message = nil
        guard let amplifier else { return }
        isBusy = true
        defer { isBusy = false }
        volumeTarget[zone] = nil
        await act(.denon) {
            try await amplifier.setPower(on, in: zone)
            if on, zone == .two { try await lowerToMaximum(zone, amplifier) }
        }
    }

    // MARK: Rooms

    /// A room can be heard only when its speaker output and Zone 2 are both on.
    public func isRoomOn(_ room: SpeakerZone) -> Bool {
        pendingRooms[room.id]?.on ?? (room.isOn && amp[.two]?.isOn == true)
    }

    public var isTVOn: Bool { pendingRooms[0]?.on ?? (amp[.one]?.isOn == true) }

    /// The TV button has been tapped and the amp is still catching up.
    public var isTVSwitching: Bool { pendingRooms[0] != nil }

    /// What the TV is playing when it's on but not playing the WiiM, such as "TV Audio".
    public var otherTVSource: String? {
        guard isTVOn, let source = tvReturning?.source ?? amp[.one]?.source, source != .cblSat else { return nil }
        return inputs.first { $0.source == source }?.name ?? source.defaultName
    }

    /// Zone 2 is on but has no speakers to play through. Normally only happens if something was changed outside the app.
    public var isAmpOnWithNoRooms: Bool {
        !isBusy && pendingRooms.isEmpty && amp[.two]?.isOn == true && !zones.isEmpty && !zones.contains(where: \.isOn)
    }

    /// Whether the WiiM can be heard anywhere. True until the devices have answered, so nothing is claimed too early.
    public var isWiiMHeard: Bool {
        amp.isEmpty || playsWiiM(.one) || (playsWiiM(.two) && (zones.isEmpty || zones.contains(where: \.isOn)))
    }

    /// Turns one room on or off, and Zone 2 with the first and last room. Quick taps are done in order.
    public func setRoom(_ id: Int, on: Bool) async {
        await change(id, on: on) { await self.changeRoom(id, on: on) }
    }

    /// The TV button. If rooms are playing something else, the TV joins them instead of turning off.
    /// Goes by what the buttons show, so a room that's still switching counts as already switched.
    public func tapTV() async {
        let isApart = tvReturning != nil || !Self.isSameSource(amp[.one] ?? .init(), amp[.two] ?? .init())
        let canJoin = zones.contains(where: isRoomOn) && isApart
        await setTV(!isTVOn || canJoin)
    }

    /// Speaker outputs are selected, or the switch hasn't answered yet.
    private var hasRooms: Bool { zones.isEmpty || zones.contains(where: \.isOn) }

    /// Turns the TV on or off. Turning it on while rooms are playing gives it their source and volume. Turning it off again puts
    /// everything back as it was, so a TV that was already on with something else goes back to that. The rooms stay as they are.
    public func setTV(_ on: Bool) async {
        let back = on ? nil : tvBefore.flatMap { $0.joined == amp[.one]?.source ? $0.state : nil }
        tvReturning = back?.isOn == true ? back : nil
        await change(0, on: on || back?.isOn == true) { await self.changeTV(on) }
        if pendingRooms[0] == nil { tvReturning = nil }
    }

    /// How the TV was before it joined the rooms, and the source it joined them on. Saved, because the app may be closed in between.
    private struct TVBefore: Codable {
        var isOn: Bool, volume: Int, isMuted: Bool, source: AmpSource?, joined: AmpSource?
        var state: ZoneState { ZoneState(isOn: isOn, volume: volume, isMuted: isMuted, source: source) }
        init(_ state: ZoneState, joined: AmpSource?) {
            isOn = state.isOn; volume = state.volume; isMuted = state.isMuted; source = state.source
            self.joined = joined
        }
    }
    private var tvBefore: TVBefore? {
        get { defaults.data(forKey: "tvBefore").flatMap { try? JSONDecoder().decode(TVBefore.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "tvBefore") }
    }

    /// Puts back the TV's earlier source, volume and mute. The quieter of the two volumes covers the change.
    private func restoreTV(_ before: ZoneState, _ amplifier: any Amplifier) async throws {
        let now = try await amplifier.status(.one), level = min(before.volume, maximum(.one))
        if level < now.volume { try await reach(level, .one, amplifier) }
        if let source = before.source, source != now.source { try await amplifier.setSource(source, in: .one) }
        if level > now.volume { try await reach(level, .one, amplifier) }
        if before.isMuted != now.isMuted { try await amplifier.setMute(before.isMuted, in: .one) }
    }

    private func change(_ id: Int, on: Bool, _ work: @escaping @MainActor () async -> Void) async {
        taps += 1
        let tap = taps
        pendingRooms[id] = (on, tap)
        message = nil
        await inTurn(work)
        if pendingRooms[id]?.tap == tap { pendingRooms[id] = nil }
    }

    /// Runs one room change at a time, after any power change already under way.
    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let earlier = roomQueue
        let task = Task {
            await earlier?.value
            while isBusy { try? await Task.sleep(for: .milliseconds(100)) }
            isBusy = true
            await work()
            isBusy = false
        }
        roomQueue = task
        await task.value
    }

    private func changeTV(_ on: Bool) async {
        guard let amplifier else { return }
        let tv: ZoneState, rooms: ZoneState
        do { (tv, rooms) = (try await amplifier.status(.one), try await amplifier.status(.two)) } catch { return report(.denon, error) }
        volumeTarget[.one] = nil
        let before = tvBefore.flatMap { tv.isOn && $0.joined == tv.source ? $0.state : nil }
        await act(.denon) {
            if on {
                let hasCompany = rooms.isOn && hasRooms
                let joined = hasCompany && !Self.isSameSource(tv, rooms) ? rooms.source : nil
                if hasCompany, !tv.isOn || joined != nil { tvBefore = TVBefore(tv, joined: joined ?? tv.source) }
                if !tv.isOn { try await amplifier.setPower(true, in: .one) }
                // Volume first, so the music doesn't start louder than it is in the rooms.
                if !tv.isOn || joined != nil { try await matchVolume(.one, source: joined, amplifier) }
                if let joined { try await amplifier.setSource(joined, in: .one) }
            } else {
                tvBefore = nil
                // Put back while it's still on, because source commands can wake a zone that's off.
                var problem: Error?
                if let before { do { try await restoreTV(before, amplifier) } catch { problem = error } }
                if tv.isOn, before?.isOn != true { try await amplifier.setPower(false, in: .one) }
                if let problem { throw problem }
            }
        }
        // Nobody else was listening, so the music would play to an empty house.
        if !on, tv.isOn, tv.source == .cblSat, !rooms.isOn { await pauseIfPlaying() }
    }

    /// Gives a zone the same volume and mute as the other one, if that's on and playing the same source. If that's louder than either
    /// zone's maximum, both come down to it. `source` is what the zone is about to be set to, if that isn't done yet.
    private func matchVolume(_ zone: AmpZone, source: AmpSource? = nil, _ amplifier: any Amplifier) async throws {
        let other: AmpZone = zone == .one ? .two : .one
        let playing = try await amplifier.status(other)
        var mine = try await amplifier.status(zone)
        if let source { mine.source = source }
        guard playing.isOn, zone == .one ? Self.isSameSource(mine, playing) : Self.isSameSource(playing, mine) else {
            if zone == .two { try await lowerToMaximum(zone, amplifier) }
            return
        }
        let level = min(playing.volume, maximum(.one), maximum(.two))
        try await reach(level, zone, amplifier)
        if playing.volume != level { try await reach(level, other, amplifier) }
        if try await amplifier.status(zone).isMuted != playing.isMuted { try await amplifier.setMute(playing.isMuted, in: zone) }
    }

    private static func isSameSource(_ one: ZoneState, _ two: ZoneState) -> Bool {
        one.source == two.source || two.source == .followZone1
    }

    private func reach(_ level: Int, _ zone: AmpZone, _ amplifier: any Amplifier) async throws {
        // Checked each time, because the amp can ignore a volume command just after waking.
        for attempt in 1...8 {
            if try await amplifier.status(zone).volume == level { return }
            try await amplifier.setVolume(level, in: zone)
            // It usually works first time, so the first check is quick.
            try await Task.sleep(for: .milliseconds(attempt == 1 ? 150 : 500))
        }
        throw DeviceError.refused("Couldn't match the volume")
    }

    private func changeRoom(_ id: Int, on: Bool) async {
        guard let amplifier, let speakers else { return }
        // Asked fresh, because what's on screen can be a few seconds old.
        let selected: Set<Int>
        do { selected = try await selectedOutputs(speakers) } catch { return report(.audioflow, error) }
        let isAmpOn: Bool
        do { isAmpOn = try await amplifier.status(.two).isOn } catch {
            guard !on else { return report(.denon, error) }
            isAmpOn = true // Unknown. Trying to switch it off is the safe choice.
        }
        let heard = isAmpOn ? selected : []
        if on {
            if heard.isEmpty {
                guard await openRooms([id], isAmpOn: isAmpOn, amplifier, speakers) else { return }
            } else {
                guard await act(.audioflow, { _ = try await speakers.setZone(id, on: true) }) else { return }
            }
            switchingOff = nil
            lastRooms = heard.union([id])
        } else {
            let left = heard.subtracting([id])
            if isAmpOn, left.isEmpty {
                volumeTarget[.two] = nil
                await act(.denon) { try await amplifier.setPower(false, in: .two) }
                await pauseUnlessTVHasIt(amplifier)
            }
            // Done even if the amp didn't answer, because it still silences the room.
            guard await act(.audioflow, { _ = try await speakers.setZone(id, on: false) }) else { return }
            if heard.contains(id) { rememberSwitchingOff(from: heard, to: left) }
        }
    }

    private func selectedOutputs(_ speakers: any SpeakerSwitch) async throws -> Set<Int> {
        Set(try await speakers.zones().filter { $0.isEnabled && $0.isOn }.map(\.id))
    }

    /// Selects exactly these rooms and gets Zone 2 playing. While Zone 2 is off the speakers go first, so if they fail nothing
    /// starts in the wrong room. If it's already on with no rooms, the volume and source are put right before anyone can hear it.
    private func openRooms(_ rooms: Set<Int>, isAmpOn: Bool, source: AmpSource? = nil, _ amplifier: any Amplifier, _ speakers: any SpeakerSwitch) async -> Bool {
        func select() async -> Bool {
            await act(.audioflow) { _ = try await speakers.setAll(on: rooms) }
        }
        if !isAmpOn { guard await select() else { return false } }
        volumeTarget[.two] = nil
        let ready = await act(.denon) {
            if !isAmpOn { try await amplifier.setPower(true, in: .two) }
            try await matchVolume(.two, source: source, amplifier)
            if let source, try await amplifier.status(.two).source != source { try await amplifier.setSource(source, in: .two) }
        }
        guard ready else { return false }
        return isAmpOn ? await select() : true
    }

    /// With the last room off nobody can hear the music, unless the TV is playing it.
    private func pauseUnlessTVHasIt(_ amplifier: any Amplifier) async {
        guard let tv = try? await amplifier.status(.one), !(tv.isOn && tv.source == .cblSat) else { return }
        await pauseIfPlaying()
    }

    private func pauseIfPlaying() async {
        guard let streamer, let now = try? await streamer.nowPlaying().playback, now == .playing || now == .loading else { return }
        await send(.pause)
    }

    /// The rooms Play turns on. Living room until the app has some to remember.
    private var lastRooms: Set<Int> {
        get { Set(defaults.array(forKey: "lastRooms") as? [Int] ?? [1]) }
        set { defaults.set(newValue.sorted(), forKey: "lastRooms") }
    }

    /// Rooms switched off one after another count as used together, so Play brings them all back, not just the final one.
    private func rememberSwitchingOff(from heard: Set<Int>, to left: Set<Int>) {
        let recent = switchingOff.flatMap { Date.now.timeIntervalSince($0.at) < togetherFor ? $0.rooms : nil }
        let rooms = recent ?? heard
        switchingOff = (rooms, .now)
        lastRooms = left.isEmpty ? rooms : left
    }
    @ObservationIgnored var togetherFor: TimeInterval = 60

    /// Starting music turns on the rooms used last, set to the WiiM, so it can be heard. If any room is already on, someone may be
    /// listening to something else, so nothing changes. The same goes if the TV already has the music.
    private func wakeRooms() async {
        await inTurn { [self] in
            guard let amplifier, let speakers else { return }
            let two: ZoneState, tv: ZoneState
            do { (two, tv) = (try await amplifier.status(.two), try await amplifier.status(.one)) } catch { return report(.denon, error) }
            if tv.isOn, tv.source == .cblSat { return }
            let outputs: [SpeakerZone]
            do { outputs = try await speakers.zones().filter(\.isEnabled) } catch { return report(.audioflow, error) }
            if two.isOn, outputs.contains(where: \.isOn) { return }
            var rooms = lastRooms.intersection(outputs.map(\.id))
            if rooms.isEmpty, let first = outputs.first { rooms = [first.id] }
            guard !rooms.isEmpty else { return }
            if await openRooms(rooms, isAmpOn: two.isOn, source: .cblSat, amplifier, speakers) { switchingOff = nil }
        }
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

    // MARK: One volume

    private var onZones: [AmpZone] { AmpZone.allCases.filter { amp[$0]?.isOn == true } }
    public var isAnythingOn: Bool { !onZones.isEmpty }

    /// Whether the TV and rooms are both on but playing different things. The shared volume then leaves one of them alone.
    var isSplit: Bool {
        guard let one = amp[.one], let two = amp[.two], one.isOn, two.isOn else { return false }
        return !Self.isSameSource(one, two)
    }

    /// What the shared volume and mute control: everything that's on if it's all playing the same source. Otherwise whichever has the WiiM, or the rooms if neither does.
    var volumeZones: [AmpZone] {
        guard isSplit else { return onZones }
        return !hasRooms || (playsWiiM(.one) && !playsWiiM(.two)) ? [.one] : [.two]
    }

    /// The two ends differ only if zones playing the same source were set apart on the Details tab or outside the app.
    public var sharedVolume: ClosedRange<Int>? {
        let levels = volumeZones.compactMap { amp[$0]?.volume }
        guard let low = levels.min(), let high = levels.max() else { return nil }
        return low...high
    }
    public var sharedMaximum: Int { volumeZones.map(maximum).min() ?? maximum(.two) }
    public var isAllMuted: Bool { isAnythingOn && volumeZones.allSatisfy { amp[$0]?.isMuted == true } }

    public func setSharedVolume(_ value: Int) {
        let target = min(value, sharedMaximum)
        for zone in volumeZones { setVolume(target, in: zone) }
    }

    /// One step up or down, for the phone's volume buttons. Does nothing while the amp is switching, like the slider.
    /// Returns the new volume, or nil if nothing moved.
    @discardableResult public func stepSharedVolume(_ step: Int) -> Int? {
        guard !isBusy, let now = sharedVolume?.lowerBound else { return nil }
        let next = min(max(now + step, 0), sharedMaximum)
        setSharedVolume(next)
        return next
    }

    public func toggleSharedMute() async {
        guard let amplifier else { return }
        let zones = volumeZones, mute = !isAllMuted
        await act(.denon) { for zone in zones { try await amplifier.setMute(mute, in: zone) } }
    }

    public func setSource(_ source: AmpSource, in zone: AmpZone) async {
        guard let amplifier else { return }
        await act(.denon) { try await amplifier.setSource(source, in: zone) }
    }

    public func toggleMute(_ zone: AmpZone) async {
        guard let amplifier, let muted = amp[zone]?.isMuted else { return }
        await act(.denon) { try await amplifier.setMute(!muted, in: zone) }
    }

    /// Switches one speaker output and nothing else. Rooms use `setRoom`.
    public func setSpeaker(_ id: Int, on: Bool) async {
        guard let speakers else { return }
        if let i = zones.firstIndex(where: { $0.id == id }) { zones[i].isOn = on }
        await act(.audioflow) { _ = try await speakers.setZone(id, on: on) }
    }

    /// Play and presets also turn rooms on. Each happens even if the other fails.
    public func music(_ command: StreamerCommand) async {
        switch command {
        case .resume, .preset:
            async let zone: Void = wakeRooms()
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
        async let zone: Void = wakeRooms()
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
        async let zone: Void = wakeRooms()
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
            // The other zone may still be catching up, and reading it now would show its old volume.
            if volumeTask.isEmpty { await refreshAmp() }
        }
    }
}
