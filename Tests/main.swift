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
check(ancestry(getpid()).dropFirst().first == getppid(), "finds parent processes")

check([0, 1, 50, 99.9, 100, 120].map { filledWidth($0, of: 80) } == [0, 2, 40, 78, 80, 80], "fills bars")
check(parseHex("#10151c") != nil && parseHex("nope") == nil, "parses theme colors")

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
