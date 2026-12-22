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

/// Runs Claude Code, which answers /usage itself without calling a model. Blocks; call off the main thread.
func fetchUsage() throws -> [Limit] {
    guard let claude = findProgram("claude") else {
        throw UsageError(message: "claude not found")
    }
    let process = Process()
    process.executableURL = claude
    process.arguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence"]
    process.currentDirectoryURL = FileManager.default.temporaryDirectory
    // Without REX_*, Claude Code's Rex hooks can't mistake this for an agent in a pane.
    var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("REX_") }
    environment["PATH"] = (programFolders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    process.environment = environment
    let output = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw UsageError(message: "claude could not start") }

    let timeout = DispatchWorkItem { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeout)
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    timeout.cancel()
    if process.terminationReason == .uncaughtSignal { throw UsageError(message: "claude timed out") }
    return try parseReply(data, exitCode: process.terminationStatus)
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
