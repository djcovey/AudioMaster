import Foundation
import Observation

/// A connection to the sub. The Bluetooth one and the pretend one both implement this.
@MainActor
public protocol SubwooferLink: AnyObject {
    var onData: (Data) -> Void { get set }
    /// Called when the connection is lost, but not after `close`.
    var onLost: () -> Void { get set }
    /// Returns once messages can be sent.
    func open() async throws
    func send(_ message: Data) throws
    func close()
}

public enum SubwooferError: LocalizedError, Equatable {
    case notFound, bluetoothOff, notAllowed, noBluetooth, lost, noReply, emptyPreset, otherSound(String), notSaved, ignored(String)
    public var errorDescription: String? {
        switch self {
        case .notFound: "Can't find the subwoofer. It may be asleep, out of Bluetooth range, or connected to the SVS app."
        case .bluetoothOff: "Bluetooth is off on this iPhone"
        case .notAllowed: "Turn on Bluetooth for AudioMaster in the iPhone's Settings app"
        case .noBluetooth: "Bluetooth isn't available"
        case .lost: "Lost the connection to the subwoofer"
        case .noReply: "The subwoofer didn't reply"
        case .emptyPreset: "Nothing is saved in that preset, so it wasn't loaded"
        case .otherSound(let name): "Tap \(name) first, then set the volume and hold it again. Saving now would replace its other settings too."
        case .notSaved: "The subwoofer didn't save the volume"
        case .ignored(let what): "The subwoofer didn't change its \(what)"
        }
    }
}

public struct SubwooferPreset: Equatable, Identifiable, Sendable {
    public static let factory = 4
    public let id: Int
    public let name: String
    /// False if nothing has been saved in it.
    public let isUsable: Bool
}

/// The SVS subwoofer. It accepts one connection at a time, so this stays connected only while its card is on screen.
@MainActor @Observable
public final class Subwoofer {
    public static let quietest = SubwooferSettings.quietest
    public private(set) var health = DeviceHealth.unknown
    public private(set) var presets: [SubwooferPreset] = []
    /// The preset being loaded or saved.
    public private(set) var loading: Int?
    public var message: String?
    /// The loudest the app will set it, in decibels.
    public var maximum: Int { didSet { defaults.set(maximum, forKey: "subMaximum") } }

    private var settings: SubwooferSettings?
    private var saved: [Int: SubwooferSettings] = [:]
    private var wantedVolume: Int?
    private var lastLoaded: Int? { didSet { defaults.set(lastLoaded, forKey: "subLastPreset") } }
    /// The factory settings can't be read directly, so they are remembered when loaded.
    private var factorySound: [Int]? { didSet { defaults.set(factorySound, forKey: "subFactorySound") } }

    @ObservationIgnored private let link: any SubwooferLink
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let replyLimit: Duration
    @ObservationIgnored private let settle: Duration
    @ObservationIgnored private var reader = SubwooferReader()
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var volumeTask: Task<Void, Never>?
    @ObservationIgnored private var waiting: (area: Int, size: Int, number: Int, resume: CheckedContinuation<[UInt8], any Error>)?
    @ObservationIgnored private var requests = 0
    @ObservationIgnored private var isTalking = false
    @ObservationIgnored private var isLost = false

    public init(link: any SubwooferLink, defaults: UserDefaults = .standard, replyLimit: Duration = .seconds(3), settle: Duration = .milliseconds(600)) {
        self.link = link; self.defaults = defaults; self.replyLimit = replyLimit; self.settle = settle
        maximum = defaults.object(forKey: "subMaximum") as? Int ?? -10
        lastLoaded = defaults.object(forKey: "subLastPreset") as? Int
        factorySound = defaults.array(forKey: "subFactorySound") as? [Int]
        link.onData = { [weak self] in self?.receive($0) }
        link.onLost = { [weak self] in self?.lost() }
    }

    public var volume: Int? { wantedVolume ?? settings?.volume }
    /// The preset whose saved sound matches the current one, whatever the volume. The sub doesn't say which was loaded.
    /// Nil if none matches, or if several do and none of them was the last one chosen here.
    public var activePreset: Int? {
        let matches = matchingPresets
        return matches.count == 1 ? matches[0] : matches.first { $0 == lastLoaded }
    }
    /// True if loading a preset would lose settings that aren't saved in any of them.
    public var hasUnsavedSettings: Bool { settings != nil && matchingPresets.isEmpty }
    private var matchingPresets: [Int] {
        guard let sound = settings?.sound else { return [] }
        let known = saved.filter(\.value.isUsable).mapValues(\.sound).merging(factorySound.map { [SubwooferPreset.factory: $0] } ?? [:]) { first, _ in first }
        return known.filter { $0.value == sound }.keys.sorted()
    }

    // MARK: Connection

    /// Connects, and keeps trying until `close`.
    public func open() {
        guard run == nil else { return }
        health = .unknown
        message = nil
        run = Task {
            while !Task.isCancelled {
                do {
                    isLost = false
                    reader = SubwooferReader()
                    try await link.open()
                    try Task.checkCancellation()
                    try await readEverything()
                    try Task.checkCancellation()
                    health = .ok
                    while !Task.isCancelled, !isLost { try await Task.sleep(for: .milliseconds(200)) }
                    if !Task.isCancelled { throw SubwooferError.lost }
                } catch {
                    guard !Task.isCancelled else { return }
                    link.close()
                    forget()
                    health = .problem(error.localizedDescription)
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    /// Lets go of the sub, so the SVS app can connect to it.
    public func close() {
        run?.cancel()
        run = nil
        link.close()
        finishWaiting(.failure(CancellationError()))
        forget()
        health = .unknown
    }

    private func forget() {
        volumeTask?.cancel()
        volumeTask = nil
        wantedVolume = nil
        loading = nil
        settings = nil
        saved = [:]
        presets = []
    }

    private func lost() {
        isLost = true
        finishWaiting(.failure(SubwooferError.lost))
    }

    // MARK: Reading

    private func readEverything() async throws {
        try await readSettings()
        var found: [SubwooferPreset] = []
        for id in 1...3 {
            let contents = SubwooferSettings(try await ask(4 + id, SubwooferMessage.settingsSize))
            saved[id] = contents
            let name = String(decoding: try await ask(7 + id, SubwooferMessage.nameSize).prefix { $0 != 0 && $0 != 0xFF }, as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            found.append(SubwooferPreset(id: id, name: name.isEmpty ? "Preset \(id)" : name, isUsable: contents?.isUsable ?? false))
        }
        presets = found + [SubwooferPreset(id: SubwooferPreset.factory, name: "Default", isUsable: true)]
    }

    private func readSettings() async throws { settings = SubwooferSettings(try await ask(4, SubwooferMessage.settingsSize)) }

    /// Reads it all again, such as when the page is pulled down.
    public func refresh() async {
        guard health == .ok, loading == nil, wantedVolume == nil else { return }
        do { try await readEverything() } catch { report(error) }
    }

    /// Asks one question at a time, because replies don't say which question they answer.
    private func ask(_ area: Int, _ size: Int) async throws -> [UInt8] {
        while isTalking { try await Task.sleep(for: .milliseconds(20)) }
        try Task.checkCancellation()
        if isLost { throw SubwooferError.lost }
        isTalking = true
        defer { isTalking = false }
        requests += 1
        let number = requests
        return try await withCheckedThrowingContinuation { resume in
            waiting = (area, size, number, resume)
            do { try link.send(SubwooferMessage.read(area, size: size)) } catch { return finishWaiting(.failure(error)) }
            Task {
                try? await Task.sleep(for: replyLimit)
                if waiting?.number == number { finishWaiting(.failure(SubwooferError.noReply)) }
            }
        }
    }

    private func finishWaiting(_ result: Result<[UInt8], any Error>) {
        guard let resume = waiting?.resume else { return }
        waiting = nil
        resume.resume(with: result)
    }

    private func receive(_ data: Data) {
        for reply in reader.read(data) {
            // It also reports changes made on its own panel without being asked.
            if reply.area == 4 { settings?.update(offset: reply.offset, bytes: reply.bytes) }
            if let waiting, waiting.area == reply.area, reply.offset == 0, waiting.size == reply.bytes.count { finishWaiting(.success(reply.bytes)) }
        }
    }

    // MARK: Changing

    /// Shows the new volume at once. While a slider moves, only the latest value is sent.
    public func setVolume(_ volume: Int) {
        guard health == .ok, loading == nil else { return }
        let next = min(max(volume, Self.quietest), maximum)
        guard next != self.volume else { return }
        message = nil
        wantedVolume = next
        guard volumeTask == nil else { return }
        volumeTask = Task {
            do {
                var sent: Int?
                while let wanted = wantedVolume, wanted != sent {
                    try link.send(SubwooferMessage.volume(wanted))
                    sent = wanted
                    try await Task.sleep(for: .milliseconds(200))
                    guard wantedVolume == sent else { continue }
                    try await readSettings()
                    if wantedVolume == sent, settings?.volume != sent { throw SubwooferError.ignored("volume") }
                }
            } catch { if !Task.isCancelled { report(error) } }
            guard !Task.isCancelled else { return }
            wantedVolume = nil
            volumeTask = nil
        }
    }

    /// Replaces the sub's settings with a preset's, including its volume, then brings the volume down if it's above the maximum.
    public func load(_ preset: Int) async {
        guard health == .ok, loading == nil, volumeTask == nil, presets.contains(where: { $0.id == preset }) else { return }
        loading = preset
        message = nil
        let session = run
        do {
            var expected: SubwooferSettings?
            if preset != SubwooferPreset.factory {
                // Read again just before, because the SVS app may have changed it.
                expected = SubwooferSettings(try await ask(4 + preset, SubwooferMessage.settingsSize))
                saved[preset] = expected
                guard let expected, expected.isUsable else { throw SubwooferError.emptyPreset }
            }
            try link.send(SubwooferMessage.load(preset))
            var isLoaded = false
            for _ in 1...4 where !isLoaded {
                try await Task.sleep(for: settle)
                try await readSettings()
                isLoaded = expected == nil || (settings?.sound == expected?.sound && settings?.volume == expected?.volume)
            }
            guard isLoaded else { throw SubwooferError.ignored("preset") }
            if preset == SubwooferPreset.factory { factorySound = settings?.sound }
            lastLoaded = preset
            if let volume = settings?.volume, volume > maximum {
                try link.send(SubwooferMessage.volume(maximum))
                try await Task.sleep(for: .milliseconds(200))
                try await readSettings()
                if let now = settings?.volume, now > maximum { throw SubwooferError.ignored("volume") }
            }
        } catch { if run == session { report(error) } }
        if run == session { loading = nil }
    }

    /// The volume stored in a preset.
    public func savedVolume(_ preset: Int) -> Int? { saved[preset]?.volume }

    /// Whether saving to this preset would change nothing but its volume. If not, says why.
    public func canSaveVolume(to preset: Int) -> Bool {
        guard health == .ok, loading == nil, let name = presets.first(where: { $0.id == preset && $0.id != SubwooferPreset.factory })?.name else { return false }
        if matchingPresets.contains(preset) { return true }
        message = SubwooferError.otherSound(name).localizedDescription
        return false
    }

    /// Stores the current volume in a preset. The sub can only save everything at once, so this goes ahead only if the rest already matches.
    public func saveVolume(to preset: Int) async {
        // A volume change may still be on its way.
        for _ in 0..<50 where volumeTask != nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard volumeTask == nil, canSaveVolume(to: preset), let name = presets.first(where: { $0.id == preset })?.name else { return }
        loading = preset
        message = nil
        let session = run
        do {
            // Both are read again just before, because the SVS app or the sub's panel may have changed them.
            try await readSettings()
            let before = SubwooferSettings(try await ask(4 + preset, SubwooferMessage.settingsSize))
            saved[preset] = before
            guard let before, before.isUsable, let current = settings, current.isUsable, current.sound == before.sound else { throw SubwooferError.otherSound(name) }
            try link.send(SubwooferMessage.save(preset))
            var isSaved = false
            for _ in 1...4 where !isSaved {
                try await Task.sleep(for: settle)
                saved[preset] = SubwooferSettings(try await ask(4 + preset, SubwooferMessage.settingsSize))
                isSaved = saved[preset]?.volume == current.volume && saved[preset]?.sound == current.sound
            }
            guard isSaved else { throw SubwooferError.notSaved }
            lastLoaded = preset
        } catch { if run == session { report(error) } }
        if run == session { loading = nil }
    }

    private func report(_ error: any Error) {
        if !(error is CancellationError) { message = error.localizedDescription }
    }
}
