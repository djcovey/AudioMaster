import AudioMasterKit
import SwiftUI

struct RemoteView: View {
    private enum Page { case music, zones, details }
    @Bindable var model: AudioModel
    let sub: Subwoofer
    @Environment(\.scenePhase) private var phase
    @State private var selected = Page.music
    @State private var showsSettings = false
    @State private var isReordering = false
    @State private var matchesFrame = CGRect.zero
    @State private var searchFrame = CGRect.zero
    @FocusState private var isTyping: Bool
    @State private var volumeButtons = VolumeButtons()
    /// The volume to show for a moment after a volume button press.
    @State private var pressedVolume: Int?
    @State private var presses = 0
    /// With nothing on, the buttons go back to controlling the phone.
    private var usesVolumeButtons: Bool { phase == .active && model.isAnythingOn }

    var body: some View {
        TabView(selection: $selected) {
            Tab("Music", systemImage: "music.note", value: Page.music) {
                page("Music") {
                    banner
                    MusicSection(model: model, isTyping: $isTyping, searchFrame: $searchFrame, matchesFrame: $matchesFrame, pauseVolumeButtons: volumeButtons.pause)
                }
                .scrollDismissesKeyboard(.immediately)
                // Tapping outside the search box puts the keyboard away, and tapping outside the matches closes them. Simultaneous, so buttons still get the tap.
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                    if isTyping, !searchFrame.contains(tap.location) { isTyping = false }
                    if !model.songs.isEmpty, !matchesFrame.contains(tap.location) { withAnimation { model.clearSongs() } }
                })
                .onDisappear { model.clearSongs() }
            }
            Tab("Zones", systemImage: "hifispeaker.2.fill", value: Page.zones) {
                page("AudioMaster") {
                    banner
                    StatusRow(model: model, sub: sub)
                    ZonesCard(model: model)
                }
            }
            Tab("Details", systemImage: "list.bullet.rectangle", value: Page.details) {
                if isReordering {
                    ReorderView(model: model) { withAnimation { isReordering = false } }
                } else {
                    page("Details") {
                        banner
                        DetailsSection(model: model, sub: sub) { withAnimation { isReordering = true } }
                    }
                    .task { if !model.isBusy { await model.refresh() } }
                }
            }
        }
        .background(alignment: .topLeading) { SystemVolume(buttons: volumeButtons).frame(width: 1, height: 1) }
        .overlay(alignment: .top) {
            if let pressedVolume, selected != .zones {
                VolumePill(volume: pressedVolume, isMuted: model.isAllMuted).padding(.top, 8).allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: usesVolumeButtons, initial: true) {
            volumeButtons.onPress = { step in
                guard let volume = model.stepSharedVolume(step) else { return }
                withAnimation { pressedVolume = volume }
                presses += 1
            }
            volumeButtons.use(usesVolumeButtons)
        }
        .task(id: presses) {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { withAnimation { pressedVolume = nil } }
        }
        // The sub accepts one connection at a time, so it's only held while its card or status is showing.
        .onChange(of: selected != .music && phase != .background, initial: true) { _, isShowing in
            if isShowing { sub.open() } else {
                sub.close()
            }
        }
        .onChange(of: selected) { isReordering = false }
        .sensoryFeedback(.impact, trigger: isReordering)
        .sheet(isPresented: $showsSettings) { SettingsView(model: model, sub: sub) }
        .task(id: phase) {
            guard phase == .active else {
                if phase == .background {
                    model.disconnect()
                    selected = .music // So the app always opens on Music.
                }
                return
            }
            while !Task.isCancelled {
                if !model.isBusy, !model.isSearching { await model.refresh() }
                try? await Task.sleep(for: .seconds(4))
            }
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
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") { showsSettings = true } }
                }
                .refreshable {
                    await model.refresh()
                    await sub.refresh()
                }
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

/// Whether each device can be reached.
struct StatusRow: View {
    let model: AudioModel
    let sub: Subwoofer
    var body: some View {
        HStack {
            if model.isSearching {
                ProgressView()
                Text("Finding your devices…").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(DeviceKind.allCases, id: \.self) { kind in
                    StatusDot(name: kind.label, health: model.health[kind] ?? .unknown)
                    Spacer()
                }
                // Grey when it can't be reached, because it's often just asleep.
                StatusDot(name: "SVS", health: sub.health, problemLook: ("circle.dotted", .secondary))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .padding(.horizontal)
    }
}

struct StatusDot: View {
    let name: String
    let health: DeviceHealth
    var problemLook: (icon: String, color: Color) = ("exclamationmark.circle.fill", .red)
    private var look: (icon: String, color: Color, words: String) {
        switch health {
        case .unknown: ("circle.dotted", .secondary, "checking")
        case .ok: ("checkmark.circle.fill", .green, "connected")
        case .problem(let why): (problemLook.icon, problemLook.color, why)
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

/// The TV and four rooms as five switches, with one volume. The model works out the amp zones and speaker outputs.
struct ZonesCard: View {
    let model: AudioModel
    private var level: String {
        guard let volume = model.sharedVolume else { return model.amp.isEmpty ? "–" : "Off" }
        if model.isAllMuted { return "Muted" }
        return volume.lowerBound == volume.upperBound ? "\(volume.lowerBound)" : "\(volume.lowerBound)–\(volume.upperBound)"
    }

    var body: some View {
        Card(spacing: 12) {
            HStack {
                Text("Volume").font(.headline)
                Spacer()
                Text(level).font(.title2.monospacedDigit().bold()).fixedSize().accessibilityIdentifier("level")
            }
            VolumeRow(name: "", volume: model.sharedVolume?.lowerBound ?? 0, maximum: model.sharedMaximum, isMuted: model.isAllMuted,
                      isOn: model.isAnythingOn, set: model.setSharedVolume) { Task { await model.toggleSharedMute() } }
                .disabled(model.isBusy)
            ZoneTile(name: model.name(.one), icon: "tv", isOn: model.isTVOn, otherSource: model.otherTVSource, isWorking: model.isTVSwitching) { _ in Task { await model.tapTV() } }
            if model.zones.isEmpty {
                Text("Speaker switch not connected").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(model.speakerButtons) { room in
                        ZoneTile(name: model.displayName(room), icon: "hifispeaker", isOn: model.isRoomOn(room)) { on in
                            Task { await model.setRoom(room.id, on: on) }
                        }
                    }
                }
                if model.isAmpOnWithNoRooms {
                    Text("Amp on, no rooms selected").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct SourceMenu: View {
    let title: String
    let inputs: [AmpInput]
    let isSelected: (AmpSource) -> Bool
    let choose: (AmpSource) -> Void
    var body: some View {
        Menu {
            ForEach(inputs) { input in
                Button { choose(input.source) } label: {
                    if isSelected(input.source) { Label(input.name, systemImage: "checkmark") } else { Text(input.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
    }
}

/// Mute, down, slider and up. `name` goes before the spoken names, to tell zones apart.
struct VolumeRow: View {
    let name: String
    let volume: Int
    let maximum: Int
    let isMuted: Bool
    let isOn: Bool
    let set: (Int) -> Void
    let toggleMute: () -> Void
    private func spoken(_ words: String) -> String { name.isEmpty ? words.prefix(1).uppercased() + words.dropFirst() : "\(name) \(words)" }

    var body: some View {
        HStack(spacing: 12) {
            Button(spoken("mute"), systemImage: isMuted ? "speaker.slash.fill" : "speaker.fill", action: toggleMute)
            Button(spoken("volume down"), systemImage: "minus") { set(volume - 1) }
            Slider(value: Binding(get: { Double(min(volume, maximum)) }, set: { set(Int($0.rounded())) }), in: 0...Double(maximum))
                .gesture(SliderTouch())
                .accessibilityLabel(spoken("volume"))
            Button(spoken("volume up"), systemImage: "plus") { set(volume + 1) }
        }
        .labelStyle(CircleIcon())
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : 0.4)
    }
}

/// Notes when a slider is being touched, without affecting it. Holding one would otherwise also count as holding the card behind it, which starts reordering.
struct SliderTouch: UIGestureRecognizerRepresentable {
    @MainActor static var isActive = false

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let touch = UILongPressGestureRecognizer()
        touch.minimumPressDuration = 0
        touch.cancelsTouchesInView = false
        touch.delegate = context.coordinator
        return touch
    }
    func handleUIGestureRecognizerAction(_ touch: UILongPressGestureRecognizer, context: Context) {
        Self.isActive = touch.state == .began || touch.state == .changed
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

/// Orange when the zone is on. Grey but still marked on when it's playing something other than the music.
struct ZoneTile: View {
    let name: String
    let icon: String
    let isOn: Bool
    var otherSource: String?
    var isWorking = false
    let set: (Bool) -> Void
    private var isOrange: Bool { isOn && otherSource == nil }
    private var status: String { !isOn ? "Off" : otherSource.map { "On · \($0)" } ?? "On" }
    var body: some View {
        Button { set(!isOn) } label: {
            HStack(spacing: 10) {
                Image(systemName: isOrange ? icon + ".fill" : icon).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    Text(status).font(.caption)
                }
                if isWorking {
                    Spacer()
                    ProgressView().tint(isOrange ? Color.white : Color.accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .foregroundStyle(isOrange ? Color.white : Color.primary)
            .background(isOrange ? Color.accentColor : Color(.tertiarySystemFill), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(isWorking ? "\(status), switching" : status)
        .accessibilityAddTraits(.isButton)
    }
}

struct MusicSection: View {
    let model: AudioModel
    var isTyping: FocusState<Bool>.Binding
    @Binding var searchFrame: CGRect
    @Binding var matchesFrame: CGRect
    let pauseVolumeButtons: (Bool) -> Void
    @Environment(\.openURL) private var openURL
    private var music: NowPlaying? { model.music }
    private var mode: PlayMode? { music?.mode }
    private var repeatWords: String {
        switch mode?.repeats { case .all: "All"; case .one: "One"; default: "Off" }
    }
    private var isPlaying: Bool { music?.playback == .playing || music?.playback == .loading }

    var body: some View {
        VStack(spacing: 16) {
            FindMusicBar(model: model, isTyping: isTyping, pauseVolumeButtons: pauseVolumeButtons)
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
            if !model.isWiiMHeard {
                Text("To hear the WiiM, turn on a room or \(model.name(.one)) and set its source to CBL/SAT on the Details tab.")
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
