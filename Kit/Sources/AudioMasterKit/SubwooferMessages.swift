import Foundation

/// The messages an SVS subwoofer uses over Bluetooth. SVS doesn't publish them. They were worked out by the pySVS project (github.com/logon84/pySVS).
/// Only reading, setting the volume, and loading or saving a preset can be built here, so the app can't change anything else.
enum SubwooferMessage {
    static let settingsSize = 52
    static let nameSize = 8

    /// Memory the sub can be asked for: 4 is the current settings, 5-7 the three presets, 8-10 their names.
    static func read(_ area: Int, size: Int) -> Data { frame([0xF1, 0x1F], little(area, 4) + little(0, 2) + little(size, 2)) }

    /// In whole decibels, 0 or below. The sub counts in tenths.
    static func volume(_ decibels: Int) -> Data {
        let tenths = Int(UInt16(bitPattern: Int16(min(max(decibels, SubwooferSettings.quietest), 0) * 10)))
        return frame([0xF0, 0x1F], little(4, 4) + little(SubwooferSettings.volumeIndex * 2, 2) + little(2, 2) + little(tenths, 2))
    }

    /// 1-3 are the owner's presets, and 4 is the factory default.
    static func load(_ preset: Int) -> Data {
        precondition((1...4).contains(preset)) // 5 and up would save instead.
        return frame([0x07, 0x04], little(0x17 + preset, 4) + little(1, 2) + little(0, 2))
    }

    /// Stores all of the sub's current settings in a preset, not only the volume.
    static func save(_ preset: Int) -> Data {
        precondition((1...3).contains(preset))
        return frame([0x07, 0x04], little(0x1B + preset, 4) + little(1, 2) + little(0, 2))
    }

    static func frame(_ type: [UInt8], _ body: [UInt8]) -> Data {
        let start = [0xAA] + type + little(body.count + 7, 2) + body
        return Data(start + little(Int(checksum(start)), 2))
    }

    static func little(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> (8 * $0) & 0xFF) } }

    /// CRC-16/XMODEM.
    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        bytes.reduce(into: UInt16(0)) { crc, byte in
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 == 0 ? crc << 1 : (crc << 1) ^ 0x1021 }
        }
    }
}

/// Part of the sub's memory, from one of its replies.
struct SubwooferReply: Equatable {
    let area: Int
    let offset: Int
    let bytes: [UInt8]
}

/// Puts replies back together. One can be split over several Bluetooth packets, and a packet can hold the end of one and the start of the next.
struct SubwooferReader {
    private var pending: [UInt8] = []

    mutating func read(_ data: Data) -> [SubwooferReply] {
        pending += data
        var replies: [SubwooferReply] = []
        while let start = pending.firstIndex(of: 0xAA) {
            pending.removeFirst(start)
            guard pending.count >= 5 else { return replies }
            let length = Int(pending[3]) | Int(pending[4]) << 8
            guard (7...300).contains(length) else { pending.removeFirst(); continue }
            guard pending.count >= length else { return replies }
            let frame = Array(pending[..<length])
            guard SubwooferMessage.little(Int(SubwooferMessage.checksum(Array(frame.dropLast(2)))), 2) == Array(frame.suffix(2)) else {
                pending.removeFirst()
                continue
            }
            pending.removeFirst(length)
            if let reply = Self.parse(frame) { replies.append(reply) }
        }
        pending = []
        return replies
    }

    private static func parse(_ frame: [UInt8]) -> SubwooferReply? {
        // 5 bytes of header, 4 of flags, then the area, offset and size.
        guard frame[1] == 0xF2, frame.count >= 19 else { return nil }
        let size = Int(frame[15]) | Int(frame[16]) << 8
        guard frame.count >= 19 + size else { return nil }
        return SubwooferReply(area: Int(frame[9]) | Int(frame[10]) << 8, offset: Int(frame[13]) | Int(frame[14]) << 8, bytes: Array(frame[17..<17 + size]))
    }
}

/// The current settings, or those held in a preset, as the sub stores them: 26 numbers in tenths.
struct SubwooferSettings: Equatable {
    static let quietest = -60
    static let volumeIndex = 22
    private static let filterIndex = 5
    var values: [Int]

    init?(_ bytes: [UInt8]) {
        guard bytes.count == SubwooferMessage.settingsSize else { return nil }
        values = Self.numbers(bytes)
    }
    static func numbers(_ bytes: [UInt8]) -> [Int] {
        stride(from: 0, to: bytes.count - 1, by: 2).map { Int(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) }
    }

    var volume: Int { Int((Double(values[Self.volumeIndex]) / 10).rounded()) }
    /// Everything that shapes the sound except the volume. The first four are the display and standby settings.
    var sound: [Int] { values.indices.filter { $0 >= 4 && $0 != Self.volumeIndex }.map { values[$0] } }
    /// A preset that was never saved holds blank memory. Loading one wipes the sub's settings and puts the volume near its maximum.
    var isUsable: Bool {
        (300...2000).contains(values[Self.filterIndex]) && (Self.quietest * 10...0).contains(values[Self.volumeIndex]) && values[Self.volumeIndex] != -1
    }

    mutating func update(offset: Int, bytes: [UInt8]) {
        for (step, value) in Self.numbers(bytes).enumerated() where values.indices.contains(offset / 2 + step) { values[offset / 2 + step] = value }
    }
}
