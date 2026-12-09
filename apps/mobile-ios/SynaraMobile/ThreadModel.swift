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
    guard !text.isEmpty || !photos.isEmpty, !isSending else { return }
    isSending = true
    defer { isSending = false }
    error = nil

    // Photos upload first; the message then carries the ids the Mac gave them.
    let sending = photos
    var uploaded: [JSONValue] = []
    do {
      for (index, photo) in sending.enumerated() {
        uploaded.append(try await upload(photo, number: index + 1))
      }
    } catch {
      await cancelUploads(uploaded)
      self.error = "Couldn't upload the photo: \(error.localizedDescription)"
      return
    }

    do {
      try await connection.dispatch(
        Command.sendMessage(
          threadId: threadId, text: text, runtimeMode: state.runtimeMode, interactionMode: state.interactionMode,
          modelSelection: pickedModel, attachments: uploaded))
      draft = ""
      photos.removeAll { photo in sending.contains { $0.id == photo.id } }
    } catch {
      self.error = error.localizedDescription
      // A dropped connection may still have delivered the message, so only a refusal cancels.
      if case Connection.Failure.server = error { await cancelUploads(uploaded) }
    }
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

  // MARK: Photos

  /// Photos waiting to go with the next message.
  var photos: [PendingPhoto] = []
  /// Synara's limit for one message.
  static let maxPhotos = 8

  func removePhoto(_ id: UUID) {
    photos.removeAll { $0.id == id }
  }

  func reportPhotoError() {
    error = "Couldn't open one of the photos."
  }

  private func upload(_ photo: PendingPhoto, number: Int) async throws -> JSONValue {
    let data = try await connection.post(
      "/api/attachments/upload",
      query: [
        .init(name: "threadId", value: threadId), .init(name: "type", value: "image"),
        .init(name: "name", value: "photo-\(number).jpg"), .init(name: "mimeType", value: "image/jpeg"),
      ],
      body: photo.jpeg, contentType: "image/jpeg")
    let attachment = try JSONDecoder().decode(JSONValue.self, from: data)
    // A 2xx alone isn't a receipt; the Mac must hand back the attachment's id.
    guard attachment["id"]?.string?.isEmpty == false else { throw URLError(.badServerResponse) }
    return attachment
  }

  /// Best effort: the Mac also expires uploads that never get sent.
  private func cancelUploads(_ attachments: [JSONValue]) async {
    for id in attachments.compactMap({ $0["id"]?.string }) {
      guard let body = try? JSONEncoder().encode(JSONValue.object(["attachmentId": .string(id)])) else { continue }
      _ = try? await connection.post("/api/attachments/cancel", body: body, contentType: "application/json")
    }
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
