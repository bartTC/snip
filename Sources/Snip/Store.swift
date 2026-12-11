import Foundation
import Observation

@Observable
@MainActor
final class Store {
    let cwd: URL
    var repo: Repo?
    var rows: [Row] = []
    var selection = Set<Row.ID>()
    var sortOrder = [KeyPathComparator(\Row.statusRank), KeyPathComparator(\Row.date)]
    var loading = false
    /// What git is doing right now, shown next to the spinner.
    var busyText = ""
    var loadError: String?
    var alert: String?
    var commits: [Commit] = []
    /// After a delete, select whatever row ends up at this position.
    private var selectIndexAfterLoad: Int?
    private var commitsKey: String?
    /// "local" or a remote name.
    var scope = "local"

    init(cwd: URL) {
        self.cwd = cwd
        load(fetch: false)
    }

    var selectedRows: [Row] { rows.filter { selection.contains($0.id) } }

    var visibleRows: [Row] {
        switch scope {
        case "all": rows
        case "local": rows.filter { !$0.remoteOnly }
        default: rows.filter { $0.remoteOnly && $0.remote == scope }
        }
    }

    /// Remotes that have branches without a local counterpart, origin first.
    var remotes: [String] {
        let names: Set<String> = Set(rows.filter { $0.remoteOnly }.map { $0.remote })
        return names.sorted { a, b in
            if a == "origin" { return b != "origin" }
            if b == "origin" { return false }
            return a < b
        }
    }

    func count(_ scope: String) -> Int {
        switch scope {
        case "all": rows.count
        case "local": rows.filter { !$0.remoteOnly }.count
        default: rows.filter { $0.remoteOnly && $0.remote == scope }.count
        }
    }

    func load(fetch: Bool) {
        loading = true
        if busyText.isEmpty || fetch { busyText = fetch ? "Fetching…" : "Loading…" }
        let cwd = cwd
        DispatchQueue.global(qos: .userInitiated).async {
            if fetch { _ = Shell.run(["git", "fetch", "--prune", "--all"], cwd: cwd) }
            let result = Result { try collect(cwd) }
            DispatchQueue.main.async { self.apply(result) }
        }
    }

    private func apply(_ result: Result<Repo, Error>) {
        loading = false
        busyText = ""
        switch result {
        case .success(let repo):
            self.repo = repo
            loadError = nil
            rows = repo.rows.sorted(using: sortOrder)
            selection = selection.intersection(rows.map(\.id))
            if let index = selectIndexAfterLoad {
                selectIndexAfterLoad = nil
                let visible = visibleRows
                if !visible.isEmpty { selection = [visible[min(index, visible.count - 1)].id] }
            }
            if scope != "local", !remotes.contains(scope) { scope = "local" }
            if selection.isEmpty {
                // SNIP_DEMO_SELECT: preselect a branch, for screenshots (scripts/make-demo-repo.sh).
                let wanted = ProcessInfo.processInfo.environment["SNIP_DEMO_SELECT"]
                if let row = visibleRows.first(where: { $0.branch == wanted }) ?? visibleRows.first { selection = [row.id] }
            }
        case .failure(let error):
            loadError = error.localizedDescription
        }
    }

    /// Loads the last 50 commits of the single selected row, off the main thread.
    func loadCommits() {
        guard selection.count == 1, let row = selectedRows.first, let repo else {
            commits = []
            commitsKey = nil
            return
        }
        let key = row.id + row.sha
        guard key != commitsKey else { return }
        commitsKey = key
        commits = []  // don't show the previous branch's commits while loading
        let top = repo.top, base = repo.base, sha = row.sha, merged = row.merged.isMerged
        DispatchQueue.global(qos: .userInitiated).async {
            let result = readCommits(top: top, base: base, sha: sha, branchMerged: merged)
            DispatchQueue.main.async {
                if self.commitsKey == key { self.commits = result }
            }
        }
    }

    func resort() {
        rows.sort(using: sortOrder)
    }

    func delete(_ targets: [Row], withRemote: Bool) {
        guard let top = repo?.top else { return }
        let ids = Set(targets.map(\.id))
        selectIndexAfterLoad = visibleRows.firstIndex { ids.contains($0.id) }
        loading = true
        busyText = targets.count == 1 ? "Deleting \(targets[0].displayName)…" : "Deleting \(targets.count) branches…"
        DispatchQueue.global(qos: .userInitiated).async {
            var errors: [String] = []
            for row in targets {
                do {
                    try deleteRow(top: top, row: row, withRemote: withRemote)
                } catch {
                    errors.append("\(row.displayName): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                if !errors.isEmpty { self.alert = errors.joined(separator: "\n\n") }
                self.selection.removeAll()
                self.busyText = "Loading…"
                self.load(fetch: false)
            }
        }
    }
}
