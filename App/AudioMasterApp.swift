import AudioMasterKit
import SwiftUI

@main
struct AudioMasterApp: App {
    @State private var model = AudioModel()

    var body: some Scene {
        WindowGroup { RemoteView(model: model) }
    }
}
