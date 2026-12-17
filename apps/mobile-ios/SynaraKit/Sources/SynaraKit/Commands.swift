import Foundation

/// The orchestration commands the phone sends through `orchestration.dispatchCommand`.
public enum Command {
  static func now() -> JSONValue { .string(Date.now.formatted(.iso8601)) }
  static func newId() -> JSONValue { .string(UUID().uuidString.lowercased()) }

  public static func sendMessage(
    threadId: String, text: String, runtimeMode: String, interactionMode: String,
    modelSelection: ModelSelection? = nil, attachments: [JSONValue] = [], skills: [Skill] = []
  ) -> JSONValue {
    var message: [String: JSONValue] = [
      "messageId": newId(),
      "role": "user",
      "text": .string(text),
      "attachments": .array(attachments),
    ]
    // The agent loads each skill the text mentions from the path the Mac gave for it.
    if !skills.isEmpty {
      message["skills"] = .array(skills.map { ["name": .string($0.name), "path": .string($0.path)] })
    }
    var command: JSONValue = [
      "type": "thread.turn.start",
      "commandId": newId(),
      "threadId": .string(threadId),
      "message": .object(message),
      "runtimeMode": .string(runtimeMode),
      "interactionMode": .string(interactionMode),
      "createdAt": now(),
    ]
    if let modelSelection, case .object(var fields) = command {
      fields["modelSelection"] = try? JSONValue(encoding: modelSelection)
      command = .object(fields)
    }
    return command
  }

  /// Moves the chat to another account before its next message, like the desktop composer.
  /// The Mac starts that account and appends `provider-handoff:<commandId>` when it is ready,
  /// or `provider-handoff-failed:<commandId>` with the reason.
  public static func handoff(threadId: String, to selection: ModelSelection, commandId: String) -> JSONValue {
    [
      "type": "thread.meta.update",
      "commandId": .string(commandId),
      "threadId": .string(threadId),
      "modelSelection": (try? JSONValue(encoding: selection)) ?? .null,
      "providerHandoff": true,
    ]
  }

  public enum Decision: String, Sendable {
    case accept, acceptForSession, decline
  }

  public static func respond(to approval: Activity, threadId: String, decision: Decision) -> JSONValue {
    var command: [String: JSONValue] = [
      "type": "thread.approval.respond",
      "commandId": newId(),
      "threadId": .string(threadId),
      "requestId": .string(approval.requestId ?? ""),
      "decision": .string(decision.rawValue),
      "createdAt": now(),
    ]
    if let generation = approval.payload["lifecycleGeneration"]?.string {
      command["lifecycleGeneration"] = .string(generation)
    }
    return .object(command)
  }

  public static func interrupt(threadId: String, turnId: String?) -> JSONValue {
    var command: [String: JSONValue] = [
      "type": "thread.turn.interrupt",
      "commandId": newId(),
      "threadId": .string(threadId),
      "requestedBy": "user",
      "createdAt": now(),
    ]
    if let turnId { command["turnId"] = .string(turnId) }
    return .object(command)
  }

  public enum CacheDecision: String, Sendable {
    case compact, `continue`, cancel
  }

  public static func respond(to review: CacheReview, threadId: String, decision: CacheDecision) -> JSONValue {
    [
      "type": "thread.claude-cache.respond",
      "commandId": newId(),
      "threadId": .string(threadId),
      "messageId": .string(review.messageId),
      "reviewId": .string(review.reviewId),
      "decision": .string(decision.rawValue),
      "createdAt": now(),
    ]
  }
}
