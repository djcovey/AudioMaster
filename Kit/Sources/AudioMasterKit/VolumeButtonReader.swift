/// Works out volume button presses from the phone's own volume, because iOS doesn't tell apps about the buttons.
/// After each press the phone's volume is put back, so it never reaches the end, where presses stop being noticed.
public struct VolumeButtonReader: Sendable {
    /// Where the phone's volume is kept while the buttons control the amp.
    public private(set) var resting: Float
    private var last: Float
    private var isGoingBack = false

    public init(phoneVolume: Float) {
        last = phoneVolume
        resting = Self.awayFromEnds(phoneVolume)
    }

    private static func awayFromEnds(_ volume: Float) -> Float { min(max(volume, 0.2), 0.8) }

    /// Returns 1 for up, -1 for down, or 0 if this wasn't a press.
    public mutating func read(_ volume: Float) -> Int {
        let moved = volume - last
        last = volume
        if isGoingBack, abs(volume - resting) < 0.01 {
            isGoingBack = false
            return 0
        }
        // One press moves it by a sixteenth. A bigger jump is something else, such as headphones connecting, which have their own volume.
        if abs(moved) > 0.13 {
            resting = Self.awayFromEnds(volume)
            isGoingBack = false
            return 0
        }
        guard abs(moved) > 0.001 else { return 0 }
        isGoingBack = true
        return moved > 0 ? 1 : -1
    }

    /// Call when the app itself moves the phone's volume to `resting`.
    public mutating func willGoBack() { isGoingBack = abs(last - resting) >= 0.01 }
}
