import Foundation
import Observation
import SwiftUI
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
  /// The chat as it last looked draws from the phone's cache while the live copy loads.
  func follow() async {
    let restore = Task {
      guard let cached = await LocalStore.shared.thread(threadId), !state.isLoaded else { return }
      state = ThreadState(cache: cached)
    }
    var receivedLive = false
    do {
      for try await item in connection.stream("orchestration.subscribeThread", payload: ["threadId": .string(threadId)]) {
        restore.cancel()
        try state.apply(item)
        receivedLive = true
        scheduleSave()
      }
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
    restore.cancel()
    saveTask?.cancel()
    saveTask = nil
    // Leaving the chat keeps its latest state for next time.
    if receivedLive, state.isLoaded { await LocalStore.shared.saveThread(threadId, state.cache) }
  }

  private var saveTask: Task<Void, Never>?

  /// Streaming replies change the chat many times a second; write it at most every few seconds.
  private func scheduleSave() {
    guard saveTask == nil else { return }
    saveTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      guard let self, !Task.isCancelled else { return }
      saveTask = nil
      guard state.isLoaded else { return }
      await LocalStore.shared.saveThread(threadId, state.cache)
    }
  }

  func send() async {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty || !photos.isEmpty, !isSending else { return }
    isSending = true
    defer { isSending = false }
    error = nil

    if switchesAccount, let target = pickedModel {
      guard !state.isRunning, state.pendingApprovals.isEmpty else {
        error = "Wait for the current reply to finish, then send again to switch to \(pickedAccountName ?? target.provider)."
        return
      }
      do {
        try await handOff(to: target)
      } catch {
        self.error = error.localizedDescription
        return
      }
    }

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
          threadId: threadId, text: text, runtimeMode: sendRuntimeMode, interactionMode: state.interactionMode,
          modelSelection: sendSelection, attachments: uploaded,
          skills: SkillMention.mentioned(in: text, from: skills, provider: sendSelection?.provider ?? "")))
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

  /// Each account's models, keyed by account id, filled in as they load.
  private(set) var catalogs: [String: [ModelOption]] = [:]
  private(set) var catalogErrors: [String: String] = [:]
  /// The name of the account a model was picked from, for messages about switching.
  private var pickedAccountName: String?

  /// The model the selection means, once its account's models are in.
  func option(for selection: ModelSelection) -> ModelOption? {
    catalogs[selection.accountId].flatMap { ModelOption.find(selection.model, in: $0) }
  }

  /// The chat's own account, so the chip can name its model.
  func loadModels(using app: AppModel) async {
    guard let selection = modelSelection else { return }
    await loadCatalog(provider: selection.provider, instanceId: selection.instanceId, using: app)
  }

  /// Every account the picker lists, side by side.
  func loadAllModels(using app: AppModel) async {
    await withTaskGroup { group in
      group.addTask { await self.loadModels(using: app) }
      for account in app.usableAccounts {
        group.addTask { await self.loadCatalog(provider: account.provider, instanceId: account.instanceId, using: app) }
      }
    }
  }

  private func loadCatalog(provider: String, instanceId: String?, using app: AppModel) async {
    let key = instanceId ?? provider
    guard catalogs[key] == nil else { return }
    do {
      catalogs[key] = try await app.models(provider: provider, instanceId: instanceId)
      catalogErrors[key] = nil
    } catch {
      catalogErrors[key] = "Couldn't load models: \(error.localizedDescription)"
    }
  }

  /// Picks a model on any account. Another account than the chat's hands the chat over to it
  /// when the next message goes out, as the desktop does.
  func pick(_ option: ModelOption, provider: String, instanceId: String?, accountName: String) {
    let current = modelSelection
    var selection = ModelSelection(provider: provider, instanceId: instanceId, model: option.slug)
    selection.supportsAutoMode = option.supportsAutoMode
    // Keep only options the new model understands, so a level it lacks falls back to its default.
    let known = Set((option.optionDescriptors ?? []).map(\.id))
    selection.options = current?.options?.filter { known.contains($0.key) }
    if selection.options?.isEmpty == true { selection.options = nil }
    if let effort = option.effort, let level = selection.options?[effort.id]?.string,
      !(effort.options ?? []).contains(where: { $0.id == level })
    {
      selection.options?[effort.id] = nil
    }
    pickedModel = selection
    pickedAccountName = accountName
  }

  func pickEffort(_ level: String, descriptor: OptionDescriptor) {
    guard var selection = modelSelection else { return }
    var options = selection.options ?? [:]
    options[descriptor.id] = .string(level)
    selection.options = options
    pickedModel = selection
  }

  func modelTitle(_ selection: ModelSelection) -> String {
    option(for: selection)?.title ?? selection.model
  }

  func effortTitle(_ selection: ModelSelection) -> String? {
    guard let effort = option(for: selection)?.effort else { return nil }
    let level = selection.options?[effort.id]?.string ?? effort.defaultChoice?.id
    return effort.options?.first { $0.id == level }?.title
  }

  /// The picked model is on another account than the one the chat has been running on.
  var switchesAccount: Bool {
    guard let picked = pickedModel, let current = state.modelSelection else { return false }
    return picked.accountId != current.accountId && (!state.messages.isEmpty || state.session != nil)
  }

  /// Asks the Mac to start the picked account in this chat, then waits for it to be ready.
  private func handOff(to target: ModelSelection) async throws {
    let name = pickedAccountName ?? target.provider
    let commandId = UUID().uuidString.lowercased()
    try await connection.dispatch(Command.handoff(threadId: threadId, to: target, commandId: commandId))
    // Starting another agent (its CLI, sign-in, tools) can take a while.
    let deadline = ContinuousClock.now + .seconds(120)
    while ContinuousClock.now < deadline {
      // shortcut: polls the followed activities; fine for one wait per send.
      if state.activities.contains(where: { $0.id == "provider-handoff:\(commandId)" }) { return }
      if let failed = state.activities.first(where: { $0.id == "provider-handoff-failed:\(commandId)" }) {
        throw Connection.Failure.server("Couldn't switch to \(name): \(failed.detail ?? failed.summary)")
      }
      try await Task.sleep(for: .milliseconds(150))
    }
    throw Connection.Failure.server("\(name) is still starting. Send again once it's ready.")
  }

  /// The model every message names, like the desktop's composer does. The Mac runs a Claude
  /// model in "Approve for me" only when the selection itself says the model supports it, and
  /// the chat's stored selection often lacks that flag, so it is filled in from the catalog.
  private var sendSelection: ModelSelection? {
    guard var selection = modelSelection else { return nil }
    if selection.provider == "claudeAgent", selection.supportsAutoMode == nil {
      selection.supportsAutoMode = option(for: selection)?.supportsAutoMode
    }
    return selection
  }

  /// "Approve for me" runs only on Codex and on Claude models known to support it; elsewhere
  /// the message asks for approval instead, as the desktop falls back.
  private var sendRuntimeMode: String {
    guard state.runtimeMode == "auto", let selection = sendSelection else { return state.runtimeMode }
    let supportsAuto =
      selection.provider == "codex" || (selection.provider == "claudeAgent" && selection.supportsAutoMode == true)
    return supportsAuto ? "auto" : "approval-required"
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

  /// Shrinks each image and adds it to the next message, up to Synara's limit.
  func attachPhotos(_ images: [Data?]) async {
    var failed = false
    for data in images {
      guard photos.count < Self.maxPhotos else { break }
      guard let data, let photo = await PendingPhoto.make(from: data) else {
        failed = true
        continue
      }
      withAnimation(Theme.quick) { photos.append(photo) }
    }
    if failed { reportPhotoError() }
  }

  // MARK: Skills

  /// Skills the chat's agent can load in its project, fetched when the user first types "/".
  private(set) var skills: [Skill] = []
  private var skillsKey: String?

  func loadSkills() async {
    guard let selection = modelSelection, let cwd = workspaceRoot else { return }
    let key = "\(selection.accountId)|\(cwd)"
    guard skillsKey != key else { return }
    skillsKey = key
    var payload: [String: JSONValue] = [
      "provider": .string(selection.provider), "cwd": .string(cwd), "threadId": .string(threadId),
    ]
    if let instanceId = selection.instanceId { payload["instanceId"] = .string(instanceId) }
    do {
      let value = try await connection.call("provider.listSkills", payload: .object(payload))
      skills = try (value["skills"] ?? .null).decode([Skill].self).filter(\.enabled)
    } catch {
      // Try again next time the user types "/".
      skillsKey = nil
    }
  }

  private var skillPrefixProvider: String { modelSelection?.provider ?? "" }

  /// What follows the "/" being typed, or nil when the user isn't naming a skill.
  var skillQuery: String? { SkillMention.query(in: draft, provider: skillPrefixProvider) }

  /// Names that start with the query first, then ones that contain it.
  var skillSuggestions: [Skill] {
    guard let query = skillQuery?.lowercased() else { return [] }
    if query.isEmpty { return Array(skills.sorted { $0.name < $1.name }.prefix(30)) }
    let matches = skills.filter { $0.name.lowercased().contains(query) || $0.title.lowercased().contains(query) }
    return Array(
      matches.sorted { left, right in
        let l = left.name.lowercased().hasPrefix(query)
        let r = right.name.lowercased().hasPrefix(query)
        return l != r ? l : left.name < right.name
      }.prefix(30))
  }

  func insert(_ skill: Skill) {
    draft = SkillMention.complete(draft, with: skill, provider: skillPrefixProvider)
  }

  /// The "/" button: starts a skill mention at the end of the draft.
  func startSkillMention() {
    guard skillQuery == nil else { return }
    let prefix = SkillMention.prefix(provider: skillPrefixProvider)
    let needsSpace = draft.last.map { !$0.isWhitespace } ?? false
    draft += (needsSpace ? " " : "") + prefix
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
