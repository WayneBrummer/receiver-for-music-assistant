import SwiftUI

struct BrowserView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case liked = "Liked", playlists = "Playlists", radio = "Radio", search = "Search", queue = "Queue"
        var id: String { rawValue }
        var section: LibrarySection? {
            switch self {
            case .liked: .liked
            case .playlists: .playlists
            case .radio: .radio
            default: nil
            }
        }
    }

    static let contentHeight: CGFloat = 280

    @ViewState private var tab: Tab = .liked
    @ViewState private var stack: [MediaItem] = []

    var body: some View {
        VStack(spacing: 8) {
            tabBar
            Group {
                if let container = stack.last {
                    VStack(alignment: .leading, spacing: 6) {
                        Button { _ = stack.removeLast() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                                Text(container.name).font(HiFi.din(13)).lineLimit(1)
                            }
                            .foregroundStyle(HiFi.ivoryMuted)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        ListView(key: .children(container), open: open)
                    }
                } else if let section = tab.section {
                    ListView(key: .section(section), open: open)
                } else if tab == .search {
                    SearchView(open: open)
                } else {
                    QueueList()
                }
            }
            // Fixed height: resizing the menu bar window on every tab/list change makes it jump.
            .frame(height: BrowserView.contentHeight, alignment: .top)
        }
    }

    private func open(_ item: MediaItem) { stack.append(item) }

    /// Source selector keys, receiver-style: an LED above the active source.
    private var tabBar: some View {
        let shape = RoundedRectangle(cornerRadius: max(HiFi.theme.cornerRadius - 1, 0), style: .continuous)
        return HStack(spacing: 0) {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { index, t in
                if index > 0 {
                    Rectangle().fill(Color.black.opacity(0.35)).frame(width: 1, height: 22)
                }
                Button {
                    stack = []
                    tab = t
                } label: {
                    VStack(spacing: 4) {
                        LED(on: tab == t)
                        Text(L(t.rawValue))
                            .font(HiFi.din(HiFi.theme.isMonospaced ? 10.5 : 12))
                            .lineLimit(1)
                            // Keep each label at its natural width (long German words like
                            // "Warteschlange") and share the leftover space between tabs.
                            .fixedSize()
                            .foregroundStyle(tab == t ? HiFi.ivory : HiFi.ivoryMuted)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .tip(L(t.rawValue))
            }
        }
        .background(HiFi.rail, in: shape)
        .overlay(shape.strokeBorder(.white.opacity(0.05)))
    }
}

/// Spinner centred in the list area (both axes, so it stays centred in leading-aligned stacks).
struct LoadingIndicator: View {
    var body: some View {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Centered icon + message used for empty/error states in the browser.
struct EmptyState: View {
    let systemImage: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(HiFi.ivoryMuted.opacity(0.6))
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(HiFi.ivoryMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
    }
}

/// A cached list (library section, container, or search): shows cached items instantly and
/// refreshes in the background each time it appears.
struct ListView: View {
    @Environment(Store.self) private var store
    let key: ListKey
    let open: (MediaItem) -> Void
    @ViewState private var filter = ""

    var body: some View {
        let state = store.library.state(key)
        VStack(spacing: 4) {
            if let items = state.items, items.count > 12 {
                SearchField(text: $filter, prompt: L("Filter %d items", items.count))
            }
            if let items = state.items {
                let shown = filter.isEmpty ? items : items.filter { $0.matches(filter) }
                if shown.isEmpty {
                    EmptyState(systemImage: "music.note", text: filter.isEmpty ? L("Nothing here yet") : L("No matches"))
                } else {
                    MediaRows(items: shown, open: open)
                }
            } else if let error = state.error {
                EmptyState(systemImage: "exclamationmark.triangle", text: error)
            } else {
                LoadingIndicator()
            }
        }
        .task(id: key) {
            filter = ""
            store.refreshList(key)
        }
    }
}

/// Scrolling rows of media items.
struct MediaRows: View {
    let items: [MediaItem]
    let open: (MediaItem) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(items) { MediaRow(item: $0, open: open) }
            }
        }
        .scrollIndicators(.never)
    }
}

struct MediaRow: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    let open: (MediaItem) -> Void
    @ViewState private var hovering = false

    private var corner: CGFloat { item.kind == .artist ? 18 : 6 }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Artwork(url: item.imageURL, size: 36, corner: corner)
                if hovering && !item.isContainer {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12))
                        .frame(width: 36, height: 36)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: corner))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 12, weight: .medium)).foregroundStyle(HiFi.ivory).lineLimit(1)
                if let sub = item.subtitle {
                    Text(sub).font(.system(size: 10.5)).foregroundStyle(HiFi.ivoryMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if store.capabilities.favoriteAnyItem, item.kind != .artist {
                Button { store.setFavorite(item, !item.favorite) } label: {
                    Image(systemName: item.favorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundStyle(item.favorite ? HiFi.ivory : HiFi.ivoryMuted)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: item.favorite)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PressableStyle())
                .opacity(item.favorite || hovering ? 1 : 0)
                .tip(item.favorite ? L("Remove from Liked") : L("Add to Liked"))
            }
            if item.isContainer {
                Button { store.play(item) } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(hovering ? 0.15 : 0), in: Circle())
                }
                .buttonStyle(PressableStyle())
                .tip(L("Play all"))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(HiFi.ivoryMuted.opacity(0.7))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(HiFi.ivory.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTrackedHover { hovering = $0 }
        .onTapGesture { item.isContainer ? open(item) : store.play(item) }
        .contextMenu {
            Button(L("Play now")) { store.play(item, mode: .play) }
            Button(L("Play next")) { store.play(item, mode: .next) }
            Button(L("Add to queue")) { store.play(item, mode: .add) }
            Button(L("Replace queue")) { store.play(item, mode: .replace) }
            if store.capabilities.favoriteAnyItem {
                Divider()
                Button(item.favorite ? L("Remove from Liked") : L("Add to Liked")) { store.setFavorite(item, !item.favorite) }
            }
        }
    }
}

/// Search: matches from your cached library appear as you type; server results (Spotify,
/// radio directories, …) follow below them.
struct SearchView: View {
    @Environment(Store.self) private var store
    let open: (MediaItem) -> Void
    @ViewState private var query = ""
    @ViewState private var submitted = ""

    var body: some View {
        let local = store.library.localMatches(query)
        let remote = store.library.state(.search(submitted))
        let localURIs = Set(local.map(\.uri))
        let results = local + (remote.items ?? []).filter { !localURIs.contains($0.uri) }
        VStack(spacing: 6) {
            SearchField(text: $query, prompt: L("Songs, radio stations, playlists…"), autofocus: true)
                .onSubmit { submitted = query.trimmingCharacters(in: .whitespaces) }
                .task(id: query) {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    submitted = query.trimmingCharacters(in: .whitespaces)
                }
                .task(id: submitted) {
                    if submitted.count >= 2 { store.refreshList(.search(submitted)) }
                }
            if query.trimmingCharacters(in: .whitespaces).count < 2 {
                EmptyState(systemImage: "magnifyingglass", text: L("Search Spotify, radio and your library"))
            } else if results.isEmpty {
                if remote.refreshing || submitted != query.trimmingCharacters(in: .whitespaces) {
                    LoadingIndicator()
                } else {
                    EmptyState(systemImage: "magnifyingglass", text: remote.error ?? "No matches")
                }
            } else {
                MediaRows(items: results, open: open)
                    .overlay(alignment: .topTrailing) {
                        if remote.refreshing { ProgressView().controlSize(.mini).padding(4) }
                    }
            }
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var autofocus = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(HiFi.ivoryMuted)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(HiFi.ivoryMuted.opacity(0.7))
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(focused ? HiFi.phosphor.opacity(0.5) : .white.opacity(0.06))
        )
        .onAppear { if autofocus { focused = true } }
    }
}

struct QueueList: View {
    @Environment(Store.self) private var store

    var body: some View {
        let current = store.queueState?.currentIndex
        Group {
            if let items = store.queueEntries, items.isEmpty {
                EmptyState(systemImage: "list.number", text: L("The queue is empty"))
            } else if let items = store.queueEntries {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(items) { QueueRow(entry: $0, current: current) }
                        }
                    }
                    .scrollIndicators(.never)
                    .onAppear { if let current { proxy.scrollTo(current, anchor: .top) } }
                }
            } else {
                LoadingIndicator()
            }
        }
        // Reload when the speaker, the current track, or the queue contents change.
        .task(id: "\(store.selectedPlayer?.id ?? "")-\(current ?? -1)-\(store.queueRevision)") {
            store.refreshQueue()
        }
    }
}

private struct QueueRow: View {
    @Environment(Store.self) private var store
    let entry: QueueEntry
    let current: Int?

    var body: some View {
        let isCurrent = entry.index == current
        HStack(spacing: 8) {
            Artwork(url: entry.imageURL, size: 30, corner: 5)
            Text(entry.name)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
            if isCurrent {
                LED(on: true)
            } else {
                Text(formatTime(entry.duration))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(HiFi.ivoryMuted.opacity(0.7))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(HiFi.ivory.opacity(isCurrent ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .opacity(current.map { entry.index < $0 } == true ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture { store.playQueueIndex(entry.index) }
        .id(entry.index)
    }
}

private extension MediaItem {
    func matches(_ text: String) -> Bool {
        name.localizedCaseInsensitiveContains(text) || (subtitle?.localizedCaseInsensitiveContains(text) ?? false)
    }
}
