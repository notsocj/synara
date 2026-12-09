import Foundation
import Observation
import SynaraKit

/// One open conversation: follows its stream and sends messages, approvals and stops.
@Observable
final class ThreadModel {
  let threadId: String
  /// The project folder, for opening files the agent mentions.
  let workspaceRoot: String?
  private(set) var state = ThreadState()
  private(set) var error: String?
  var draft = ""
  /// A model picked on the phone; nil keeps the one the chat last ran on.
  var pickedModel: ModelSelection?
  /// What the next message runs on.
  var modelSelection: ModelSelection? { pickedModel ?? state.modelSelection }
  private(set) var isSending = false
  private let connection: Connection

  init(threadId: String, workspaceRoot: String?, connection: Connection) {
    self.threadId = threadId
    self.workspaceRoot = workspaceRoot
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
        threadId: threadId, text: text, runtimeMode: state.runtimeMode, interactionMode: state.interactionMode,
        modelSelection: pickedModel))
    if error == nil { draft = "" }
  }

  func respond(to approval: Activity, _ decision: Command.Decision) async {
    await run(Command.respond(to: approval, threadId: threadId, decision: decision))
  }

  func respond(to review: CacheReview, _ decision: Command.CacheDecision) async {
    await run(Command.respond(to: review, threadId: threadId, decision: decision))
  }

  func stop() async {
    await run(Command.interrupt(threadId: threadId, turnId: state.session?.activeTurnId))
  }

  // MARK: Model

  /// The models the chat's account offers, once loaded.
  private(set) var models: [ModelOption] = []
  private(set) var modelsError: String?

  func loadModels(using app: AppModel) async {
    guard let selection = modelSelection, models.isEmpty else { return }
    do {
      models = try await app.models(for: selection)
      modelsError = nil
    } catch {
      modelsError = "Couldn't load models: \(error.localizedDescription)"
    }
  }

  func pick(_ option: ModelOption) {
    guard var selection = modelSelection else { return }
    selection.model = option.slug
    // Keep only options the new model understands, so a level it lacks falls back to its default.
    let known = Set((option.optionDescriptors ?? []).map(\.id))
    selection.options = selection.options?.filter { known.contains($0.key) }
    if selection.options?.isEmpty == true { selection.options = nil }
    if let effort = option.effort, let level = selection.options?[effort.id]?.string,
      !(effort.options ?? []).contains(where: { $0.id == level })
    {
      selection.options?[effort.id] = nil
    }
    pickedModel = selection
  }

  func pickEffort(_ level: String, descriptor: OptionDescriptor) {
    guard var selection = modelSelection else { return }
    var options = selection.options ?? [:]
    options[descriptor.id] = .string(level)
    selection.options = options
    pickedModel = selection
  }

  func modelTitle(_ selection: ModelSelection) -> String {
    models.first { $0.matches(selection.model) }?.title ?? selection.model
  }

  func effortTitle(_ selection: ModelSelection) -> String? {
    guard let effort = models.first(where: { $0.matches(selection.model) })?.effort else { return nil }
    let level = selection.options?[effort.id]?.string ?? effort.defaultChoice?.id
    return effort.options?.first { $0.id == level }?.title
  }

  // MARK: Images and files

  /// An image the user attached, served by the bridge.
  func attachmentData(_ id: String) async throws -> Data {
    try await connection.get("/attachments/\(id)")
  }

  /// An image a reply shows: from the web, or a file on the Mac the socket grants a preview of.
  func imageData(source: String) async throws -> Data {
    if let url = URL(string: source), url.scheme == "https" || url.scheme == "http" {
      return try await URLSession.shared.data(from: url).0
    }
    let path = FileLinks.path(source)
    let grant = try await connection.call(
      "projects.createLocalFilePreviewGrant", payload: ["path": .string(path), "threadId": .string(threadId)])
    guard let token = grant["grant"]?.string else { throw URLError(.userAuthenticationRequired) }
    return try await connection.get(
      "/api/local-image",
      query: [.init(name: "path", value: grant["canonicalPath"]?.string ?? path), .init(name: "grant", value: token)])
  }

  /// The text of a file the agent mentioned, read from its project.
  func readFile(_ reference: String) async throws -> String {
    let path = FileLinks.path(reference)
    var cwd = workspaceRoot ?? "/"
    var relative = path
    if path.hasPrefix("/") {
      if let root = workspaceRoot, path.hasPrefix(root.hasSuffix("/") ? root : root + "/") {
        relative = String(path.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      } else {
        cwd = (path as NSString).deletingLastPathComponent
        relative = (path as NSString).lastPathComponent
      }
    }
    let result = try await connection.call(
      "projects.readFile",
      payload: ["cwd": .string(cwd), "relativePath": .string(relative)])
    return result["contents"]?.string ?? ""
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
