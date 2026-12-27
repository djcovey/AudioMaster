import AudioMasterKit
import SwiftUI

/// What the amp and speaker switch themselves report, with a control for each part on its own. For fine tuning, and for putting things right if they get out of step.
struct StatusSection: View {
    let model: AudioModel

    var body: some View {
        ForEach(AmpZone.allCases, id: \.self) { zone in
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
                            .accessibilityIdentifier("statusSource\(zone.rawValue)")
                            .disabled(!state.isOn || model.isBusy)
                        }
                        HStack {
                            Text("Volume")
                            Spacer()
                            Text(state.isMuted ? "\(state.volume), muted" : "\(state.volume)").monospacedDigit().foregroundStyle(.secondary)
                                .accessibilityIdentifier("statusVolume\(zone.rawValue)")
                        }
                        VolumeRow(name: "Amp Zone \(zone.rawValue)", volume: state.volume, maximum: model.maximum(zone), isMuted: state.isMuted,
                                  isOn: state.isOn, set: { model.setVolume($0, in: zone) }) { Task { await model.toggleMute(zone) } }
                            .disabled(model.isBusy)
                    }
                }
            }
        }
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
        Text("Each control here changes only that one thing. To hear a room, its output and Amp Zone 2 both need to be on.")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
    }

    private func source(_ state: ZoneState, _ zone: AmpZone) -> String {
        guard let source = state.source else { return "Unknown" }
        return model.inputs(for: zone).first { $0.source == source }?.name ?? source.defaultName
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
