import AudioMasterKit
import SwiftUI

/// The SVS subwoofer's volume and presets. The rest of its settings are in the SVS app.
struct SubwooferCard: View {
    let sub: Subwoofer
    @Environment(\.openURL) private var openURL
    /// The preset waiting for a yes, because loading it would lose settings that aren't saved.
    @State private var asking: SubwooferPreset?
    /// The preset waiting for a yes to storing the current volume in it.
    @State private var saving: SubwooferPreset?
    @AppStorage("svsShortcut") private var usesShortcut = false

    var body: some View {
        Card(spacing: 12) {
            HStack {
                Text("Subwoofer").font(.headline)
                SubwooferSignal(health: sub.health)
                Spacer()
                if let volume = sub.volume, sub.health == .ok {
                    Text("\(volume) dB").monospacedDigit().foregroundStyle(.secondary).accessibilityIdentifier("subVolume")
                }
            }
            if sub.health == .ok {
                if let volume = sub.volume {
                    HStack(spacing: 12) {
                        Button("Subwoofer volume down", systemImage: "minus") { sub.setVolume(volume - 1) }
                            .disabled(volume <= Subwoofer.quietest)
                        Slider(value: Binding(get: { Double(min(volume, sub.maximum)) }, set: { sub.setVolume(Int($0.rounded())) }),
                               in: Double(Subwoofer.quietest)...Double(sub.maximum))
                            .gesture(SliderTouch())
                            .accessibilityLabel("Subwoofer volume")
                            .accessibilityValue("\(volume) decibels")
                        Button("Subwoofer volume up", systemImage: "plus") { sub.setVolume(volume + 1) }
                            .disabled(volume >= sub.maximum)
                    }
                    .labelStyle(CircleIcon())
                    .buttonStyle(.plain)
                    .disabled(sub.loading != nil)
                    HStack(spacing: 8) {
                        ForEach(sub.presets) { preset in
                            PresetButton(preset: preset, isActive: sub.activePreset == preset.id, isLoading: sub.loading == preset.id) {
                                if sub.hasUnsavedSettings { asking = preset } else { Task { await sub.load(preset.id) } }
                            } hold: {
                                if sub.canSaveVolume(to: preset.id) { saving = preset }
                            }
                        }
                    }
                    .disabled(sub.loading != nil)
                }
            }
            if let message = sub.message {
                Text(message).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("subMessage")
            }
            Button {
                sub.close() // It accepts one connection at a time, so the SVS app needs this one gone.
                openURL.openSVS(usingShortcut: usesShortcut) { opened in if !opened { sub.open() } }
            } label: {
                HStack {
                    Text("Open SVS app")
                    Spacer()
                    Image(systemName: "arrow.up.forward.app")
                }
                .frame(minHeight: 32)
                .contentShape(.rect)
            }
        }
        .sensoryFeedback(.impact, trigger: saving) { $1 != nil }
        .alert("Save \(sub.volume ?? 0) dB to \(saving?.name ?? "")?", isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), presenting: saving) { preset in
            Button("Save") { Task { await sub.saveVolume(to: preset.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            Text("It's \(sub.savedVolume(preset.id) ?? 0) dB now. Nothing else in the preset changes.")
        }
        .alert("Replace the current settings?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { preset in
            Button("Load \(preset.name)", role: .destructive) { Task { await sub.load(preset.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The subwoofer's current settings don't match any preset the app knows, so they would be lost. You can save them in the SVS app first.")
        }
    }
}

/// A small mark for the Bluetooth connection. Tapping it when there's no connection says why.
private struct SubwooferSignal: View {
    let health: DeviceHealth
    @State private var showsReason = false
    var body: some View {
        switch health {
        case .ok:
            mark("antenna.radiowaves.left.and.right").foregroundStyle(.green)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Subwoofer connected")
        case .unknown:
            HStack(spacing: 5) {
                mark("antenna.radiowaves.left.and.right")
                Text("Connecting…").font(.footnote)
            }
            .foregroundStyle(.secondary)
        case .problem(let why):
            Button { showsReason = true } label: {
                HStack(spacing: 5) {
                    mark("antenna.radiowaves.left.and.right.slash")
                    Text("Not connected").font(.footnote)
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Says why")
            .alert("Subwoofer not connected", isPresented: $showsReason) { Button("OK") {} } message: { Text(why) }
        }
    }
    private func mark(_ name: String) -> some View { Image(systemName: name).font(.footnote) }
}

private struct PresetButton: View {
    let preset: SubwooferPreset
    let isActive: Bool
    let isLoading: Bool
    let load: () -> Void
    let hold: () -> Void
    var body: some View {
        Button(action: load) {
            Text(preset.name).font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.6)
                .opacity(isLoading ? 0 : 1)
                .overlay { if isLoading { ProgressView() } }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .background(isActive ? Color.accentColor : Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(TapOrHold(hold: hold))
        .accessibilityAction(named: "Save the volume to this preset", hold)
        .disabled(!preset.isUsable)
        .opacity(preset.isUsable ? 1 : 0.4)
        .accessibilityLabel("\(preset.name) preset")
        .accessibilityValue(!preset.isUsable ? "Empty" : isLoading ? "Loading" : isActive ? "Selected" : "")
    }
}

/// Does one thing on a tap and another on a hold. An ordinary button would also count the end of a hold as a tap.
private struct TapOrHold: PrimitiveButtonStyle {
    let hold: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .onTapGesture(perform: configuration.trigger)
            .onLongPressGesture(perform: hold)
    }
}

extension OpenURLAction {
    /// The SVS app has no link that opens it. A shortcut made by the owner can, and otherwise its App Store page has an Open button.
    @MainActor func openSVS(usingShortcut: Bool, _ done: @escaping @MainActor (Bool) -> Void) {
        let link = usingShortcut ? "shortcuts://run-shortcut?name=Open%20SVS" : "https://apps.apple.com/app/svs/id1148462104"
        self(URL(string: link)!) { done($0) }
    }
}
