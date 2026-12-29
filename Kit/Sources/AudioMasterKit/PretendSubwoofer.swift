#if DEBUG
import Foundation

/// Stands in for the real sub in tests and in the simulator, which has no Bluetooth. It answers in the same bytes, split the same way.
@MainActor
public final class PretendSubwoofer: SubwooferLink {
    public var onData: (Data) -> Void = { _ in }
    public var onLost: () -> Void = {}
    public var isAwake: Bool
    var ignoresChanges = false
    var isSilent = false
    private(set) var isOpen = false
    private(set) var opened = 0
    /// Volumes set, and presets loaded and saved.
    private(set) var changes: [String] = []
    /// The current settings are 4, the presets 5 to 7 and the factory settings 0.
    var memory: [Int: [Int]]
    var names = ["MOVIE", "MUSIC", "CUSTOM"]

    /// Settings read from an SB-2000 Pro. Movie and Custom are the same, and Music has its own EQ.
    static func values(volume: Int, music: Bool = false) -> [Int] {
        let eq = music ? [10, 630, 20, 24, 10, 630, 10, 20] : [0, 500, 0, 10, 0, 500, 0, 10]
        return [0, 100, 20, 20, 0, 800, 120] + eq + [0, 500, 0, 10, 0, 250, 120, volume * 10, 0, 0, 200]
    }
    static let blank = Array(repeating: -1, count: 26)

    public init(isAwake: Bool = true, emptyPreset: Int? = nil) {
        self.isAwake = isAwake
        memory = [4: Self.values(volume: -16, music: true), 5: Self.values(volume: -10), 6: Self.values(volume: -10, music: true),
                  7: Self.values(volume: -10), 0: Self.values(volume: -20)]
        if let emptyPreset { memory[4 + emptyPreset] = Self.blank }
    }

    public func open() async throws {
        try await Task.sleep(for: .milliseconds(20))
        guard isAwake else { throw SubwooferError.notFound }
        isOpen = true
        opened += 1
    }
    public func close() { isOpen = false }

    func fallAsleep() {
        isAwake = false
        isOpen = false
        onLost()
    }

    /// Someone turning the knob on the sub itself.
    func turnKnob(to volume: Int) {
        memory[4]![22] = volume * 10
        reply(4, offset: 44, Self.bytes([volume * 10]))
    }

    public func send(_ message: Data) throws {
        guard isOpen else { throw SubwooferError.lost }
        let m = Array(message)
        let area = Int(m[5]), size = Int(m[11])
        switch m[1] {
        case 0xF1:
            if isSilent { return }
            if area >= 8 { return reply(area, Array((Array(names[area - 8].utf8) + Array(repeating: 0, count: 8)).prefix(8))) }
            reply(area, Array(Self.bytes(memory[area]!).prefix(size)))
        case 0xF0:
            let volume = SubwooferSettings.numbers(Array(m[13..<15]))[0]
            changes.append("volume \(volume / 10)")
            if !ignoresChanges { memory[4]![Int(m[9]) / 2] = volume }
        default:
            if area > 0x1B {
                changes.append("save \(area - 0x1B)")
                if !ignoresChanges { memory[4 + area - 0x1B] = memory[4]! }
                return
            }
            let preset = area - 0x17
            changes.append("load \(preset)")
            if !ignoresChanges { memory[4] = memory[preset == 4 ? 0 : 4 + preset]! }
        }
    }

    private static func bytes(_ values: [Int]) -> [UInt8] { values.flatMap { SubwooferMessage.little(Int(UInt16(bitPattern: Int16($0))), 2) } }

    private func reply(_ area: Int, offset: Int = 0, _ bytes: [UInt8]) {
        let frame = Array(SubwooferMessage.frame([0xF2, 0], [0, 0, 0, 0] + SubwooferMessage.little(area, 4) + SubwooferMessage.little(offset, 2)
            + SubwooferMessage.little(bytes.count, 2) + bytes))
        Task {
            for start in stride(from: 0, to: frame.count, by: 20) { onData(Data(frame[start..<min(start + 20, frame.count)])) }
        }
    }
}
#endif
