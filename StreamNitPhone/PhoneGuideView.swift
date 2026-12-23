import SwiftUI
import UIKit

/// What is on now and later, for every channel of the open group. The channels stay at the left while the evening
/// moves sideways.
struct PhoneGuideView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: LiveTVViewModel
    @ObservedObject var player: PhonePlayer
    /// False below the player or a page.
    let active: Bool
    let select: (LiveChannel) -> Void
    @StateObject private var time = PhoneGuideTime()

    private var nameWidth: CGFloat { layout(134) }
    private var gap: CGFloat { layout(8) }

    var body: some View {
        if let notice = PhoneChannelNotice(viewModel) {
            notice
        } else {
            VStack(alignment: .leading, spacing: layout(4)) {
                PhoneGuideHeader(time: time).padding(.leading, nameWidth + gap)
                    .overlay(alignment: .leading) { PhoneGuideNowButton(time: time).frame(width: nameWidth, alignment: .leading) }
                    .frame(height: layout(24))
                rows
            }
            .background { GeometryReader { geometry in Color.clear.onAppear { fit(geometry.size.width) }.onChange(of: geometry.size.width) { fit($0) } } }
            .background { PhoneGuidePan(time: time, active: active) }
            .task { await time.run() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guide")
        }
    }

    private func fit(_ width: CGFloat) {
        time.perMinute = 3.9 * layout.scale
        time.width = max(1, width - nameWidth - gap)
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: layout(7)) {
                    ForEach(viewModel.visibleChannels) { channel in
                        if !StreamNitStyle.isSeparator(channel.name) { row(channel) }
                    }
                    if viewModel.page.number + 1 < viewModel.page.pageCount {
                        ProgressView().tint(.white).padding(8).onAppear { viewModel.loadMore() }
                    }
                }
                .padding(.bottom, layout(50))
                .background(alignment: .topLeading) { PhoneGuideNowLine(time: time).padding(.leading, nameWidth + gap) }
            }
            .onAppear { if let id = player.channel?.id { proxy.scrollTo(id, anchor: .center) } }
            .id(viewModel.selectionID)
        }
    }

    private func row(_ channel: LiveChannel) -> some View {
        Button { select(channel) } label: {
            PhoneGuideRow(channel: channel, playing: player.channel?.id == channel.id, nameWidth: nameWidth, gap: gap, time: time,
                          programmes: { await viewModel.programmes(for: $0) })
        }
        .buttonStyle(PhonePressStyle())
        .phoneFavoriteMenu(channel, viewModel)
        .id(channel.id)
        .accessibilityIdentifier("guide-" + channel.id)
        .accessibilityAddTraits(player.channel?.id == channel.id ? .isSelected : [])
    }
}

/// The part of the evening that shows, for all rows. A finger moves it, and it runs on a little after a quick swipe.
@MainActor
final class PhoneGuideTime: NSObject, ObservableObject {
    /// Always a full or half hour.
    @Published private(set) var start = PhoneGuideTime.halfHour(before: Date())
    @Published private(set) var now = Date()
    /// Points between the start and the left edge.
    @Published private(set) var offset: CGFloat = 0
    @Published var perMinute: CGFloat = 4
    @Published var width: CGFloat = 600
    static let minutes = 8 * 60
    private var link: CADisplayLink?
    private var speed: CGFloat = 0
    private var target: CGFloat?

    private var limit: CGFloat { max(0, CGFloat(Self.minutes) * perMinute - width) }

    static func halfHour(before date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 1_800).rounded(.down) * 1_800)
    }

    /// Where a time is, seen from the left edge of the timeline.
    func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(start) / 60) * perMinute - offset }

    func run() async {
        while !Task.isCancelled {
            now = Date()
            let current = Self.halfHour(before: now)
            // Do not move the evening below a finger, or while the viewer looks at later programmes.
            if current != start, offset == 0 { start = current }
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { break }
        }
        stop()
    }

    func move(by distance: CGFloat) { offset = min(limit, max(0, offset - distance)) }

    func stop() {
        link?.invalidate()
        link = nil
        speed = 0
        target = nil
    }

    func fling(_ velocity: CGFloat) {
        stop()
        guard abs(velocity) > 60 else { return }
        speed = velocity
        animate()
    }

    func showNow() {
        stop()
        target = 0
        animate()
    }

    private func animate() {
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let seconds = CGFloat(link.targetTimestamp - link.timestamp)
        if let target {
            let rest = target - offset
            offset += rest * min(1, seconds * 11)
            if abs(rest) < 1 { offset = target; stop() }
            return
        }
        move(by: speed * seconds)
        // As fast as a list slows down.
        speed *= pow(0.13, seconds)
        if abs(speed) < 12 || offset <= 0 || offset >= limit { stop() }
    }
}

private struct PhoneGuideHeader: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var time: PhoneGuideTime

    var body: some View {
        let nowX = time.x(time.now)
        ZStack(alignment: .leading) {
            ForEach(0..<(PhoneGuideTime.minutes / 30), id: \.self) { index in
                let date = time.start.addingTimeInterval(Double(index) * 1_800)
                let x = time.x(date)
                if x > -layout(70), x < time.width, abs(x + layout(20) - nowX) > layout(46) {
                    Text(date.formatted(date: .omitted, time: .shortened)).phoneFont(13).foregroundStyle(.white.opacity(0.84)).fixedSize().offset(x: x)
                }
            }
            if nowX > -layout(10), nowX < time.width {
                Text(time.now.formatted(date: .omitted, time: .shortened)).phoneFont(12.5).fixedSize()
                    .padding(.horizontal, layout(9)).frame(height: layout(21))
                    .background(PhoneGuideNowLine.color, in: Capsule())
                    .alignmentGuide(.leading) { $0.width / 2 - max(nowX, $0.width / 2) }
                    .accessibilityIdentifier("guideNow")
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
    }
}

/// Back to the present, once the viewer has moved on.
private struct PhoneGuideNowButton: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var time: PhoneGuideTime
    var body: some View {
        if time.offset > layout(60) {
            Button { time.showNow() } label: {
                HStack(spacing: layout(5)) {
                    Image(systemName: "arrow.left").font(.system(size: layout(11), weight: .bold))
                    Text("Now").phoneFont(13)
                }
                .padding(.horizontal, layout(11)).frame(height: layout(24))
                .background { PhoneGloss(Capsule(), strength: 1.6) }
                .padding(.vertical, layout(8)).contentShape(Rectangle())
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityIdentifier("guideShowNow")
        }
    }
}

/// Runs behind the programmes, so it never crosses their names. Inside a running programme its edge goes on.
private struct PhoneGuideNowLine: View {
    static let color = Color(red: 0.93, green: 0.22, blue: 0.27)
    @ObservedObject var time: PhoneGuideTime
    var body: some View {
        let x = time.x(time.now)
        if x >= 0, x < time.width { Self.color.frame(width: 2).frame(maxHeight: .infinity).offset(x: x - 1).accessibilityHidden(true) }
    }
}

private struct PhoneGuideRow: View {
    private struct Block: Identifiable {
        let id: String
        let title: String
        let x: CGFloat
        let width: CGFloat
        let current: Bool
    }

    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    let channel: LiveChannel
    let playing: Bool
    let nameWidth: CGFloat
    let gap: CGFloat
    @ObservedObject var time: PhoneGuideTime
    let programmes: (LiveChannel) async -> [EPGProgram]?
    @State private var schedule: [EPGProgram] = []
    @State private var checked = false
    /// From the logo. Channels without one have a color of their own.
    @State private var logoColor: Color?

    private var height: CGFloat { layout(54) }
    private var radius: CGFloat { layout(18) }

    var body: some View {
        let name = StreamNitStyle.nameAndTag(channel.name).name
        let own = ChannelTileStyle.placeholder(for: name)
        let color = logoColor ?? own.tile, ink = logoColor == nil ? own.ink : StreamDesign.ink
        HStack(spacing: gap) {
            HStack(spacing: layout(8)) {
                ChannelTile(name: name, url: channel.logoURL, localData: channel.customLogoData, width: layout(48), height: layout(42),
                            radius: layout(13), textSize: layout(11)) { logoColor = $0 }
                Text(name).phoneFont(13.5).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(playing ? StreamDesign.ink : .white)
            .padding(.leading, layout(6)).padding(.trailing, layout(6))
            .frame(width: nameWidth, height: height)
            .background { surface(on: playing) }
            timeline(color: color, ink: ink)
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .task(id: channel.id) {
            await followProgrammes(of: channel, load: programmes) { loaded in
                if let loaded { schedule = loaded }
                checked = true
            }
        }
    }

    @ViewBuilder private func surface(on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if on { shape.fill(palette.cream) }
        else { shape.fill(palette.background.opacity(0.42)).overlay { PhoneGloss(shape, strength: 0.8) } }
    }

    private var blocks: [Block] {
        var end = time.start
        let last = time.start.addingTimeInterval(Double(PhoneGuideTime.minutes) * 60)
        return schedule.sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }.compactMap { programme in
            guard let starts = programme.startDate, let ends = programme.endDate else { return nil }
            // Some guides have programmes that overlap.
            let from = max(starts, end), to = min(ends, last)
            guard to.timeIntervalSince(from) >= 60 else { return nil }
            end = to
            return Block(id: "\(programme.id)-\(from.timeIntervalSince1970)", title: programme.title, x: time.x(from),
                         width: CGFloat(to.timeIntervalSince(from) / 60) * time.perMinute, current: starts <= time.now && time.now < ends)
        }
    }

    private func timeline(color: Color, ink: Color) -> some View {
        let blocks = blocks
        return ZStack(alignment: .leading) {
            if blocks.isEmpty {
                Text(checked ? "No programme information" : " ").phoneFont(14, bold: false).foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, layout(16))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background { surface(on: false).opacity(0.6) }
            }
            ForEach(blocks) { block in
                if block.x < time.width, block.x + block.width > 0 { view(block, color: color, ink: ink) }
            }
        }
        .frame(width: time.width, height: height, alignment: .leading)
        .clipped()
    }

    private func view(_ block: Block, color: Color, ink: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let width = max(2, block.width - layout(5))
        // The name stays readable while its programme goes past the left edge.
        let hidden = max(0, -block.x), room = min(width, time.width - block.x) - hidden
        let gone = time.x(time.now) - block.x
        return ZStack(alignment: .leading) {
            if block.current {
                if playing { shape.fill(palette.cream) }
                else { shape.fill(color).overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.14), .black.opacity(0.14)], startPoint: .top, endPoint: .bottom)) } }
                HStack(spacing: 0) {
                    Color.black.opacity(0.10).frame(width: max(0, gone - 1))
                    PhoneGuideNowLine.color.frame(width: 2)
                }
                .clipShape(shape)
            } else {
                surface(on: false)
            }
            if room > layout(34) {
                HStack(spacing: layout(7)) {
                    if block.current, playing { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: layout(13), weight: .bold)) }
                    Text(block.title).phoneFont(block.current ? 15 : 14).lineLimit(1)
                }
                .foregroundStyle(block.current ? (playing ? StreamDesign.ink : ink) : .white)
                .padding(.leading, layout(13)).padding(.trailing, layout(7))
                .frame(width: room, alignment: .leading)
                .offset(x: hidden)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .offset(x: block.x)
    }
}

/// Sideways movement for the whole guide. SwiftUI would either block the vertical list or press a channel on the way.
private struct PhoneGuidePan: UIViewRepresentable {
    let time: PhoneGuideTime
    let active: Bool

    func makeUIView(context: Context) -> PanView {
        let view = PanView()
        view.time = time
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: PanView, context: Context) { view.pan.isEnabled = active }

    static func dismantleUIView(_ view: PanView, coordinator: ()) { view.detach() }

    final class PanView: UIView, UIGestureRecognizerDelegate {
        weak var time: PhoneGuideTime?
        private(set) lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            return pan
        }()

        /// The touches go to other views, so the window listens for this one.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(pan)
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard bounds.contains(touch.location(in: self)) else { return false }
            time?.stop()
            return true
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let speed = pan.velocity(in: self)
            return abs(speed.x) > abs(speed.y) * 1.2
        }

        @objc private func moved(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .changed:
                time?.move(by: pan.translation(in: self).x)
                pan.setTranslation(.zero, in: self)
            case .ended: time?.fling(pan.velocity(in: self).x)
            default: break
            }
        }
    }
}
