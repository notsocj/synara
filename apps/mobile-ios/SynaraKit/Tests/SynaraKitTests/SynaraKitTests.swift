import Foundation
import Testing

@testable import SynaraKit

private func json(_ text: String) throws -> JSONValue {
  try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Test func `pairing accepts only Tailscale hosts and real tokens`() throws {
  let token = String(repeating: "a", count: 43)
  let pairing = try Pairing(code: #"{"host":"100.76.142.38","port":3774,"token":"\#(token)"}"#)
  #expect(pairing.host == "100.76.142.38")
  #expect(throws: Pairing.ParseError.notTailscaleAddress) {
    try Pairing(code: #"{"host":"192.168.1.5","port":3774,"token":"\#(token)"}"#)
  }
  #expect(throws: Pairing.ParseError.notTailscaleAddress) {
    try Pairing(code: #"{"host":"100.128.0.1","port":3774,"token":"\#(token)"}"#)
  }
  #expect(throws: Pairing.ParseError.notPairingCode) {
    try Pairing(code: #"{"host":"100.76.142.38","port":3774,"token":"short"}"#)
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
