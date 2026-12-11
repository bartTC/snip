import Foundation

struct ShellResult {
    let status: Int32
    let out: String
    let err: String

    var message: String {
        let text = err.isEmpty ? out : err
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Shell {
    /// Runs a command found on PATH. stdout and stderr are drained concurrently
    /// before waiting, so large output cannot deadlock the pipe.
    static func run(_ args: [String], cwd: URL) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GH_PROMPT_DISABLED"] = "1"
        process.environment = env
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ShellResult(status: -1, out: "", err: error.localizedDescription)
        }
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return ShellResult(
            status: process.terminationStatus,
            out: String(decoding: outData, as: UTF8.self),
            err: String(decoding: errData, as: UTF8.self)
        )
    }
}

struct GitError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func git(_ args: String..., in cwd: URL) -> ShellResult {
    Shell.run(["git"] + args, cwd: cwd)
}

@discardableResult
func gitOK(_ args: String..., in cwd: URL) throws -> String {
    let r = Shell.run(["git"] + args, cwd: cwd)
    guard r.status == 0 else {
        throw GitError(message: r.message.isEmpty ? "git \(args.joined(separator: " ")) failed" : r.message)
    }
    return r.out
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
