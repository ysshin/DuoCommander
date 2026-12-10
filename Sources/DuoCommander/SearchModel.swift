import DuoCore
import Foundation
import Observation

/// Drives the find box: one query, one running walk, one list of hits.
///
/// The walk itself is `DuoCore.FileSearch`, which knows nothing about this
/// type. What lives here is the part that cannot be tested headlessly: keeping
/// exactly one search alive at a time, and getting its results onto the main
/// actor as they arrive rather than after the whole tree has been read.
@MainActor
@Observable
final class SearchModel {

    /// Folder the search is rooted at. Fixed for the life of the sheet.
    let root: URL
    private let showHidden: Bool
    private let limit: Int

    var query: String = ""
    private(set) var hits: [SearchHit] = []
    /// Row the keyboard is on. Clamped on every result batch, so arriving hits
    /// cannot leave it pointing past the end of the list.
    private(set) var selection = 0
    private(set) var isSearching = false
    /// nil until a search has finished at least once for the current query.
    private(set) var outcome: FileSearchOutcome?

    private var task: Task<Void, Never>?

    /// How long to wait after the last keystroke. Short enough to feel live,
    /// long enough that typing eight letters starts one walk and not eight.
    private static let debounce: Duration = .milliseconds(220)

    init(root: URL, showHidden: Bool, limit: Int = FileSearch.defaultLimit) {
        self.root = root
        self.showHidden = showHidden
        self.limit = limit
    }

    var selectedHit: SearchHit? {
        hits.indices.contains(selection) ? hits[selection] : nil
    }

    var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Running

    /// Restarts the search for the current query. Safe to call on every
    /// keystroke: the previous walk is cancelled and the debounce absorbs the
    /// rest.
    func restart() {
        task?.cancel()
        hits = []
        selection = 0
        outcome = nil

        guard hasQuery else {
            isSearching = false
            task = nil
            return
        }

        isSearching = true
        let query = self.query
        let root = self.root
        let showHidden = self.showHidden
        let limit = self.limit

        task = Task { [weak self] in
            try? await Task.sleep(for: SearchModel.debounce)
            guard !Task.isCancelled else { return }

            for await event in SearchModel.events(
                query: query,
                root: root,
                showHidden: showHidden,
                limit: limit
            ) {
                guard let self, !Task.isCancelled else { return }
                // A late batch from a walk that has already been superseded
                // must not land in the new query's list.
                guard self.query == query else { return }
                switch event {
                case .hits(let batch):
                    self.hits.append(contentsOf: batch)
                    self.selection = min(self.selection, max(0, self.hits.count - 1))
                case .finished(let outcome):
                    self.outcome = outcome
                    self.isSearching = false
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isSearching = false
    }

    // MARK: - Keyboard

    func moveSelection(by delta: Int) {
        guard !hits.isEmpty else { return }
        selection = min(max(selection + delta, 0), hits.count - 1)
    }

    func select(_ index: Int) {
        guard hits.indices.contains(index) else { return }
        selection = index
    }

    // MARK: - Walk

    private enum Event: Sendable {
        case hits([SearchHit])
        case finished(FileSearchOutcome)
    }

    /// Bridges the synchronous walk — which has to run off the main thread —
    /// into something the main actor can consume batch by batch.
    private static func events(
        query: String,
        root: URL,
        showHidden: Bool,
        limit: Int
    ) -> AsyncStream<Event> {
        AsyncStream { continuation in
            let work = Task.detached(priority: .userInitiated) {
                let outcome = FileSearch(limit: limit).run(
                    query: query,
                    in: root,
                    showHidden: showHidden,
                    isCancelled: { Task.isCancelled },
                    onBatch: { continuation.yield(.hits($0)) }
                )
                continuation.yield(.finished(outcome))
                continuation.finish()
            }
            // Covers both the sheet closing and the query changing: either
            // tears down the consuming task, which terminates the stream.
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    // MARK: - Summary

    /// The one line under the field. Says which of the four states the search
    /// is in — including the capped one, which is not the same answer as a
    /// finished one.
    var summary: String {
        guard hasQuery else {
            return "Type a name. * and ? work (\u{22}*.png\u{22}), and so does part of a name."
        }
        let count = hits.count
        if isSearching {
            return count == 0 ? "Searching…" : "Searching… \(count) so far"
        }
        switch outcome {
        case .hitLimit:
            return "First \(count) matches — narrow the search for the rest"
        case .cancelled:
            return count == 0 ? "Search stopped" : "\(count) matches (search stopped)"
        case .completed, nil:
            if count == 0 { return "No matches in this folder or below" }
            return count == 1 ? "1 match" : "\(count) matches"
        }
    }
}
