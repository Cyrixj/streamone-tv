import AVFoundation
import MobileVLCKit
import Network
import SwiftUI
import UIKit

/// Finds Chromecasts and Apple TVs with StreamNit in the same network, and plays on them.
@MainActor
final class PhoneCast: NSObject, ObservableObject {
    struct Television: Identifiable, Equatable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    @Published private(set) var chromecasts: [VLCRendererItem] = []
    @Published private(set) var televisions: [Television] = []
    /// The Chromecast that plays now. This device receives the stream and passes it on.
    @Published private(set) var active: VLCRendererItem?
    @Published private(set) var sendingTo: String?
    @Published private(set) var problem: String?
    private var discoverer: VLCRendererDiscoverer?
    private var browser: NWBrowser?
    private let awake = PhoneSilence()
    #if STREAMONE_UI_TESTING
    private var probe: NWBrowser?
    #endif

    /// Only in tests, where all devices are made up.
    nonisolated static func log(_ text: String) {
        #if STREAMONE_UI_TESTING
        guard let file = FileHandle(forWritingAtPath: "/tmp/streamnit-cast.log") else { return }
        file.seekToEndOfFile()
        file.write(Data(("APP " + text + "\n").utf8))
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
            let started = discoverer?.start() ?? false
            Self.log("VLC can search with \(names), started \(started)")
            #if STREAMONE_UI_TESTING
            let probe = NWBrowser(for: .bonjourWithTXTRecord(type: "_googlecast._tcp", domain: nil), using: .tcp)
            probe.stateUpdateHandler = { Self.log("Probe \($0)") }
            probe.browseResultsChangedHandler = { results, _ in Self.log("Probe found \(results.map { "\($0.endpoint) \($0.metadata)" })") }
            probe.start(queue: .main)
            self.probe = probe
            #endif
        }
        if browser == nil {
            let browser = NWBrowser(for: .bonjour(type: TVHandoff.serviceType, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let found = results.compactMap { result -> Television? in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    return Television(name: name, endpoint: result.endpoint)
                }
                Task { @MainActor [weak self] in self?.televisions = found.sorted { $0.name < $1.name } }
            }
            browser.start(queue: .main)
            self.browser = browser
        }
    }

    func stopSearching() {
        browser?.cancel()
        browser = nil
        televisions = []
        // VLC follows the Chromecast it plays on.
        guard active == nil else { return }
        discoverer?.stop()
        discoverer = nil
        chromecasts = []
    }

    func play(on chromecast: VLCRendererItem?, engine: PlaybackCoordinator?) {
        active = chromecast
        if chromecast != nil { awake.start() } else { awake.stop() }
        engine?.cast(to: chromecast)
    }

    /// Returns true once the Apple TV has taken over.
    func send(_ request: HandoffRequest, to television: Television, key: Data?) async -> Bool {
        guard sendingTo == nil else { return false }
        problem = nil
        guard let key else { problem = "Sign in to your provider first."; return false }
        sendingTo = television.name
        defer { sendingTo = nil }
        do {
            try await TVHandoff.send(request, to: television.endpoint, key: key)
            return true
        } catch TVHandoff.Failure.refused {
            problem = "\(television.name) uses another login. Sign in there with the same account."
        } catch {
            problem = "\(television.name) did not answer. Check that StreamNit is open there."
        }
        return false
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
        Self.log("VLC found \(item.name) \(item.type) \(item.flags)")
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
    let playOnChromecast: (VLCRendererItem) -> Void
    let playOnTelevision: (PhoneCast.Television) -> Void

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone" }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: layout(7)) {
                row(device, cast.active == nil ? "Playing here" : "Continue here",
                    icon: UIDevice.current.userInterfaceIdiom == .pad ? "ipad.landscape" : "iphone.landscape", on: cast.active == nil, action: playHere)
                ForEach(cast.televisions) { television in
                    row(television.name, cast.sendingTo == television.name ? "Connecting…" : "Continues in StreamNit on the TV",
                        icon: "appletv", on: false) { playOnTelevision(television) }
                        .disabled(cast.sendingTo != nil)
                }
                ForEach(cast.chromecasts, id: \.name) { chromecast in
                    let on = cast.active?.name == chromecast.name
                    row(chromecast.title, on ? "Playing there" : chromecast.model, icon: "tv", on: on) { playOnChromecast(chromecast) }
                }
                if let problem = cast.problem {
                    Text(problem).phoneFont(14).foregroundStyle(Color(red: 1, green: 0.72, blue: 0.66))
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, layout(8)).padding(.top, layout(4))
                        .accessibilityIdentifier("castProblem")
                }
                HStack(alignment: .top, spacing: layout(10)) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Looking for devices in your Wi-Fi. On an Apple TV, StreamNit must be open.")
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
