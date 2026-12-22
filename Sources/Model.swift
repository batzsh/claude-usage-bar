import AppKit

/// "claude-opus-5-6" → "Opus 5.6", "claude-haiku-4-5-20251001" → "Haiku 4.5".
func modelName(_ id: String) -> String {
    var words: [String] = []
    for part in id.replacingOccurrences(of: "claude-", with: "").split(separator: "-") {
        if part.count == 8 && Int(part) != nil { continue }  // a release date
        if let last = words.last, Int(part) != nil, last.last?.isNumber == true {
            words[words.count - 1] = "\(last).\(part)"
        } else {
            words.append(part.prefix(1).uppercased() + part.dropFirst())
        }
    }
    return words.joined(separator: " ")
}

/// The model of the last reply in part of a transcript, leaving out subagents.
func lastModel(_ transcript: Data) -> String? {
    for line in transcript.split(separator: UInt8(ascii: "\n")).reversed() {
        guard line.range(of: Data(#""model""#.utf8)) != nil,
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["type"] as? String == "assistant", entry["isSidechain"] as? Bool != true,
              let model = (entry["message"] as? [String: Any])?["model"] as? String,
              model.hasPrefix("claude-") else { continue }
        return model
    }
    return nil
}

/// Reads back from the end of a transcript, which can be large, until it finds a model.
func transcriptModel(_ url: URL) -> String? {
    guard let file = try? FileHandle(forReadingFrom: url), let end = try? file.seekToEnd() else { return nil }
    defer { try? file.close() }
    var size: UInt64 = 256 << 10
    while true {
        let start = end > size ? end - size : 0
        guard (try? file.seek(toOffset: start)) != nil, let data = try? file.readToEnd() else { return nil }
        if let model = lastModel(data) { return model }
        if start == 0 || size >= 16 << 20 { return nil }
        size *= 4
    }
}

private let claudeFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")

/// Claude Code keeps ~/.claude/sessions/PID.json for each running session.
private func sessionID(_ pid: pid_t) -> String? {
    let file = claudeFolder.appendingPathComponent("sessions/\(pid).json")
    guard let data = try? Data(contentsOf: file),
          let session = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return session["sessionId"] as? String
}

private func findTranscript(_ session: String) -> URL? {
    let projects = claudeFolder.appendingPathComponent("projects")
    let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
    return folders.map { $0.appendingPathComponent("\(session).jsonl") }
        .first { FileManager.default.fileExists(atPath: $0.path) }
}

private func parent(_ pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

/// `pid` and the processes that started it, nearest first.
func ancestry(_ pid: pid_t) -> [pid_t] {
    var chain: [pid_t] = []
    var next: pid_t? = pid
    while let pid = next, pid > 1, chain.count < 32 {
        chain.append(pid)
        next = parent(pid)
    }
    return chain
}

private func rex(_ arguments: [String]) -> [String: Any]? {
    guard let program = findProgram("rex"),
          let result = try? run(program, ["--autostart=false", "--timeout", "3s"] + arguments, timeout: 5) else {
        return nil
    }
    return try? JSONSerialization.jsonObject(with: result.output) as? [String: Any]
}

/// The session the Rex app with this process ID shows, or nil if it shows several.
func rexSession(_ clients: [String: Any], app: pid_t) -> String? {
    let client = (clients["clients"] as? [[String: Any]])?.first {
        ($0["info"] as? [String: Any])?["kind"] as? String == "app"
            && ($0["principal"] as? [String: Any])?["pid"] as? Int == Int(app)
            && $0["session_ids"] != nil
    }
    let sessions = client?["session_ids"] as? [String] ?? []
    return sessions.count == 1 ? sessions[0] : nil
}

func focusedBlock(_ view: [String: Any]) -> String? {
    (view["windows"] as? [[String: Any]])?
        .first { $0["window_id"] as? String == view["active_window_id"] as? String }?["focused_block_id"] as? String
}

/// The Claude Code process in the focused pane of a Rex app.
private func focusedClaudeInRex(_ app: pid_t) -> pid_t? {
    guard let clients = rex(["client", "ls", "--json"]), let session = rexSession(clients, app: app),
          let view = rex(["api", "call", "-s", session, "session.view"]), let block = focusedBlock(view),
          let state = rex(["api", "call", "-s", session, "com.superlogical.terminal.process",
                           "{\"block_id\":\"\(block)\"}"]),
          let pid = (state["foreground"] as? [String: Any])?["pid"] as? Int else { return nil }
    return ancestry(pid_t(pid)).first { sessionID($0) != nil }
}

func processPath(_ pid: pid_t) -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
}

/// Whether a process with this ancestry runs in the terminal. iTerm2 starts shells through a helper,
/// iTermServer, which outlives the app and is then no longer its child.
func runs(_ ancestry: [pid_t], in terminal: pid_t, isITerm: Bool, path: (pid_t) -> String = processPath) -> Bool {
    let parents = ancestry.dropFirst()
    return parents.contains(terminal) || isITerm && parents.contains { path($0).contains("/iTermServer") }
}

/// Other terminals don't say which pane has focus, so answer only when there is a single Claude session.
private func onlyClaude(in terminal: pid_t) -> pid_t? {
    let isITerm = NSRunningApplication(processIdentifier: terminal)?.bundleIdentifier == "com.googlecode.iterm2"
    let files = (try? FileManager.default.contentsOfDirectory(
        atPath: claudeFolder.appendingPathComponent("sessions").path)) ?? []
    let running = files.filter { $0.hasSuffix(".json") }.compactMap { pid_t($0.dropLast(5)) }
        .filter { runs(ancestry($0), in: terminal, isITerm: isITerm) }
    return running.count == 1 ? running[0] : nil
}

/// Keeps track of the model in the focused pane. Calls `onChange` on the main thread.
final class ModelTracker {
    var onChange: (String?) -> Void = { _ in }

    private let queue = DispatchQueue(label: "model")
    private var pending = false  // main thread only
    private var again = false  // main thread only: something changed during a check
    private var checked = Date.distantPast  // main thread only
    private var target: (pid: pid_t, isRex: Bool)?  // main thread only
    private var events: Process?  // main thread only
    private var transcripts: [String: URL] = [:]  // queue only
    private var cache: (url: URL, changed: Date, model: String?)?  // queue only

    /// Call often with the terminal in front. Looks again every few seconds, or at once when it changes.
    func follow(_ pid: pid_t, isRex: Bool) {
        let changed = target?.pid != pid
        target = (pid, isRex)
        if isRex { listen() }
        if changed || Date().timeIntervalSince(checked) >= 3 { check() }
    }

    private func check() {
        guard let target else { return }
        if pending { again = true; return }
        (pending, again, checked) = (true, false, Date())
        queue.async {
            let claude = target.isRex ? focusedClaudeInRex(target.pid) : onlyClaude(in: target.pid)
            let model = claude.flatMap(sessionID).flatMap(self.model)
            DispatchQueue.main.async {
                self.pending = false
                // The terminal or its focused pane may have changed while this ran.
                if self.again || self.target?.pid != target.pid { self.check() } else { self.onChange(model) }
            }
        }
    }

    private func model(_ session: String) -> String? {
        guard let url = transcripts[session] ?? findTranscript(session) else { return nil }
        transcripts[session] = url
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let cache, cache.url == url, cache.changed == changed { return cache.model }
        let model = transcriptModel(url).map(modelName)
        cache = changed.map { (url, $0, model) }
        return model
    }

    /// Rex reports layout and focus changes as they happen, so the model switches with the pane.
    private func listen() {
        guard events?.isRunning != true, Date().timeIntervalSince(checked) >= 3,
              let program = findProgram("rex") else { return }
        let process = Process()
        process.executableURL = program
        process.arguments = ["--autostart=false", "events", "--all", "--json"]
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }  // it ended
            guard data.range(of: Data("session_view_changed".utf8)) != nil else { return }
            DispatchQueue.main.async { self?.check() }
        }
        if (try? process.run()) != nil { events = process }
    }

    func stop() { events?.terminate() }
}
