import AudioMasterKit
import SwiftUI

@main
struct AudioMasterApp: App {
    @State private var model = AudioModel()
    @State private var sub = Subwoofer(link: Self.link)

    var body: some Scene {
        WindowGroup { RemoteView(model: model, sub: sub) }
    }

    @MainActor private static var link: any SubwooferLink {
        #if targetEnvironment(simulator)
        // Simulators have no Bluetooth, so tests can ask for a pretend sub, and choose one of its presets to be empty.
        let defaults = UserDefaults.standard
        return PretendSubwoofer(isAwake: defaults.bool(forKey: "pretendSub"), emptyPreset: defaults.object(forKey: "pretendEmptyPreset").map { _ in defaults.integer(forKey: "pretendEmptyPreset") })
        #else
        return BluetoothSubwoofer()
        #endif
    }
}
