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
    @AppStorage(ConnectionPreferences.engineOrderKey) private var engineOrder = ""
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    private var theme: Binding<String> {
        Binding(get: { StreamAppearance.resolve(appearance).rawValue }, set: { appearance = $0 })
    }
    @State private var showingPlaylist = false
    @State private var showingDiagnostics = false
    @State private var confirmSignOut = false
    @State private var confirmClearData = false
    @State private var confirmCache = false
    @State private var cacheCleared = false
    @State private var channelMemoryCleared = false
    @FocusState private var focusedOption: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                StreamSectionHeading(title: "Settings")
                section("Appearance") {
                    optionRow("Theme", selection: theme,
                              values: StreamAppearance.allCases.map { ($0.rawValue, $0.title) })
                    optionRow("Startup screen", selection: $startup,
                              values: StartupSection.allCases.map { ($0.rawValue, $0.title) })
                    Toggle("Compact channel rows", isOn: $compact)
                        .toggleStyle(StreamToggleStyle())
                    Toggle("Channel grid layout", isOn: $grid)
                        .toggleStyle(StreamToggleStyle())
                }
                section("Playback") {
                    optionRow("Playback engine", selection: $playback,
                              values: PlaybackEngineMode.available.map { ($0.rawValue, $0.rawValue) })
                    if playback == PlaybackEngineMode.automatic.rawValue {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Live TV player order · Select one to move it first")
                                .font(.caption).foregroundStyle(StreamDesign.muted)
                            HStack(spacing: 10) {
                                let order = PlaybackEngineOrder.parse(engineOrder).filter(PlaybackEngineMode.available.contains)
                                ForEach(Array(order.enumerated()), id: \.element) { index, engine in
                                    Button("\(index + 1). \(engine.rawValue)") {
                                        engineOrder = PlaybackEngineOrder.movingFirst(engine, in: engineOrder)
                                    }
                                    .buttonStyle(StreamNavigationStyle(selected: index == 0))
                                    .accessibilityIdentifier("player-order-\(engine.rawValue)")
                                }
                            }
                        }
                    }
                    Text("Automatic tries the next player if one fails, and remembers what worked for each channel.")
                        .font(.caption).foregroundStyle(StreamDesign.muted)
                    Button(channelMemoryCleared ? "Remembered players cleared" : "Forget remembered players") {
                        PlaybackCompatibilityStore(accountScope: live.accountScope).clear()
                        channelMemoryCleared = true
                    }
                    .buttonStyle(StreamFocusStyle())
                    .accessibilityIdentifier("clearChannelPlayers")
                }
                section("Account") {
                    if let date = account.expirationDate { Text("Account expires " + date.formatted()) }
                    Button("Clear saved viewing data") { confirmClearData = true }.buttonStyle(StreamFocusStyle())
                    Button("Sign out", role: .destructive) { confirmSignOut = true }.buttonStyle(StreamFocusStyle())
                }
                section("Library & storage") {
                    Button("Playlist Manager") { showingPlaylist = true }.buttonStyle(StreamFocusStyle())
                    Button("Playback and library diagnostics") { showingDiagnostics = true }.buttonStyle(StreamFocusStyle())
                    Button("Clear artwork cache") { confirmCache = true }.buttonStyle(StreamFocusStyle())
                    if cacheCleared { Text("Artwork cache cleared.").font(.caption).foregroundStyle(StreamDesign.muted) }
                }
                section("About") {
                    Text("StreamNit")
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("Version \(version)").foregroundStyle(StreamDesign.muted)
                    }
                }
            }
            .frame(maxWidth: 1050, alignment: .leading)
            .padding(.horizontal, 58).padding(.vertical, 26)
        }
        .defaultFocus($focusedOption, "Theme-" + theme.wrappedValue)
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
        .background { StreamNitPanel() }
    }

    private func optionRow(_ title: String, selection: Binding<String>, values: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(StreamDesign.muted)
            HStack(spacing: 10) {
                ForEach(values.indices, id: \.self) { index in
                    let (value, label) = values[index]
                    Button { selection.wrappedValue = value } label: {
                        Text(label)
                    }
                    .buttonStyle(StreamNavigationStyle(selected: selection.wrappedValue == value))
                    .focused($focusedOption, equals: title + "-" + value)
                    .accessibilityIdentifier("settings-option-\(value)")
                    .accessibilityAddTraits(selection.wrappedValue == value ? .isSelected : [])
                }
            }
        }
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
