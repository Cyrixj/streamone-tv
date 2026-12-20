import AVFoundation
import MobileVLCKit
import Network
import SwiftUI
import UIKit

/// Finds Chromecasts in the same network and plays on them. The Chromecast fetches the stream itself.
/// If it cannot play the stream, VLC on this device takes the stream and passes the picture on.
@MainActor
final class PhoneCast: NSObject, ObservableObject {
    struct Device: Identifiable, Equatable {
        let name: String
        let model: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    @Published private(set) var devices: [Device] = []
    /// The Chromecast that plays now.
    @Published private(set) var active: Device?
    /// True while this device passes the picture on, because the Chromecast could not play the stream itself.
    @Published private(set) var relaying = false
    @Published private(set) var problem: String?
    private var chromecasts: [VLCRendererItem] = []
    private var direct: PhoneChromecast?
    private var discoverer: VLCRendererDiscoverer?
    private var browser: NWBrowser?
    private let awake = PhoneSilence()

    /// Only in tests, where all devices are made up.
    nonisolated static func log(_ text: String) {
        #if STREAMONE_UI_TESTING
        guard let file = FileHandle(forWritingAtPath: "/tmp/streamnit-cast.log") else { return }
        file.seekToEndOfFile()
        file.write(Data(("APP \(text) @\(Date().formatted(date: .omitted, time: .standard))\n").utf8))
        try? file.close()
        #endif
    }

    /// iOS asks for access to the local network the first time.
    func search() {
        problem = nil
        if discoverer == nil {
            // The other one of VLC needs a permission that only Apple gives out.
            let names = VLCRendererDiscoverer.list()?.map(\.name) ?? []
            discoverer = names.first { $0.lowercased().contains("bonjour") }.flatMap { VLCRendererDiscoverer(name: $0) }
            discoverer?.delegate = self
            _ = discoverer?.start()
        }
        if browser == nil {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_googlecast._tcp", domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let found = results.compactMap { result -> Device? in
                    guard case .service(let service, _, _, _) = result.endpoint else { return nil }
                    var text: [String: String] = [:]
                    if case .bonjour(let record) = result.metadata { text = record.dictionary }
                    // Groups of speakers have no screen.
                    if let capabilities = text["ca"].flatMap(Int.init), capabilities & 1 == 0 { return nil }
                    return Device(name: text["fn"] ?? service, model: text["md"] ?? "Chromecast", endpoint: result.endpoint)
                }
                MainActor.assumeIsolated { self?.devices = found.sorted { $0.name < $1.name } }
            }
            browser.start(queue: .main)
            self.browser = browser
        }
    }

    func stopSearching() {
        browser?.cancel()
        browser = nil
        if active == nil { devices = [] }
        // VLC follows the Chromecast it plays on, and may need to take over.
        guard active == nil else { return }
        discoverer?.stop()
        discoverer = nil
        chromecasts = []
    }

    /// Plays on a Chromecast, or here again with nil.
    func play(on device: Device?, engine: PlaybackCoordinator?) {
        direct?.stop()
        direct = nil
        relaying = false
        problem = nil
        active = device
        guard let device, let engine else {
            awake.stop()
            engine?.cast(to: nil)
            return
        }
        // The phone keeps its connection to the TV for the buttons, also when the screen is off.
        awake.start()
        let player = PhoneChromecast(name: device.name, endpoint: device.endpoint)
        player.onFailure = { [weak self, weak engine] _ in
            guard let self, let engine, self.direct === player else { return }
            self.relay(to: device, engine: engine)
        }
        direct = player
        engine.play(on: player)
    }

    /// The Chromecast could not fetch the stream itself, for example because the provider allows only its own players.
    private func relay(to device: Device, engine: PlaybackCoordinator) {
        Self.log("Relay to \(device.name)")
        direct?.stop()
        direct = nil
        relaying = true
        search()
        Task { [weak self, weak engine] in
            // VLC may still be looking.
            for _ in 0..<30 {
                guard let self, self.active == device else { return }
                if let item = self.chromecasts.first(where: { $0.title == device.name }) {
                    engine?.cast(to: item)
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self?.relaying = false
            self?.problem = "\(device.name) could not play this stream."
        }
    }
}

extension VLCRendererItem {
    /// VLC adds the model to the name, such as "Living room (Chromecast Ultra)".
    var title: String { split?.0 ?? name }
    var model: String { split?.1 ?? "Chromecast" }

    private var split: (String, String)? {
        guard name.hasSuffix(")"), let start = name.range(of: " (", options: .backwards), start.lowerBound > name.startIndex else { return nil }
        return (String(name[..<start.lowerBound]), String(name[start.upperBound...].dropLast()))
    }
}

extension PhoneCast: VLCRendererDiscovererDelegate {
    nonisolated func rendererDiscovererItemAdded(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        // Speakers can be in the same list.
        guard item.flags & 2 != 0 else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if !self.chromecasts.contains(where: { $0.name == item.name }) { self.chromecasts.append(item) }
            }
        }
    }

    nonisolated func rendererDiscovererItemDeleted(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.chromecasts.removeAll { $0.name == item.name } } }
    }
}

/// iOS stops an app in the background unless it plays sound. While a Chromecast plays, the sound is on the TV.
@MainActor
private final class PhoneSilence {
    private var player: AVAudioPlayer?

    func start() {
        guard player == nil else { return }
        PlaybackAudioSession.activate()
        let rate: UInt32 = 8_000, size = rate * 2
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var file = Data("RIFF".utf8) + bytes(36 + size) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
        file += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(rate) + bytes(rate * 2) + bytes(UInt16(2)) + bytes(UInt16(16))
        file += Data("data".utf8) + bytes(size) + Data(count: Int(size))
        player = try? AVAudioPlayer(data: file)
        player?.numberOfLoops = -1
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

/// The list behind the cast button.
struct PhoneCastList: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var cast: PhoneCast
    let playHere: () -> Void
    let playOnChromecast: (PhoneCast.Device) -> Void

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone" }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: layout(7)) {
                row(device, cast.active == nil ? "Playing here" : "Continue here",
                    icon: UIDevice.current.userInterfaceIdiom == .pad ? "ipad.landscape" : "iphone.landscape", on: cast.active == nil, action: playHere)
                ForEach(cast.devices) { device in
                    let on = cast.active?.name == device.name
                    row(device.name, on ? (cast.relaying ? "Playing there through this device" : "Playing there") : device.model,
                        icon: "tv", on: on) { playOnChromecast(device) }
                }
                if let problem = cast.problem {
                    Text(problem).phoneFont(14).foregroundStyle(Color(red: 1, green: 0.72, blue: 0.66))
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, layout(8)).padding(.top, layout(4))
                        .accessibilityIdentifier("castProblem")
                }
                HStack(alignment: .top, spacing: layout(10)) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Looking for Chromecasts in your Wi-Fi.")
                        .phoneFont(13, bold: false).foregroundStyle(StreamDesign.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, layout(8)).padding(.top, layout(8))
            }
            .padding(.bottom, layout(24))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { cast.search() }
        .onDisappear { cast.stopSearching() }
    }

    private func row(_ title: String, _ detail: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: layout(20), style: .continuous)
        return Button(action: action) {
            HStack(spacing: layout(13)) {
                Image(systemName: icon).font(.system(size: layout(20), weight: .semibold)).frame(width: layout(30))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).phoneFont(16).lineLimit(1)
                    Text(detail).phoneFont(13, bold: false).lineLimit(1).opacity(0.78)
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: layout(15), weight: .bold)) }
            }
            .foregroundStyle(on ? StreamDesign.ink : .white)
            .padding(.horizontal, layout(15))
            .frame(height: layout(58))
            .background { if on { shape.fill(palette.cream) } else { PhoneGloss(shape, strength: 0.75) } }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityIdentifier("device-" + title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
