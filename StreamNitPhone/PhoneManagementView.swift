import SwiftUI

extension PlaylistKind {
    var title: String {
        switch self {
        case .live: return "Live TV"
        case .movies: return "Movies"
        case .series: return "Series"
        }
    }
    var icon: String {
        switch self {
        case .live: return "tv"
        case .movies: return "film"
        case .series: return "rectangle.stack"
        }
    }
    /// What a group contains.
    var contents: String {
        switch self {
        case .live: return "Channels"
        case .movies: return "Movies"
        case .series: return "Series"
        }
    }
}

/// Shows, hides, renames and orders the groups of the provider, and the channels, films and series in them.
/// Changes are saved at once. The lists of the app follow when the viewer leaves the page.
struct PhoneManagementView: View {
    private struct Rename: Equatable {
        let id: String
        let original: String
    }

    @Environment(\.phoneLayout) private var layout
    @ObservedObject var playlist: PlaylistManager
    @State var kind: PlaylistKind
    let back: () -> Void
    @State private var groups: [LiveCategory] = []
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var search = ""
    @State private var openGroup: LiveCategory?
    @State private var renaming: Rename?
    @State private var showingRename = false
    @State private var newName = ""
    @State private var confirmRestore = false
    @State private var saveFailed = false

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sorted: [LiveCategory] { playlist.rules.sortedCategories(groups, kind: kind) }

    var body: some View {
        ZStack {
            groupPage
                // Stays below the open group, so the list keeps its position.
                .opacity(openGroup == nil ? 1 : 0)
                .accessibilityHidden(openGroup != nil)
                .allowsHitTesting(openGroup == nil)
            if let openGroup {
                PhoneGroupPage(playlist: playlist, kind: kind, group: openGroup) { self.openGroup = nil }
            }
        }
        .task(id: kind.rawValue + String(attempt)) { await load() }
        .onDisappear { playlist.applyLocalChanges() }
        .phoneRename("Rename group", isPresented: $showingRename, name: $newName) {
            guard let renaming else { return }
            let name = PlaylistRules.cleanName(newName).flatMap { $0 == renaming.original ? nil : $0 }
            change { $0.renameCategory(renaming.id, to: name, kind: kind) }
        }
        .confirmationDialog("Show every group and item in \(kind.title) again, with the provider's names and order?",
                            isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore", role: .destructive) { change { $0.reset(kind, categories: groups.map(\.id)) } }
        }
        .alert("The change could not be saved.", isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
    }

    private func load() async {
        loading = true
        failed = false
        groups = []
        do {
            let loaded = try await playlist.allCategories(kind)
            guard !Task.isCancelled else { return }
            groups = loaded
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }

    private func change(_ edit: (inout PlaylistRules) -> Void) {
        if !playlist.change(kind, edit) { saveFailed = true }
    }

    private var groupPage: some View {
        let all = sorted
        let found = query.isEmpty ? all : all.filter { $0.name.localizedStandardContains(query) }
        let shown = groups.filter { playlist.rules.categoryVisible($0.id, kind: kind) }.count
        return VStack(alignment: .leading, spacing: layout(10)) {
            HStack(spacing: layout(12)) {
                PhoneRoundButton(title: "Back", icon: "chevron.left", action: back).accessibilityIdentifier("closePage")
                VStack(alignment: .leading, spacing: 0) {
                    Text("Channel management").phoneFont(21).lineLimit(1)
                    Text(loading ? "Loading…" : "\(shown) of \(groups.count) groups shown").phoneFont(13, bold: false)
                        .foregroundStyle(StreamDesign.muted).lineLimit(1).accessibilityIdentifier("shownGroups")
                }
                Spacer(minLength: 0)
                ForEach(PlaylistKind.allCases, id: \.self) { value in
                    PhonePill(title: value.title, kind: value == kind ? .selected : .plain) {
                        search = ""
                        kind = value
                    }
                    .accessibilityIdentifier("manageKind-" + value.rawValue)
                }
            }
            HStack(spacing: layout(8)) {
                PhoneFilterField(text: $search, prompt: "Find a group")
                PhonePill(title: query.isEmpty ? "Select all" : "Select found") { setVisible(found, true) }
                    .accessibilityIdentifier("selectAll")
                PhonePill(title: query.isEmpty ? "Deselect all" : "Deselect found") { setVisible(found, false) }
                    .accessibilityIdentifier("deselectAll")
                Menu {
                    Button { change { $0.orderCategories(all.sorted { label($0) < label($1) }.map(\.id), kind: kind) } } label: {
                        Label("Sort from A to Z", systemImage: "textformat")
                    }
                    Button(role: .destructive) { confirmRestore = true } label: {
                        Label("Restore original", systemImage: "arrow.counterclockwise")
                    }
                } label: { PhoneMenuSymbol() }
                .accessibilityLabel("More")
                .accessibilityIdentifier("managementMenu")
            }
            .disabled(groups.isEmpty)
            if loading {
                PhoneNotice(text: "Loading groups…", loading: true)
            } else if failed {
                PhoneNotice(text: "The groups could not be loaded. Check your connection.") { attempt += 1 }
            } else if found.isEmpty {
                PhoneNotice(text: query.isEmpty ? "Your provider has no groups here." : "No group found for “\(query)”.")
            } else {
                list(found, all: all)
            }
        }
        .padding(.top, layout(16))
        .padding(.trailing, layout.contentTrailing)
    }

    /// Sorting ignores the country code in front of the name.
    private func label(_ group: LiveCategory) -> String {
        StreamNitStyle.displayName(playlist.rules.categories[kind.key(group.id)]?.name ?? group.name).lowercased()
    }

    private func setVisible(_ groups: [LiveCategory], _ visible: Bool) {
        change { $0.setCategories(groups.map(\.id), visible: visible, kind: kind) }
    }

    private func list(_ found: [LiveCategory], all: [LiveCategory]) -> some View {
        List {
            ForEach(found) { group in
                row(group, all: all).phoneManagementRow()
            }
            .onMove(perform: query.isEmpty ? { from, to in
                var ids = all.map(\.id)
                ids.move(fromOffsets: from, toOffset: to)
                change { $0.orderCategories(ids, kind: kind) }
            } : nil)
            Color.clear.frame(height: layout(60)).phoneManagementRow().accessibilityHidden(true)
        }
        .phoneManagementList()
        .id(kind)
        .overlay(alignment: .bottom) { PhoneBottomFade() }
    }

    private func row(_ group: LiveCategory, all: [LiveCategory]) -> some View {
        let rule = playlist.rules.categories[kind.key(group.id)]
        let visible = playlist.rules.categoryVisible(group.id, kind: kind)
        let name = rule?.name ?? group.name
        let index = all.firstIndex { $0.id == group.id } ?? 0
        return HStack(spacing: layout(4)) {
            Button { setVisible([group], !visible) } label: {
                let parts = StreamNitStyle.nameAndTag(name, isCategory: true)
                HStack(spacing: layout(12)) {
                    PhoneCheckmark(on: visible)
                    Text(parts.name).phoneFont(16).lineLimit(1)
                    if let tag = parts.tag { Text(tag).phoneFont(10).tracking(1.2).opacity(0.8).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                .opacity(visible ? 1 : 0.55)
                .padding(.leading, layout(14))
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel(name)
            .accessibilityValue(visible ? "Shown" : "Hidden")
            .accessibilityIdentifier("group-" + group.id)
            Button { openGroup = LiveCategory(id: group.id, name: name) } label: {
                HStack(spacing: layout(6)) {
                    Text(kind.contents).phoneFont(14)
                    Image(systemName: "chevron.right").font(.system(size: layout(12), weight: .bold))
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, layout(12))
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel("\(kind.contents) in \(name)")
            .accessibilityIdentifier("openGroup-" + group.id)
            Menu {
                Button { newName = name; renaming = Rename(id: group.id, original: group.name); showingRename = true } label: { Label("Rename", systemImage: "pencil") }
                if index > 0 {
                    Button { move(index, to: 0, all) } label: { Label("Move to top", systemImage: "arrow.up.to.line") }
                    Button { move(index, to: index - 1, all) } label: { Label("Move up", systemImage: "arrow.up") }
                }
                if index < all.count - 1 {
                    Button { move(index, to: index + 2, all) } label: { Label("Move down", systemImage: "arrow.down") }
                    Button { move(index, to: all.count, all) } label: { Label("Move to bottom", systemImage: "arrow.down.to.line") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: layout(16), weight: .bold))
                    .frame(width: max(44, layout(44))).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .accessibilityLabel("Change \(name)")
            .accessibilityIdentifier("groupMenu-" + group.id)
        }
        .padding(.trailing, layout(6))
        .phoneManagementCell()
    }

    private func move(_ index: Int, to target: Int, _ all: [LiveCategory]) {
        var ids = all.map(\.id)
        ids.move(fromOffsets: IndexSet(integer: index), toOffset: target)
        withAnimation { change { $0.orderCategories(ids, kind: kind) } }
    }
}

/// The channels, films or series of one group.
private struct PhoneGroupPage: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var playlist: PlaylistManager
    let kind: PlaylistKind
    let group: LiveCategory
    let back: () -> Void
    @State private var items: [PlaylistManagedItem] = []
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var search = ""
    @State private var renaming: PlaylistManagedItem?
    @State private var showingRename = false
    @State private var newName = ""
    @State private var saveFailed = false

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func name(_ item: PlaylistManagedItem) -> String { playlist.rules.items[kind.key(item.id)]?.name ?? item.name }
    private func visible(_ item: PlaylistManagedItem) -> Bool {
        playlist.rules.fullLibrary || playlist.rules.items[kind.key(item.id)]?.visible != false
    }
    private func change(_ edit: (inout PlaylistRules) -> Void) {
        if !playlist.change(kind, edit) { saveFailed = true }
    }

    var body: some View {
        let found = query.isEmpty ? items : items.filter { name($0).localizedStandardContains(query) }
        let groupVisible = playlist.rules.categoryVisible(group.id, kind: kind)
        VStack(alignment: .leading, spacing: layout(10)) {
            HStack(spacing: layout(12)) {
                PhoneRoundButton(title: "Back to the groups", icon: "chevron.left", action: back).accessibilityIdentifier("closeGroup")
                VStack(alignment: .leading, spacing: 0) {
                    Text(StreamNitStyle.displayName(group.name)).phoneFont(21).lineLimit(1)
                    Text(loading ? "Loading…" : groupVisible ? "\(items.filter(visible).count) of \(items.count) shown"
                         : "This group is hidden").phoneFont(13, bold: false).foregroundStyle(StreamDesign.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !groupVisible {
                    PhonePill(title: "Show group", kind: .primary) { change { $0.setCategories([group.id], visible: true, kind: kind) } }
                }
            }
            HStack(spacing: layout(8)) {
                PhoneFilterField(text: $search, prompt: "Find in this group")
                PhonePill(title: query.isEmpty ? "Select all" : "Select found") { set(found, true) }
                PhonePill(title: query.isEmpty ? "Deselect all" : "Deselect found") { set(found, false) }
            }
            .disabled(items.isEmpty)
            if loading {
                PhoneNotice(text: "Loading \(kind.contents.lowercased())…", loading: true)
            } else if failed {
                PhoneNotice(text: "This group could not be loaded. Check your connection.") { attempt += 1 }
            } else if found.isEmpty {
                PhoneNotice(text: query.isEmpty ? "This group is empty." : "Nothing found for “\(query)”.")
            } else {
                List {
                    ForEach(found) { item in row(item).phoneManagementRow() }
                    Color.clear.frame(height: layout(60)).phoneManagementRow().accessibilityHidden(true)
                }
                .phoneManagementList()
                .overlay(alignment: .bottom) { PhoneBottomFade() }
            }
        }
        .padding(.top, layout(16))
        .padding(.trailing, layout.contentTrailing)
        .task(id: attempt) {
            loading = true
            failed = false
            do {
                let loaded = try await playlist.allItems(kind, category: group.id)
                guard !Task.isCancelled else { return }
                items = kind == .live ? loaded.filter { !StreamNitStyle.isSeparator($0.name) } : loaded
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
        .phoneRename("Rename", isPresented: $showingRename, name: $newName) {
            guard let renaming else { return }
            let name = PlaylistRules.cleanName(newName).flatMap { $0 == renaming.name ? nil : $0 }
            change { $0.renameItem(renaming.id, to: name, kind: kind) }
        }
        .alert("The change could not be saved.", isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
    }

    private func set(_ items: [PlaylistManagedItem], _ visible: Bool) {
        change { $0.setItems(items.map(\.id), visible: visible, kind: kind) }
    }

    private func row(_ item: PlaylistManagedItem) -> some View {
        let shown = visible(item)
        let title = name(item)
        let parts: (name: String, tag: String?) = kind == .live ? StreamNitStyle.nameAndTag(title) : (title, nil)
        return HStack(spacing: layout(4)) {
            Button { set([item], !shown) } label: {
                HStack(spacing: layout(12)) {
                    PhoneCheckmark(on: shown)
                    if kind == .live {
                        ChannelTile(name: parts.name, url: item.artwork, width: layout(62), height: layout(38), radius: layout(13), textSize: layout(12))
                    }
                    Text(parts.name).phoneFont(16).lineLimit(1)
                    if let tag = parts.tag { Text(tag).phoneFont(10).tracking(1.2).opacity(0.8).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                .opacity(shown ? 1 : 0.55)
                .padding(.leading, layout(14))
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel(title)
            .accessibilityValue(shown ? "Shown" : "Hidden")
            .accessibilityIdentifier("item-" + item.id)
            Button { newName = title; renaming = item; showingRename = true } label: {
                Image(systemName: "pencil").font(.system(size: layout(16), weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: max(44, layout(44))).frame(maxHeight: .infinity)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityLabel("Rename \(title)")
            .accessibilityIdentifier("rename-" + item.id)
        }
        .padding(.trailing, layout(6))
        .phoneManagementCell()
    }
}

private struct PhoneCheckmark: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                Circle().fill(palette.cream)
                Image(systemName: "checkmark").font(.system(size: layout(12), weight: .heavy)).foregroundStyle(StreamDesign.ink)
            } else {
                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
            }
        }
        .frame(width: layout(24), height: layout(24))
    }
}

private struct PhoneMenuSymbol: View {
    @Environment(\.phoneLayout) private var layout
    var body: some View {
        Image(systemName: "ellipsis").font(.system(size: layout(18), weight: .semibold)).foregroundStyle(.white)
            .frame(width: max(44, layout(44)), height: max(44, layout(44)))
            .background(Circle().fill(.white.opacity(0.11)))
    }
}

private struct PhoneFilterField: View {
    @Environment(\.phoneLayout) private var layout
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: layout(8)) {
            Image(systemName: "magnifyingglass").font(.system(size: layout(15), weight: .semibold)).foregroundStyle(StreamDesign.muted)
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(.white.opacity(0.6)))
                .phoneFont(15).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: layout(15))).foregroundStyle(StreamDesign.muted).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, layout(15)).padding(.trailing, layout(4))
        .frame(height: max(44, layout(44)))
        .background(.white.opacity(0.11), in: Capsule())
    }
}

private struct PhoneManagementCell: ViewModifier {
    @Environment(\.phoneLayout) private var layout
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: layout(18), style: .continuous)
        content.frame(height: layout(50)).background(.white.opacity(0.09), in: shape).contentShape(shape)
    }
}

private extension View {
    func phoneManagementCell() -> some View { modifier(PhoneManagementCell()) }

    func phoneManagementRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
    }

    func phoneManagementList() -> some View {
        listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
            .environment(\.defaultMinListRowHeight, 10)
    }

    func phoneRename(_ title: String, isPresented: Binding<Bool>, name: Binding<String>, save: @escaping () -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField("Name", text: name)
            Button("Save", action: save)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it empty to use the provider's name.")
        }
    }
}
