import Foundation

/// Projects and threads, kept current from `orchestration.subscribeShell`.
public struct ShellState: Sendable {
  public private(set) var projects: [String: Project] = [:]
  public private(set) var threads: [String: ThreadSummary] = [:]

  public init() {}

  /// What the phone keeps on disk to draw the sidebar before the Mac answers.
  public struct Cache: Codable, Sendable {
    public var projects: [Project]
    public var threads: [ThreadSummary]
  }

  public var cache: Cache { Cache(projects: Array(projects.values), threads: Array(threads.values)) }

  public init(cache: Cache) {
    projects = Dictionary(cache.projects.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    threads = Dictionary(cache.threads.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
  }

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

  /// Threads a chat created through Synara that are still at work, oldest first.
  public func activeThreads(createdBy threadId: String) -> [ThreadSummary] {
    threads.values
      .filter { $0.creationSource == "synara_mcp" && $0.sourceThreadId == threadId && $0.isVisible && $0.workStatus != nil }
      .sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }
  }

  public var sortedProjects: [Project] {
    projects.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
  }

  /// Newest first; ISO-8601 timestamps sort correctly as strings.
  public func threads(in projectId: String) -> [ThreadSummary] {
    recentThreads.filter { $0.projectId == projectId }
  }

  /// Every visible thread across projects, newest first.
  public var recentThreads: [ThreadSummary] {
    threads.values.filter(\.isVisible).sorted { $0.updatedAt > $1.updatedAt }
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
  /// Set while Synara holds a message because Claude's prompt cache likely expired.
  public private(set) var cacheReview: CacheReview?
  /// The model the chat last ran on; the composer starts from it.
  public private(set) var modelSelection: ModelSelection?
  public private(set) var isLoaded = false

  public init() {}

  /// A chat as it last looked, shown while the Mac sends the live copy.
  public struct Cache: Codable, Sendable {
    public var title: String
    public var runtimeMode: String
    public var interactionMode: String
    public var messages: [Message]
    public var activities: [Activity]
    public var session: Session?
    public var cacheReview: CacheReview?
    public var modelSelection: ModelSelection?
  }

  public var cache: Cache {
    Cache(
      title: title, runtimeMode: runtimeMode, interactionMode: interactionMode, messages: messages,
      activities: activities, session: session, cacheReview: cacheReview, modelSelection: modelSelection)
  }

  /// Counts as loaded so the chat draws at once; the live snapshot replaces it when it lands.
  public init(cache: Cache) {
    title = cache.title
    runtimeMode = cache.runtimeMode
    interactionMode = cache.interactionMode
    messages = cache.messages
    activities = cache.activities
    session = cache.session
    cacheReview = cache.cacheReview
    modelSelection = cache.modelSelection
    isLoaded = true
  }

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
      cacheReview = thread.claudeCacheReview
      modelSelection = thread.modelSelection
      isLoaded = true
    case "event":
      try applyEvent(item["event"] ?? .null)
    case "replay":
      for event in item["events"]?.array ?? [] { try applyEvent(event) }
    default:
      break
    }
  }

  /// Tool calls, oldest first. Each call's activities share `data.toolCallId`; the latest wins.
  public var toolCalls: [ToolCall] {
    var calls: [ToolCall] = []
    var index: [String: Int] = [:]
    for activity in activities where activity.tone == "tool" {
      let payload = activity.payload
      let data = payload["data"]
      let id = data?["toolCallId"]?.string ?? activity.id
      let toolName = data?["toolName"]?.string
      var detail = payload["detail"]?.string
      // "Bash: date" reads better as "date" next to a terminal icon.
      if let name = toolName, let text = detail, text.hasPrefix("\(name): ") {
        detail = String(text.dropFirst(name.count + 2))
      }
      if detail == "{}" || detail?.isEmpty == true { detail = nil }
      let output = data?["rawOutput"]?["output"]?.string ?? data?["result"]?["content"]?.string
      let status = payload["status"]?.string ?? (activity.kind == "tool.completed" ? "completed" : "inProgress")
      if let at = index[id] {
        calls[at].status = status
        calls[at].title = payload["title"]?.string ?? calls[at].title
        if let detail { calls[at].detail = detail }
        if let output { calls[at].output = output }
      } else {
        index[id] = calls.count
        calls.append(
          ToolCall(
            id: id, itemType: payload["itemType"]?.string ?? "tool", toolName: toolName,
            title: payload["title"]?.string ?? activity.summary, detail: detail, status: status,
            output: output, createdAt: activity.createdAt))
      }
    }
    return calls
  }

  /// Messages and tool calls by time. A reply that ran tools shows as its text segments,
  /// each in place, like Synara's desktop timeline.
  public var timeline: [TimelineRow] {
    var rows: [TimelineRow] = []
    for message in messages where message.role != "system" {
      if let segments = message.textSegments, segments.count > 1 {
        for (offset, segment) in segments.enumerated() where !segment.text.isEmpty {
          rows.append(
            TimelineRow(
              id: "\(message.id)#\(offset)", time: segment.startedAt, kind: .message(message, text: segment.text)))
        }
      } else if !message.text.isEmpty || !(message.attachments ?? []).isEmpty {
        rows.append(TimelineRow(id: message.id, time: message.createdAt, kind: .message(message, text: message.text)))
      }
    }
    for call in toolCalls {
      rows.append(TimelineRow(id: "tool-\(call.id)", time: call.createdAt, kind: .tool(call)))
    }
    // Stable: equal times keep messages before tools, each in arrival order.
    return rows.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
  }

  private struct MessageSent: Decodable {
    let messageId: String
    let role: String
    let text: String
    let turnId: String?
    let streaming: Bool
    let createdAt: String
    let attachments: [Attachment]?
    /// Set when a tool ran since the last delta: this delta starts a new segment.
    let segmentStartedAt: String?
  }

  mutating func applyEvent(_ event: JSONValue) throws {
    let payload = event["payload"] ?? .null
    switch event["type"]?.string {
    case "thread.message-sent":
      let sent = try payload.decode(MessageSent.self)
      if let index = messages.firstIndex(where: { $0.id == sent.messageId }) {
        // Mirrors the server projector: streaming deltas append; a final message replaces unless empty.
        if sent.streaming {
          let before = messages[index].text
          messages[index].text += sent.text
          var segments = messages[index].textSegments ?? []
          if segments.isEmpty, !before.isEmpty {
            segments = [TextSegment(startedAt: messages[index].createdAt, text: before)]
          }
          if segments.isEmpty {
            segments = [TextSegment(startedAt: sent.segmentStartedAt ?? messages[index].createdAt, text: sent.text)]
          } else if let start = sent.segmentStartedAt {
            segments.append(TextSegment(startedAt: start, text: sent.text))
          } else {
            segments[segments.count - 1].text += sent.text
          }
          messages[index].textSegments = segments
        } else {
          if !sent.text.isEmpty { messages[index].text = sent.text }
          // Completion keeps the boundaries only while they still add up to the final text.
          let segments = messages[index].textSegments ?? []
          if !(segments.count > 1 && (sent.text.isEmpty || segments.map(\.text).joined() == sent.text)) {
            messages[index].textSegments = nil
          }
        }
        if let attachments = sent.attachments { messages[index].attachments = attachments }
        messages[index].streaming = sent.streaming
      } else {
        messages.append(
          Message(
            id: sent.messageId, role: sent.role, text: sent.text, turnId: sent.turnId,
            streaming: sent.streaming, createdAt: sent.createdAt, attachments: sent.attachments))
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
    case "thread.claude-cache-set":
      let review = payload["review"] ?? .null
      cacheReview = review == .null ? nil : try review.decode(CacheReview.self)
    case "thread.meta-updated":
      if let newTitle = payload["title"]?.string { title = newTitle }
      if let selection = payload["modelSelection"], selection != .null {
        modelSelection = try selection.decode(ModelSelection.self)
      }
    case "thread.turn-start-requested":
      if let selection = payload["modelSelection"], selection != .null {
        modelSelection = try selection.decode(ModelSelection.self)
      }
    default:
      // shortcut: reverts, rollbacks and edits aren't replayed here; reopening the thread reloads its snapshot.
      break
    }
  }
}
