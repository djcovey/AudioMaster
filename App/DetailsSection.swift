import AudioMasterKit
import SwiftUI

/// The subwoofer, and what the amp and speaker switch themselves report, with a control for each part on its own. For fine tuning, and for putting things right if they get out of step.
struct DetailsSection: View {
    let model: AudioModel
    let sub: Subwoofer
    let reorder: () -> Void

    var body: some View {
        ForEach(model.detailsOrder) { kind in
            card(kind)
                .contentShape(.rect(cornerRadius: 20))
                .onLongPressGesture { if !SliderTouch.isActive { reorder() } }
                .accessibilityAction(named: "Reorder cards", reorder)
        }
        Text("Each amp and speaker control here changes only that one thing. To hear a room, its output and Amp Zone 2 both need to be on. Press and hold a card to change the order, or a subwoofer preset to save the volume to it.")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
    }

    @ViewBuilder private func card(_ kind: DetailsCard) -> some View {
        switch kind {
        case .subwoofer: SubwooferCard(sub: sub)
        case .zone1: AmpCard(model: model, zone: .one)
        case .zone2: AmpCard(model: model, zone: .two)
        case .speakers: SpeakerSwitchCard(model: model)
        }
    }
}

/// Shown after holding a card: every card as a row that can be dragged.
struct ReorderView: View {
    @Bindable var model: AudioModel
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.detailsOrder) { card in
                        Label(title(card), systemImage: icon(card)).font(.headline).padding(.vertical, 10)
                    }
                    .onMove { model.detailsOrder.move(fromOffsets: $0, toOffset: $1) }
                } footer: { Text("Drag the handles to change the order.") }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color("PageBackground"))
            .navigationTitle("Reorder Cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done", action: done) }
        }
    }

    private func title(_ card: DetailsCard) -> String {
        switch card {
        case .subwoofer: "Subwoofer"
        case .zone1: "Amp Zone 1: \(model.name(.one))"
        case .zone2: "Amp Zone 2: \(model.name(.two))"
        case .speakers: "Audioflow speaker switch"
        }
    }
    private func icon(_ card: DetailsCard) -> String {
        switch card {
        case .subwoofer: "hifispeaker.fill"
        case .zone1, .zone2: "slider.horizontal.3"
        case .speakers: "switch.2"
        }
    }
}

private struct AmpCard: View {
    let model: AudioModel
    let zone: AmpZone

    var body: some View {
        Card(spacing: 10) {
            Text("Amp Zone \(zone.rawValue): \(model.name(zone))").font(.headline)
            Reported(health: model.health[.denon] ?? .unknown) {
                if let state = model.amp[zone] {
                    Toggle("Power", isOn: Binding(get: { state.isOn }, set: { on in Task { await model.setPower(on, in: zone) } }))
                        .accessibilityLabel("Amp Zone \(zone.rawValue) power")
                        .disabled(model.isBusy)
                    HStack {
                        Text("Source")
                        Spacer()
                        SourceMenu(title: source(state, zone), inputs: model.inputs(for: zone), isSelected: { $0 == state.source }) { source in
                            Task { await model.setSource(source, in: zone) }
                        }
                        .accessibilityIdentifier("detailsSource\(zone.rawValue)")
                        .disabled(!state.isOn || model.isBusy)
                    }
                    HStack {
                        Text("Volume")
                        Spacer()
                        Text(state.isMuted ? "\(state.volume), muted" : "\(state.volume)").monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityIdentifier("detailsVolume\(zone.rawValue)")
                    }
                    VolumeRow(name: "Amp Zone \(zone.rawValue)", volume: state.volume, maximum: model.maximum(zone), isMuted: state.isMuted,
                              isOn: state.isOn, set: { model.setVolume($0, in: zone) }) { Task { await model.toggleMute(zone) } }
                        .disabled(model.isBusy)
                }
            }
        }
    }

    private func source(_ state: ZoneState, _ zone: AmpZone) -> String {
        guard let source = state.source else { return "Unknown" }
        return model.inputs(for: zone).first { $0.source == source }?.name ?? source.defaultName
    }
}

private struct SpeakerSwitchCard: View {
    let model: AudioModel

    var body: some View {
        Card(spacing: 10) {
            Text("Audioflow speaker switch").font(.headline)
            Reported(health: model.health[.audioflow] ?? .unknown) {
                ForEach(model.zones) { output in
                    Toggle("\(output.letter): \(model.displayName(output))",
                           isOn: Binding(get: { output.isOn }, set: { on in Task { await model.setSpeaker(output.id, on: on) } }))
                        .accessibilityLabel("Output \(output.letter)")
                        .disabled(model.isBusy)
                }
            }
        }
    }
}

/// Shows the values only while the device is answering, so old ones are never mistaken for current.
private struct Reported<Content: View>: View {
    let health: DeviceHealth
    @ViewBuilder let content: Content
    var body: some View {
        switch health {
        case .ok: content.tint(.accentColor)
        case .unknown: Text("Checking…").foregroundStyle(.secondary)
        case .problem(let why): Label(why, systemImage: "exclamationmark.circle.fill").font(.subheadline).foregroundStyle(.red)
        }
    }
}
