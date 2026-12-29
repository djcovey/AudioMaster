import AudioMasterKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AudioModel
    @Bindable var sub: Subwoofer
    @Environment(\.dismiss) private var dismiss
    @AppStorage("svsShortcut") private var usesShortcut = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(DeviceKind.allCases, id: \.self) { kind in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(kind == .audioflow ? "Audioflow" : kind.label) {
                                TextField("Use default", text: address(kind))
                                    .multilineTextAlignment(.trailing)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                            status(model.health[kind] ?? .unknown)
                        }
                    }
                    Button("Test connections") { Task { model.connect(); await model.refresh() } }
                    Button { Task { await model.findDevices() } } label: {
                        HStack {
                            Text("Find devices")
                            if model.isSearching { Spacer(); ProgressView() }
                        }
                    }
                } header: { Text("Devices") } footer: {
                    Text("Your static addresses are built in. Clear a box to go back to its default. Find devices is only needed if an address changes.")
                }
                .disabled(model.isSearching || model.isBusy)
                Section {
                    ForEach(AmpZone.allCases, id: \.self) { zone in
                        Stepper("\(model.name(zone)): \(model.maximum(zone))", value: maximum(zone), in: 10...98)
                    }
                    Stepper("Subwoofer: \(sub.maximum) dB", value: $sub.maximum, in: -40...0)
                } header: { Text("Maximum volume") } footer: { Text("The app never sets anything louder than this. For the subwoofer, 0 dB is the loudest.") }
                Section {
                    TextField("Paste your Google key", text: $model.searchKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: { Text("Music search") } footer: {
                    Text("Lets the Music tab find songs on YouTube and play them on the WiiM. Without a key, search opens WiiM Home instead.")
                }
                Section {
                    Toggle("Open with a shortcut", isOn: $usesShortcut)
                } header: { Text("SVS app") } footer: {
                    Text("Other apps can't open the SVS app directly. To skip its App Store page, make a shortcut named Open SVS in Apple's Shortcuts app with the Open App action, then turn this on.")
                }
                Section("Zone names") {
                    ForEach(AmpZone.allCases, id: \.self) { zone in
                        LabeledContent("Amp zone \(zone.rawValue)") {
                            TextField(zone.defaultName, text: ampName(zone)).multilineTextAlignment(.trailing)
                        }
                    }
                }
                if !model.zones.isEmpty {
                    Section("Speaker names") {
                        ForEach(model.zones) { zone in
                            LabeledContent("Output \(zone.letter)") {
                                TextField(zone.name, text: name(zone)).multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color("PageBackground"))
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { model.connect(); dismiss(); Task { await model.refresh() } }
            }
        }
    }

    private func address(_ kind: DeviceKind) -> Binding<String> {
        Binding(get: { model.addresses[kind] ?? "" }, set: { model.addresses[kind] = $0 })
    }
    /// Kept short so the name fits in its button and headings.
    private func ampName(_ zone: AmpZone) -> Binding<String> {
        Binding(get: { model.ampZoneNames[zone] ?? zone.defaultName }, set: { model.ampZoneNames[zone] = String($0.prefix(14)) })
    }
    private func maximum(_ zone: AmpZone) -> Binding<Int> {
        Binding(get: { model.maximum(zone) }, set: { model.maxVolume[zone] = $0 })
    }
    private func name(_ zone: SpeakerZone) -> Binding<String> {
        Binding(get: { model.zoneNames[String(zone.id)] ?? "" }, set: { model.zoneNames[String(zone.id)] = $0 })
    }
    @ViewBuilder private func status(_ health: DeviceHealth) -> some View {
        switch health {
        case .unknown: Text("Checking…").font(.caption).foregroundStyle(.secondary)
        case .ok: Text("Connected").font(.caption).foregroundStyle(.green)
        case .problem(let why): Text(why).font(.caption).foregroundStyle(.red)
        }
    }
}
