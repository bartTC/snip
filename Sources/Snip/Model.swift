import Foundation

struct Worktree: Hashable {
    var path: String
    var head: String
    var branch: String?
    var isMain: Bool
    var prunable = false
    var locked = false
    var dirty = 0

    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

struct PR: Hashable {
    let number: Int
    let state: String  // OPEN, MERGED, CLOSED
    let url: String
    let headOid: String
    /// All commits of the PR (up to 100); a local tip among them is fully contained in the PR.
    var commitOids: Set<String> = []
}

enum Status: Int {
    case done = 0, careful, wip, base

    var label: String {
        switch self {
        case .done: "done"
        case .careful: "careful"
        case .wip: "in progress"
        case .base: "protected"
        }
    }
}

enum MergeKind: String {
    case none = "", merge, rebase, squash, pr = "PR", empty

    var isMerged: Bool { [.merge, .rebase, .squash, .pr].contains(self) }
}

struct Row: Identifiable, Hashable {
    let id: String
    var branch: String?
    var sha: String
    var date: Date
    var subject: String
    var author: String
    var upstream = ""
    var remote = ""
    var remoteRef = ""
    var ahead = 0
    var behind = 0
    var gone = false
    var worktree: Worktree?
    var pr: PR?
    var merged: MergeKind = .none
    var protected = ""
    var status: Status = .wip
    var isCurrent = false
    /// A row for a branch on a remote (shown in that remote's view; deleting it deletes it there).
    var remoteOnly = false
    /// For remote rows: a local branch with the same name exists too.
    var hasLocal = false
    /// No upstream configured, but a same-named branch exists on a remote; treated as its upstream.
    var implicitUpstream = false
    /// Commits reachable from the tip but not from base.
    var unique = 0

    var dirty: Int { worktree?.dirty ?? 0 }
    var linkedWorktree: Worktree? { worktree.flatMap { $0.isMain ? nil : $0 } }
    var remoteBranchName: String { remoteRef.replacingOccurrences(of: "refs/heads/", with: "") }
    /// A tracked branch on the remote that can be deleted along with the local one.
    var hasLiveRemote: Bool { !remoteOnly && !remote.isEmpty && remote != "." && !remoteRef.isEmpty && !gone }
    /// Rows the Clean Up button deletes. Remote-only branches are never included.
    var cleanable: Bool { status == .done && !remoteOnly && !(worktree?.locked ?? false) }
    var displayName: String {
        if remoteOnly { return remoteBranchName }
        return branch ?? "(detached) \(sha.prefix(7))"
    }
    var statusRank: Int { status.rawValue }
    var worktreeRank: Int { linkedWorktree == nil ? 0 : 1 }

    var warnings: [String] {
        var w: [String] = []
        if dirty > 0 { w.append("\(dirty) uncommitted/untracked file(s) will be lost") }
        if worktree?.locked == true { w.append("worktree is locked") }
        if !merged.isMerged && merged != .empty { w.append("not merged into base, commits will be lost") }
        if ahead > 0 { w.append("\(ahead) unpushed commit(s)") }
        if let pr, pr.state == "OPEN" { w.append("PR #\(pr.number) is still open") }
        return w
    }
}

struct Commit: Identifiable, Hashable {
    let id: String
    let short: String
    let author: String
    let date: Date
    let subject: String
    /// Reachable from base.
    let inBase: Bool
    /// Not reachable, but its content is in base (rebase/cherry-pick, or the branch was squash-merged).
    let contentInBase: Bool
}

/// The last commits on a branch tip, each marked as in base, content in base, or not in base.
func readCommits(top: URL, base: String, sha: String, branchMerged: Bool, limit: Int = 50) -> [Commit] {
    let unique = Set(git("rev-list", "--max-count=\(limit)", base + ".." + sha, in: top).out.split(separator: "\n").map(String.init))
    // git cherry marks commits whose patch already exists in base with "-".
    let equivalent = Set(git("cherry", base, sha, in: top).out.split(separator: "\n")
        .filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) })
    let out = git("log", "--max-count=\(limit)", "--format=%H%x1f%h%x1f%an%x1f%ct%x1f%s", sha, in: top).out
    return out.split(separator: "\n").compactMap { line in
        let p = line.components(separatedBy: "\u{1f}")
        guard p.count >= 5 else { return nil }
        return Commit(
            id: p[0], short: p[1], author: p[2], date: Date(timeIntervalSince1970: Double(p[3]) ?? 0),
            subject: p[4...].joined(separator: " "), inBase: !unique.contains(p[0]),
            contentInBase: unique.contains(p[0]) && (branchMerged || equivalent.contains(p[0]))
        )
    }
}

struct Repo {
    let top: URL
    let base: String
    let current: String?
    let rows: [Row]
    let prError: String
}

// MARK: - Reading

private let sep = "\u{1f}"
private let defaultBases: Set<String> = ["main", "master", "develop", "trunk"]
/// Branch names that are never deleted, even without GitHub protection.
/// More per repo: git config --add snip.protected "hotfix/*"
private let defaultProtectedPatterns = ["deploy/*", "release/*", "production", "staging"]

/// Branches GitHub reports as protected (classic protection and rulesets) for gh's default repo.
private func readGitHubProtected(_ top: URL) -> Set<String> {
    let r = Shell.run(
        ["gh", "api", "repos/{owner}/{repo}/branches?protected=true&per_page=100", "--paginate", "--jq", ".[].name"],
        cwd: top
    )
    guard r.status == 0 else { return [] }
    return Set(r.out.split(separator: "\n").map(String.init))
}

private func matchingPattern(_ name: String, _ patterns: [String]) -> String? {
    patterns.first { fnmatch($0, name, 0) == 0 }
}

/// The ref branches are checked against: origin/HEAD, else main/master.
func findBase(_ top: URL) throws -> String {
    let r = git("symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD", in: top)
    if r.status == 0, !r.out.trimmed.isEmpty { return r.out.trimmed }
    for ref in ["origin/main", "origin/master", "main", "master"] {
        if git("rev-parse", "--verify", "-q", ref, in: top).status == 0 { return ref }
    }
    throw GitError(message: "No base branch found (try: git remote set-head origin --auto)")
}

private struct RefInfo {
    var name, sha, upstream, remote, remoteRef, subject, author: String
    var date: Date
    var ahead, behind: Int
    var gone: Bool
}

private func readRefs(_ top: URL) throws -> [RefInfo] {
    let fields = [
        "%(refname:short)", "%(objectname)", "%(committerdate:unix)", "%(upstream:short)",
        "%(upstream:track)", "%(upstream:remotename)", "%(upstream:remoteref)",
        "%(authorname)", "%(subject)",
    ]
    let out = try gitOK("for-each-ref", "refs/heads", "--format=" + fields.joined(separator: "%1f"), in: top)
    return out.split(separator: "\n").compactMap { line in
        let p = line.components(separatedBy: sep)
        guard p.count >= 9 else { return nil }
        let track = p[4]
        func num(_ word: String) -> Int {
            guard let range = track.range(of: "\(word) (\\d+)", options: .regularExpression) else { return 0 }
            return Int(track[range].split(separator: " ").last ?? "") ?? 0
        }
        return RefInfo(
            name: p[0], sha: p[1], upstream: p[3], remote: p[5], remoteRef: p[6],
            subject: p[8...].joined(separator: sep), author: p[7],
            date: Date(timeIntervalSince1970: Double(p[2]) ?? 0),
            ahead: num("ahead"), behind: num("behind"), gone: track.contains("gone")
        )
    }
}

private struct RemoteRefInfo {
    var short, remote, name, sha, author, email, subject: String
    var date: Date
}

private func readRemoteRefs(_ top: URL) throws -> [RemoteRefInfo] {
    let fields = [
        "%(refname)", "%(refname:short)", "%(objectname)", "%(committerdate:unix)",
        "%(authorname)", "%(authoremail)", "%(symref)", "%(subject)",
    ]
    let remotes = Set(git("remote", in: top).out.split(separator: "\n").map(String.init))
    let out = try gitOK("for-each-ref", "refs/remotes", "--format=" + fields.joined(separator: "%1f"), in: top)
    return out.split(separator: "\n").compactMap { line in
        let p = line.components(separatedBy: sep)
        guard p.count >= 8, p[6].isEmpty else { return nil }  // skip origin/HEAD
        let rest = p[0].replacingOccurrences(of: "refs/remotes/", with: "")
        // Remote names may contain slashes; take the longest configured remote that prefixes the ref.
        guard let remote = remotes.filter({ rest.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return nil }
        return RemoteRefInfo(
            short: p[1], remote: remote, name: String(rest.dropFirst(remote.count + 1)), sha: p[2],
            author: p[4], email: p[5].trimmingCharacters(in: CharacterSet(charactersIn: "<>")),
            subject: p[7...].joined(separator: sep),
            date: Date(timeIntervalSince1970: Double(p[3]) ?? 0)
        )
    }
}

private func readWorktrees(_ top: URL) throws -> [Worktree] {
    let out = try gitOK("worktree", "list", "--porcelain", in: top)
    var result: [Worktree] = []
    for block in out.trimmed.components(separatedBy: "\n\n") {
        var data: [String: String] = [:]
        for line in block.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            data[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
        }
        guard let path = data["worktree"], data["bare"] == nil else { continue }
        let branch = data["branch"].map { $0.replacingOccurrences(of: "refs/heads/", with: "") }
        result.append(Worktree(
            path: path, head: data["HEAD"] ?? "", branch: branch, isMain: result.isEmpty,
            prunable: data["prunable"] != nil, locked: data["locked"] != nil
        ))
    }
    return result
}

private func countDirty(_ wt: Worktree) -> Int {
    guard !wt.prunable, wt.exists else { return 0 }
    let r = git("status", "--porcelain", in: URL(fileURLWithPath: wt.path))
    guard r.status == 0 else { return 0 }
    return r.out.split(separator: "\n").filter { !$0.trimmed.isEmpty }.count
}

/// Asks GitHub for the PRs of exactly these head branch names (GraphQL, 50 names per request),
/// so it works no matter how many PRs the repository has.
private func readPRs(_ top: URL, names: [String]) -> ([String: [PR]], String) {
    guard !names.isEmpty else { return ([:], "") }
    if let demo = ProcessInfo.processInfo.environment["SNIP_DEMO_PRS"] { return (readDemoPRs(demo), "") }
    var prs: [String: [PR]] = [:]
    for start in stride(from: 0, to: names.count, by: 50) {
        let chunk = Array(names[start..<min(start + 50, names.count)])
        var variables = ["$owner: String!", "$repo: String!"]
        var fields: [String] = []
        var args = ["gh", "api", "graphql", "-F", "owner={owner}", "-F", "repo={repo}"]
        for (i, name) in chunk.enumerated() {
            variables.append("$h\(i): String!")
            fields.append(
                "b\(i): pullRequests(headRefName: $h\(i), first: 20, states: [OPEN, MERGED, CLOSED], "
                + "orderBy: {field: CREATED_AT, direction: ASC}) { nodes { number state url headRefOid "
                + "commits(last: 100) { nodes { commit { oid } } } } }"
            )
            args += ["-f", "h\(i)=\(name)"]
        }
        let query = "query(\(variables.joined(separator: ", "))) { repository(owner: $owner, name: $repo) { "
            + fields.joined(separator: " ") + " } }"
        args += ["-f", "query=\(query)"]

        let r = Shell.run(args, cwd: top)
        if r.status == 127 { return ([:], "gh not installed, no PR status") }
        if r.status != 0 {
            if r.message.contains("known GitHub host") || r.message.contains("none of the git remotes") {
                return ([:], "no GitHub remote, no PR status")
            }
            return (prs, "gh: " + (r.message.split(separator: "\n").last.map(String.init) ?? "error"))
        }
        guard
            let json = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
            let data = json["data"] as? [String: Any],
            let repo = data["repository"] as? [String: Any]
        else { return (prs, "gh: unreadable output") }
        for (i, name) in chunk.enumerated() {
            let nodes = ((repo["b\(i)"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
            for n in nodes {
                guard let number = n["number"] as? Int, let state = n["state"] as? String else { continue }
                let commitNodes = ((n["commits"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
                let oids = Set(commitNodes.compactMap { ($0["commit"] as? [String: Any])?["oid"] as? String })
                prs[name, default: []].append(PR(
                    number: number, state: state, url: n["url"] as? String ?? "",
                    headOid: n["headRefOid"] as? String ?? "", commitOids: oids
                ))
            }
        }
    }
    return (prs, "")
}

/// Per branch: an open PR wins, then a PR whose head is the local tip, then the newest.
private func pickPR(_ candidates: [PR]?, sha: String) -> PR? {
    guard let candidates, !candidates.isEmpty else { return nil }
    return candidates.last { $0.state == "OPEN" }
        ?? candidates.last { $0.headOid == sha || $0.commitOids.contains(sha) }
        ?? candidates.last
}

/// Pull requests from a JSON file instead of GitHub, for screenshots of a made-up repository
/// (scripts/make-demo-repo.sh): {"branch": {"number": 1, "state": "OPEN", "headOid": "…"}}.
private func readDemoPRs(_ path: String) -> [String: [PR]] {
    struct Demo: Decodable { let number: Int; let state: String; let headOid: String? }
    guard let data = FileManager.default.contents(atPath: path),
          let demo = try? JSONDecoder().decode([String: Demo].self, from: data) else { return [:] }
    return demo.mapValues { d in
        [PR(number: d.number, state: d.state, url: "https://github.com", headOid: d.headOid ?? "")]
    }
}

/// Patch ids of all commits in base since a merge base, cached per merge base.
private final class PatchIdCache {
    private var cache: [String: Set<String>] = [:]
    private let lock = NSLock()

    func ids(top: URL, mergeBase: String, base: String) -> Set<String> {
        lock.lock()
        if let hit = cache[mergeBase] { lock.unlock(); return hit }
        lock.unlock()
        let r = Shell.run(
            ["sh", "-c", "git log -p --no-merges \"$1..$2\" | git patch-id --stable", "sh", mergeBase, base],
            cwd: top
        )
        let ids = Set(r.out.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) })
        lock.lock()
        cache[mergeBase] = ids
        lock.unlock()
        return ids
    }
}

/// Is the branch already contained in base, and if so, how? Read-only.
///
/// merge   tip is an ancestor of base (regular merge or fast-forward)
/// empty   same, but according to the reflog the branch never had its own commits
/// rebase  every commit has a patch-identical counterpart in base (git cherry)
/// squash  the branch's combined diff landed in base as a single commit
private func mergeState(top: URL, base: String, branch: String?, sha: String, cache: PatchIdCache) -> MergeKind {
    if git("merge-base", "--is-ancestor", sha, base, in: top).status == 0 {
        if let branch {
            let entries = git("reflog", "show", "--format=%gs", "refs/heads/" + branch, in: top)
                .out.split(separator: "\n").filter { !$0.trimmed.isEmpty }
            if !entries.isEmpty, entries.allSatisfy({ $0.hasPrefix("branch: Created") || $0.hasPrefix("branch: Reset") }) {
                return .empty
            }
        }
        return .merge
    }
    let cherry = git("cherry", base, sha, in: top).out.split(separator: "\n")
    if !cherry.isEmpty, cherry.allSatisfy({ $0.hasPrefix("-") }) { return .rebase }

    let mb = git("merge-base", base, sha, in: top).out.trimmed
    guard !mb.isEmpty else { return .none }
    let diffId = Shell.run(
        ["sh", "-c", "git diff \"$1\" \"$2\" | git patch-id --stable", "sh", mb, sha], cwd: top
    ).out.split(separator: " ").first.map(String.init)
    if let diffId, !diffId.isEmpty, cache.ids(top: top, mergeBase: mb, base: base).contains(diffId) {
        return .squash
    }
    return .none
}

private func classify(_ r: Row) -> Status {
    if !r.protected.isEmpty { return .base }
    if r.dirty > 0 { return .careful }
    if r.merged.isMerged { return .done }
    if r.remoteOnly { return .wip }
    if r.branch != nil, r.upstream.isEmpty || r.ahead > 0, r.merged != .empty { return .careful }
    return .wip
}

func collect(_ cwd: URL) throws -> Repo {
    let top = URL(fileURLWithPath: try gitOK("rev-parse", "--show-toplevel", in: cwd).trimmed)
    let current = git("symbolic-ref", "--short", "-q", "HEAD", in: top).out.trimmed
    let base = try findBase(top)

    var refs: [RefInfo] = []
    var remoteRefs: [RemoteRefInfo] = []
    var ghProtected: Set<String> = []
    var worktrees: [Worktree] = []
    var prs: [String: [PR]] = [:]
    var prError = ""
    var readError: Error?
    let group = DispatchGroup()
    let lock = NSLock()
    func async(_ work: @escaping () throws -> Void) {
        DispatchQueue.global().async(group: group) {
            do { try work() } catch { lock.lock(); readError = error; lock.unlock() }
        }
    }
    async { refs = try readRefs(top) }
    async { worktrees = try readWorktrees(top) }
    async { remoteRefs = try readRemoteRefs(top) }
    async { ghProtected = readGitHubProtected(top) }
    group.wait()
    if let readError { throw readError }

    // PR lookup needs the branch names, so it runs once the refs are read.
    let localNames = Set(refs.map { $0.name })
    let prNames = Array(localNames.union(remoteRefs.map { $0.name })).sorted()
    (prs, prError) = readPRs(top, names: prNames)

    DispatchQueue.concurrentPerform(iterations: worktrees.count) { i in
        let n = countDirty(worktrees[i])
        lock.lock(); worktrees[i].dirty = n; lock.unlock()
    }

    let baseNames = defaultBases.union([String(base.split(separator: "/").last ?? "")])
    let patterns = defaultProtectedPatterns
        + git("config", "--get-all", "snip.protected", in: top).out.split(separator: "\n").map(String.init)
    func protection(_ name: String, githubApplies: Bool) -> String {
        if githubApplies, ghProtected.contains(name) { return "protected on GitHub" }
        if let p = matchingPattern(name, patterns) { return "matches protected pattern \(p)" }
        return ""
    }
    let wtByBranch = Dictionary(worktrees.compactMap { w in w.branch.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
    let topPath = top.standardizedFileURL.path

    var rows: [Row] = refs.map { ref in
        var r = Row(
            id: ref.name, branch: ref.name, sha: ref.sha, date: ref.date, subject: ref.subject,
            author: ref.author, upstream: ref.upstream, remote: ref.remote, remoteRef: ref.remoteRef,
            ahead: ref.ahead, behind: ref.behind, gone: ref.gone
        )
        r.worktree = wtByBranch[ref.name]
        r.pr = pickPR(prs[ref.name], sha: ref.sha)
        r.isCurrent = ref.name == current
        if baseNames.contains(ref.name) {
            r.protected = "base branch"
        } else if r.worktree?.isMain == true {
            r.protected = "checked out in the main worktree"
        } else if r.worktree?.path == topPath {
            r.protected = "current worktree"
        } else {
            r.protected = protection(ref.name, githubApplies: true)
        }
        return r
    }

    // Remote branches without a local counterpart, only the ones whose tip you authored.
    let myEmail = git("config", "user.email", in: top).out.trimmed.lowercased()
    let tracked = Set(refs.map(\.upstream)).union(refs.map { "\($0.remote)/\($0.name)" })
    // Local branches without an upstream that still exist on a remote under the same name
    // (pushed without -u). Prefer origin.
    let remoteByName = Dictionary(grouping: remoteRefs, by: \.name)
    for i in rows.indices where rows[i].branch != nil && rows[i].upstream.isEmpty {
        guard let name = rows[i].branch, let candidates = remoteByName[name] else { continue }
        let rr = candidates.first { $0.remote == "origin" } ?? candidates[0]
        rows[i].upstream = rr.short
        rows[i].remote = rr.remote
        rows[i].remoteRef = "refs/heads/" + rr.name
        rows[i].implicitUpstream = true
        let counts = git("rev-list", "--left-right", "--count", "\(rows[i].sha)...\(rr.sha)", in: top)
            .out.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).compactMap { Int($0) }
        if counts.count == 2 { rows[i].ahead = counts[0]; rows[i].behind = counts[1] }
    }
    for rr in remoteRefs {
        guard !baseNames.contains(rr.name) else { continue }
        guard myEmail.isEmpty || rr.email.lowercased() == myEmail else { continue }
        var r = Row(
            id: "remote:" + rr.short, branch: nil, sha: rr.sha, date: rr.date, subject: rr.subject,
            author: rr.author, upstream: rr.short, remote: rr.remote, remoteRef: "refs/heads/" + rr.name
        )
        r.remoteOnly = true
        r.hasLocal = localNames.contains(rr.name) || tracked.contains(rr.short)
        // PRs and protection come from gh's default repo, which is origin; a same-named
        // branch on another remote is a different branch and gets neither.
        if rr.remote == "origin" { r.pr = pickPR(prs[rr.name], sha: rr.sha) }
        r.protected = protection(rr.name, githubApplies: rr.remote == "origin")
        rows.append(r)
    }

    for wt in worktrees where wt.branch == nil && !wt.isMain {
        let info = git("log", "-1", "--format=%ct%x1f%an%x1f%s", wt.head, in: top).out.trimmed.components(separatedBy: sep)
        var r = Row(
            id: "wt:" + wt.path, branch: nil, sha: wt.head,
            date: Date(timeIntervalSince1970: Double(info.first ?? "") ?? 0),
            subject: info.count > 2 ? info[2] : "", author: info.count > 1 ? info[1] : ""
        )
        r.worktree = wt
        if wt.path == topPath { r.protected = "current worktree" }
        rows.append(r)
    }

    let cache = PatchIdCache()
    DispatchQueue.concurrentPerform(iterations: rows.count) { i in
        let row = rows[i]
        guard row.protected.isEmpty else { return }
        var kind = mergeState(top: top, base: base, branch: row.branch, sha: row.sha, cache: cache)
        // The PR fallback only counts if the local tip is one of the commits GitHub merged
        // (the PR head, or an earlier PR commit, e.g. before "Update branch" added a merge from main).
        if !kind.isMerged, let pr = row.pr, pr.state == "MERGED", pr.headOid == row.sha || pr.commitOids.contains(row.sha) {
            kind = .pr
        }
        let unique = Int(git("rev-list", "--count", base + ".." + row.sha, in: top).out.trimmed) ?? 0
        lock.lock(); rows[i].merged = kind; rows[i].unique = unique; lock.unlock()
    }
    for i in rows.indices { rows[i].status = classify(rows[i]) }
    rows.sort { ($0.statusRank, $0.date) < ($1.statusRank, $1.date) }

    return Repo(top: top, base: base, current: current.isEmpty ? nil : current, rows: rows, prError: prError)
}

// MARK: - Deleting

private let logURL: URL = {
    let state = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
    return state.appendingPathComponent("snip/deleted.log")
}()

private func restoreCommand(_ row: Row) -> String? {
    if row.remoteOnly { return "git push \(row.remote) \(row.sha):refs/heads/\(row.remoteBranchName)" }
    return row.branch.map { "git branch \($0) \(row.sha)" }
}

private func logDeletion(top: URL, row: Row) {
    let entry: [String: Any] = [
        "time": ISO8601DateFormatter().string(from: Date()),
        "repo": top.path,
        "branch": row.branch ?? NSNull(),
        "sha": row.sha,
        "worktree": row.worktree?.path ?? NSNull(),
        "restore": restoreCommand(row).map { $0 as Any } ?? NSNull(),
    ]
    guard var data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
    data.append(0x0A)
    try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: logURL)
    }
}

/// Removes the worktree first, then the branch, optionally the remote branch.
func deleteRow(top: URL, row: Row, withRemote: Bool) throws {
    guard row.protected.isEmpty else { throw GitError(message: "protected (\(row.protected))") }
    logDeletion(top: top, row: row)
    if row.remoteOnly {
        try gitOK("push", row.remote, "--delete", row.remoteBranchName, in: top)
        return
    }
    if let wt = row.linkedWorktree {
        if wt.prunable || !wt.exists {
            try gitOK("worktree", "prune", in: top)
        } else if wt.locked {
            try gitOK("worktree", "remove", "--force", "--force", wt.path, in: top)
        } else if wt.dirty > 0 {
            try gitOK("worktree", "remove", "--force", wt.path, in: top)
        } else {
            try gitOK("worktree", "remove", wt.path, in: top)
        }
    }
    if let branch = row.branch {
        try gitOK("branch", "-D", branch, in: top)
        if withRemote, row.hasLiveRemote {
            let ref = row.remoteRef.replacingOccurrences(of: "refs/heads/", with: "")
            try gitOK("push", row.remote, "--delete", ref, in: top)
        }
    }
}
