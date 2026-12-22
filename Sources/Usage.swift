import Foundation

struct Limit: Equatable {
    var name: String
    var percent: Double
    var resets: String
    var resetsAt: Date?

    private var isSession: Bool { name == "Session" }

    /// Session and Week always matter. A limit for one model doesn't until that model is used.
    var isUnusedExtra: Bool { percent == 0 && !isSession && name != "Week" }

    /// How much of the 5 hours or 7 days has passed, from 0 to 1.
    func elapsed(_ now: Date) -> Double? {
        guard let resetsAt, resetsAt > now else { return nil }
        let length: TimeInterval = isSession ? 5 * 3600 : 7 * 86400
        return max(0, 1 - resetsAt.timeIntervalSince(now) / length)
    }

    /// The time left, such as "2d 6h", "2h 10m" or "5m".
    func countdown(_ now: Date) -> String? {
        guard let resetsAt, resetsAt > now else { return nil }
        let minutes = Int((resetsAt.timeIntervalSince(now) / 60).rounded(.up))
        let (days, hours) = (minutes / 1440, minutes / 60 % 24)
        return days > 0 ? "\(days)d \(hours)h" : hours > 0 ? "\(hours)h \(minutes % 60)m" : "\(minutes)m"
    }
}

struct Usage: Equatable {
    var limits: [Limit]
    var breakdown = ""  // the "What's contributing to your usage?" section, as printed
}

struct UsageError: Error, Equatable {
    var message: String
}

/// Reads the lines `claude -p /usage` prints, such as
/// "Current week (all models): 27% used · day 5 of 7 · resets Dec 24 at 11pm (UTC)".
func parseUsage(_ text: String, now: Date = Date()) -> [Limit] {
    let line = try! NSRegularExpression(
        pattern: #"^Current (session|week)(?: \(([^)]*)\))?: (\d+(?:\.\d+)?)% used(?:.*?resets ([^(\n]+)(?:\(([^)\n]+)\))?)?"#,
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
        return Limit(name: name, percent: Double(group(3)!)!, resets: resets,
                     resetsAt: parseReset(resets, zone: group(5), now: now))
    }
}

/// Reads "Dec 22 7:10pm" or "Dec 24 11pm". The year isn't printed, so take the one closest to now.
func parseReset(_ text: String, zone: String?, now: Date) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    if let zone {
        guard let known = TimeZone(identifier: zone) else { return nil }
        calendar.timeZone = known
    }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.calendar = calendar
    format.timeZone = calendar.timeZone
    let year = calendar.component(.year, from: now)
    for pattern in ["yyyy MMM d h:mma", "yyyy MMM d ha"] {
        format.dateFormat = pattern
        let dates = [year - 1, year, year + 1].compactMap { format.date(from: "\($0) \(text)") }
        if let date = dates.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }) {
            return date
        }
    }
    return nil
}

func parseBreakdown(_ text: String) -> String {
    guard let start = text.range(of: "What's contributing to your usage?") else { return "" }
    return text[start.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Reads the JSON reply of `claude -p /usage --output-format json`.
func parseReply(_ data: Data, exitCode: Int32) throws -> Usage {
    guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw UsageError(message: "claude exited with \(exitCode)")
    }
    let text = reply["result"] as? String ?? ""
    let limits = parseUsage(text)
    if reply["is_error"] as? Bool == true || limits.isEmpty {
        let first = text.split(separator: "\n").first.map(String.init) ?? "no usage in reply"
        throw UsageError(message: String(first.prefix(80)))
    }
    return Usage(limits: limits, breakdown: parseBreakdown(text))
}

private var shellPath: [String] = []  // used by one update at a time

/// Runs Claude Code, which answers /usage itself without calling a model. Blocks; call off the main thread.
func fetchUsage() throws -> Usage {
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
    var breakdown = ""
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
    mutating func finish(_ result: Result<Usage, Error>, at now: Date) {
        busy = false
        attempted = now
        switch result {
        case .success(let usage):
            (limits, breakdown, updated, error) = (usage.limits, usage.breakdown, now, nil)
        case .failure(let failure):
            error = (failure as? UsageError)?.message ?? failure.localizedDescription
        }
    }

    /// The numbers as plain text, to paste somewhere.
    func summary(_ now: Date) -> String {
        let lines = limits.map { limit in
            "\(limit.name): \(Int(limit.percent.rounded()))% used" + (limit.resets.isEmpty ? "" : ", resets \(limit.resets)")
        }
        return (lines + [updatedText(now)]).joined(separator: "\n")
    }

    func updatedText(_ now: Date) -> String {
        guard let updated else { return "Not updated yet" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = Calendar.current.isDate(updated, inSameDayAs: now) ? "HH:mm:ss" : "MMM d HH:mm"
        return "Updated \(format.string(from: updated))"
    }
}
