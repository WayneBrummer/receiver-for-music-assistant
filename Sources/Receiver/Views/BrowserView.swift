import SwiftUI

struct BrowserView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case liked = "Liked", playlists = "Playlists", radio = "Radio", search = "Search", queue = "Queue"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .liked: "heart"
            case .playlists: "music.note.list"
            case .radio: "dot.radiowaves.left.and.right"
            case .search: "magnifyingglass"
            case .queue: "list.number"
            }
        }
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
                        Button {
                            _ = stack.removeLast()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                                Text(container.name).font(HiFi.din(13)).lineLimit(1)
                            }
                            .foregroundStyle(HiFi.ivoryMuted)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        MediaList(id: container.uri, open: open) { store in
                            try await store.children(of: container)
                        }
                    }
                } else if let section = tab.section {
                    MediaList(id: section.rawValue, open: open) { store in
                        try await store.library(section)
                    }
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

    private func open(_ item: MediaItem) {
        stack.append(item)
    }

    /// Source selector keys, receiver-style: an LED above the active source.
    private var tabBar: some View {
        HStack(spacing: 0) {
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
                        Text(t.rawValue)
                            .font(HiFi.din(HiFi.theme.isMonospaced ? 10.5 : 12))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(tab == t ? HiFi.ivory : HiFi.ivoryMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .tip(t.rawValue)
            }
        }
        .background(HiFi.rail, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.05)))
    }
}

/// Centered icon + message used for empty/error/loading states in the browser.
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

struct MediaList: View {
    @Environment(Store.self) private var store
    let id: String
    let open: (MediaItem) -> Void
    let load: (Store) async throws -> [MediaItem]

    @ViewState private var items: [MediaItem]?
    @ViewState private var error: String?
    @ViewState private var filter = ""

    var body: some View {
        VStack(spacing: 4) {
            if let items, items.count > 12 {
                SearchField(text: $filter, prompt: "Filter \(items.count) items")
            }
            if let error {
                EmptyState(systemImage: "exclamationmark.triangle", text: error)
            } else if let items {
                let shown = filter.isEmpty ? items : items.filter {
                    $0.name.localizedCaseInsensitiveContains(filter)
                        || ($0.subtitle?.localizedCaseInsensitiveContains(filter) ?? false)
                }
                if shown.isEmpty {
                    EmptyState(systemImage: "music.note", text: filter.isEmpty ? "Nothing here yet" : "No matches")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) { rows(shown) }
                    }
                    .scrollIndicators(.never)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            }
        }
        .task(id: id) {
            items = nil
            error = nil
            filter = ""
            do { items = try await load(store) } catch { self.error = error.localizedDescription }
        }
    }
}

extension MediaList {
    @ViewBuilder
    fileprivate func rows(_ shown: [MediaItem]) -> some View {
        ForEach(shown) { item in
            MediaRow(item: item, open: open) { updated in
                if let i = items?.firstIndex(where: { $0.uri == updated.uri }) {
                    items?[i] = updated
                }
            }
        }
    }
}

struct MediaRow: View {
    @Environment(Store.self) private var store
    let item: MediaItem
    let open: (MediaItem) -> Void
    let onChange: (MediaItem) -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Artwork(url: item.imageURL, size: 36, corner: item.kind == .artist ? 18 : 6)
                if hovering && !item.isContainer {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12))
                        .frame(width: 36, height: 36)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: item.kind == .artist ? 18 : 6))
                        .transition(.opacity)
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
                Button { toggleFavorite() } label: {
                    Image(systemName: item.favorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundStyle(item.favorite ? HiFi.ivory : HiFi.ivoryMuted)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: item.favorite)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PressableStyle())
                .opacity(item.favorite || hovering ? 1 : 0)
            }
            if item.isContainer {
                Button { store.play(item) } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(hovering ? 0.15 : 0), in: Circle())
                }
                .buttonStyle(PressableStyle())
                .tip("Play all")
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(HiFi.ivoryMuted.opacity(0.7))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(HiFi.ivory.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .onTapGesture { item.isContainer ? open(item) : store.play(item) }
        .contextMenu {
            Button("Play now") { store.play(item, mode: .play) }
            Button("Play next") { store.play(item, mode: .next) }
            Button("Add to queue") { store.play(item, mode: .add) }
            Button("Replace queue") { store.play(item, mode: .replace) }
            if store.capabilities.favoriteAnyItem {
                Divider()
                Button(item.favorite ? "Remove from Liked" : "Add to Liked") { toggleFavorite() }
            }
        }
    }

    private func toggleFavorite() {
        var updated = item
        updated.favorite.toggle()
        onChange(updated)
        Task {
            do { try await store.setFavorite(item, updated.favorite) } catch {
                onChange(item)
                store.toast = error.localizedDescription
            }
        }
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    let open: (MediaItem) -> Void
    @ViewState private var query = ""
    @ViewState private var submitted = ""

    var body: some View {
        VStack(spacing: 6) {
            SearchField(text: $query, prompt: "Songs, radio stations, playlists…", autofocus: true)
                .onSubmit { submitted = query }
                .task(id: query) {
                    try? await Task.sleep(for: .milliseconds(450))
                    if !Task.isCancelled { submitted = query }
                }
            if submitted.trimmingCharacters(in: .whitespaces).count >= 2 {
                MediaList(id: "search:\(submitted)", open: open) { store in
                    try await store.search(submitted)
                }
            } else {
                EmptyState(systemImage: "magnifyingglass", text: "Search Spotify, radio and your library")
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
    @ViewState private var items: [QueueEntry]?

    var body: some View {
        let current = store.queueState?.currentIndex
        Group {
            if let items, items.isEmpty {
                EmptyState(systemImage: "list.number", text: "The queue is empty")
            } else if let items {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(items) { entry in
                                HStack(spacing: 8) {
                                    Artwork(url: entry.imageURL, size: 30, corner: 5)
                                    Text(entry.name)
                                        .font(.system(size: 12, weight: entry.index == current ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer()
                                    if entry.index == current {
                                        LED(on: true)
                                    } else {
                                        Text(formatTime(entry.duration))
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(HiFi.ivoryMuted.opacity(0.7))
                                    }
                                }
                                .padding(.horizontal, 6).padding(.vertical, 4)
                                .background(HiFi.ivory.opacity(entry.index == current ? 0.08 : 0),
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .opacity(current.map { entry.index < $0 } == true ? 0.5 : 1)
                                .contentShape(Rectangle())
                                .onTapGesture { store.playQueueIndex(entry.index) }
                                .id(entry.index)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onAppear { if let current { proxy.scrollTo(current, anchor: .top) } }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            }
        }
        .task(id: "\(store.selectedPlayer?.id ?? "")-\(current ?? -1)-\(store.queueRevision)") {
            items = (try? await store.queueItems()) ?? []
        }
    }
}
