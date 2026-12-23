import SwiftUI

struct PhoneLoginView: View {
    @Environment(\.phoneLayout) private var layout
    @StateObject var viewModel: LoginViewModel
    let notice: String?
    @FocusState private var focus: Field?
    @State private var keyboard: CGFloat = 0
    private enum Field: Hashable { case server, username, password }

    init(viewModel: @autoclosure @escaping () -> LoginViewModel, notice: String?) {
        _viewModel = StateObject(wrappedValue: viewModel())
        self.notice = notice
    }

    /// The part of the screen above the keyboard.
    private var height: CGFloat { max(0, layout.size.height - keyboard) }

    var body: some View {
        HStack(spacing: layout(30)) {
            VStack(alignment: .leading, spacing: layout(10)) {
                StreamNitLogo(size: layout(58))
                Text("Connect your TV provider").phoneFont(17)
                // The keyboard leaves no room for it.
                if keyboard == 0 {
                    Text(notice ?? "Use the same login as on your Apple TV, or copy your provider's M3U link.").phoneFont(14, bold: false)
                        .foregroundStyle(StreamDesign.muted).fixedSize(horizontal: false, vertical: true)
                }
                PhonePill(title: "Paste M3U link", icon: "doc.on.clipboard") {
                    focus = nil
                    viewModel.use(link: UIPasteboard.general.string ?? "")
                }
                .padding(.top, layout(4))
                .accessibilityIdentifier("pasteLink")
            }
            .frame(width: layout(252), alignment: .leading)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    form.padding(.vertical, layout(12)).frame(minHeight: height)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focus) { field in
                    if field != .server { viewModel.splitServerLink() }
                    guard let field else { return }
                    withAnimation { proxy.scrollTo(field) }
                }
            }
            .frame(width: layout(470))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            withAnimation(.easeOut(duration: 0.25)) { keyboard = max(0, layout.size.height - frame.minY) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboard = 0 }
        }
    }

    // Username and password share a row, so all fields fit above the keyboard.
    private var form: some View {
        VStack(alignment: .leading, spacing: layout(10)) {
            field("Server address", error: viewModel.fieldErrors["server"]) {
                TextField("", text: $viewModel.serverAddress, prompt: prompt("http://provider.example"))
                    .keyboardType(.URL).textContentType(.URL).focused($focus, equals: .server).submitLabel(.next)
                    .onSubmit { focus = .username }.accessibilityIdentifier("serverURLField")
            }
            .id(Field.server)
            HStack(alignment: .top, spacing: layout(10)) {
                field("Username", error: viewModel.fieldErrors["username"]) {
                    TextField("", text: $viewModel.username).textContentType(.username).focused($focus, equals: .username)
                        .submitLabel(.next).onSubmit { focus = .password }.accessibilityIdentifier("usernameField")
                }
                .id(Field.username)
                field("Password", error: viewModel.fieldErrors["password"]) {
                    SecureField("", text: $viewModel.password).textContentType(.password).focused($focus, equals: .password)
                        .submitLabel(.go).onSubmit(connect).accessibilityIdentifier("passwordField")
                }
                .id(Field.password)
            }
            if let error = viewModel.errorMessage {
                Text(error).phoneFont(14).foregroundStyle(Color(red: 1, green: 0.62, blue: 0.62))
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("loginError")
            }
            HStack(spacing: layout(14)) {
                PhonePill(title: viewModel.isConnecting ? "Connecting…" : "Connect", kind: .primary, height: 52, action: connect)
                    .disabled(viewModel.isConnecting).accessibilityIdentifier("connectButton")
                if viewModel.isConnecting { ProgressView().tint(.white) }
                Spacer(minLength: 0)
                Toggle(isOn: $viewModel.rememberLogin) { Text("Stay signed in").phoneFont(15) }
                    .fixedSize().accessibilityIdentifier("rememberLoginToggle")
            }
            .padding(.top, layout(8))
            #if STREAMONE_UI_TESTING
            // iOS hides what a password field contains, also from tests.
            Text("\(viewModel.password.count) characters").phoneFont(8).accessibilityIdentifier("passwordLength")
            #endif
        }
    }

    private func prompt(_ text: String) -> Text { Text(text).foregroundColor(.white.opacity(0.45)) }

    private func field<Content: View>(_ title: String, error: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: layout(4)) {
            Text(title).phoneFont(13).foregroundStyle(StreamDesign.muted).padding(.leading, layout(6))
            content()
                .phoneFont(16).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, layout(16)).frame(height: max(44, layout(46)))
                .background { PhoneGloss(RoundedRectangle(cornerRadius: layout(18), style: .continuous), strength: 0.9) }
                .accessibilityLabel(title)
            if let error { Text(error).phoneFont(13).foregroundStyle(Color(red: 1, green: 0.62, blue: 0.62)).padding(.leading, layout(6)) }
        }
    }

    private func connect() {
        focus = nil
        Task { await viewModel.connect() }
    }
}

struct PhoneSettingsView: View {
    @Environment(\.phoneLayout) private var layout
    let account: XtreamAccount
    @ObservedObject var live: LiveTVViewModel
    let manage: (PlaylistKind) -> Void
    let signOut: () -> Void
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @AppStorage(ConnectionPreferences.startupKey) private var startup = StartupSection.home.rawValue
    @AppStorage(ConnectionPreferences.playbackModeKey) private var playback = PlaybackEngineMode.automatic.rawValue
    @AppStorage(ConnectionPreferences.engineOrderKey) private var engineOrder = ""
    @AppStorage(PhoneScene.storageKey) private var scene = ""
    @AppStorage(PhoneScene.filmPicturesKey) private var filmPictures = false
    @State private var confirmSignOut = false
    @State private var confirmClear = false
    @State private var message: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: layout(20)) {
                Text("Settings").phoneFont(26)
                section("Theme") {
                    HStack(spacing: layout(12)) { ForEach(StreamAppearance.allCases) { themeCard($0) } }
                }
                section("Background") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: layout(12)) {
                            sceneCard(nil)
                            ForEach(PhoneScene.allCases) { sceneCard($0) }
                        }
                        .padding(.trailing, layout.contentTrailing)
                    }
                    .padding(.trailing, -layout.contentTrailing)
                    Toggle(isOn: $filmPictures) { Text("Show film pictures on Home, Movies and Series").phoneFont(15) }
                        .fixedSize().padding(.top, layout(2)).accessibilityIdentifier("filmPictures")
                }
                section("Channel management") {
                    Text("Choose what you see, and change names and order.").phoneFont(14, bold: false).foregroundStyle(StreamDesign.muted)
                    HStack(spacing: layout(10)) {
                        ForEach(PlaylistKind.allCases, id: \.self) { kind in
                            PhonePill(title: kind.title, icon: kind.icon, height: 50) { manage(kind) }
                                .accessibilityIdentifier("manage-" + kind.rawValue)
                        }
                    }
                }
                section("Open the app with") {
                    pills(StartupSection.allCases.map { ($0.rawValue, $0.title) }, selected: startup) { startup = $0 }
                }
                section("Player") {
                    pills(PlaybackEngineMode.available.map { ($0.rawValue, $0.rawValue) }, selected: playback) { playback = $0 }
                    if playback == PlaybackEngineMode.automatic.rawValue {
                        Text("Live TV tries this player first").phoneFont(14, bold: false).foregroundStyle(StreamDesign.muted)
                        let order = PlaybackEngineOrder.parse(engineOrder).filter(PlaybackEngineMode.available.contains)
                        pills(PlaybackEngineMode.available.filter { $0 != .automatic }.map { ($0.rawValue, $0.rawValue) },
                              selected: order.first?.rawValue ?? "") { value in
                            if let engine = PlaybackEngineMode(rawValue: value) { engineOrder = PlaybackEngineOrder.movingFirst(engine, in: engineOrder) }
                        }
                        PhonePill(title: "Forget remembered players") {
                            PlaybackCompatibilityStore(accountScope: live.accountScope).clear()
                            message = "Remembered players cleared."
                        }
                    }
                }
                section("Account") {
                    if let date = account.expirationDate {
                        Text("Expires \(date.formatted(date: .long, time: .omitted))").phoneFont(14, bold: false).foregroundStyle(StreamDesign.muted)
                    }
                    HStack(spacing: layout(10)) {
                        PhonePill(title: "Sign out") { confirmSignOut = true }.accessibilityIdentifier("signOut")
                        PhonePill(title: "Clear viewing data") { confirmClear = true }
                        PhonePill(title: "Clear pictures") {
                            Task { await ArtworkDiagnostics.clear(); message = "Downloaded pictures cleared." }
                        }
                    }
                }
                Text(Self.version).phoneFont(13, bold: false).foregroundStyle(StreamDesign.muted)
            }
            .padding(.top, layout(20)).padding(.bottom, layout(84)).padding(.trailing, layout.contentTrailing)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Sign out and remove the saved login?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive, action: signOut)
        }
        .confirmationDialog("Remove favourites, history and progress of this account from this device?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { live.clearSavedLocalData(); message = "Viewing data cleared." }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK", role: .cancel) {} }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        return "StreamNit \(version)" + ((info?["StreamNitCommit"] as? String).map { ", build " + $0 } ?? "")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: layout(10)) {
            Text(title).phoneFont(18)
            content()
        }
    }

    private func pills(_ values: [(String, String)], selected: String, select: @escaping (String) -> Void) -> some View {
        HStack(spacing: layout(8)) {
            ForEach(values, id: \.0) { value, title in
                PhonePill(title: title, kind: value == selected ? .selected : .plain) { select(value) }
            }
        }
    }

    /// Nil is a different scene on each page.
    private func sceneCard(_ choice: PhoneScene?) -> some View {
        let selected = PhoneScene(rawValue: scene) == choice
        let shape = RoundedRectangle(cornerRadius: layout(22), style: .continuous)
        return Button { scene = choice?.rawValue ?? "" } label: {
            HStack(spacing: 0) {
                ForEach(choice.map { [$0] } ?? [.aurora, .pitch, .neon]) { PhoneSceneThumbnail(scene: $0) }
            }
            .overlay { LinearGradient(colors: [.black.opacity(0.72), .black.opacity(0)], startPoint: .bottom, endPoint: .center) }
            .overlay(alignment: .bottomLeading) {
                Text(choice?.title ?? "One per page").phoneFont(14).lineLimit(1).padding(.horizontal, layout(13)).padding(.bottom, layout(10))
            }
            .frame(width: layout(148), height: layout(88))
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(selected ? 0.95 : 0.16), lineWidth: selected ? 2.5 : 1) }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(choice?.title ?? "One per page")
        .accessibilityIdentifier("scene-" + (choice?.rawValue ?? "each"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func themeCard(_ theme: StreamAppearance) -> some View {
        let palette = StreamPalette.make(theme)
        let selected = StreamAppearance.resolve(appearance) == theme
        let shape = RoundedRectangle(cornerRadius: layout(22), style: .continuous)
        return Button { appearance = theme.rawValue } label: {
            VStack(alignment: .leading, spacing: layout(8)) {
                Capsule().fill(palette.cream).frame(width: layout(74), height: layout(12))
                Capsule().fill(.white.opacity(0.2)).frame(width: layout(100), height: layout(12))
                Spacer(minLength: 0)
                Text(theme.title).phoneFont(15)
            }
            .padding(layout(14))
            .frame(width: layout(160), height: layout(96), alignment: .leading)
            .background { PhoneSceneColors(theme: theme).clipShape(shape) }
            .overlay { shape.strokeBorder(.white.opacity(selected ? 0.95 : 0.16), lineWidth: selected ? 2.5 : 1) }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(theme.title)
        .accessibilityIdentifier("theme-" + theme.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
