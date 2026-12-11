import Foundation

/// Writes ~/.local/bin/git-snip so that "git snip" opens this app for the current repo.
enum CommandInstaller {
    static let marker = "# snip launcher"

    static var home: URL {
        ProcessInfo.processInfo.environment["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    static var target: URL { home.appendingPathComponent(".local/bin/git-snip") }

    static func install() throws -> String {
        let fm = FileManager.default
        guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
            throw GitError(message: "Can't find the app's own executable.")
        }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        let isLink = (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil
        if isLink || fm.fileExists(atPath: target.path) {
            let existing = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
            guard isLink || existing.contains(marker) else {
                throw GitError(message: "\(target.path) already exists and wasn't written by Snip. Not overwriting it.")
            }
            try fm.removeItem(at: target)
        }

        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        // Launch through LaunchServices when running from Snip.app: only then does macOS bring
        // the window to the front. PATH is handed over so the app finds git and gh.
        let launch = Bundle.main.bundleURL.pathExtension == "app"
            ? "open -n -a \(quote(Bundle.main.bundleURL.path)) --env PATH=\"$PATH\" --args \"$repo\""
            : "nohup \(quote(exe.path)) \"$repo\" >/dev/null 2>&1 &"
        let script = """
        #!/bin/sh
        \(marker): opens Snip for the repo you're in (or the path given).
        repo=$(git -C "${1:-.}" rev-parse --show-toplevel) || exit 1
        \(launch)

        """
        try script.write(to: target, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)

        let dir = target.deletingLastPathComponent().path
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var message = "Installed \(target.path). Run \"git snip\" inside any repository."
        if !path.contains(dir) {
            message += "\n\n\(dir) is not on your PATH. Add it to your shell config first."
        }
        return message
    }
}
