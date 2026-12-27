import AudioMasterKit
import SwiftUI

/// Type or say what to play. With a search key the matches are listed to choose from; without one, WiiM Home opens with the words copied.
struct FindMusicBar: View {
    let model: AudioModel
    var isTyping: FocusState<Bool>.Binding
    let pauseVolumeButtons: (Bool) -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var voice = VoiceSearch()
    @State private var query = ""
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                if voice.isListening {
                    Text(voice.text.isEmpty ? "Listening…" : voice.text)
                        .lineLimit(1).truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Song, artist or playlist", text: $query)
                        .focused(isTyping)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onSubmit { search(query) }
                }
                if model.isFindingMusic { ProgressView().accessibilityLabel("Finding music") }
                Button(voice.isListening ? "Stop listening" : "Search by voice",
                       systemImage: voice.isListening ? "stop.circle.fill" : "mic.fill") {
                    if voice.isListening { voice.finish() } else {
                        pauseVolumeButtons(true)
                        Task {
                            await voice.start { query = $0; search($0) }
                            if !voice.isActive { pauseVolumeButtons(false) } // It couldn't start.
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .symbolEffect(.pulse, isActive: voice.isListening)
                .disabled(model.isFindingMusic)
            }
            .padding(.leading, 14)
            .background(Color(.secondarySystemGroupedBackground), in: .capsule)
            if let problem = voice.problem {
                Text(problem).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14)
            } else if let copied, !model.canFindMusic {
                Text("Copied “\(copied)”. Paste it into the search in WiiM Home.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
        }
        .onChange(of: phase) { if phase == .background { voice.cancel() } }
        .onChange(of: voice.isActive) { if !voice.isActive { pauseVolumeButtons(false) } }
        .onDisappear { voice.cancel() }
    }

    private func search(_ text: String) {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return }
        voice.problem = nil
        if model.canFindMusic {
            Task { await model.find(wanted) }
            return
        }
        // WiiM Home has no known link to a search, so hand the words over on the clipboard.
        UIPasteboard.general.string = wanted
        copied = wanted
        openURL.openWiiMHome()
    }
}

/// What the search found. Tapping one plays it on the WiiM.
struct SongResults: View {
    let model: AudioModel
    var body: some View {
        Card(spacing: 10) {
            HStack {
                Text("Matches").font(.headline)
                Spacer()
                Button("Close matches", systemImage: "xmark") { withAnimation { model.clearSongs() } }.labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
            ForEach(model.songs) { song in
                HStack(spacing: 10) {
                    Button { Task { await model.play(song) } } label: {
                        HStack(spacing: 10) {
                            Artwork(url: song.artwork, size: 40)
                            VStack(alignment: .leading) {
                                Text(song.title).font(.subheadline.bold()).lineLimit(1)
                                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Play \(song.title), \(song.artist)")
                    .accessibilityAddTraits(.isButton)
                    Button("Play songs like \(song.title)", systemImage: "dot.radiowaves.left.and.right") {
                        Task { await model.playSimilar(to: song) }
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                }
            }
        }
        .disabled(model.isFindingMusic)
    }
}

extension OpenURLAction {
    /// WiiM doesn't document this link, so fall back to the App Store page, which has an Open button.
    @MainActor func openWiiMHome() {
        self(URL(string: "wiimhome://")!) { opened in
            if !opened { self(URL(string: "https://apps.apple.com/app/wiim-home/id1573883295")!) }
        }
    }
}
