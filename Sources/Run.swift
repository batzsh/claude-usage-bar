import Foundation

struct RunError: Error, Equatable {
    var message: String
}

/// Runs a program and returns what it printed. Never blocks much longer than `timeout`, even if the
/// program ignores being asked to stop or leaves a child holding its output open.
func run(_ program: URL, _ arguments: [String], environment: [String: String]? = nil,
         folder: URL? = nil, timeout: TimeInterval) throws -> (output: Data, exitCode: Int32) {
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    if let environment { process.environment = environment }  // assigning nil would pass none at all
    process.currentDirectoryURL = folder
    let pipe = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice

    final class Box { var data = Data() }
    let box = Box()
    let done = DispatchGroup()
    done.enter()
    process.terminationHandler = { _ in done.leave() }
    do { try process.run() } catch { throw RunError(message: "could not start") }
    done.enter()
    DispatchQueue.global().async {
        box.data = pipe.fileHandleForReading.readDataToEndOfFile()
        done.leave()
    }
    if done.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if done.wait(timeout: .now() + 2) == .timedOut && process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        throw RunError(message: "timed out")
    }
    return (box.data, process.terminationStatus)
}

private let home = FileManager.default.homeDirectoryForCurrentUser.path
let programFolders = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                      "\(home)/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"]

/// Login items get a bare PATH, so look where these programs are usually installed.
func findProgram(_ name: String, in folders: [String] = programFolders) -> URL? {
    folders.map { "\($0)/\(name)" }.first(where: FileManager.default.isExecutableFile(atPath:))
        .map(URL.init(fileURLWithPath:))
}

/// The folders in the PATH that the user's shell sets up, which is where nvm, volta and others add theirs.
func shellFolders(_ shell: String? = nil) -> [String] {
    let shell = shell ?? getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    // Startup files can print things too, so mark where the answer starts.
    let mark = "claude-usage-bar-path"
    guard let result = try? run(URL(fileURLWithPath: shell),
                                ["-i", "-l", "-c", "/bin/echo; /bin/echo \(mark); /usr/bin/printenv PATH"],
                                timeout: 10) else { return [] }
    let lines = String(decoding: result.output, as: UTF8.self).components(separatedBy: "\n")
    guard let index = lines.lastIndex(of: mark), index + 1 < lines.count else { return [] }
    return lines[index + 1].split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
}
