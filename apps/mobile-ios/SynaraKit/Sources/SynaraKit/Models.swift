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

  public var isRunning: Bool { latestTurn?.state == "running" }
  public var isVisible: Bool { archivedAt == nil && deletedAt == nil }
}

public struct Message: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let role: String
  public var text: String
  public let turnId: String?
  public var streaming: Bool
  public let createdAt: String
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
}
