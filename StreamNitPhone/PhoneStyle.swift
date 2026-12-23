import SwiftUI
import UIKit

/// The screen and the places where nothing may be drawn. The app is always sideways, and iOS reports the same
/// margin on both sides, so the side of the camera comes from the orientation.
struct PhoneLayout: Equatable {
    var size = CGSize(width: 956, height: 440)
    var sideMargin: CGFloat = 62
    var cameraOnLeft = false
    var isPad = false

    /// The designs are 390 points high. Larger phones get larger controls. An iPad is held further away, so it gets
    /// larger ones too, but mostly shows more. In a small window it goes by the width.
    var scale: CGFloat {
        if isPad { return min(1.28, max(0.8, min(size.height / 600, size.width / 860))) }
        return min(1.13, max(0.88, size.height / 390))
    }
    func callAsFunction(_ value: CGFloat) -> CGFloat { (value * scale).rounded() }

    /// Pictures reach past the screen, because pages glide in and must not show an edge meanwhile.
    static let bleed: CGFloat = 34

    var railWidth: CGFloat { self(66) }
    /// At the edge, or next to the camera when it is on this side.
    var railLeading: CGFloat { cameraOnLeft ? max(self(14), sideMargin - 2) : self(14) }
    var contentLeading: CGFloat { railLeading + railWidth + self(20) }
    var contentTrailing: CGFloat { cameraOnLeft ? self(26) : max(self(26), sideMargin) }
    /// The menu keeps its shape on a high screen and stays in reach of the thumb.
    var railHeight: CGFloat { min(size.height - self(28), self(410)) }
    /// Posters next to each other, in the width that the menu leaves.
    var posterColumns: Int {
        isPad ? max(3, Int((size.width - contentLeading - contentTrailing + self(11)) / self(119))) : 6
    }
    /// Both sides of the player, so the video controls stay centered.
    var playerSide: CGFloat { max(self(26), sideMargin) }
}

private struct PhoneLayoutKey: EnvironmentKey {
    static let defaultValue = PhoneLayout()
}

extension EnvironmentValues {
    var phoneLayout: PhoneLayout {
        get { self[PhoneLayoutKey.self] }
        set { self[PhoneLayoutKey.self] = newValue }
    }
}

/// Reports the size, the margins and the side of the camera.
struct PhoneScreenReader: UIViewRepresentable {
    let onChange: (PhoneLayout) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((PhoneLayout) -> Void)?
        private var last: PhoneLayout?
        private var observer: NSObjectProtocol?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard window != nil else { return }
            // Turning the phone by half a circle changes neither the size nor the margins.
            observer = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
                for delay in [0, 0.1, 0.4, 0.8] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.report() }
                }
            }
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            let isPad = traitCollection.userInterfaceIdiom == .pad
            // While a phone turns, it is upright for a moment. A window on an iPad can have any shape.
            guard let window, window.bounds.width > 0, isPad || window.bounds.width > window.bounds.height else { return }
            let insets = window.safeAreaInsets
            let layout = PhoneLayout(size: window.bounds.size, sideMargin: max(insets.left, insets.right),
                                     cameraOnLeft: !isPad && window.windowScene?.interfaceOrientation == .landscapeRight, isPad: isPad)
            guard layout != last else { return }
            last = layout
            DispatchQueue.main.async { [weak self] in self?.onChange?(layout) }
        }
    }
}

/// Text in the app's typeface, at the size of the phone.
private struct PhoneFont: ViewModifier {
    @Environment(\.phoneLayout) private var layout
    let size: CGFloat
    let bold: Bool
    func body(content: Content) -> some View { content.font(StreamNitStyle.font(layout(size), bold: bold)) }
}

extension View {
    func phoneFont(_ size: CGFloat, bold: Bool = true) -> some View { modifier(PhoneFont(size: size, bold: bold)) }

    /// A dark floating surface, like the menu.
    func phoneBar(radius: CGFloat) -> some View { modifier(PhoneBarSurface(radius: radius)) }
}

private struct PhoneBarSurface: ViewModifier {
    @Environment(\.streamPalette) private var palette
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The background is dark, so this glass needs light of its own to be seen.
        content
            .background {
                shape.fill(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.02), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { PhoneGlassEdge(shape: shape, strength: 0.9) }
            }
            .phoneGlass(shape, tint: palette.raised, strength: 0.42)
    }
}

extension View {
    /// Liquid Glass for what floats above the lists or the video. `strength` darkens it, so white text stays readable.
    func phoneGlass<S: InsettableShape>(_ shape: S, tint: Color, strength: Double) -> some View {
        modifier(PhoneGlass(shape: shape, tint: tint, strength: strength))
    }
}

private struct PhoneGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color
    let strength: Double

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background { shape.fill(tint).overlay { PhoneGlassEdge(shape: shape) } }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint.opacity(strength)), in: shape)
        } else {
            content.background {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(tint.opacity(strength)) }
                    .overlay { PhoneGlassEdge(shape: shape) }
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
            }
        }
    }
}

/// Light on the rim of the glass, brightest at the top left and again at the bottom right.
struct PhoneGlassEdge<S: InsettableShape>: View {
    let shape: S
    var strength = 1.0
    var body: some View {
        shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(min(1, 0.46 * strength)), location: 0),
                                                  .init(color: .white.opacity(0.09 * strength), location: 0.38),
                                                  .init(color: .white.opacity(0.06 * strength), location: 0.66),
                                                  .init(color: .white.opacity(min(1, 0.26 * strength)), location: 1)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
    }
}

/// Painted glass for rows, pills and fields. Lists hold many of them, so they do not use the real one.
struct PhoneGloss<S: InsettableShape>: View {
    let shape: S
    var strength = 1.0
    init(_ shape: S, strength: Double = 1) {
        self.shape = shape
        self.strength = strength
    }
    var body: some View {
        shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.19 * strength), location: 0),
                                          .init(color: .white.opacity(0.08 * strength), location: 0.5),
                                          .init(color: .white.opacity(0.11 * strength), location: 1)],
                                  startPoint: .top, endPoint: .bottom))
            .overlay { PhoneGlassEdge(shape: shape, strength: strength) }
    }
}

struct PhonePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A round button with a symbol. At least 44 points, which a finger needs.
struct PhoneRoundButton: View {
    @Environment(\.phoneLayout) private var layout
    let title: String
    let icon: String
    var size: CGFloat = 44
    var overVideo = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: layout(size * 0.42), weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: max(44, layout(size)), height: max(44, layout(size)))
                .modifier(PhoneRoundSurface(overVideo: overVideo))
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(title)
    }
}

private struct PhoneRoundSurface: ViewModifier {
    let overVideo: Bool
    func body(content: Content) -> some View {
        if overVideo { content.phoneGlass(Circle(), tint: .black, strength: 0.3) }
        else { content.background { Circle().fill(.black.opacity(0.22)).overlay { PhoneGloss(Circle(), strength: 1.15) } } }
    }
}

/// A pill: cream for the main action, a lighter fill when selected.
struct PhonePill: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    /// `chosen` is one of several, such as a group. `primary` is what the viewer most likely wants to do.
    enum Kind { case plain, chosen, selected, primary }
    let title: String
    var icon: String? = nil
    var kind: Kind = .plain
    var height: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: layout(8)) {
                if let icon { Image(systemName: icon).font(.system(size: layout(height * 0.36), weight: .bold)) }
                Text(title).phoneFont(height > 48 ? 17 : 15).lineLimit(1)
            }
            .foregroundStyle(kind == .primary || kind == .chosen ? StreamDesign.ink : .white)
            .padding(.horizontal, layout(height > 48 ? 24 : 17))
            .frame(height: max(44, layout(height)))
            .background {
                switch kind {
                case .primary, .chosen: Capsule().fill(palette.cream)
                case .selected: PhoneGloss(Capsule(), strength: 2)
                case .plain:
                    // Dark below the gloss, because a picture or the video can be behind it.
                    Capsule().fill(palette.background.opacity(0.34)).overlay { PhoneGloss(Capsule(), strength: 1.15) }
                }
            }
            .fixedSize()
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityAddTraits(kind == .selected || kind == .chosen ? .isSelected : [])
    }
}

struct PhoneProgressLine: View {
    let value: Double
    var color: Color = .white
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28))
                Capsule().fill(color).frame(width: max(height, geometry.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Rows fade into the background at the bottom of a list.
struct PhoneBottomFade: View {
    @Environment(\.streamPalette) private var palette
    @Environment(\.phoneLayout) private var layout
    var body: some View {
        LinearGradient(colors: [palette.background.opacity(0), palette.background.opacity(0.94)], startPoint: .top, endPoint: .bottom)
            .frame(height: layout(54))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Loading, an error with a way to try again, or an empty list.
struct PhoneNotice: View {
    let text: String
    var loading = false
    var retry: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 14) {
            if loading { ProgressView().tint(.white) }
            Text(text).phoneFont(15, bold: false).foregroundStyle(StreamDesign.muted).multilineTextAlignment(.center)
            if let retry { PhonePill(title: "Try again", action: retry) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
