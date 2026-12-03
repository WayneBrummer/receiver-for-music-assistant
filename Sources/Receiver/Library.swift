import Foundation

/// A list the browser can show: library sections, a playlist/album's tracks, or search results.
enum ListKey: Hashable {
    case section(LibrarySection)
    case children(MediaItem)
    case search(String)

    /// Containers are identified by URI only; their `favorite` flag can change.
    private var identity: String {
        switch self {
        case .section(let s): "section:\(s.rawValue)"
        case .children(let item): "children:\(item.uri)"
        case .search(let q): "search:\(q)"
        }
    }

    /// Human-readable name, for the Stats tab.
    var title: String {
        switch self {
        case .section(let s): L(s.rawValue)
        case .children(let item): item.name
        case .search(let q): L("Search “%@”", q)
        }
    }

    static func == (a: ListKey, b: ListKey) -> Bool { a.identity == b.identity }
    func hash(into hasher: inout Hasher) { hasher.combine(identity) }
}

/// What a list view renders. `items == nil` means nothing loaded yet (show a spinner);
/// otherwise cached items are shown while `refreshing` fetches newer ones.
struct ListState: Equatable {
    var items: [MediaItem]?
    var error: String?
    var refreshing = false
}

/// In-memory cache of browser lists with stale-while-revalidate: cached items show instantly,
/// and every visit refreshes them in the background. Liking/unliking updates cached lists in
/// place, so hearts and the Liked list react immediately.
@MainActor
@Observable
final class Library {
    private(set) var lists: [ListKey: ListState] = [:]
    /// Most recent search keys, oldest first; older results are dropped.
    private var searchOrder: [String] = []
    private let maxSearches = 15

    func state(_ key: ListKey) -> ListState { lists[key] ?? ListState() }

    /// Starts a background fetch unless one is already running for `key`.
    func refresh(_ key: ListKey, using fetch: @escaping () async throws -> [MediaItem]) {
        guard lists[key]?.refreshing != true else { return }
        lists[key, default: ListState()].refreshing = true
        Task {
            do {
                let items = try await fetch()
                lists[key] = ListState(items: items)
                if case .search(let q) = key { remember(q) }
            } catch {
                // Keep showing what we had; only surface the error when there's nothing to show.
                lists[key]?.refreshing = false
                if lists[key]?.items == nil { lists[key]?.error = error.localizedDescription }
            }
        }
    }

    /// Reflects a like/unlike in every cached list; the Liked list gains or loses the track.
    func applyFavorite(_ item: MediaItem, _ favorite: Bool) {
        for key in lists.keys {
            guard var items = lists[key]?.items else { continue }
            for i in items.indices where items[i].uri == item.uri { items[i].favorite = favorite }
            if key == .section(.liked), item.kind == .track {
                if favorite, !items.contains(where: { $0.uri == item.uri }) {
                    var liked = item
                    liked.favorite = true
                    items.insert(liked, at: 0)
                } else if !favorite {
                    items.removeAll { $0.uri == item.uri }
                }
            }
            lists[key]?.items = items
        }
    }

    /// Instant results from what's already cached (Liked, Playlists, Radio), shown while the
    /// server search runs.
    func localMatches(_ query: String, limit: Int = 8) -> [MediaItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        var seen = Set<String>()
        return [LibrarySection.liked, .playlists, .radio]
            .flatMap { lists[.section($0)]?.items ?? [] }
            .filter { item in
                (item.name.localizedCaseInsensitiveContains(q) || (item.subtitle?.localizedCaseInsensitiveContains(q) ?? false))
                    && seen.insert(item.uri).inserted
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Drops everything, e.g. after switching to a different server or route.
    func clear() {
        lists = [:]
        searchOrder = []
    }

    private func remember(_ query: String) {
        searchOrder.removeAll { $0 == query }
        searchOrder.append(query)
        while searchOrder.count > maxSearches {
            lists[.search(searchOrder.removeFirst())] = nil
        }
    }
}
