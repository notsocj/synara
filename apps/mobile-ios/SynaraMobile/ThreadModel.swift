import Foundation
import Observation
import SynaraKit

/// One open conversation: follows its stream and sends messages, approvals and stops.
@Observable
final class ThreadModel {
  let threadId: String
  private(set) var state = ThreadState()
  private(set) var error: String?
  var draft = ""
  private(set) var isSending = false
  private let connection: Connection

  init(threadId: String, connection: Connection) {
    self.threadId = threadId
    self.connection = connection
  }

  /// Runs for as long as the view is on screen; cancelling it unsubscribes on the Mac.
  func follow() async {
    do {
      for try await item in connection.stream("orchestration.subscribeThread", payload: ["threadId": .string(threadId)]) {
        try state.apply(item)
      }
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }

  func send() async {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !isSending else { return }
    isSending = true
    defer { isSending = false }
    await run(
      Command.sendMessage(
        threadId: threadId, text: text, runtimeMode: state.runtimeMode, interactionMode: state.interactionMode))
    if error == nil { draft = "" }
  }

  func respond(to approval: Activity, _ decision: Command.Decision) async {
    await run(Command.respond(to: approval, threadId: threadId, decision: decision))
  }

  func stop() async {
    await run(Command.interrupt(threadId: threadId, turnId: state.session?.activeTurnId))
  }

  private func run(_ command: JSONValue) async {
    error = nil
    do {
      try await connection.dispatch(command)
    } catch {
      self.error = error.localizedDescription
    }
  }
}
