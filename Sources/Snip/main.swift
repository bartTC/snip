import Foundation

// Usage: Snip [--dump | --install] [repo-path]
let arguments = Array(CommandLine.arguments.dropFirst())
let pathArgument = arguments.first { !$0.hasPrefix("-") }
let launchURL = URL(fileURLWithPath: pathArgument ?? FileManager.default.currentDirectoryPath)

if arguments.contains("--install") {
    do {
        print(try CommandInstaller.install())
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}

if arguments.contains("--dump") {
    do {
        let repo = try collect(launchURL)
        print("\(repo.top.path)  (current: \(repo.current ?? "detached"), base: \(repo.base))")
        if !repo.prError.isEmpty { print("! " + repo.prError) }
        for row in repo.rows {
            let merged = row.merged == .empty ? "no commits" : (row.merged.isMerged ? "✓ " + row.merged.rawValue : "")
            let name = row.remoteOnly ? "\(row.remote)/\(row.displayName)" : (row.branch ?? "(detached)")
            print([row.status.label, name, merged, "\(row.unique) not in base", row.pr.map { "PR #\($0.number) \($0.state.lowercased())" } ?? "", row.cleanable ? "clean-up" : ""].joined(separator: " | "))
        }
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
    exit(0)
}

SnipApp.main()
