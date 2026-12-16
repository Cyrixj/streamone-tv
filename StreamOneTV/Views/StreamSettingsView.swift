import SwiftUI

struct StreamSettingsView: View {
    @Environment(\.streamPalette) private var palette
    let account: XtreamAccount
    @ObservedObject var live: LiveTVViewModel
    @ObservedObject var playlist: PlaylistManager
    let onDisconnect: () -> Void
    @AppStorage(ConnectionPreferences.startupKey) private var startup = StartupSection.home.rawValue
    @AppStorage(ConnectionPreferences.compactLiveKey) private var compact = false
    @AppStorage(ConnectionPreferences.liveGridKey) private var grid = false
    @AppStorage(ConnectionPreferences.playbackModeKey) private var playback = PlaybackEngineMode.automatic.rawValue
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.cinematic.rawValue
    @State private var showingPlaylist = false
    @State private var showingDiagnostics = false
    @State private var confirmSignOut = false
    @State private var confirmClearData = false
    @State private var confirmCache = false
    @State private var cacheCleared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                StreamSectionHeading(title: "Settings", subtitle: "Manage your viewing experience")
                section("Appearance") {
                    optionRow("Theme", selection: $appearance,
                              values: StreamAppearance.allCases.map { ($0.rawValue, $0.title) })
                    optionRow("Startup screen", selection: $startup,
                              values: StartupSection.allCases.map { ($0.rawValue, $0.title) })
                    Toggle("Compact channel rows", isOn: $compact)
                        .toggleStyle(StreamSettingsToggleStyle())
                    Toggle("Channel grid layout", isOn: $grid)
                        .toggleStyle(StreamSettingsToggleStyle())
                }
                section("Playback") {
                    optionRow("Playback engine", selection: $playback,
                              values: PlaybackEngineMode.allCases.map { ($0.rawValue, $0.rawValue) })
                    Text("Automatic uses AVPlayer with VLC fallback.")
                        .font(.caption).foregroundStyle(StreamDesign.muted)
                }
                section("Account") {
                    if let date = account.expirationDate { Text("Account expires " + date.formatted()) }
                    Text("HTTP providers use an unencrypted connection. HTTPS uses standard certificate verification.")
                        .font(.caption).foregroundStyle(StreamDesign.muted)
                    Button("Clear saved viewing data") { confirmClearData = true }.buttonStyle(StreamFocusStyle())
                    Button("Sign out", role: .destructive) { confirmSignOut = true }.buttonStyle(StreamFocusStyle())
                }
                section("Library & storage") {
                    Button("Playlist Manager") { showingPlaylist = true }.buttonStyle(StreamFocusStyle())
                    Button("Playback and library diagnostics") { showingDiagnostics = true }.buttonStyle(StreamFocusStyle())
                    Button("Clear artwork cache") { confirmCache = true }.buttonStyle(StreamFocusStyle())
                    if cacheCleared { Text("Artwork cache cleared.").font(.caption).foregroundStyle(StreamDesign.muted) }
                }
            }
            .frame(maxWidth: 1050, alignment: .leading)
            .padding(.horizontal, 58).padding(.vertical, 26)
        }
        .confirmationDialog("Sign out and remove saved login?", isPresented: $confirmSignOut) {
            Button("Sign out", role: .destructive, action: onDisconnect)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Clear this account's saved viewing data?", isPresented: $confirmClearData) {
            Button("Clear data", role: .destructive) { live.clearSavedLocalData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes favourites, history, progress and recent searches for this account.")
        }
        .confirmationDialog("Clear downloaded artwork?", isPresented: $confirmCache) {
            Button("Clear artwork", role: .destructive) {
                Task { await ArtworkDiagnostics.clear(); cacheCleared = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showingPlaylist) { PlaylistSettingsView(manager: playlist) }
        .sheet(isPresented: $showingDiagnostics) { StreamDiagnosticsView(manager: playlist) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(palette.accent)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: StreamDesign.radius))
    }

    private func optionRow(_ title: String, selection: Binding<String>, values: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(StreamDesign.muted)
            HStack(spacing: 10) {
                ForEach(values.indices, id: \.self) { index in
                    let (value, label) = values[index]
                    Button { selection.wrappedValue = value } label: {
                        Text(label).foregroundStyle(selection.wrappedValue == value ? palette.accent : Color.white)
                    }
                    .buttonStyle(StreamNavigationStyle(selected: selection.wrappedValue == value))
                    .accessibilityIdentifier("settings-option-\(value)")
                    .accessibilityAddTraits(selection.wrappedValue == value ? .isSelected : [])
                }
            }
        }
    }
}

private struct StreamSettingsToggleStyle: ToggleStyle {
    @Environment(\.streamPalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Text(configuration.isOn ? "On" : "Off")
                    .foregroundStyle(configuration.isOn ? palette.accent : StreamDesign.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StreamFocusStyle(compact: true))
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct StreamDiagnosticsView: View {
    @Environment(\.streamPalette) private var palette
    @ObservedObject var manager: PlaylistManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("StreamOneTV.playlist.diagnostics") private var enabled = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Diagnostics").font(.title.weight(.bold))
                Toggle("Enable diagnostics", isOn: $enabled)
                if enabled {
                    ForEach(PlaylistKind.allCases, id: \.self) { kind in
                        Text(kind.rawValue.capitalized + " · " + (manager.libraryCounts[kind.rawValue] ?? "Not loaded"))
                        if let timing = manager.timings[kind.rawValue] { Text(timing).font(.caption) }
                    }
                    Text(manager.diagnosticsSummary).foregroundStyle(StreamDesign.muted)
                    Text("EPG cache · " + String(manager.epgEntries))
                }
                Button("Done") { dismiss() }.buttonStyle(StreamFocusStyle())
            }
            .padding(40).frame(maxWidth: 900, alignment: .leading)
        }
        .background(StreamBackdrop())
        .task(id: enabled) {
            guard enabled else { return }
            while !Task.isCancelled {
                await manager.sampleDiagnostics()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
}
