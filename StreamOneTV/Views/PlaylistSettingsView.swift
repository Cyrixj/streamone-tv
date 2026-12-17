import SwiftUI

struct PlaylistSettingsView: View {
    @ObservedObject var manager: PlaylistManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("StreamOneTV.playlist.diagnostics") private var diagnostics = false
    @State private var address = ""
    @State private var working = false
    @State private var confirmingDisable = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Playlist Manager").font(.largeTitle.bold())
                    Text(manager.remoteEnabled ? "Remote management enabled" : "Remote management disabled")
                        .foregroundStyle(manager.remoteEnabled ? Color.green : Color.secondary)
                    Text(manager.status).foregroundStyle(.secondary)
                    if manager.remoteEnabled {
                        Text(manager.connected ? "PC connected" : "PC not connected")
                        Text("Configuration version · " + String(manager.rules.version))
                        if let address = manager.address { Text("PC address · " + address) }
                        if let date = manager.lastSync { Text("Last synchronized " + date.formatted()) }
                        Button("Sync Now") { perform { await manager.syncNow() } }.disabled(working)
                        Text("Connected devices").font(.headline)
                        ForEach(manager.devices) { device in Text(device.name).foregroundStyle(.secondary) }
                        Button("Disable remote management", role: .destructive) { confirmingDisable = true }
                    } else {
                        Text("Start the Windows Playlist Manager. Enter the HTTPS address shown in its Synchronization section. Compare the fingerprint on both screens before pairing.")
                        TextField("https://192.168.1.10:18766", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if let fingerprint = manager.fingerprint {
                            Text("Compare this SHA-256 fingerprint with the PC").font(.headline)
                            Text(fingerprint).font(.system(.caption, design: .monospaced))
                            Button("Fingerprint matches · Request pairing") {
                                perform { await manager.requestPairing(address) }
                            }.disabled(working || manager.pendingCode != nil)
                        } else {
                            Button("Check PC fingerprint") { perform { await manager.probe(address) } }.disabled(working)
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
                    Button("Refresh provider categories") { manager.refresh() }
                    Button("Done") { dismiss() }
                }
                .frame(maxWidth: 1000, alignment: .leading)
                .padding(48)
            }
            .confirmationDialog("Disable remote management?", isPresented: $confirmingDisable) {
                Button("Disable and remove pairing", role: .destructive) { perform { await manager.disable() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saved playlist customizations will remain on this Apple TV.")
            }
        }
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
