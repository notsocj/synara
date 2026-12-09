import Foundation
import Observation
import SynaraKit

/// The app's single source of truth: pairing, connection and the project/thread list.
@Observable
final class AppModel {
  enum Status: Equatable {
    case unpaired
    case connecting
    case connected
    case failed(String)
  }

  private(set) var status: Status
  private(set) var shell = ShellState()
  private(set) var connection: Connection?
  /// Signed-in accounts on the Mac, in the desktop's order.
  private(set) var accounts: [ProviderAccount] = []
  /// Live usage per account, refreshed every minute while connected.
  private(set) var usage: [UsageSnapshot] = []
  private(set) var macSettings: MacSettings?
  private var shellTask: Task<Void, Never>?
  private var pollTask: Task<Void, Never>?
  private var modelCache: [String: [ModelOption]] = [:]

  init() {
    status = PairingStore.load() == nil ? .unpaired : .connecting
  }

  func pair(code: String) throws {
    let pairing = try Pairing(code: code)
    try PairingStore.save(pairing)
    status = .connecting
    Task { await connect() }
  }

  func unpair() {
    disconnect()
    PairingStore.delete()
    shell = ShellState()
    status = .unpaired
  }

  func connect() async {
    guard let pairing = PairingStore.load() else {
      status = .unpaired
      return
    }
    disconnect()
    status = .connecting
    let connection = Connection(pairing: pairing)
    connection.onClose = { [weak self, weak connection] error in
      guard let self, self.connection === connection else { return }
      self.status = .failed(error.localizedDescription)
    }
    do {
      try await connection.connect()
    } catch {
      status = .failed(error.localizedDescription)
      return
    }
    self.connection = connection
    shellTask = Task { await followShell(connection) }
    pollTask = Task { await poll(connection) }
  }

  func disconnect() {
    shellTask?.cancel()
    shellTask = nil
    pollTask?.cancel()
    pollTask = nil
    modelCache = [:]
    connection?.onClose = nil
    connection?.close()
    connection = nil
  }

  private func followShell(_ connection: Connection) async {
    do {
      for try await item in connection.stream("orchestration.subscribeShell", payload: [:]) {
        try shell.apply(item)
        if status != .connected { status = .connected }
      }
    } catch {
      if !Task.isCancelled { status = .failed(error.localizedDescription) }
    }
  }

  // MARK: Accounts, usage and Mac settings

  func account(_ id: String) -> ProviderAccount? { accounts.first { $0.instanceId == id } }

  private func poll(_ connection: Connection) async {
    await loadAccounts(connection)
    await loadSettings(connection)
    while !Task.isCancelled {
      await refreshUsage(connection)
      try? await Task.sleep(for: .seconds(60))
    }
  }

  private func loadAccounts(_ connection: Connection) async {
    guard let config = try? await connection.call("server.getConfig", payload: [:]),
      let all = try? (config["providers"] ?? .null).decode([ProviderAccount].self)
    else { return }
    accounts = all.filter { $0.enabled != false }
  }

  private func loadSettings(_ connection: Connection) async {
    if let value = try? await connection.call("server.getSettings", payload: [:]) {
      macSettings = try? value.decode(MacSettings.self)
    }
  }

  /// `force` asks the Mac to fetch fresh numbers instead of its cached ones.
  func refreshUsage(force: Bool = false) async {
    guard let connection else { return }
    await refreshUsage(connection, force: force)
  }

  private func refreshUsage(_ connection: Connection, force: Bool = false) async {
    let payload: JSONValue = force ? ["forceRefresh": true] : [:]
    guard let value = try? await connection.call("server.listProviderUsage", payload: payload),
      let snapshots = try? value.decode([UsageSnapshot].self)
    else { return }
    usage = snapshots
  }

  /// Usage for accounts that report it, in the accounts' order.
  var readyUsage: [UsageSnapshot] {
    let ready = usage.filter(\.isReady)
    let order = Dictionary(accounts.enumerated().map { ($1.instanceId, $0) }, uniquingKeysWith: { a, _ in a })
    return ready.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
  }

  func models(for selection: ModelSelection) async throws -> [ModelOption] {
    if let cached = modelCache[selection.accountId] { return cached }
    guard let connection else { throw Connection.Failure.closed }
    var payload: [String: JSONValue] = ["provider": .string(selection.provider)]
    if let instanceId = selection.instanceId { payload["instanceId"] = .string(instanceId) }
    let value = try await connection.call("provider.listModels", payload: .object(payload))
    let models = try (value["models"] ?? .null).decode([ModelOption].self)
    modelCache[selection.accountId] = models
    return models
  }

  /// Changes a setting of Synara on the Mac, then reads the settings back.
  func updateMacSettings(_ patch: [String: JSONValue]) async throws {
    guard let connection else { throw Connection.Failure.closed }
    _ = try await connection.call("server.updateSettings", payload: .object(patch))
    await loadSettings(connection)
  }
}

/// The few Mac settings the phone can change.
struct MacSettings: Decodable, Equatable {
  var keepAwakeMode: String
  var autoResumeAfterUsageLimits: Bool
}
