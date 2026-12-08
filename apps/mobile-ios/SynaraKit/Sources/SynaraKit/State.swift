import Foundation

/// Projects and threads, kept current from `orchestration.subscribeShell`.
public struct ShellState: Sendable {
  public private(set) var projects: [String: Project] = [:]
  public private(set) var threads: [String: ThreadSummary] = [:]

  public init() {}

  private struct Snapshot: Decodable {
    let projects: [Project]
    let threads: [ThreadSummary]
  }

  public mutating func apply(_ item: JSONValue) throws {
    switch item["kind"]?.string {
    case "snapshot":
      let snapshot = try (item["snapshot"] ?? .null).decode(Snapshot.self)
      projects = Dictionary(snapshot.projects.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
      threads = Dictionary(snapshot.threads.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    case "project-upserted":
      let project = try (item["project"] ?? .null).decode(Project.self)
      projects[project.id] = project
    case "project-removed":
      if let id = item["projectId"]?.string { projects[id] = nil }
    case "thread-upserted":
      let thread = try (item["thread"] ?? .null).decode(ThreadSummary.self)
      threads[thread.id] = thread
    case "thread-removed":
      if let id = item["threadId"]?.string { threads[id] = nil }
    default:
      break
    }
  }

  public var sortedProjects: [Project] {
    projects.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
  }

  /// Newest first; ISO-8601 timestamps sort correctly as strings.
  public func threads(in projectId: String) -> [ThreadSummary] {
    threads.values.filter { $0.projectId == projectId && $0.isVisible }.sorted { $0.updatedAt > $1.updatedAt }
  }
}

/// One conversation, kept current from `orchestration.subscribeThread`.
public struct ThreadState: Sendable {
  public private(set) var title = ""
  public private(set) var runtimeMode = "full-access"
  public private(set) var interactionMode = "default"
  public private(set) var messages: [Message] = []
  public private(set) var activities: [Activity] = []
  public private(set) var session: Session?
  public private(set) var isLoaded = false

  public init() {}

  public var isRunning: Bool {
    session?.status == "running" || session?.status == "starting" || session?.activeTurnId != nil
  }

  /// Approvals that were requested and not yet resolved, oldest first.
  public var pendingApprovals: [Activity] {
    let resolved = Set(activities.filter { $0.kind == "approval.resolved" }.compactMap(\.requestId))
    var seen = Set<String>()
    return activities.filter { activity in
      guard activity.kind == "approval.requested", let id = activity.requestId else { return false }
      return !resolved.contains(id) && seen.insert(id).inserted
    }
  }

  public mutating func apply(_ item: JSONValue) throws {
    switch item["kind"]?.string {
    case "snapshot":
      let thread = try (item["snapshot"]?["thread"] ?? .null).decode(ThreadDetail.self)
      title = thread.title
      runtimeMode = thread.runtimeMode
      interactionMode = thread.interactionMode ?? "default"
      messages = thread.messages
      activities = thread.activities
      session = thread.session
      isLoaded = true
    case "event":
      try applyEvent(item["event"] ?? .null)
    case "replay":
      for event in item["events"]?.array ?? [] { try applyEvent(event) }
    default:
      break
    }
  }

  private struct MessageSent: Decodable {
    let messageId: String
    let role: String
    let text: String
    let turnId: String?
    let streaming: Bool
    let createdAt: String
  }

  mutating func applyEvent(_ event: JSONValue) throws {
    let payload = event["payload"] ?? .null
    switch event["type"]?.string {
    case "thread.message-sent":
      let sent = try payload.decode(MessageSent.self)
      if let index = messages.firstIndex(where: { $0.id == sent.messageId }) {
        // Mirrors the server projector: streaming deltas append; a final message replaces unless empty.
        if sent.streaming {
          messages[index].text += sent.text
        } else if !sent.text.isEmpty {
          messages[index].text = sent.text
        }
        messages[index].streaming = sent.streaming
      } else {
        messages.append(
          Message(
            id: sent.messageId, role: sent.role, text: sent.text, turnId: sent.turnId,
            streaming: sent.streaming, createdAt: sent.createdAt))
      }
    case "thread.activity-appended":
      let activity = try (payload["activity"] ?? .null).decode(Activity.self)
      if !activities.contains(where: { $0.id == activity.id }) { activities.append(activity) }
    case "thread.session-set":
      session = try (payload["session"] ?? .null).decode(Session.self)
    case "thread.runtime-mode-set":
      if let mode = payload["runtimeMode"]?.string { runtimeMode = mode }
    case "thread.interaction-mode-set":
      if let mode = payload["interactionMode"]?.string { interactionMode = mode }
    case "thread.meta-updated":
      if let newTitle = payload["title"]?.string { title = newTitle }
    default:
      // shortcut: reverts, rollbacks and edits aren't replayed here; reopening the thread reloads its snapshot.
      break
    }
  }
}
