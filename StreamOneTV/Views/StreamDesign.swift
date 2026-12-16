import SwiftUI

enum StreamDesign {
    static let background = Color(red: 0.025, green: 0.035, blue: 0.055)
    static let surface = Color(red: 0.085, green: 0.105, blue: 0.14)
    static let raised = Color(red: 0.14, green: 0.17, blue: 0.21)
    static let accent = Color(red: 0.47, green: 0.79, blue: 0.80)
    static let muted = Color.white.opacity(0.65)
    static let spacing: CGFloat = 24
    static let radius: CGFloat = 16
}

struct StreamBackdrop: View {
    var body: some View {
        ZStack {
            StreamDesign.background
            RadialGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.24).opacity(0.8), .clear],
                           center: .topTrailing, startRadius: 30, endRadius: 850)
            LinearGradient(colors: [.clear, StreamDesign.background.opacity(0.9)],
                           startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct StreamFocusStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 9 : 14)
            .background(focused ? Color.white.opacity(0.20) : StreamDesign.surface.opacity(0.8),
                        in: RoundedRectangle(cornerRadius: compact ? 12 : StreamDesign.radius))
            .overlay {
                RoundedRectangle(cornerRadius: compact ? 12 : StreamDesign.radius)
                    .strokeBorder(focused ? StreamDesign.accent.opacity(0.85) : .clear, lineWidth: 2)
            }
            .scaleEffect(focused ? 1.025 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.14), value: focused)
    }
}

struct StreamSectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.semibold))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(StreamDesign.muted) }
        }
    }
}

struct StreamPoster: View {
    let title: String
    let artwork: URL?
    var progress: Double? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottom) {
                ChannelLogoImage(url: artwork, fill: true)
                    .frame(width: 190, height: 274)
                    .background(StreamDesign.raised)
                    .clipShape(RoundedRectangle(cornerRadius: StreamDesign.radius))
                if let progress {
                    GeometryReader { geo in
                        Capsule().fill(StreamDesign.accent)
                            .frame(width: max(3, geo.size.width * min(1, max(0, progress))), height: 4)
                            .frame(maxHeight: .infinity, alignment: .bottomLeading)
                    }
                    .frame(height: 4)
                }
            }
            Text(title).font(.callout.weight(.semibold)).lineLimit(2)
                .frame(width: 190, alignment: .leading)
        }
    }
}

func providerAddedDate(_ value: String?) -> Date? {
    guard let value, let seconds = Double(value), seconds > 0, seconds.isFinite else { return nil }
    return Date(timeIntervalSince1970: seconds)
}
