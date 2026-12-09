import Foundation

// The few fields of Synara's orchestration types the phone shows. Unknown fields are ignored,
// so newer servers keep decoding.

public struct Project: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let title: String
  public let workspaceRoot: String
}

public struct Session: Decodable, Hashable, Sendable {
  public let status: String
  public let providerName: String?
  public let activeTurnId: String?
  public let lastError: String?
}

public struct LatestTurn: Decodable, Hashable, Sendable {
  public let turnId: String
  public let state: String
}

public struct ThreadSummary: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let projectId: String
  public let title: String
  public let runtimeMode: String
  public let interactionMode: String?
  public let updatedAt: String
  public let archivedAt: String?
  public let deletedAt: String?
  public let hasPendingApprovals: Bool?
  public let session: Session?
  public let latestTurn: LatestTurn?
  public var hasPendingUserInput: Bool? = nil
  /// "synara_mcp" when another chat created this one, with that chat in `sourceThreadId`.
  public var creationSource: String? = nil
  public var sourceThreadId: String? = nil
  public var modelSelection: ModelSelection? = nil
  public var latestReplyPreview: String? = nil

  public var isRunning: Bool { latestTurn?.state == "running" }

  /// What a thread another chat created is doing, as the desktop's capsule shows it.
  public enum WorkStatus: Sendable { case needsYou, running }

  public var workStatus: WorkStatus? {
    if hasPendingApprovals == true || hasPendingUserInput == true { return .needsYou }
    if session?.status == "running" || session?.status == "connecting" || isRunning { return .running }
    return nil
  }
  public var isVisible: Bool { archivedAt == nil && deletedAt == nil }
}

public struct Message: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let role: String
  public var text: String
  public let turnId: String?
  public var streaming: Bool
  public let createdAt: String
  public var attachments: [Attachment]? = nil
  /// Runs of reply text split by tool calls, so the timeline can put each tool where it ran.
  public var textSegments: [TextSegment]? = nil
}

public struct TextSegment: Decodable, Hashable, Sendable {
  public let startedAt: String
  public var text: String
}

/// An image or file sent with a message. Images are served by the bridge at `/attachments/<id>`.
public struct Attachment: Decodable, Identifiable, Hashable, Sendable {
  public let type: String
  public let id: String
  public let name: String?
  public let mimeType: String?
  public let sizeBytes: Int?
  /// Quoted reply text, for `assistant-selection` attachments.
  public let text: String?
}

/// One tool the agent ran, folded from its started/updated/completed activities.
public struct ToolCall: Identifiable, Hashable, Sendable {
  public let id: String
  public var itemType: String
  public var toolName: String?
  public var title: String
  public var detail: String?
  /// `inProgress`, `completed` or `failed`.
  public var status: String
  public var output: String?
  public let createdAt: String
}

/// What the chat shows, in the order it happened.
public struct TimelineRow: Identifiable, Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case message(Message, text: String)
    case tool(ToolCall)
  }
  public let id: String
  public let time: String
  public let kind: Kind
}

public struct Activity: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let tone: String
  public let kind: String
  public let summary: String
  public let payload: JSONValue
  public let turnId: String?
  public let createdAt: String

  public var requestId: String? { payload["requestId"]?.string }
  public var detail: String? { payload["detail"]?.string }
}

public struct ThreadDetail: Decodable, Sendable {
  public let id: String
  public let projectId: String
  public let title: String
  public let runtimeMode: String
  public let interactionMode: String?
  public let messages: [Message]
  public let activities: [Activity]
  public let session: Session?
  public let latestTurn: LatestTurn?
  public let claudeCacheReview: CacheReview?
  public let modelSelection: ModelSelection?
}

/// Synara holds a message when resending a long Claude chat would re-read its whole context
/// (the prompt cache expires after an hour). The user picks how to continue.
public struct CacheReview: Decodable, Hashable, Sendable {
  public let reviewId: String
  public let messageId: String
  public let status: String
  public let error: String?
  public let createdAt: String?
  public let assessment: Assessment

  public struct Assessment: Decodable, Hashable, Sendable {
    public let contextTokens: Int?
    public let lastResponseAt: String?
  }

  /// The desktop's heading: how long the chat sat idle when the message was held, and its size.
  public var title: String {
    guard let tokens = assessment.contextTokens, let idle = idleSeconds else {
      return "Claude's prompt cache likely expired"
    }
    return "This session is \(Self.duration(idle)) old and \(Self.tokens(tokens)) tokens."
  }

  var idleSeconds: Int? {
    let parse = { (text: String?) in text.flatMap { try? Date($0, strategy: .iso8601) } }
    guard let held = parse(createdAt) ?? nil, let last = parse(assessment.lastResponseAt) ?? nil else { return nil }
    return max(0, Int(held.timeIntervalSince(last)))
  }

  static func duration(_ seconds: Int) -> String {
    if seconds < 60 { return "less than a minute" }
    let minutes = seconds / 60
    if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
    let hours = minutes / 60
    let unit = hours == 1 ? "hour" : "hours"
    return minutes % 60 > 0 ? "\(hours) \(unit) \(minutes % 60) min" : "\(hours) \(unit)"
  }

  static func tokens(_ value: Int) -> String {
    // Half-up like JavaScript's toFixed, which the desktop uses.
    let short = { (number: Double) in
      String(format: "%.1f", (number * 10).rounded() / 10).replacingOccurrences(of: ".0", with: "")
    }
    if value < 1_000 { return "\(value)" }
    if value < 10_000 { return short(Double(value) / 1_000) + "k" }
    if value < 1_000_000 { return "\(Int((Double(value) / 1_000).rounded()))k" }
    return short(Double(value) / 1_000_000) + "m"
  }

  /// Synara accepts a choice only while the review waits or after it failed.
  public var isActionable: Bool { status == "pending" || status == "failed" }
}
