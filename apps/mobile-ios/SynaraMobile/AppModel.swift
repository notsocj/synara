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
  private var shellTask: Task<Void, Never>?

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
  }

  func disconnect() {
    shellTask?.cancel()
    shellTask = nil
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
}
