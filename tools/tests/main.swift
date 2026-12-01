import Foundation

// Tests for the transcript reader (Sources/Details.swift). Each test writes a small, realistic
// Claude Code transcript and checks what the Touch Bar reads from it. Run tools/test.sh.

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("  ✓ \(what)") } else { print("  ✗ \(what)  (line \(line))"); failures += 1 }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("touchbar-claude-tests-\(getpid())")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var fileNo = 0

func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
func prompt(_ text: String) -> String { json(["type": "user", "message": ["role": "user", "content": text]]) }
func reply(model: String = "claude-opus-5-5", tools: [(String, String, [String: Any])] = [], tokens: Int = 1000) -> String {
    let content: [[String: Any]] = tools.map { ["type": "tool_use", "id": $0.0, "name": $0.1, "input": $0.2] }
    return json(["type": "assistant", "timestamp": "2026-12-01T10:00:00.000Z",
                 "message": ["model": model, "content": content, "usage": ["input_tokens": tokens]]])
}
func result(_ id: String, error: Bool = false, text: String = "ok") -> String {
    json(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "is_error": error,
                                                                    "content": [["type": "text", "text": text]]]]]])
}
func notification(_ toolUseId: String, record: String = "queue-operation") -> String {
    let body = "<task-notification>\n<task-id>a1</task-id>\n<tool-use-id>\(toolUseId)</tool-use-id>\n<status>completed</status>\n</task-notification>"
    return record == "user" ? prompt(body) : json(["type": record, "content": body])
}
func read(_ lines: [String], padding: Int = 0) -> SessionDetails {
    fileNo += 1
    let url = dir.appendingPathComponent("t\(fileNo).jsonl")
    var text = String(repeating: json(["type": "progress", "pad": String(repeating: "x", count: 900)]) + "\n", count: padding)
    text += lines.joined(separator: "\n") + "\n"
    try! text.write(to: url, atomically: true, encoding: .utf8)
    return TranscriptReader().details(transcript: url.path)!
}

print("Task counters and tool details")
var d = read([prompt("fix it"),
              reply(tools: [("e1", "Edit", ["file_path": "/p/A.swift"]), ("e2", "Edit", ["file_path": "/p/A.swift"]),
                            ("w1", "Write", ["file_path": "/p/B.swift"]), ("b1", "Bash", ["command": "make\nmore"]),
                            ("r1", "Read", ["file_path": "/p/README.md"])])])
check(d.filesEdited == 2, "two distinct files edited (A.swift twice counts once)")
check(d.commandsRun == 1 && d.filesRead == 1, "one command and one read")
check(d.lastToolName == "Read" && d.lastToolDetail == "README.md", "latest tool and the file it touches")
check(d.trail.map(\.tool) == ["Edit", "Edit", "Write", "Bash", "Read"], "trail keeps every call in order")
check(d.trail[3].detail == "make", "a command's trail detail is its first line")

print("Results, failures and test streaks")
d = read([reply(tools: [("t1", "Bash", ["command": "npm test"])]), result("t1"),
          reply(tools: [("t2", "Bash", ["command": "swift test --parallel"])]), result("t2"),
          reply(tools: [("x1", "Bash", ["command": "ls nope"])]), result("x1", error: true),
          reply(tools: [("x2", "Read", ["file_path": "/nope"])]), result("x2", error: true)])
check(d.testStreak == 2, "two passing test runs in a row")
check(d.failStreak == 2 && d.lastResultError, "two failures in a row")
check(d.trail.last?.failed == true && d.trail.first?.failed == false, "failures are marked in the trail")

print("Plans")
d = read([reply(tools: [("p1", "TodoWrite", ["todos": [["content": "a", "status": "completed"], ["content": "b", "status": "in_progress"],
                                                       ["content": "c", "status": "pending"]]])])])
check(d.planDone == 1 && d.planTotal == 3, "TodoWrite: 1 of 3 done")
d = read([reply(tools: [("u1", "mcp__ccd_turn__update_plan", ["items": [["content": "a", "status": "in_progress"],
                                                                      ["content": "b", "status": "pending"]]])]),
          reply(tools: [("u2", "mcp__ccd_turn__update_plan", ["advance": true])])])
check(d.planDone == 1 && d.planTotal == 2, "desktop task list: advance completes a step")
d = read([reply(tools: [("u1", "mcp__ccd_turn__update_plan", ["items": [["content": "a", "status": "in_progress"]]])]),
          reply(tools: [("u2", "mcp__ccd_turn__wrap_up", ["recap": "done"])])])
check(d.planDone == 1, "wrap-up completes every step")

print("Subagents")
d = read([reply(tools: [("s1", "Agent", ["description": "Sync job"])]), result("s1", text: "All done")])
check(d.runningAgents == 0, "a normal subagent is done when its result arrives")
d = read([reply(tools: [("g1", "Agent", ["description": "Fix bugs"]), ("g2", "Agent", ["description": "Write docs"]),
                        ("g3", "Agent", ["description": "Run evals"])]),
          result("g1", text: "Async agent launched successfully."), result("g2", text: "Async agent launched successfully."),
          result("g3", text: "Async agent launched successfully.")])
check(d.runningAgents == 3, "background subagents keep running after \"Async agent launched\"")
check(d.agents.map(\.task) == ["Fix bugs", "Write docs", "Run evals"], "with their tasks, in launch order")
d = read([reply(tools: [("g1", "Agent", ["description": "A"]), ("g2", "Agent", ["description": "B"]), ("g3", "Agent", ["description": "C"])]),
          result("g1", text: "Async agent launched successfully."), result("g2", text: "Async agent launched successfully."),
          result("g3", text: "Async agent launched successfully."),
          notification("g1"), notification("g2", record: "attachment"), prompt("x"), notification("g3", record: "user")])
check(d.runningAgents == 0, "task notifications finish them (queue, attachment and user records)")
d = read([prompt("go"), reply(tools: [("e1", "Edit", ["file_path": "/a"])]),
          reply(tools: [("g1", "Agent", ["description": "A"])]), result("g1", text: "Async agent launched successfully."),
          notification("g1", record: "user")])
check(d.filesEdited == 1, "a task notification isn't a new prompt (the summary survives)")

print("Context and models")
d = read([reply(model: "claude-opus-5-5", tokens: 450_000), json(["type": "system", "subtype": "compact_boundary"])])
check(d.compactions == 1 && d.contextTokens == 0, "compaction is counted and resets the context")
check(d.estimatedContextLimit == 1_000_000, "Opus has a 1M window")
check(read([reply(model: "claude-sonnet-5-5")]).estimatedContextLimit == 200_000, "Sonnet has 200k")
check(read([reply(model: "claude-sonnet-5-5[1m]")]).estimatedContextLimit == 1_000_000, "[1m] means 1M")

print("Huge transcripts")
d = read([prompt("late"), reply(tools: [("r9", "Read", ["file_path": "/late.txt"])])], padding: 6000)
check(d.lastToolDetail == "late.txt", "a 5 MB+ transcript is read from its end")

try? FileManager.default.removeItem(at: dir)
print(failures == 0 ? "\nAll tests passed." : "\n\(failures) test(s) failed.")
exit(failures == 0 ? 0 : 1)
