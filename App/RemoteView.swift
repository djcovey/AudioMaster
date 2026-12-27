import AudioMasterKit
import SwiftUI

struct RemoteView: View {
    @Bindable var model: AudioModel
    @Environment(\.scenePhase) private var phase
    @State private var showsSettings = false
    @State private var isReordering = false
    @State private var matchesFrame = CGRect.zero
    @State private var searchFrame = CGRect.zero
    @FocusState private var isTyping: Bool

    var body: some View {
        TabView {
            Tab("Zones", systemImage: "hifispeaker.2.fill") {
                if isReordering {
                    ReorderView(model: model) { withAnimation { isReordering = false } }
                } else {
                    page("AudioMaster") {
                        banner
                        ForEach(model.cardOrder) { kind in
                            card(kind)
                                .contentShape(.rect(cornerRadius: 20))
                                .onLongPressGesture { withAnimation { isReordering = true } }
                                .accessibilityAction(named: "Reorder cards") { isReordering = true }
                        }
                    }
                }
            }
            Tab("Music", systemImage: "music.note") {
                page("Music") {
                    banner
                    MusicSection(model: model, isTyping: $isTyping, searchFrame: $searchFrame, matchesFrame: $matchesFrame)
                }
                .scrollDismissesKeyboard(.immediately)
                // Tapping outside the search box puts the keyboard away, and tapping outside the matches closes them. Simultaneous, so buttons still get the tap.
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                    if isTyping, !searchFrame.contains(tap.location) { isTyping = false }
                    if !model.songs.isEmpty, !matchesFrame.contains(tap.location) { withAnimation { model.clearSongs() } }
                })
                .onDisappear { model.clearSongs() }
            }
        }
        .sensoryFeedback(.impact, trigger: isReordering)
        .sheet(isPresented: $showsSettings) { SettingsView(model: model) }
        .task(id: phase) {
            guard phase == .active else {
                if phase == .background { model.disconnect() }
                return
            }
            while !Task.isCancelled {
                if !model.isBusy, !model.isSearching { await model.refresh() }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    @ViewBuilder private func card(_ kind: HomeCard) -> some View {
        switch kind {
        case .power: PowerSection(model: model)
        case .zone1: ZoneSection(model: model, zone: .one)
        case .zone2: ZoneSection(model: model, zone: .two)
        case .speakers: SpeakerSection(model: model)
        }
    }

    @ViewBuilder private var banner: some View {
        if let message = model.message { MessageBanner(text: message) { model.message = nil } }
    }

    private func page(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
            ScrollView { VStack(spacing: 12, content: content).padding(.horizontal).padding(.bottom) }
                .background(Color("PageBackground"))
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Settings", systemImage: "gearshape") { showsSettings = true } }
                .refreshable { await model.refresh() }
        }
    }
}

/// Shown after a long press on a card: every card as a row that can be dragged.
struct ReorderView: View {
    @Bindable var model: AudioModel
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.cardOrder) { card in
                        Label(title(card), systemImage: icon(card)).font(.headline).padding(.vertical, 10)
                    }
                    .onMove { model.cardOrder.move(fromOffsets: $0, toOffset: $1) }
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

    private func title(_ card: HomeCard) -> String {
        switch card {
        case .power: "All On / All Off"
        case .zone1: model.name(.one)
        case .zone2: model.name(.two)
        case .speakers: "Speakers"
        }
    }
    private func icon(_ card: HomeCard) -> String {
        switch card {
        case .power: "power"
        case .zone1, .zone2: "slider.horizontal.3"
        case .speakers: "hifispeaker"
        }
    }
}

struct Card<Content: View>: View {
    var spacing: CGFloat = 14
    var inset: CGFloat = 16
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, inset)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
    }
}

struct MessageBanner: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("message")
            Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).foregroundStyle(.secondary)
        }
        .padding()
        .background(.red.opacity(0.12), in: .rect(cornerRadius: 16))
    }
}

struct PowerSection: View {
    let model: AudioModel
    var body: some View {
        Card {
            HStack(spacing: 12) {
                Button { Task { await model.allOn() } } label: {
                    Label("All On", systemImage: "power").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                Button { Task { await model.allOff() } } label: {
                    Label("All Off", systemImage: "moon.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
            }
            .font(.headline)
            .disabled(model.isBusy || model.isSearching)
            HStack {
                if model.isSearching {
                    ProgressView()
                    Text("Finding your devices…").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(DeviceKind.allCases, id: \.self) { kind in
                        StatusDot(name: kind.label, health: model.health[kind] ?? .unknown)
                        if kind != DeviceKind.allCases.last { Spacer() }
                    }
                }
                if model.isBusy { ProgressView().padding(.leading, 8) }
            }
        }
    }
}

struct StatusDot: View {
    let name: String
    let health: DeviceHealth
    private var look: (icon: String, color: Color, words: String) {
        switch health {
        case .unknown: ("circle.dotted", .secondary, "checking")
        case .ok: ("checkmark.circle.fill", .green, "connected")
        case .problem(let why): ("exclamationmark.circle.fill", .red, why)
        }
    }
    var body: some View {
        Label(name, systemImage: look.icon)
            .font(.footnote)
            .foregroundStyle(look.color, .primary)
            .labelStyle(DotStyle(color: look.color))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(look.words)")
    }
}

struct DotStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(color)
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

/// Volume and source for one amp zone. Zone 2 is switched by All On and All Off, so only Zone 1 has its own switch.
struct ZoneSection: View {
    let model: AudioModel
    let zone: AmpZone
    private var amp: ZoneState? { model.amp[zone] }
    private var isOn: Bool { amp?.isOn == true }
    private var title: String { model.name(zone) }
    private var level: Binding<Double> {
        Binding(get: { Double(min(amp?.volume ?? 0, model.maximum(zone))) }, set: { model.setVolume(Int($0.rounded()), in: zone) })
    }
    private var sourceName: String {
        guard let source = amp?.source else { return "–" }
        if source == .followZone1 { return "Source" }
        return model.inputs.first { $0.source == source }?.name ?? source.defaultName
    }

    var body: some View {
        Card(spacing: 8, inset: 12) {
            HStack(spacing: 10) {
                // Every card reserves room for the longest zone name, so the source pickers line up.
                ZStack(alignment: .leading) {
                    ForEach(AmpZone.allCases, id: \.self) { Text(model.name($0)).hidden() }
                    Text(title)
                }
                .font(.headline).lineLimit(1).fixedSize()
                sourceMenu
                Spacer(minLength: 0)
                Text(amp.map { !$0.isOn ? "Off" : $0.isMuted ? "Muted" : "\($0.volume)" } ?? "–")
                    .font(amp?.isOn == true && amp?.isMuted == true ? .subheadline.bold() : .title3.monospacedDigit().bold())
                    .fixedSize()
                    .accessibilityIdentifier("level\(zone.rawValue)")
                if zone == .one {
                    Toggle("\(title) power", isOn: Binding(get: { isOn }, set: { on in Task { await model.setPower(on, in: .one) } }))
                        .labelsHidden()
                        .tint(.accentColor)
                        .disabled(amp == nil || model.isBusy)
                }
            }
            HStack(spacing: 12) {
                Button("\(title) mute", systemImage: amp?.isMuted == true ? "speaker.slash.fill" : "speaker.fill") {
                    Task { await model.toggleMute(zone) }
                }
                Button("\(title) volume down", systemImage: "minus") { model.setVolume((amp?.volume ?? 0) - 1, in: zone) }
                Slider(value: level, in: 0...Double(model.maximum(zone))).accessibilityLabel("\(title) volume")
                Button("\(title) volume up", systemImage: "plus") { model.setVolume((amp?.volume ?? 0) + 1, in: zone) }
            }
            .labelStyle(CircleIcon())
            .buttonStyle(.plain)
            .disabled(!isOn)
            .opacity(isOn ? 1 : 0.4)
        }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(model.inputs(for: zone)) { input in
                Button { Task { await model.setSource(input.source, in: zone) } } label: {
                    if input.source == amp?.source { Label(input.name, systemImage: "checkmark") } else { Text(input.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(sourceName).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline)
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .accessibilityIdentifier("source\(zone.rawValue)")
        .disabled(!isOn || model.inputs.isEmpty)
    }
}

struct CircleIcon: LabelStyle {
    var size: CGFloat = 44
    var isProminent = false
    func makeBody(configuration: Configuration) -> some View {
        // Label keeps the title as the spoken name for VoiceOver.
        Label(configuration)
            .labelStyle(.iconOnly)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .frame(width: size, height: size)
            .background(isProminent ? Color.accentColor : Color(.tertiarySystemFill), in: .circle)
            .contentShape(.circle)
    }
}

struct SpeakerSection: View {
    let model: AudioModel
    var body: some View {
        Card {
            Text("Speakers").font(.headline)
            if model.zones.isEmpty {
                Text("Speaker switch not connected").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(model.speakerButtons) { zone in SpeakerTile(model: model, zone: zone) }
                }
                .disabled(model.isBusy)
            }
        }
    }
}

struct SpeakerTile: View {
    let model: AudioModel
    let zone: SpeakerZone
    var body: some View {
        Button { Task { await model.setSpeaker(zone.id, on: !zone.isOn) } } label: {
            HStack(spacing: 10) {
                Image(systemName: zone.isOn ? "hifispeaker.fill" : "hifispeaker").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayName(zone)).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    Text(zone.isOn ? "On" : "Off").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .foregroundStyle(zone.isOn ? Color.white : Color.primary)
            .background(zone.isOn ? Color.accentColor : Color(.tertiarySystemFill), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.displayName(zone))
        .accessibilityValue(zone.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

struct MusicSection: View {
    let model: AudioModel
    var isTyping: FocusState<Bool>.Binding
    @Binding var searchFrame: CGRect
    @Binding var matchesFrame: CGRect
    @Environment(\.openURL) private var openURL
    private var music: NowPlaying? { model.music }
    private var mode: PlayMode? { music?.mode }
    private var repeatWords: String {
        switch mode?.repeats { case .all: "All"; case .one: "One"; default: "Off" }
    }
    private var isPlaying: Bool { music?.playback == .playing || music?.playback == .loading }
    private var isHeard: Bool { model.amp.isEmpty || AmpZone.allCases.contains(where: model.playsWiiM) }

    var body: some View {
        VStack(spacing: 16) {
            FindMusicBar(model: model, isTyping: isTyping)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { searchFrame = $0 }
            if !model.songs.isEmpty {
                SongResults(model: model)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { matchesFrame = $0 }
            }
            Artwork(url: music?.artwork, size: 210)
            VStack(spacing: 4) {
                Text(music.map { $0.title.isEmpty ? "Nothing playing" : $0.title } ?? "WiiM not connected")
                    .font(.title2.bold()).lineLimit(2).accessibilityIdentifier("trackTitle")
                if let artist = music?.artist, !artist.isEmpty {
                    Text(artist).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                }
                if let album = music?.album, !album.isEmpty {
                    Text(album).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Button("Shuffle", systemImage: "shuffle") {
                    if let mode { Task { await model.setPlayMode(mode.togglingShuffle) } }
                }
                .modeButton(isOn: mode?.shuffle == true, value: mode?.shuffle == true ? "On" : "Off")
                .disabled(mode == nil)
                Button("Previous", systemImage: "backward.fill") { Task { await model.music(.previous) } }
                    .labelStyle(CircleIcon(size: 60))
                Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                    Task { await model.music(isPlaying ? .pause : .resume) }
                }
                .labelStyle(CircleIcon(size: 80, isProminent: true))
                Button("Next", systemImage: "forward.fill") { Task { await model.music(.next) } }
                    .labelStyle(CircleIcon(size: 60))
                Button("Repeat", systemImage: mode?.repeats == .one ? "repeat.1" : "repeat") {
                    if let mode { Task { await model.setPlayMode(mode.nextRepeat) } }
                }
                .modeButton(isOn: (mode?.repeats ?? .off) != .off, value: repeatWords)
                .disabled(mode == nil)
            }
            .buttonStyle(.plain)
            .disabled(music == nil)
            SeekBar(model: model)
            Button { openURL.openWiiMHome() } label: {
                Label("Browse in WiiM Home", systemImage: "arrow.up.forward.app").padding(.horizontal, 8)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            if !isHeard {
                Text("To hear the WiiM, turn a zone on and set its source to CBL/SAT.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if !model.presets.isEmpty {
                Card {
                    Text("Presets").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        ForEach(model.presets) { preset in
                            Button { Task { await model.music(.preset(preset.id)) } } label: {
                                HStack {
                                    Artwork(url: preset.artwork, size: 40)
                                    Text(preset.name).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(8)
                                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if music != nil {
                Text("Save presets in the WiiM Home app and they'll appear here.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private extension View {
    /// Orange with a dot underneath when on, grey when off.
    func modeButton(isOn: Bool, value: String) -> some View {
        labelStyle(.iconOnly)
            .font(.title3.weight(.semibold))
            .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            .frame(width: 44, height: 44)
            .overlay(alignment: .bottom) {
                Circle().fill(Color.accentColor).frame(width: 5, height: 5).opacity(isOn ? 1 : 0)
            }
            .contentShape(.rect)
            .accessibilityValue(value)
    }
}

struct SeekBar: View {
    let model: AudioModel
    /// Where the finger is while dragging. The song only jumps on release.
    @State private var dragged: Double?
    private var duration: Double { model.music?.duration ?? 0 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { clock in
            let position = min(dragged ?? model.songPosition(at: clock.date), duration)
            VStack(spacing: 2) {
                Slider(value: Binding(get: { position }, set: { dragged = $0 }), in: 0...max(duration, 1)) { isDragging in
                    if !isDragging, let target = dragged {
                        model.seek(to: target)
                        dragged = nil
                    }
                }
                .accessibilityLabel("Song position")
                .accessibilityValue("\(time(position)) of \(time(duration))")
                HStack {
                    Text(time(position)).accessibilityIdentifier("elapsed")
                    Spacer()
                    Text(time(duration)).accessibilityIdentifier("duration")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .disabled(duration <= 0)
        .padding(.horizontal, 8)
    }

    private func time(_ seconds: Double) -> String {
        guard duration > 0 else { return "–:––" }
        return Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

struct Artwork: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            Image(systemName: "music.note").font(.system(size: size * 0.35)).foregroundStyle(.secondary)
                .frame(width: size, height: size).background(Color(.tertiarySystemFill))
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: min(size / 6, 20)))
        .accessibilityHidden(true)
    }
}
