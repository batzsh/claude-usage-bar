import AppKit

var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok   \(name)" : "FAIL \(name)")
    if !condition { failures += 1 }
}

let sample = """
You are currently using your subscription to power your Claude Code usage

Current session: 4% used · 10m of 5h · resets Dec 22 at 7:10pm (UTC)
Current week (all models): 72% used · day 5 of 7 · resets Dec 24 at 11pm (UTC)
Current week (Fable): 95% used

What's contributing to your usage?
  54%  Make /rex use less
"""
let limits = [Limit(name: "Session", percent: 4, resets: "Dec 22 7:10pm"),
              Limit(name: "Week", percent: 72, resets: "Dec 24 11pm"),
              Limit(name: "Week Fable", percent: 95, resets: "")]
check(parseUsage(sample) == limits, "parses usage")

func reply(_ json: [String: Any]) -> Result<[Limit], Error> {
    Result { try parseReply(JSONSerialization.data(withJSONObject: json), exitCode: 0) }
}
func message(_ result: Result<[Limit], Error>) -> String? {
    if case .failure(let error) = result { return (error as? UsageError)?.message }
    return nil
}
check((try? reply(["result": sample, "is_error": false]).get()) == limits, "reads a reply")
check(message(reply(["result": "Please log in\nmore", "is_error": true])) == "Please log in", "reports an error reply")
check(message(reply(["result": "Hello"])) == "Hello", "reports an unknown reply")
check(message(Result { try parseReply(Data("oops".utf8), exitCode: 3) }) == "claude exited with 3", "reports non-JSON")

let start = Date(timeIntervalSince1970: 1_000_000)
var state = UsageState()
check(state.isDue(start), "due at first")
state.finish(.success(limits), at: start)
check(!state.isDue(start + 299) && state.isDue(start + 300), "due every 5 minutes")
state.finish(.failure(UsageError(message: "offline")), at: start + 300)
check(state.limits == limits && state.updated == start && state.error == "offline", "failure keeps last numbers")
check(!state.isDue(start + 359) && state.isDue(start + 360), "retries after a minute")
state.busy = true
check(!state.isDue(start + 9999), "never overlaps updates")

func window(_ pid: pid_t, _ x: Double, _ y: Double, _ w: Double, _ h: Double, layer: Int = 0) -> WindowInfo {
    WindowInfo(pid: pid, layer: layer, alpha: 1, frame: CGRect(x: x, y: y, width: w, height: h))
}
func place(_ windows: [WindowInfo]) -> CGRect? { stripPlace(windows: windows, terminals: [1, 4], own: 2)?.frame }
let rex = window(1, 100, 50, 1000, 700)
let bottom = CGRect(x: 100, y: 750 - stripHeight, width: 1000, height: stripHeight)
check(place([rex]) == bottom, "sits on the bottom edge")
check(place([window(3, 0, 0, 2000, 2000), rex]) == nil, "hides when covered")
check(place([window(3, 100, 50, 300, 300), rex]) == bottom, "stays when only the top is covered")
check(place([rex, window(3, 0, 0, 2000, 2000)]) == bottom, "ignores windows behind")
check(place([window(2, 100, 720, 1000, 22), window(3, 0, 0, 2000, 2000, layer: 24), rex]) == bottom,
      "ignores itself and system layers")
check(place([window(3, 0, 0, 500, 500)]) == nil, "hides without a terminal window")
check(place([window(1, 400, 200, 400, 300), rex]) == bottom, "stays on the terminal behind its dialog")
check(place([window(1, 400, 500, 400, 250), rex]) == nil, "hides when a dialog covers it")
check(place([window(1, 50, 200, 400, 300), rex]) == CGRect(x: 50, y: 500 - stripHeight, width: 400, height: stripHeight),
      "follows a second terminal window")
check(stripPlace(windows: [window(4, 0, 0, 900, 600), rex], terminals: [1, 4], own: 2)
      == StripPlace(pid: 4, frame: CGRect(x: 0, y: 600 - stripHeight, width: 900, height: stripHeight)),
      "follows the terminal in front")

let settings = Settings("# mine\nbar = blocks  # note\nmodel=on\napps = com.a.b, com.c.d\n")
check(settings.bar == .blocks && settings.showsModel && settings.apps == ["com.a.b", "com.c.d"], "reads settings")
check(Settings("bar = wavy\nmodel = off\napps =\nnonsense") == Settings(), "ignores bad settings")

check(["claude-opus-5-6", "claude-haiku-4-5-20251001", "claude-fable-5", "claude-3-5-sonnet-20241022"].map(modelName)
      == ["Opus 5.6", "Haiku 4.5", "Fable 5", "3.5 Sonnet"], "names models")
func entry(_ model: String, type: String = "assistant", side: Bool = false) -> String {
    #"{"type":"\#(type)","isSidechain":\#(side),"message":{"model":"\#(model)"}}"#
}
let transcript = [#"cut off"}}"#, entry("claude-opus-5-6"), entry("claude-sonnet-5-6"),
                  entry("claude-haiku-5-5", side: true), entry("<synthetic>"),
                  entry("claude-fable-5-2", type: "user")].joined(separator: "\n")
check(lastModel(Data(transcript.utf8)) == "claude-sonnet-5-6", "finds the last model of the main session")
let long = FileManager.default.temporaryDirectory.appendingPathComponent("strip-test-\(getpid()).jsonl")
try Data((entry("claude-opus-5-6") + "\n" + String(repeating: "x", count: 2 << 20)).utf8).write(to: long)
check(transcriptModel(long) == "claude-opus-5-6", "searches back through a long transcript")
try FileManager.default.removeItem(at: long)

func client(_ pid: Int, _ sessions: [String], kind: String = "app") -> [String: Any] {
    ["info": ["kind": kind], "principal": ["pid": pid], "session_ids": sessions]
}
check(rexSession(["clients": [client(8, ["a"]), client(9, ["b"], kind: "cli"), client(9, ["c"])]], app: 9) == "c",
      "finds the Rex session on screen")
check(rexSession(["clients": [client(9, ["a", "b"])]], app: 9) == nil, "doesn't guess between Rex sessions")
check(focusedBlock(["active_window_id": "w2", "windows": [["window_id": "w1", "focused_block_id": "x"],
                                                           ["window_id": "w2", "focused_block_id": "y"]]]) == "y",
      "finds the focused pane")
check(runs([9, 5, 1], in: 5, isITerm: false) && !runs([9, 5, 1], in: 7, isITerm: true, path: { _ in "/bin/zsh" })
      && !runs([5], in: 5, isITerm: false), "matches sessions to their terminal")
check(runs([9, 5], in: 7, isITerm: true, path: { $0 == 5 ? "/x/iTerm2/iTermServer-3.7" : "" }),
      "finds iTerm2 sessions after iTerm2 restarts")
check(processPath(getpid()).hasSuffix("/tests"), "finds program paths")

let sh = URL(fileURLWithPath: "/bin/sh")
func timed(_ script: String) -> (error: RunError?, seconds: Double) {
    let begin = Date()
    do { _ = try run(sh, ["-c", script], timeout: 1) } catch { return (error as? RunError, -begin.timeIntervalSinceNow) }
    return (nil, -begin.timeIntervalSinceNow)
}
let good = try run(sh, ["-c", "echo hi; exit 3"], timeout: 5)
check(String(decoding: good.output, as: UTF8.self) == "hi\n" && good.exitCode == 3, "runs programs")
setenv("STRIP_TEST", "kept", 1)
check(String(decoding: try run(sh, ["-c", "echo $STRIP_TEST"], timeout: 5).output, as: UTF8.self) == "kept\n",
      "passes on the environment")
let stubborn = timed("trap '' TERM; while :; do sleep 0.2; done")
check(stubborn.error?.message == "timed out" && stubborn.seconds < 5, "stops a program that ignores being asked to")
let detached = timed("(trap '' TERM HUP; sleep 6) & exit 0")
check(detached.error?.message == "timed out" && detached.seconds < 5, "doesn't wait for a leftover child")

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("strip-shell-\(getpid())")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let shell = folder.appendingPathComponent("shell")
try Data("#!/bin/sh\necho Welcome\nPATH=/a/b:relative:/c /bin/sh -c \"$4\"\n".utf8).write(to: shell)
try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
check(shellFolders(shell.path) == ["/a/b", "/c"], "reads the shell's PATH")
check(findProgram("shell", in: ["/nope", folder.path]) == shell && findProgram("shell", in: []) == nil, "finds programs")
try FileManager.default.removeItem(at: folder)

check(ancestry(getpid()).dropFirst().first == getppid(), "finds parent processes")

check([0, 1, 50, 99.9, 100, 120].map { filledWidth($0, of: 80) } == [0, 2, 40, 78, 80, 80], "fills bars")
check(parseHex("#10151c") != nil && parseHex("nope") == nil, "parses theme colors")

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
