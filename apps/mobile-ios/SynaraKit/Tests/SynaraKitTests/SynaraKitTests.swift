import Foundation
import Testing

@testable import SynaraKit

private func json(_ text: String) throws -> JSONValue {
  try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Test func `pairing accepts only Tailscale hosts and real tokens`() throws {
  let token = String(repeating: "a", count: 43)
  let pairing = try Pairing(code: #"{"host":"100.101.102.103","port":3774,"token":"\#(token)"}"#)
  #expect(pairing.host == "100.101.102.103")
  #expect(throws: Pairing.ParseError.notTailscaleAddress) {
    try Pairing(code: #"{"host":"192.168.1.5","port":3774,"token":"\#(token)"}"#)
  }
  #expect(throws: Pairing.ParseError.notTailscaleAddress) {
    try Pairing(code: #"{"host":"100.128.0.1","port":3774,"token":"\#(token)"}"#)
  }
  #expect(throws: Pairing.ParseError.notPairingCode) {
    try Pairing(code: #"{"host":"100.101.102.103","port":3774,"token":"short"}"#)
  }
  #expect(throws: Pairing.ParseError.notPairingCode) { try Pairing(code: "https://example.com") }
}

@Test func `streaming deltas append and the final message replaces`() throws {
  var thread = ThreadState()
  try thread.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"snapshotSequence":1,"thread":{"id":"t","projectId":"p","title":"T","runtimeMode":"full-access","interactionMode":"default","messages":[],"activities":[],"session":null,"latestTurn":null,"extra":1}}}"#
    ))
  func sent(_ text: String, streaming: Bool) throws -> JSONValue {
    try json(
      #"{"kind":"event","event":{"type":"thread.message-sent","payload":{"threadId":"t","messageId":"m","role":"assistant","text":"\#(text)","turnId":"u","streaming":\#(streaming),"createdAt":"2026-12-08T00:00:00Z","updatedAt":"2026-12-08T00:00:00Z"}}}"#
    )
  }
  try thread.apply(sent("Hel", streaming: true))
  try thread.apply(sent("lo", streaming: true))
  #expect(thread.messages.map(\.text) == ["Hello"])
  try thread.apply(sent("", streaming: false))
  #expect(thread.messages.first?.text == "Hello")
  #expect(thread.messages.first?.streaming == false)
  try thread.apply(sent("Hello!", streaming: false))
  #expect(thread.messages.first?.text == "Hello!")
}

@Test func `resolved approvals are no longer pending`() throws {
  var thread = ThreadState()
  func activity(_ id: String, _ kind: String, request: String) throws -> JSONValue {
    try json(
      #"{"kind":"event","event":{"type":"thread.activity-appended","payload":{"threadId":"t","activity":{"id":"\#(id)","tone":"approval","kind":"\#(kind)","summary":"s","payload":{"requestId":"\#(request)"},"turnId":null,"createdAt":"2026-12-08T00:00:00Z"}}}}"#
    )
  }
  try thread.apply(activity("a1", "approval.requested", request: "r1"))
  try thread.apply(activity("a2", "approval.requested", request: "r2"))
  try thread.apply(activity("a3", "approval.resolved", request: "r1"))
  #expect(thread.pendingApprovals.map(\.requestId) == ["r2"])
}

@Test func `shell keeps threads per project, newest first`() throws {
  var shell = ShellState()
  func thread(_ id: String, updated: String, archived: String = "null") -> String {
    #"{"id":"\#(id)","projectId":"p","title":"\#(id)","runtimeMode":"full-access","updatedAt":"\#(updated)","archivedAt":\#(archived),"deletedAt":null,"session":null,"latestTurn":null}"#
  }
  try shell.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"Proj","workspaceRoot":"/x"}],"threads":[\#(thread("old", updated: "2026-01-01")),\#(thread("gone", updated: "2026-03-01", archived: "\"2026-03-02\""))]}}"#
    ))
  try shell.apply(json(#"{"kind":"thread-upserted","sequence":2,"thread":\#(thread("new", updated: "2026-02-01"))}"#))
  #expect(shell.threads(in: "p").map(\.id) == ["new", "old"])
  try shell.apply(json(#"{"kind":"thread-removed","sequence":3,"threadId":"new"}"#))
  #expect(shell.threads(in: "p").map(\.id) == ["old"])
}

@MainActor @Test func `a failed exit surfaces the server's message`() {
  let message = Connection.describe(
    try? json(#"[{"_tag":"Fail","error":{"_tag":"OrchestrationDispatchCommandError","message":"Thread is busy"}}]"#))
  #expect(message == "Thread is busy")
}

@Test func `a held message shows its cache review until Synara clears it`() throws {
  var state = ThreadState()
  try state.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"thread":{"id":"t","projectId":"p","title":"T","runtimeMode":"full-access","messages":[],"activities":[],"session":null,"latestTurn":null,"claudeCacheReview":null}}}"#
    ))
  #expect(state.cacheReview == nil)
  try state.apply(
    json(
      #"{"kind":"event","event":{"type":"thread.claude-cache-set","payload":{"threadId":"t","review":{"reviewId":"r","messageId":"m","sourceEventSequence":3,"status":"pending","createdAt":"2026-12-08T15:24:05Z","assessment":{"contextTokens":133099,"state":"likely-expired"}}}}}"#
    ))
  #expect(state.cacheReview?.isActionable == true)
  #expect(state.cacheReview?.assessment.contextTokens == 133099)
  let command = Command.respond(to: try #require(state.cacheReview), threadId: "t", decision: .compact)
  #expect(command["type"]?.string == "thread.claude-cache.respond")
  #expect(command["decision"]?.string == "compact")
  try state.apply(json(#"{"kind":"event","event":{"type":"thread.claude-cache-set","payload":{"threadId":"t","review":null}}}"#))
  #expect(state.cacheReview == nil)
}

@Test func `a tool call splits the reply and sits where it ran`() throws {
  var thread = ThreadState()
  func delta(_ text: String, at time: String, newSegment: Bool = false) throws -> JSONValue {
    let start = newSegment ? #","segmentStartedAt":"\#(time)""# : ""
    return try json(
      #"{"kind":"event","event":{"type":"thread.message-sent","payload":{"threadId":"t","messageId":"m","role":"assistant","text":"\#(text)","turnId":"u","streaming":true,"createdAt":"2026-12-08T00:00:01Z","updatedAt":"\#(time)"\#(start)}}}"#
    )
  }
  func tool(_ id: String, _ kind: String, status: String, at time: String) throws -> JSONValue {
    try json(
      #"{"kind":"event","event":{"type":"thread.activity-appended","payload":{"threadId":"t","activity":{"id":"\#(id)","tone":"tool","kind":"\#(kind)","summary":"Command run","payload":{"itemType":"command_execution","status":"\#(status)","title":"Command run","detail":"Bash: date","data":{"toolCallId":"c1","toolName":"Bash","rawOutput":{"output":"Tue"}}},"turnId":"u","createdAt":"\#(time)"}}}}"#
    )
  }
  try thread.apply(delta("Checking. ", at: "2026-12-08T00:00:01Z"))
  try thread.apply(tool("a1", "tool.started", status: "inProgress", at: "2026-12-08T00:00:02Z"))
  try thread.apply(tool("a2", "tool.completed", status: "completed", at: "2026-12-08T00:00:03Z"))
  try thread.apply(delta("It is Tuesday.", at: "2026-12-08T00:00:04Z", newSegment: true))

  #expect(thread.toolCalls.count == 1)
  #expect(thread.toolCalls.first?.status == "completed")
  #expect(thread.toolCalls.first?.detail == "date")
  #expect(thread.toolCalls.first?.output == "Tue")
  #expect(thread.timeline.map(\.id) == ["m#0", "tool-c1", "m#1"])
  #expect(thread.messages.first?.text == "Checking. It is Tuesday.")

  // The final text matches the segments, so the split survives completion.
  try thread.apply(
    json(
      #"{"kind":"event","event":{"type":"thread.message-sent","payload":{"threadId":"t","messageId":"m","role":"assistant","text":"","turnId":"u","streaming":false,"createdAt":"2026-12-08T00:00:01Z","updatedAt":"2026-12-08T00:00:05Z"}}}"#
    ))
  #expect(thread.timeline.map(\.id) == ["m#0", "tool-c1", "m#1"])
}

@Test func `cache review heading matches the desktop`() throws {
  let review = try json(
    #"{"reviewId":"r","messageId":"m","status":"pending","error":null,"createdAt":"2026-12-08T15:24:04Z","assessment":{"contextTokens":133412,"lastResponseAt":"2026-12-08T13:19:00Z"}}"#
  ).decode(CacheReview.self)
  #expect(review.title == "This session is 2 hours 5 min old and 133k tokens.")
  #expect(CacheReview.tokens(4_250) == "4.3k")
  #expect(CacheReview.duration(30) == "less than a minute")
}

@Test func `file references become links, code stays code`() {
  #expect(FileLinks.linkify("See `src/app.ts:12`.") == "See [`src/app.ts:12`](src/app.ts:12).")
  #expect(FileLinks.linkify("Edit `Package.swift` now") == "Edit [`Package.swift`](Package.swift) now")
  // Not files: no slash and not a known extension.
  #expect(FileLinks.linkify("Call `console.log` here") == "Call `console.log` here")
  // Already a link, and fenced code, are left alone.
  #expect(FileLinks.linkify("[`a/b.ts`](a/b.ts)") == "[`a/b.ts`](a/b.ts)")
  #expect(FileLinks.linkify("```\n`a/b.ts`\n```") == "```\n`a/b.ts`\n```")
  #expect(
    FileLinks.linkify("I updated [plan.md](/Users/me/Work - Code/plan.md).")
      == "I updated [plan.md](/Users/me/Work%20-%20Code/plan.md).")
  #expect(FileLinks.linkify(#"[site](https://x.com "Title")"#) == #"[site](https://x.com "Title")"#)
  #expect(FileLinks.path("/Users/me/Work%20-%20Code/plan.md:12") == "/Users/me/Work - Code/plan.md")
  #expect(FileLinks.path("src/a.ts#L4") == "src/a.ts")
}

@Test func `a picked model rides on the message, and none is sent otherwise`() throws {
  let picked = ModelSelection(
    provider: "claudeAgent", instanceId: "claude_team", model: "opus", options: ["effort": "max"])
  let command = Command.sendMessage(
    threadId: "t", text: "hi", runtimeMode: "full-access", interactionMode: "default", modelSelection: picked)
  #expect(command["modelSelection"]?["instanceId"]?.string == "claude_team")
  #expect(command["modelSelection"]?["options"]?["effort"]?.string == "max")
  let plain = Command.sendMessage(threadId: "t", text: "hi", runtimeMode: "full-access", interactionMode: "default")
  #expect(plain["modelSelection"] == nil)
}

@Test func `usage reads the main windows and says when they reset`() throws {
  let snapshot = try json(
    #"{"provider":"claudeAgent","instanceId":"claude_team","status":"ok","planName":"Team","limits":[{"window":"Fable","usedPercent":0},{"window":"Weekly","usedPercent":7.6,"resetsAt":"2026-12-14T21:59:59.568Z"},{"window":"5h","usedPercent":14,"resetsAt":"2026-12-09T03:39:59Z"}]}"#
  ).decode(UsageSnapshot.self)
  #expect(snapshot.isReady)
  #expect(snapshot.primaryLimits.map(\.window) == ["5h", "Weekly"])
  #expect(snapshot.primaryLimits[1].percentText == "8%")
  let now = try Date.ISO8601FormatStyle().parse("2026-12-09T01:34:59Z")
  #expect(snapshot.primaryLimits[0].resetText(now: now) == "Resets in 2h 5m")
  #expect(snapshot.primaryLimits[1].resetText(now: now) == "Resets in 5d 20h")
}

@Test func `a stored model matches its slug or resolved id`() throws {
  let model = try json(
    #"{"slug":"opus","resolvedModel":"claude-opus-5-5","name":"Opus","optionDescriptors":[{"id":"autoCompactWindow","type":"select"},{"id":"effort","type":"select","options":[{"id":"low"},{"id":"high","isDefault":true}]}]}"#
  ).decode(ModelOption.self)
  #expect(model.matches("opus") && model.matches("claude-opus-5-5") && !model.matches("sonnet"))
  #expect(model.effort?.defaultChoice?.id == "high")
}

@Test func `uploaded photos ride on the message as the Mac returned them`() throws {
  let photo: JSONValue = [
    "type": "image", "id": "att_1", "name": "photo-1.jpg", "mimeType": "image/jpeg",
  ]
  let command = Command.sendMessage(
    threadId: "t", text: "", runtimeMode: "full-access", interactionMode: "default", attachments: [photo])
  #expect(command["message"]?["attachments"]?.array == [photo])
  let plain = Command.sendMessage(threadId: "t", text: "hi", runtimeMode: "full-access", interactionMode: "default")
  #expect(plain["message"]?["attachments"]?.array == [])
}

@Test func `an exact slug wins when two models resolve to the same id`() throws {
  let options = try json(
    #"[{"slug":"default","name":"Default","resolvedModel":"claude-opus-5-5"},{"slug":"opus","name":"Opus","resolvedModel":"claude-opus-5-5"}]"#
  ).decode([ModelOption].self)
  #expect(ModelOption.find("opus", in: options)?.slug == "opus")
  #expect(ModelOption.find("default", in: options)?.slug == "default")
  #expect(ModelOption.find("claude-opus-5-5", in: options)?.slug == "default")
  #expect(ModelOption.find("sonnet", in: options) == nil)
}

@Test func `a handoff carries the target account as a meta update`() {
  let target = ModelSelection(provider: "codex", instanceId: "codex", model: "gpt-6.2-sol")
  let command = Command.handoff(threadId: "t", to: target, commandId: "c1")
  #expect(command["type"]?.string == "thread.meta.update")
  #expect(command["commandId"]?.string == "c1")
  #expect(command["providerHandoff"] == true)
  #expect(command["modelSelection"]?["instanceId"]?.string == "codex")
  #expect(command["modelSelection"]?["model"]?.string == "gpt-6.2-sol")
}

@Test func `a chat's capsule counts only the threads it created that are still at work`() throws {
  var shell = ShellState()
  func thread(_ id: String, source: String, from: String, turn: String, approvals: Bool = false) -> String {
    #"{"id":"\#(id)","projectId":"p","title":"\#(id)","runtimeMode":"auto","updatedAt":"2026-01-0\#(id.count)","archivedAt":null,"deletedAt":null,"session":null,"latestTurn":{"turnId":"t","state":"\#(turn)"},"hasPendingApprovals":\#(approvals),"creationSource":"\#(source)","sourceThreadId":"\#(from)"}"#
  }
  try shell.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"projects":[],"threads":[\#(thread("a", source: "synara_mcp", from: "me", turn: "running")),\#(thread("bb", source: "synara_mcp", from: "me", turn: "completed", approvals: true)),\#(thread("ccc", source: "synara_mcp", from: "me", turn: "completed")),\#(thread("dddd", source: "provider_native", from: "me", turn: "running")),\#(thread("eeeee", source: "synara_mcp", from: "other", turn: "running"))]}}"#
    ))
  let active = shell.activeThreads(createdBy: "me")
  #expect(active.map(\.id) == ["a", "bb"])
  #expect(active.map(\.workStatus) == [.running, .needsYou])
}

// MARK: Skills and the local cache

@Test func `skill mentions match whole words and complete the typed query`() {
  let skills = [Skill(name: "emil-design-eng", path: "/s/emil"), Skill(name: "tdd", path: "/s/tdd")]
  #expect(SkillMention.mentioned(in: "polish this /emil-design-eng please", from: skills, provider: "claudeAgent").map(\.name) == ["emil-design-eng"])
  #expect(SkillMention.mentioned(in: "use $TDD", from: skills, provider: "codex").map(\.name) == ["tdd"])
  #expect(SkillMention.mentioned(in: "/tddx and a/tdd", from: skills, provider: "codex").isEmpty)
  #expect(SkillMention.mentioned(in: "/skill:tdd", from: skills, provider: "pi").map(\.name) == ["tdd"])

  #expect(SkillMention.query(in: "fix it\n/em", provider: "claudeAgent") == "em")
  #expect(SkillMention.query(in: "fix it", provider: "claudeAgent") == nil)
  #expect(SkillMention.complete("fix it /em", with: skills[0], provider: "claudeAgent") == "fix it /emil-design-eng ")
  #expect(SkillMention.complete("fix it", with: skills[1], provider: "claudeAgent") == "fix it /tdd ")
  #expect(SkillMention.complete("", with: skills[1], provider: "pi") == "/skill:tdd ")
}

@Test func `a message sends the skills it names`() {
  let command = Command.sendMessage(
    threadId: "t", text: "/tdd", runtimeMode: "full-access", interactionMode: "default",
    skills: [Skill(name: "tdd", path: "/s/tdd")])
  #expect(command["message"]?["skills"] == [["name": "tdd", "path": "/s/tdd"]])
  let plain = Command.sendMessage(threadId: "t", text: "hi", runtimeMode: "full-access", interactionMode: "default")
  #expect(plain["message"]?["skills"] == nil)
}

@Test func `the local store keeps the shell and recent chats, and clears them`() async throws {
  let url = URL.temporaryDirectory.appending(path: "synara-\(UUID().uuidString).sqlite")
  defer { try? FileManager.default.removeItem(at: url) }
  let store = LocalStore(url: url)

  var shell = ShellState()
  try shell.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[{"id":"t","projectId":"p","title":"T","runtimeMode":"full-access","updatedAt":"2026-01-01T00:00:00Z"}]}}"#
    ))
  await store.saveShell(shell.cache)
  let restored = ShellState(cache: try #require(await store.shell()))
  #expect(restored.projects["p"]?.workspaceRoot == "/p")
  #expect(restored.threads["t"]?.title == "T")

  var thread = ThreadState()
  try thread.apply(
    json(
      #"{"kind":"snapshot","snapshot":{"thread":{"id":"t","projectId":"p","title":"T","runtimeMode":"full-access","messages":[{"id":"m","role":"user","text":"hi","turnId":null,"streaming":false,"createdAt":"2026-01-01T00:00:00Z"}],"activities":[{"id":"a","tone":"info","kind":"x","summary":"s","payload":{"k":1},"turnId":null,"createdAt":"2026-01-01T00:00:00Z"}],"session":null,"latestTurn":null}}}"#
    ))
  await store.saveThread("t", thread.cache)
  let cachedThread = ThreadState(cache: try #require(await store.thread("t")))
  #expect(cachedThread.isLoaded)
  #expect(cachedThread.messages.map(\.text) == ["hi"])
  #expect(cachedThread.activities.first?.payload["k"] == .number(1))

  for index in 0..<(LocalStore.maxThreads + 5) { await store.saveThread("extra-\(index)", thread.cache) }
  #expect(await store.thread("t") == nil)
  #expect(await store.thread("extra-\(LocalStore.maxThreads + 4)") != nil)

  await store.clear()
  #expect(await store.shell() == nil)
}
