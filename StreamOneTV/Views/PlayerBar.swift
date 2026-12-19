import SwiftUI

struct PlaybackProgrammes {
    var current: EPGProgram?
    var next: EPGProgram?
    var loading = false
}

/// The progress line of the player bar: the programme for live TV, the position for a film or an episode.
struct PlayerTimeline: Equatable {
    let start: String
    let end: String
    let fraction: Double

    static func programme(_ programme: EPGProgram?, at date: Date) -> Self? {
        guard let start = programme?.startDate, let end = programme?.endDate, end > start else { return nil }
        return Self(start: start.formatted(date: .omitted, time: .shortened), end: end.formatted(date: .omitted, time: .shortened),
                    fraction: min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start))))
    }

    static func position(_ position: Double, of duration: Double) -> Self? {
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        let position = min(max(0, position), duration)
        return Self(start: label(position), end: label(duration), fraction: position / duration)
    }

    private static func label(_ seconds: Double) -> String {
        let value = Int(seconds)
        let rest = String(format: "%02d:%02d", value / 60 % 60, value % 60)
        return value >= 3_600 ? "\(value / 3_600):" + rest : rest
    }
}

#if os(tvOS)
/// The bar at the bottom of the player. Without buttons it announces the channel after a switch.
struct PlayerBar<Buttons: View>: View {
    @Environment(\.streamPalette) private var palette
    let title: String
    let isLive: Bool
    let artwork: URL?
    let summary: String?
    let programmes: () -> PlaybackProgrammes
    let timeline: (Date) -> PlayerTimeline?
    let hasTimeline: Bool
    @ViewBuilder let buttons: Buttons
    @State private var accent: Color?

    var body: some View {
        let parts: (name: String, tag: String?) = isLive ? StreamNitStyle.nameAndTag(title) : (title, nil)
        let shape = RoundedRectangle(cornerRadius: 46, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 28) {
                if isLive {
                    ChannelTile(name: parts.name, url: artwork, width: 158, height: 92, radius: 26, textSize: 34) { accent = $0 }
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 16) {
                        Text(parts.name).font(StreamNitStyle.font(38, bold: true)).lineLimit(1)
                            .accessibilityIdentifier("channelBannerTitle")
                        StreamTag(text: parts.tag, size: 16)
                        if let summary {
                            Text(summary).font(StreamNitStyle.font(20, bold: true)).lineLimit(1).fixedSize()
                                .padding(.horizontal, 16).padding(.vertical, 5)
                                .overlay { Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 1.5) }
                                .accessibilityIdentifier("streamSummary")
                        }
                    }
                    if isLive { programme }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 14) { buttons }
                    .focusSection()
                Rectangle().fill(.white.opacity(0.16)).frame(width: 2, height: 52)
                StreamClock(size: 38)
            }
            .frame(height: 92)
            if hasTimeline {
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: isLive ? 15 : 1)) { context in
                    if let timeline = timeline(context.date) { line(timeline) }
                }
            }
        }
        .padding(EdgeInsets(top: 24, leading: isLive ? 24 : 40, bottom: hasTimeline ? 26 : 24, trailing: 40))
        .frame(height: hasTimeline ? 196 : 140)
        .background {
            // Nearly solid instead of live glass, so the Apple TV does not blur every video frame behind it.
            shape.fill(LinearGradient(colors: palette.bar, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.11)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
        }
        .foregroundStyle(.white)
    }

    private var programme: some View {
        let info = programmes()
        return HStack(spacing: 24) {
            if let current = info.current {
                Text(current.title).lineLimit(1).accessibilityIdentifier("channelBannerProgramme")
                if let next = info.next {
                    Text("Next \(next.title)").foregroundStyle(.white.opacity(0.74)).lineLimit(1)
                }
            } else {
                Text(info.loading ? " " : "No programme information").foregroundStyle(.white.opacity(0.74))
            }
        }
        .font(StreamNitStyle.font(25))
    }

    private func line(_ timeline: PlayerTimeline) -> some View {
        let color = accent ?? palette.accent
        return HStack(spacing: 22) {
            Text(timeline.start)
            GeometryReader { geometry in
                let width = geometry.size.width * timeline.fraction
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18)).frame(height: 8)
                    Capsule().fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, width), height: 8)
                    Circle().fill(color.opacity(0.28)).frame(width: 32, height: 32)
                        .overlay { Circle().fill(.white).frame(width: 20, height: 20) }
                        .offset(x: width - 16)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 32)
            Text(timeline.end)
        }
        .font(StreamNitStyle.font(22)).monospacedDigit()
        .foregroundStyle(.white.opacity(0.74))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue(timeline.fraction.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// A round button that shows its name while it has the focus.
struct PlayerBarButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { PlayerBarButtonLabel(title: title, icon: icon) }
            .buttonStyle(PlayerBarButtonStyle())
            .accessibilityLabel(title)
    }
}

private struct PlayerBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Capsule()).opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct PlayerBarButtonLabel: View {
    @Environment(\.isFocused) private var focused
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 28, weight: .semibold)).frame(width: 34)
            if focused { Text(title).font(StreamNitStyle.font(25, bold: true)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(focused ? StreamDesign.ink : .white)
        .padding(.leading, focused ? 22 : 17)
        .padding(.trailing, focused ? 30 : 17)
        .frame(height: 68)
        .background {
            if focused { Capsule().fill(palette.cream).shadow(color: .black.opacity(0.4), radius: 16, y: 10) }
            else { Capsule().fill(.white.opacity(0.1)) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}
#endif
