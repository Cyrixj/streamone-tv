import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// The brightness and the volume of the phone, changed by swiping in the player.
@MainActor
final class PhoneLevels: ObservableObject {
    enum Kind { case brightness, volume }
    struct Shown: Equatable {
        let kind: Kind
        let value: Double
    }

    @Published private(set) var shown: Shown?
    /// iOS lets an app set the volume only through this view. While it is on screen, iOS shows no volume bar of its own.
    let volumeView = MPVolumeView(frame: CGRect(x: -2_000, y: -2_000, width: 200, height: 40))
    private var dragging: (kind: Kind, start: Double)?
    private var ownChangeUntil = Date.distantPast
    private var hideTask: Task<Void, Never>?
    private var observation: NSKeyValueObservation?

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }
    private var volumeSlider: UISlider? { volumeView.subviews.lazy.compactMap { $0 as? UISlider }.first }

    /// Also shows the level when the viewer uses the buttons of the phone.
    func start() {
        guard observation == nil else { return }
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            DispatchQueue.main.async {
                guard let self, self.dragging == nil, Date() > self.ownChangeUntil else { return }
                self.shown = Shown(kind: .volume, value: Double(volume))
                self.hideSoon()
            }
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        hideTask?.cancel()
        dragging = nil
        shown = nil
    }

    func begin(_ kind: Kind) {
        hideTask?.cancel()
        let value = kind == .brightness ? Double(screen?.brightness ?? 0.5) : Double(AVAudioSession.sharedInstance().outputVolume)
        dragging = (kind, value)
        shown = Shown(kind: kind, value: value)
    }

    /// `change` is the part of the whole range since the start of the swipe.
    func move(by change: Double) {
        guard let dragging else { return }
        let value = min(1, max(0, dragging.start + change))
        shown = Shown(kind: dragging.kind, value: value)
        switch dragging.kind {
        case .brightness:
            screen?.brightness = CGFloat(value)
        case .volume:
            ownChangeUntil = Date().addingTimeInterval(0.6)
            volumeSlider?.value = Float(value)
        }
    }

    /// Puts the level back, because the swipe became something else.
    func cancel() {
        guard dragging != nil else { return }
        move(by: 0)
        dragging = nil
        shown = nil
    }

    func end() {
        guard dragging != nil else { return }
        dragging = nil
        hideSoon()
    }

    private func hideSoon() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            var seconds = 0.9
            #if STREAMONE_UI_TESTING
            seconds = 6
            #endif
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return }
            self?.shown = nil
        }
    }
}

struct PhoneVolumeAccess: UIViewRepresentable {
    let view: MPVolumeView
    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        holder.isUserInteractionEnabled = false
        holder.accessibilityElementsHidden = true
        holder.addSubview(view)
        return holder
    }
    func updateUIView(_ holder: UIView, context: Context) {}
}

/// A symbol and a line at the top of the video, away from the finger.
struct PhoneLevelIndicator: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    let level: PhoneLevels.Shown

    private var icon: String {
        switch level.kind {
        case .brightness: return level.value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if level.value <= 0 { return "speaker.slash.fill" }
            return level.value < 0.34 ? "speaker.wave.1.fill" : level.value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: layout(12)) {
            Image(systemName: icon).font(.system(size: layout(17), weight: .semibold)).frame(width: layout(28))
            PhoneProgressLine(value: level.value, color: palette.cream, height: layout(6)).frame(width: layout(150))
        }
        .padding(.horizontal, layout(18))
        .frame(height: layout(44))
        .phoneGlass(Capsule(), tint: .black, strength: 0.34)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.kind == .brightness ? "Brightness" : "Volume")
        .accessibilityValue("\(Int((level.value * 100).rounded())) percent")
        .accessibilityIdentifier("levelIndicator")
    }
}
