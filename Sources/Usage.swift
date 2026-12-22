import Foundation

struct Limit: Equatable {
    var name: String
    var percent: Double
    var resets: String
}

struct UsageError: Error, Equatable {
    var message: String
}

/// Reads the lines `claude -p /usage` prints, such as
/// "Current week (all models): 27% used · day 5 of 7 · resets Dec 24 at 11pm (UTC)".
func parseUsage(_ text: String) -> [Limit] {
    let line = try! NSRegularExpression(
        pattern: #"^Current (session|week)(?: \(([^)]*)\))?: (\d+(?:\.\d+)?)% used(?:.*?resets ([^(\n]+))?"#,
        options: .anchorsMatchLines)
    let source = text as NSString
    return line.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        var name = group(1) == "session" ? "Session" : "Week"
        if let scope = group(2), scope != "all models" { name += " \(scope)" }
        let resets = (group(4) ?? "").replacingOccurrences(of: " at ", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return Limit(name: name, percent: Double(group(3)!)!, resets: resets)
    }
}

/// Reads the JSON reply of `claude -p /usage --output-format json`.
func parseReply(_ data: Data, exitCode: Int32) throws -> [Limit] {
    guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw UsageError(message: "claude exited with \(exitCode)")
    }
    let text = reply["result"] as? String ?? ""
    let limits = parseUsage(text)
    if reply["is_error"] as? Bool == true || limits.isEmpty {
        let first = text.split(separator: "\n").first.map(String.init) ?? "no usage in reply"
        throw UsageError(message: String(first.prefix(80)))
    }
    return limits
}

private var shellPath: [String] = []  // used by one update at a time

/// Runs Claude Code, which answers /usage itself without calling a model. Blocks; call off the main thread.
func fetchUsage() throws -> [Limit] {
    var claude = findProgram("claude", in: programFolders + shellPath)
    if claude == nil {
        shellPath = shellFolders()
        claude = findProgram("claude", in: shellPath)
    }
    guard let claude else { throw UsageError(message: "claude not found") }
    // Without REX_*, Claude Code's Rex hooks can't mistake this for an agent in a pane.
    var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("REX_") }
    // An npm install needs node, which is usually next to claude.
    let folders = [claude.deletingLastPathComponent().path] + shellPath + programFolders
    environment["PATH"] = (folders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    do {
        let result = try run(claude, ["-p", "/usage", "--output-format", "json", "--no-session-persistence"],
                             environment: environment, folder: FileManager.default.temporaryDirectory, timeout: 60)
        return try parseReply(result.output, exitCode: result.exitCode)
    } catch let error as RunError {
        throw UsageError(message: "claude \(error.message)")
    }
}

struct UsageState {
    static let interval: TimeInterval = 300
    static let retry: TimeInterval = 60

    var limits: [Limit] = []
    var updated: Date?
    var attempted: Date?
    var error: String?
    var busy = false

    func isDue(_ now: Date) -> Bool {
        guard !busy else { return false }
        guard let attempted else { return true }
        return now.timeIntervalSince(attempted) >= (error == nil ? Self.interval : Self.retry)
    }

    /// Records a finished update. A failure keeps the last good numbers and their time.
    mutating func finish(_ result: Result<[Limit], Error>, at now: Date) {
        busy = false
        attempted = now
        switch result {
        case .success(let limits):
            (self.limits, updated, error) = (limits, now, nil)
        case .failure(let failure):
            error = (failure as? UsageError)?.message ?? failure.localizedDescription
        }
    }

    func updatedText(_ now: Date) -> String {
        guard let updated else { return "Not updated yet" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = Calendar.current.isDate(updated, inSameDayAs: now) ? "HH:mm:ss" : "MMM d HH:mm"
        return "Updated \(format.string(from: updated))"
    }
}
