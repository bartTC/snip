import AppKit
import SwiftUI

struct DeleteRequest: Identifiable {
    let id = UUID()
    let rows: [Row]
    let title: String
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var request: DeleteRequest?

    var body: some View {
        @Bindable var store = store
        VSplitView {
            BranchTable(baseName: baseShortName, askDelete: askDelete)
                .frame(minHeight: 160)
            CommitPanel(askDelete: askDelete)
                .frame(minHeight: 140, idealHeight: 280)
        }
        .onChange(of: store.selection) { store.loadCommits() }
        .onChange(of: store.rows) { store.loadCommits() }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $store.scope) {
                    Text("Local (\(store.count("local")))").tag("local")
                    ForEach(store.remotes, id: \.self) { remote in
                        Text("\(remote) (\(store.count(remote)))").tag(remote)
                    }
                }
                .pickerStyle(.segmented)
                .help("Local branches and worktrees, or branches that exist only on a remote")
            }
            ToolbarSpacer(.flexible)
            if store.loading {
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(store.busyText).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.load(fetch: true)
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .disabled(store.loading)
                .help("Fetch from all remotes and reload (⌘R)")
            }
        }
        .navigationTitle(store.repo?.top.lastPathComponent ?? "Snip")
        .navigationSubtitle(subtitle)
        .sheet(item: $request) { req in
            ConfirmSheet(request: req) { withRemote in
                store.delete(req.rows, withRemote: withRemote)
            }
        }
        .alert("Some deletions failed", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("OK") { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
    }

    private var baseShortName: String {
        String(store.repo?.base.split(separator: "/").last ?? "main")
    }

    private var subtitle: String {
        guard let repo = store.repo else { return store.loading ? "Loading…" : "" }
        var parts = ["base \(repo.base)"]
        if !repo.prError.isEmpty { parts.append(repo.prError) }
        return parts.joined(separator: " · ")
    }

    private func askDelete(_ rows: [Row]) {
        let targets = rows.filter { $0.protected.isEmpty }
        guard !targets.isEmpty else { return }
        request = DeleteRequest(rows: targets, title: deleteTitle(targets))
    }
}

struct BranchTable: View {
    @Environment(Store.self) private var store
    let baseName: String
    let askDelete: ([Row]) -> Void

    var body: some View {
        @Bindable var store = store
        Table(store.visibleRows, selection: $store.selection, sortOrder: $store.sortOrder) {
            TableColumn("", value: \.statusRank) { row in
                StatusIcon(row: row)
            }
            .width(18)
            TableColumn("Branch", value: \.displayName) { row in
                Text(row.displayName)
                    .fontWeight(row.isCurrent ? .bold : .regular)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .width(min: 160, ideal: 260, max: 380)
            TableColumn("Age", value: \.date) { row in
                Text(ageText(row.date)).foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 40, ideal: 50, max: 70)
            TableColumn("State", value: \.statusRank) { row in
                StateLine(row: row, baseName: baseName)
            }
            .width(min: 240)
            TableColumn("Worktree", value: \.worktreeRank) { row in
                if row.linkedWorktree != nil {
                    Image(systemName: "checkmark")
                        .frame(maxWidth: .infinity)
                        .help(row.linkedWorktree?.path ?? "")
                }
            }
            .width(70)
        }
        .onChange(of: store.sortOrder) { store.resort() }
        .onDeleteCommand { askDelete(store.selectedRows) }
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            let rows = store.rows.filter { ids.contains($0.id) }
            Button("Delete…") { askDelete(rows) }
                .disabled(rows.allSatisfy { !$0.protected.isEmpty })
            if rows.count == 1, let row = rows.first {
                if let pr = row.pr {
                    Button("Open PR #\(pr.number)") { open(pr.url) }
                }
                if let wt = row.linkedWorktree, wt.exists {
                    Button("Show in Finder") { reveal(wt.path) }
                }
            }
        }
        .overlay {
            if let error = store.loadError {
                ContentUnavailableView("Can't read repository", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if store.repo == nil {
                ProgressView()
            } else if store.visibleRows.isEmpty {
                ContentUnavailableView("No branches", systemImage: "arrow.triangle.branch")
            }
        }
    }
}

/// Bottom panel: actions for the selected branch and its last 50 commits.
struct CommitPanel: View {
    @Environment(Store.self) private var store
    @State private var commitSelection = Set<Commit.ID>()
    let askDelete: ([Row]) -> Void

    var body: some View {
        let selected = store.selectedRows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if selected.count == 1, let row = selected.first {
                    Text(row.displayName).font(.headline).lineLimit(1).truncationMode(.middle)
                    if let pr = row.pr {
                        HStack(spacing: 4) {
                            Button("PR #\(pr.number)") { open(pr.url) }
                                .buttonStyle(.link)
                            Pill(text: pr.state.lowercased())
                        }
                    }
                    Spacer()
                    if let wt = row.linkedWorktree, wt.exists {
                        Button {
                            reveal(wt.path)
                        } label: {
                            Label("Show in Finder", systemImage: "folder")
                        }
                        .help(wt.path)
                    }
                    deleteButton(selected)
                } else if selected.count > 1 {
                    Text("\(selected.count) selected").font(.headline)
                    Spacer()
                    deleteButton(selected)
                } else {
                    Text("No branch selected").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            if selected.count == 1 {
                Table(store.commits, selection: $commitSelection) {
                    TableColumn("") { c in
                        if c.contentInBase {
                            Image(systemName: "checkmark").foregroundStyle(.secondary)
                                .help("Content is in \(store.repo?.base ?? "base") (squash, rebase or cherry-pick)")
                        } else if !c.inBase {
                            Image(systemName: "arrow.up").help("Not in \(store.repo?.base ?? "base") yet")
                        }
                    }
                    .width(16)
                    TableColumn("SHA") { c in
                        Text(c.short).monospaced()
                            .foregroundStyle(c.inBase || c.contentInBase ? .secondary : .primary)
                    }
                        .width(min: 70, ideal: 80, max: 90)
                    TableColumn("Message") { c in
                        Text(c.subject).lineLimit(1)
                            .foregroundStyle(c.inBase || c.contentInBase ? .secondary : .primary)
                    }
                        .width(min: 200, ideal: 480)
                    TableColumn("Author") { c in Text(c.author).foregroundStyle(.secondary).lineLimit(1) }
                        .width(min: 80, ideal: 140, max: 200)
                    TableColumn("Age") { c in Text(ageText(c.date)).foregroundStyle(.secondary).monospacedDigit() }
                        .width(min: 40, ideal: 50, max: 70)
                }
                .contextMenu(forSelectionType: Commit.ID.self) { ids in
                    let commits = store.commits.filter { ids.contains($0.id) }
                    Button("Copy SHA") { copy(commits.map(\.id).joined(separator: "\n")) }
                    Button("Copy Message") { copy(commits.map(\.subject).joined(separator: "\n")) }
                    if commits.count == 1, let c = commits.first {
                        Button("Open on GitHub") { browse(c.id) }
                    }
                } primaryAction: { ids in
                    if let id = ids.first { browse(id) }
                }
            } else {
                Spacer()
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Opens the commit on GitHub via gh, which knows the repository's URL.
    private func browse(_ sha: String) {
        guard let top = store.repo?.top else { return }
        DispatchQueue.global().async { _ = Shell.run(["gh", "browse", sha], cwd: top) }
    }

    @ViewBuilder
    private func deleteButton(_ rows: [Row]) -> some View {
        let deletable = rows.filter { $0.protected.isEmpty }
        let isBranch = rows.count == 1 && rows.first?.branch != nil
        Button(role: .destructive) {
            askDelete(deletable)
        } label: {
            Label(isBranch ? "Delete Branch…" : "Delete…", systemImage: "trash")
        }
        .disabled(deletable.isEmpty || store.loading)
        .help(deletable.isEmpty ? "Protected: \(rows.first?.protected ?? "")" : "Removes the worktree (if any), then the branch. Asks first.")
    }
}

/// One symbol per row instead of traffic-light colors:
/// trash = merged and safe to delete, warning = deleting would lose work, lock = protected, nothing = in progress.
struct StatusIcon: View {
    let row: Row

    var body: some View {
        Group {
            if row.status == .done {
                Image(systemName: "trash").help("Merged, safe to delete")
            } else if row.status == .careful {
                Image(systemName: "exclamationmark.triangle.fill").help("Deleting would lose work")
            } else if row.status == .base {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Protected: \(row.protected)")
            } else {
                Color.clear.help("In progress")
            }
        }
        .frame(width: 16)
    }
}

struct StateLine: View {
    let row: Row
    let baseName: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part.0).foregroundStyle(part.1)
            }
            if let pr = row.pr, pr.state == "OPEN" {
                HStack(spacing: 4) {
                    Text("PR #\(pr.number)")
                    Pill(text: "open")
                }
                .fixedSize()
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var parts: [(String, Color)] {
        var p: [(String, Color)] = []
        if row.merged == .empty {
            p.append(("no commits", .secondary))
        } else if row.merged.isMerged {
            p.append(("merged (\(row.merged.rawValue))", .primary))
        }
        if !row.remoteOnly, row.branch != nil, row.protected.isEmpty {
            if row.upstream.isEmpty {
                if !row.merged.isMerged { p.append(("never pushed", .primary)) }
            } else if row.gone {
                p.append(("remote gone", .secondary))
            } else if row.ahead > 0 {
                p.append(("↑\(row.ahead) unpushed", .primary))
            }
        }
        // With a PR the PR state says enough; the commit count only matters for branches without one.
        if !row.merged.isMerged, row.unique > 0, row.protected.isEmpty, row.pr == nil {
            p.append(("\(row.unique) ahead of \(baseName)", .secondary))
        }
        if let wt = row.linkedWorktree {
            if !wt.exists || wt.prunable {
                p.append(("worktree folder missing", .secondary))
            } else if wt.dirty > 0 {
                p.append(("\(wt.dirty) uncommitted", .primary))
            }
        }
        if !row.protected.isEmpty { p.append((row.protected, .secondary)) }
        return p
    }
}

struct ConfirmSheet: View {
    let request: DeleteRequest
    let onConfirm: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var withRemote = false

    var body: some View {
        let remotes = request.rows.filter(\.hasLiveRemote).count
        let risky = request.rows.contains { !$0.warnings.isEmpty }
        VStack(alignment: .leading, spacing: 14) {
            Text(request.title).font(.headline)
            ScrollView {
            VStack(alignment: .leading, spacing: 12) {
            ForEach(request.rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: "trash")
                        Text(row.displayName).bold()
                        Text(row.sha.prefix(8)).monospaced().foregroundStyle(.secondary)
                    }
                    if let wt = row.linkedWorktree {
                        Text("remove worktree \(wt.path)").font(.callout).foregroundStyle(.secondary)
                    }
                    if row.remoteOnly {
                        Text("delete branch on \(row.remote) (git push \(row.remote) --delete \(row.remoteBranchName))")
                            .font(.callout)
                    } else if row.branch != nil {
                        Text("delete branch").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(row.warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.primary)
                    }
                }
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            if remotes > 0 {
                Toggle("Also delete \(remotes) branch(es) on the remote", isOn: $withRemote)
            }
            Text("Each deletion is logged with its SHA in ~/.local/state/snip/deleted.log.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel(risky: risky), role: .destructive) {
                    onConfirm(withRemote)
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

func ageText(_ date: Date) -> String {
    let days = -date.timeIntervalSinceNow / 86400
    if date.timeIntervalSince1970 == 0 { return "?" }
    if days < 1 { return "today" }
    if days < 14 { return "\(Int(days))d" }
    if days < 60 { return "\(Int(days / 7))w" }
    if days < 365 { return "\(Int(days / 30))mo" }
    return String(format: "%.1fy", days / 365)
}

func open(_ url: String) {
    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
}

func reveal(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

/// Small neutral capsule label, e.g. a PR state.
struct Pill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(.secondary, lineWidth: 1))
    }
}

func deleteTitle(_ rows: [Row]) -> String {
    guard rows.count == 1, let row = rows.first else { return "Delete \(rows.count) branches?" }
    if row.remoteOnly { return "Delete \(row.displayName) on \(row.remote)?" }
    if row.branch == nil { return "Remove the worktree at \(row.linkedWorktree?.path ?? row.displayName)?" }
    if row.linkedWorktree != nil { return "Delete branch \(row.displayName) and its worktree?" }
    return "Delete branch \(row.displayName)?"
}

extension ConfirmSheet {
    func confirmLabel(risky: Bool) -> String {
        let remotes = Set(request.rows.filter(\.remoteOnly).map(\.remote))
        if remotes.count == 1, request.rows.allSatisfy(\.remoteOnly), let remote = remotes.first {
            return "Delete on \(remote)"
        }
        return risky ? "Delete Anyway" : "Delete"
    }
}
