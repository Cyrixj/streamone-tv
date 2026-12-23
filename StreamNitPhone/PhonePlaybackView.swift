import MobileVLCKit
import SwiftUI

/// Shows the video fullscreen, behind the lists of Live TV, or in a small box while the viewer browses. It is the
/// same video view everywhere, so playback does not restart when it changes size.
struct PhonePlaybackLayer: View {
    enum Place {
        /// Fills the screen behind Live TV.
        case behind
        /// Also there, but covered, because the picture is on another device or in the window of iOS.
        case covered
        /// The small box: in a corner where it hides least.
        case top, belowGroups, bottom
    }

    @Environment(\.phoneLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var player: PhonePlayer
    @ObservedObject var engine: PlaybackCoordinator
    @ObservedObject var live: LiveTVViewModel
    @ObservedObject var pictureInPicture: PhonePictureInPicture
    let place: Place
    @State private var pull: CGFloat = 0

    private var box: CGRect {
        let size = CGSize(width: layout(210), height: layout(56))
        let y: CGFloat
        switch place {
        case .top: y = layout(14)
        case .belowGroups: y = layout(14 + 10) + max(44, layout(44))
        case .bottom, .behind, .covered: y = layout.size.height - layout(16) - size.height
        }
        return CGRect(origin: CGPoint(x: layout.size.width - layout.contentTrailing - size.width, y: y), size: size)
    }

    private var showsBox: Bool { !player.fullscreen && !pictureInPicture.isActive && place != .behind && place != .covered }

    private var frame: CGRect {
        if player.fullscreen { return CGRect(origin: CGPoint(x: 0, y: pull), size: layout.size) }
        if !showsBox { return CGRect(origin: .zero, size: layout.size) }
        return CGRect(x: box.minX + layout(6), y: box.minY + layout(6), width: layout(74), height: layout(44))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if player.fullscreen {
                Color.black.opacity(1 - min(0.6, pull / 500))
            } else if showsBox {
                smallBox.frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
            }
            video
                .background(.black)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: showsBox ? layout(15) : 0, style: .continuous))
                .offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(false)
            if player.fullscreen {
                PhonePlayerControls(player: player, engine: engine, live: live, pull: $pull, leave: leave)
                    .opacity(pull > 0 ? 0.3 : 1)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .persistentSystemOverlays(player.fullscreen ? .hidden : .automatic)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88), value: player.fullscreen)
        .onAppear(perform: showPicture)
        .onChange(of: player.picture) { _ in showPicture() }
        .onChange(of: player.fullscreen) { _ in showPicture() }
        .onChange(of: layout.size) { _ in showPicture() }
        .onChange(of: place) { _ in showPicture() }
        .task(id: pictureInPicture.isActive) {
            // A stream that changes its format gets a new video layer, and with it a new window.
            while pictureInPicture.isActive, !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                if engine.state == .playing { pictureInPicture.attach(engine.metal?.pictureInPicture) }
            }
        }
        .onChange(of: engine.state) { state in
            player.updateNowPlaying()
            if state == .playing { player.pictureInPicture.attach(engine.metal?.pictureInPicture) }
            if case .finished = state, !player.isLive { player.playbackFinished() }
        }
    }

    @ViewBuilder private var video: some View {
        if let metal = engine.metal {
            HostedVideoSurface(video: metal.videoView)
        } else if let vlc = engine.vlc {
            HostedVideoSurface(video: vlc.videoView)
        } else if let av = engine.av {
            StreamPlayerSurface(engine: av)
        } else {
            Color.black
        }
    }

    /// The small box shows the whole picture. Behind the lists it fills the screen.
    private func showPicture() { engine.show(player.fullscreen ? player.picture : place == .behind ? .fill : .original, on: layout.size) }

    private func leave() {
        pull = 0
        player.fullscreen = false
    }

    private var smallBox: some View {
        let parts = StreamNitStyle.nameAndTag(player.item?.title ?? "")
        return HStack(spacing: 0) {
            Button { player.showFullscreen() } label: {
                HStack(spacing: layout(10)) {
                    Color.clear.frame(width: layout(74))
                    Text(player.isLive ? parts.name : player.item?.title ?? "").phoneFont(14).lineLimit(2)
                        .multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .padding(.leading, layout(6))
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel("Return to \(parts.name)")
            .accessibilityIdentifier("smallPlayer")
            Button { player.stop() } label: {
                Image(systemName: "xmark").font(.system(size: layout(15), weight: .bold)).frame(width: max(44, layout(44)), height: max(44, layout(44)))
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("stopPlayback")
        }
        .phoneBar(radius: layout(21))
    }
}

struct PhonePlayerControls: View {
    /// What a swipe does depends on where it starts: brightness at the left, volume at the right, leaving in the middle.
    private struct Swipe {
        enum Action { case brightness, volume, leave, none }
        let start: CGPoint
        let offset: CGFloat
        let action: Action
    }

    private struct Slide: Equatable {
        let from: Double
        let duration: Double
        var to: Double
    }

    /// Not published, because it changes with every movement of the fingers.
    private final class Moment { var date = Date.distantPast }

    enum Panel: Equatable { case channels, audio, subtitles, picture, cast, more }

    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ObservedObject var player: PhonePlayer
    @ObservedObject var engine: PlaybackCoordinator
    @ObservedObject var live: LiveTVViewModel
    @Binding var pull: CGFloat
    let leave: () -> Void
    @State private var visible = true
    @State private var panel: Panel?
    @State private var hideTask: Task<Void, Never>?
    @State private var accent: Color?
    /// Where the viewer drags a film to, as a part of its length.
    @State private var scrub: Double?
    @StateObject private var levels = PhoneLevels()
    @State private var swiping: Swipe?
    @GestureState private var pinching = false
    /// The end of a pinch or of holding. The button below the finger must not react to it.
    @State private var lastPinch = Moment()
    /// Holding the film and sliding to another time.
    @State private var slide: Slide?
    @GestureState private var holding = false
    @State private var pictureNotice: VideoPicture?
    @State private var noticeTask: Task<Void, Never>?

    private var connecting: Bool { engine.state == .preparing || engine.state == .buffering }

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
                .onTapGesture {
                    guard Date().timeIntervalSince(lastPinch.date) > 0.4 else { return }
                    if panel != nil { close() } else { setVisible(!visible) }
                }
                .gesture(DragGesture(minimumDistance: 14).onChanged(swipe).onEnded(endSwipe))
                .simultaneousGesture(holdAndSlide)
                .accessibilityLabel("Player")
                .accessibilityIdentifier("playbackSurface")
                .accessibilityValue(engine.engineName + " " + stateName)

            if case .failed(let message) = engine.state {
                failure(message)
            } else if connecting {
                ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
            }

            if let name = player.cast.active?.name, engine.castTarget != nil || engine.remote != nil { castSign(name) }
            if visible, panel == nil {
                controls.transition(.opacity)
            }
            if let pictureNotice {
                Text(pictureNotice.title).phoneFont(16).padding(.horizontal, layout(20)).frame(height: layout(44))
                    .phoneGlass(Capsule(), tint: .black, strength: 0.34)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, layout(20))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityIdentifier("pictureNotice")
            }
            if let slide { slideTime(slide) }
            PhoneVolumeAccess(view: levels.volumeView).frame(width: 1, height: 1).accessibilityHidden(true)
            if let level = levels.shown {
                PhoneLevelIndicator(level: level)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, layout(20))
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if let panel {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    sidePanel(panel)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: visible)
        .animation(.easeInOut(duration: 0.25), value: panel)
        // On the whole player, because the fingers often start on a button in the middle.
        .simultaneousGesture(MagnificationGesture().updating($pinching) { _, state, _ in state = true }.onChanged { _ in
            lastPinch.date = Date()
        }.onEnded { scale in
            lastPinch.date = Date()
            guard panel == nil else { return }
            if scale > 1.06 { choose(.fill) } else if scale < 0.94 { choose(.original) }
        })
        .animation(.easeInOut(duration: 0.2), value: levels.shown == nil)
        .animation(.easeInOut(duration: 0.2), value: pictureNotice)
        .animation(.easeInOut(duration: 0.18), value: slide == nil)
        .onChange(of: holding) { holding in
            // iOS can take the touch away without an end.
            if !holding { DispatchQueue.main.async { endSlide(jump: false) } }
        }
        // A swipe near the edge belongs to the player first, not to Control Center or the Home Screen.
        .defersSystemGestures(on: .vertical)
        .onAppear { scheduleHide(); levels.start() }
        .onDisappear { hideTask?.cancel(); noticeTask?.cancel(); levels.stop() }
        .onChange(of: engine.state) { state in
            // Shows the player, the resolution and the sound once the stream has connected.
            if state == .playing { setVisible(true) } else if state.isTerminal { setVisible(true) }
        }
        .onChange(of: player.item?.id) { _ in setVisible(true) }
    }

    private var stateName: String {
        switch engine.state {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .playing: return "playing"
        case .buffering: return "buffering"
        case .paused: return "paused"
        case .finished: return "finished"
        case .failed: return "failed"
        }
    }

    // MARK: Holding and sliding

    private var holdAndSlide: some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if slide == nil { beginSlide() }
                if let drag { moveSlide(by: drag.translation.width) }
            }
            .onEnded { _ in endSlide(jump: true) }
    }

    private func beginSlide() {
        guard panel == nil, !player.isLive, engine.canSeek, !engine.state.isTerminal, let position = engine.position else { return }
        levels.cancel()
        pull = 0
        setVisible(true)
        hideTask?.cancel()
        slide = Slide(from: position.seconds, duration: position.duration, to: position.seconds)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func moveSlide(by distance: CGFloat) {
        guard var slide else { return }
        lastPinch.date = Date()
        // Slow at first, for seconds and minutes. Most of the screen's width reaches the end of any film.
        let part = Double(distance / max(1, layout.size.width))
        let change = (0.2 * abs(part) + 1.4 * part * part) * slide.duration
        slide.to = min(max(0, slide.from + (part < 0 ? -change : change)), max(0, slide.duration - 1))
        self.slide = slide
        scrub = slide.to / slide.duration
    }

    private func endSlide(jump: Bool) {
        guard let slide else { return }
        lastPinch.date = Date()
        self.slide = nil
        if jump, abs(slide.to - slide.from) >= 1 { go(to: slide.to) } else { scrub = nil; scheduleHide() }
    }

    /// Keeps the knob in place until the player has arrived.
    private func go(to seconds: Double) {
        guard let position = engine.position else { scrub = nil; return }
        engine.seek(seconds: Int32((seconds - position.seconds).rounded()))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard slide == nil else { return }
            scrub = nil
            scheduleHide()
        }
    }

    private func slideTime(_ slide: Slide) -> some View {
        let change = Int((slide.to - slide.from).rounded())
        let size = abs(change)
        let amount = size >= 3_600 ? String(format: "%d:%02d:%02d", size / 3_600, size / 60 % 60, size % 60) : String(format: "%d:%02d", size / 60, size % 60)
        return VStack(spacing: layout(1)) {
            Text(PlayerTimeline.position(slide.to, of: slide.duration)?.start ?? "").phoneFont(37)
            Text((change < 0 ? "−" : "+") + amount).phoneFont(17).opacity(0.82)
        }
        .monospacedDigit()
        .padding(.horizontal, layout(36)).frame(minWidth: layout(220)).frame(height: layout(92))
        .phoneGlass(RoundedRectangle(cornerRadius: layout(30), style: .continuous), tint: .black, strength: 0.32)
        .offset(y: -layout(48))
        .allowsHitTesting(false)
        .transition(.opacity)
        .accessibilityIdentifier("slideTime")
    }

    // MARK: Swiping

    private func swipe(_ value: DragGesture.Value) {
        guard panel == nil else { return }
        if pinching || slide != nil {
            // The first finger of a pinch starts as a swipe. It does nothing until it leaves the screen.
            swiping = Swipe(start: value.startLocation, offset: 0, action: .none)
            levels.cancel()
            pull = 0
            return
        }
        // iOS can cancel a swipe without an end, so a different start means a new one.
        if swiping == nil || swiping?.start != value.startLocation {
            let action: Swipe.Action
            if abs(value.translation.height) <= abs(value.translation.width) { action = .none }
            else if value.startLocation.x < layout.size.width / 3 { action = .brightness }
            else if value.startLocation.x > layout.size.width * 2 / 3 { action = .volume }
            else { action = .leave }
            swiping = Swipe(start: value.startLocation, offset: value.translation.height, action: action)
            if action == .brightness { levels.begin(.brightness) }
            if action == .volume { levels.begin(.volume) }
        }
        guard let swiping else { return }
        switch swiping.action {
        case .brightness, .volume: levels.move(by: -(value.translation.height - swiping.offset) / (layout.size.height * 0.65))
        case .leave: pull = max(0, value.translation.height)
        case .none: break
        }
    }

    private func endSwipe(_ value: DragGesture.Value) {
        let leaves = swiping?.action == .leave
        swiping = nil
        levels.end()
        if leaves, pull > layout(90) || (pull > 0 && value.predictedEndTranslation.height > layout(240)) { leave() }
        else { withAnimation(.easeOut(duration: 0.2)) { pull = 0 } }
    }

    private func choose(_ picture: VideoPicture) {
        player.choose(picture)
        pictureNotice = picture
        noticeTask?.cancel()
        noticeTask = Task {
            do { try await Task.sleep(nanoseconds: 1_300_000_000) } catch { return }
            pictureNotice = nil
        }
        scheduleHide()
    }

    // MARK: Showing and hiding

    private func setVisible(_ value: Bool) {
        visible = value
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard visible, !voiceOver else { return }
        hideTask = Task { @MainActor in
            var seconds: UInt64 = 4
            #if STREAMONE_UI_TESTING
            seconds = 120
            #endif
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            // Paused or stopped video keeps its controls.
            if engine.state == .playing, panel == nil, scrub == nil { visible = false }
        }
    }

    private func open(_ value: Panel) {
        hideTask?.cancel()
        panel = value
    }

    private func close() {
        panel = nil
        setVisible(true)
    }

    // MARK: Controls

    private var controls: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.3),
                                   .init(color: .clear, location: 0.46), .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: layout(10)) {
                    PhoneRoundButton(title: "Back to the app", icon: "chevron.down", overVideo: true, action: leave)
                        .accessibilityIdentifier("leavePlayer")
                    Spacer()
                    let filled = player.picture == .fill
                    PhoneRoundButton(title: filled ? "Show the whole picture" : "Zoom to fill",
                                     icon: filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                     overVideo: true) { choose(filled ? .original : .fill) }
                        .accessibilityValue(player.picture.title)
                        .accessibilityIdentifier("zoomVideo")
                    PhoneRoundButton(title: "Picture size", icon: "aspectratio", overVideo: true) { open(.picture) }
                        .accessibilityIdentifier("openPicture")
                    if engine.metal != nil { PhonePictureInPictureButton(model: player.pictureInPicture) }
                    PhoneRoundButton(title: "Play on another device", icon: "tv.badge.wifi", overVideo: true) { open(.cast) }
                        .accessibilityIdentifier("openCast")
                }
                .padding(.top, layout(20))
                Spacer(minLength: 0)
                bar.padding(.bottom, layout(24))
            }
            .padding(.horizontal, layout.playerSide)
            channelCards
                .padding(.horizontal, layout.playerSide)
                .offset(y: -layout(36))
            center.offset(y: -layout(36))
        }
    }

    /// The channels before and after this one, under the thumbs.
    private var channelCards: some View {
        HStack {
            if let previous = player.previousChannel { channelCard(previous, forward: false) }
            Spacer(minLength: 0)
            if let next = player.nextChannel { channelCard(next, forward: true) }
        }
    }

    private func channelCard(_ channel: LiveChannel, forward: Bool) -> some View {
        let tile = ChannelTile(name: StreamNitStyle.nameAndTag(channel.name).name, url: channel.logoURL, localData: channel.customLogoData,
                               width: layout(66), height: layout(39), radius: layout(14), textSize: layout(12))
            .id(channel.id)
            .transition(.opacity)
        let arrow = Image(systemName: forward ? "chevron.right" : "chevron.left").font(.system(size: layout(16), weight: .bold))
        return Button {
            press {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeInOut(duration: 0.2)) { player.switchChannel(forward: forward) }
            }
        } label: {
            HStack(spacing: layout(8)) {
                if forward { tile; arrow } else { arrow; tile }
            }
            .foregroundStyle(.white)
            .padding(forward ? .leading : .trailing, layout(8))
            .padding(forward ? .trailing : .leading, layout(11))
            .frame(height: layout(55))
            .phoneGlass(RoundedRectangle(cornerRadius: layout(21), style: .continuous), tint: .black, strength: 0.3)
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel((forward ? "Next channel, " : "Previous channel, ") + StreamNitStyle.displayName(channel.name))
        .accessibilityIdentifier(forward ? "nextChannel" : "previousChannel")
    }

    private func castSign(_ name: String) -> some View {
        VStack(spacing: layout(7)) {
            Image(systemName: "tv").font(.system(size: layout(36), weight: .medium))
            Text("Playing on " + name).phoneFont(18).lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.82))
        .offset(y: -layout(visible ? 128 : 10))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("castSign")
    }

    /// For the buttons in the middle. A pinch often starts on one of them and must not press it.
    private func press(_ action: () -> Void) {
        guard Date().timeIntervalSince(lastPinch.date) > 0.4 else { return }
        action()
        scheduleHide()
    }

    @ViewBuilder private var center: some View {
        if engine.state == .finished {
            PhonePill(title: "Play again", icon: "arrow.counterclockwise", kind: .primary, height: 52) { engine.retry() }
                .accessibilityIdentifier("playAgain")
        }
        if !connecting, !engine.state.isTerminal {
            HStack(spacing: layout(34)) {
                if engine.canSeek, !player.isLive {
                    PhoneRoundButton(title: "Back 10 seconds", icon: "gobackward.10", size: 56, overVideo: true) { press { engine.seek(seconds: -10) } }
                }
                PhoneRoundButton(title: engine.state == .paused ? "Play" : "Pause", icon: engine.state == .paused ? "play.fill" : "pause.fill",
                                 size: 76, overVideo: true) { press { engine.togglePlayback() } }
                    .accessibilityIdentifier("pauseButton")
                if engine.canSeek, !player.isLive {
                    PhoneRoundButton(title: "Forward 10 seconds", icon: "goforward.10", size: 56, overVideo: true) { press { engine.seek(seconds: 10) } }
                }
            }
            .opacity(slide == nil ? 1 : 0)
            .simultaneousGesture(holdAndSlide)
        }
    }

    private var bar: some View {
        let title = player.item?.title ?? ""
        let parts: (name: String, tag: String?) = player.isLive ? StreamNitStyle.nameAndTag(title) : (title, nil)
        let shape = RoundedRectangle(cornerRadius: layout(30), style: .continuous)
        return VStack(spacing: layout(11)) {
            HStack(spacing: layout(14)) {
                if player.isLive {
                    ChannelTile(name: parts.name, url: player.item?.artwork, localData: player.channel?.customLogoData,
                                width: layout(92), height: layout(54), radius: layout(18), textSize: layout(18)) { accent = $0 }
                }
                VStack(alignment: .leading, spacing: layout(2)) {
                    HStack(spacing: layout(10)) {
                        Text(parts.name).phoneFont(21).lineLimit(1).minimumScaleFactor(0.75)
                        if let tag = parts.tag { Text(tag).phoneFont(11).tracking(1.4).opacity(0.8).lineLimit(1).fixedSize() }
                        if let summary = engine.streamSummary {
                            Text(summary).phoneFont(12).lineLimit(1).fixedSize()
                                .padding(.horizontal, layout(9)).padding(.vertical, layout(3))
                                .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1.5) }
                                .accessibilityIdentifier("streamSummary")
                        }
                    }
                    if player.isLive { programme }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: layout(8)) {
                    if player.isLive {
                        PhonePill(title: "Channels", icon: "line.3.horizontal", kind: .primary) { open(.channels) }
                            .accessibilityIdentifier("openChannels")
                    }
                    if !engine.subtitleTracks.isEmpty {
                        PhoneRoundButton(title: "Subtitles", icon: "captions.bubble") { open(.subtitles) }
                    }
                    if engine.audioTracks.count > 1 {
                        PhoneRoundButton(title: "Audio", icon: "waveform") { open(.audio) }
                    }
                    PhoneRoundButton(title: "More", icon: "ellipsis") { open(.more) }
                        .accessibilityIdentifier("openMore")
                }
            }
            timeline
        }
        .padding(EdgeInsets(top: layout(11), leading: layout(player.isLive ? 11 : 22), bottom: layout(12), trailing: layout(16)))
        .phoneGlass(shape, tint: palette.background, strength: 0.42)
    }

    private var programme: some View {
        let info = player.programmes
        return HStack(spacing: layout(12)) {
            if let current = info.current {
                Text(current.title).lineLimit(1)
                if let next = info.next { Text("Next \(next.title)").foregroundStyle(.white.opacity(0.74)).lineLimit(1) }
            } else {
                Text(info.loading ? " " : "No programme information").foregroundStyle(.white.opacity(0.74))
            }
        }
        .phoneFont(15, bold: false)
    }

    @ViewBuilder private var timeline: some View {
        if player.isLive {
            if player.programmes.current != nil {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    if let line = PlayerTimeline.programme(player.programmes.current, at: context.date) {
                        HStack(spacing: layout(12)) {
                            Text(line.start)
                            PhoneProgressLine(value: line.fraction, color: accent ?? palette.accent, height: layout(5))
                            Text(line.end)
                        }
                        .phoneFont(13, bold: false).monospacedDigit().foregroundStyle(.white.opacity(0.74))
                        .padding(.horizontal, layout(5))
                    }
                }
            }
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let position = engine.position { scrubber(position) }
            }
        }
    }

    private func scrubber(_ position: (seconds: Double, duration: Double)) -> some View {
        let shown = scrub ?? position.seconds / position.duration
        let line = PlayerTimeline.position(shown * position.duration, of: position.duration)
        return HStack(spacing: layout(12)) {
            Text(line?.start ?? "")
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    PhoneProgressLine(value: shown, color: palette.accent, height: layout(5))
                    if let slide {
                        Capsule().fill(.white.opacity(0.75)).frame(width: 3, height: layout(11)).offset(x: width * slide.from / slide.duration - 1.5)
                    }
                    Circle().fill(.white).frame(width: layout(slide == nil ? 16 : 20), height: layout(slide == nil ? 16 : 20))
                        .offset(x: width * shown - layout(slide == nil ? 8 : 10))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard engine.canSeek else { return }
                        hideTask?.cancel()
                        scrub = min(1, max(0, value.location.x / max(1, width)))
                    }
                    .onEnded { _ in if let scrub { go(to: scrub * position.duration) } })
            }
            .frame(height: layout(26))
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityIdentifier("position")
            .accessibilityValue(line?.start ?? "")
            .accessibilityAdjustableAction { engine.seek(seconds: $0 == .increment ? 10 : -10) }
            Text(line?.end ?? "")
        }
        .phoneFont(13, bold: false).monospacedDigit().foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, layout(5))
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: layout(14)) {
            Text(message.replacingOccurrences(of: "Open Diagnostics for details.", with: "Tap Details to see why.")).phoneFont(16).multilineTextAlignment(.center).accessibilityIdentifier("playbackFailure")
            HStack(spacing: layout(10)) {
                PhonePill(title: "Try again", kind: .primary) { engine.retry() }
                PhonePill(title: "Details") { open(.more) }
                PhonePill(title: "Close") { player.stop() }
            }
        }
        .padding(layout(22))
        .frame(maxWidth: layout(420))
        .phoneBar(radius: layout(28))
        .offset(y: -layout(36))
    }

    // MARK: Panels at the right edge

    private func sidePanel(_ panel: Panel) -> some View {
        let trailing = max(layout(20), layout.cameraOnLeft ? layout(24) : layout.sideMargin)
        let shape = UnevenRoundedRectangle(topLeadingRadius: layout(34), bottomLeadingRadius: layout(34), style: .continuous)
        let title: (name: String, tag: String?)
        switch panel {
        case .channels: title = StreamNitStyle.nameAndTag(live.selectionTitle, isCategory: true)
        case .audio: title = ("Audio", nil)
        case .subtitles: title = ("Subtitles", nil)
        case .picture: title = ("Picture size", nil)
        case .cast: title = ("Play on", nil)
        case .more: title = ("More", nil)
        }
        return VStack(spacing: layout(6)) {
            HStack(alignment: .firstTextBaseline, spacing: layout(9)) {
                Text(title.name).phoneFont(19).lineLimit(1)
                if let tag = title.tag { Text(tag).phoneFont(11).tracking(1.4).opacity(0.8).lineLimit(1) }
                Spacer(minLength: 0)
            }
            .padding(.leading, layout(8))
            .padding(.trailing, 44)
            .frame(height: max(44, layout(44)))
            .overlay(alignment: .trailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: layout(16), weight: .bold)).frame(width: 44, height: 44)
                }
                .buttonStyle(PhonePressStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closePanel")
            }
            switch panel {
            case .channels:
                PhoneChannelList(viewModel: live, player: player, height: 60, topSpace: 0) { channel in
                    player.play(channel)
                }
            case .audio:
                choices([("Automatic", nil)] + engine.audioTracks.enumerated().map { ($0.element, $0.offset) }) { engine.selectAudioTrack(at: $0) }
            case .subtitles:
                choices([("Off", nil)] + engine.subtitleTracks.enumerated().map { ($0.element, $0.offset) }) { engine.selectSubtitleTrack(at: $0) }
            case .picture:
                choices(VideoPicture.allCases.enumerated().map { ($0.element.title, $0.offset) },
                        selected: VideoPicture.allCases.firstIndex(of: player.picture)) { index in
                    if let index { choose(VideoPicture.allCases[index]) }
                }
            case .cast:
                PhoneCastList(cast: player.cast, playHere: { close(); player.play(on: nil) },
                              playOnChromecast: { close(); player.play(on: $0) })
            case .more:
                PhoneStreamDetails(engine: engine, player: player, live: live)
            }
        }
        .padding(.top, layout(12))
        .padding(.leading, layout(14))
        .padding(.trailing, trailing)
        .frame(width: layout(356) + trailing)
        .frame(maxHeight: .infinity, alignment: .top)
        .phoneGlass(shape, tint: palette.background, strength: 0.55)
        .clipShape(shape)
        .accessibilityAction(.escape, close)
    }

    private func choices(_ values: [(title: String, index: Int?)], selected: Int? = nil, select: @escaping (Int?) -> Void) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: layout(7)) {
                ForEach(values.indices, id: \.self) { position in
                    Button { select(values[position].index); close() } label: {
                        let on = selected == position
                        let shape = RoundedRectangle(cornerRadius: layout(19), style: .continuous)
                        Text(values[position].title).phoneFont(16).lineLimit(1)
                            .foregroundStyle(on ? StreamDesign.ink : .white)
                            .padding(.horizontal, layout(18))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: layout(50))
                            .background { if on { shape.fill(palette.cream) } else { PhoneGloss(shape, strength: 0.75) } }
                    }
                    .accessibilityAddTraits(selected == position ? .isSelected : [])
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.bottom, layout(24))
        }
    }
}

private struct PhonePictureInPictureButton: View {
    @ObservedObject var model: PhonePictureInPicture
    var body: some View {
        if model.isAvailable {
            PhoneRoundButton(title: "Picture in Picture", icon: "pip.enter", overVideo: true) { model.start() }
        }
    }
}

/// The player choice and what is known about the stream. It shows no addresses, because they contain the login.
private struct PhoneStreamDetails: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var engine: PlaybackCoordinator
    @ObservedObject var player: PhonePlayer
    @ObservedObject var live: LiveTVViewModel

    var body: some View {
        let info = engine.diagnostics
        let video = info.video
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: layout(12)) {
                if let channel = player.channel {
                    PhonePill(title: live.isFavorite(channel) ? "Remove from favourites" : "Add to favourites",
                              icon: live.isFavorite(channel) ? "heart.fill" : "heart") { live.toggleFavorite(channel) }
                }
                Text("Player").phoneFont(15).foregroundStyle(StreamDesign.muted)
                HStack(spacing: layout(8)) {
                    ForEach(PlaybackEngineMode.available) { mode in
                        PhonePill(title: mode.rawValue, kind: engine.mode == mode ? .selected : .plain) { engine.selectMode(mode) }
                    }
                }
                Text("Stream").phoneFont(15).foregroundStyle(StreamDesign.muted)
                VStack(spacing: layout(7)) {
                    line("Playing with", engine.engineName)
                    line("Status", info.reason)
                    line("Resolution", video.resolution)
                    line("Video", video.videoCodec)
                    line("Sound", video.audioCodec)
                    line("Frames per second", video.frameRate.map { $0.formatted(.number.precision(.fractionLength(0...2))) })
                    line("HDR", video.hdr)
                    line("Time to start", info.startupSeconds.map { $0.formatted(.number.precision(.fractionLength(1))) + " s" })
                    line("Dropped frames", video.dropped.map(String.init))
                }
                if !info.failures.isEmpty {
                    Text("Earlier attempts").phoneFont(15).foregroundStyle(StreamDesign.muted)
                    ForEach(Array(info.failures.enumerated()), id: \.offset) { _, text in
                        Text(text).phoneFont(13, bold: false).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, layout(8))
            .padding(.bottom, layout(24))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func line(_ title: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: layout(12)) {
                Text(title).foregroundStyle(StreamDesign.muted)
                Spacer(minLength: 0)
                Text(value).multilineTextAlignment(.trailing)
            }
            .phoneFont(14, bold: false)
        }
    }
}
