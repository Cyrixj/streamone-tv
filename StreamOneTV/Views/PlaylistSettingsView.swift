import SwiftUI

struct PlaylistSettingsView: View {
    @ObservedObject var manager: PlaylistManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("StreamOneTV.playlist.diagnostics") private var diagnostics = false
    @State private var address = ""
    @State private var working = false
    @State private var confirmingDisable = false
    @State private var advanced = false
    @State private var discoveredAddress: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StreamSectionHeading(title: "Playlist Manager")
                    Text(manager.remoteEnabled ? "Remote management enabled" : "Remote management disabled")
                        .foregroundStyle(manager.remoteEnabled ? Color.green : Color.secondary)
                    Text(manager.status).foregroundStyle(.secondary)
                    if manager.remoteEnabled {
                        Text(manager.connected ? "PC connected" : "PC not connected")
                        Text("Configuration version · " + String(manager.rules.version))
                        if manager.hasPendingLibraryRefresh { Text("Library refresh pending until playback ends.") }
                        if let date = manager.lastSync { Text("Last synchronized " + date.formatted()) }
                        Button("Sync Now") { perform { await manager.syncNow() } }.disabled(working)
                        Text("Connected devices").font(.headline)
                        ForEach(manager.devices) { device in Text(device.name).foregroundStyle(.secondary) }
                        Button("Forget Computer", role: .destructive) { confirmingDisable = true }
                    } else {
                        Text(manager.discoveryStatus).foregroundStyle(.secondary)
                        ForEach(manager.companions) { companion in
                            Button { perform {
                                if let resolved = await manager.selectCompanion(companion) {
                                    address = resolved
                                    discoveredAddress = resolved
                                }
                            } } label: {
                                Label(companion.name, systemImage: "desktopcomputer")
                            }.disabled(working || manager.pendingCode != nil)
                        }
                        Button("Retry Discovery") { manager.restartDiscovery() }
                        Toggle("Advanced connection", isOn: $advanced).toggleStyle(StreamToggleStyle())
                        if advanced {
                            TextField("https://192.168.1.10:18766", text: $address)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Check PC fingerprint") {
                                discoveredAddress = nil
                                perform { await manager.probe(address) }
                            }.disabled(working || manager.pendingCode != nil)
                        }
                        if let fingerprint = manager.fingerprint {
                            Text("Compare this SHA-256 fingerprint with the PC").font(.headline)
                            Text(fingerprint).font(.system(.caption, design: .monospaced))
                            Button("Fingerprint matches · Request pairing") {
                                perform { await manager.requestPairing(address, discovered: address == discoveredAddress) }
                            }.disabled(working || manager.pendingCode != nil)
                        }
                        if let code = manager.pendingCode {
                            Text("Pairing code").font(.headline)
                            Text(code).font(.largeTitle.monospacedDigit().bold())
                            Text("Approve the matching code in the Windows browser within three minutes.")
                            Button("Cancel pairing", role: .destructive) { perform { await manager.disable() } }
                        }
                    }
                    Divider()
                    Toggle("Show library diagnostics", isOn: $diagnostics)
                    if diagnostics {
                        if let date = manager.lastAttempt { Text("Last attempt · " + date.formatted()) }
                        if let version = manager.receivedVersion { Text("Last received version · " + String(version)) }
                        if let address = manager.address { Text("PC address · " + address) }
                        ForEach(PlaylistKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue.capitalized + " · " + (manager.timings[kind.rawValue] ?? "Not loaded"))
                            if let count = manager.libraryCounts[kind.rawValue] { Text(count).foregroundStyle(.secondary) }
                        }
                        Text(manager.diagnosticsSummary).foregroundStyle(.secondary)
                        Text("EPG cache entries · " + String(manager.epgEntries))
                        Text("Playback · " + (PlaylistPlaybackGate.active ? "Active" : "Idle"))
                        if let seconds = manager.syncSeconds {
                            Text(String(format: "Last synchronization %.2fs", seconds))
                        }
                    }
                    Button("Refresh Library") { manager.refresh() }
                    Button("Done") { dismiss() }
                }
                .frame(maxWidth: 1000, alignment: .leading)
                .padding(48)
                .background { StreamNitPanel() }
                .buttonStyle(StreamFocusStyle(compact: true))
            }
            .confirmationDialog("Disable remote management?", isPresented: $confirmingDisable) {
                Button("Disable and remove pairing", role: .destructive) { perform { await manager.disable() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saved playlist customizations will remain on this \(StreamDevice.name).")
            }
        }
        .task { manager.startDiscovery() }
        .task(id: diagnostics) {
            guard diagnostics else { return }
            while !Task.isCancelled {
                await manager.sampleDiagnostics()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
    private func perform(_ work: @escaping @MainActor () async -> Void) {
        working = true
        Task { await work(); working = false }
    }
}
