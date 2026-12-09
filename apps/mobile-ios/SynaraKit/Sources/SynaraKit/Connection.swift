import Foundation

/// Synara's RPC over one WebSocket: one JSON object per text frame, every stream chunk acked.
/// All state lives on the main actor; the socket's own I/O happens inside URLSession.
@MainActor
public final class Connection {
  public enum Failure: Error, LocalizedError {
    case unauthorized
    case server(String)
    case closed

    public var errorDescription: String? {
      switch self {
      case .unauthorized: "This Mac no longer accepts the pairing code. Pair again."
      case .server(let message): message
      case .closed: "Lost the connection to the Mac."
      }
    }
  }

  private enum Pending {
    case stream(AsyncThrowingStream<JSONValue, any Error>.Continuation)
    case call(CheckedContinuation<JSONValue, any Error>)
  }

  public let pairing: Pairing
  private let session: URLSession
  private var socket: URLSessionWebSocketTask?
  private var pending: [String: Pending] = [:]
  private var nextId = 0
  private var readTask: Task<Void, Never>?
  private var pingTask: Task<Void, Never>?
  public var onClose: ((any Error) -> Void)?

  public init(pairing: Pairing) {
    self.pairing = pairing
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    session = URLSession(configuration: configuration)
  }

  private static let clientBuild = "synara-ios-1"

  private struct Negotiation: Decodable {
    let negotiatedRevision: Int
    let serverInstanceId: String
  }

  public func connect() async throws {
    var negotiate = URLComponents(string: "\(pairing.httpBase)/ws/negotiate")!
    negotiate.queryItems = [
      .init(name: "x-synara-client-build", value: Self.clientBuild),
      .init(name: "x-synara-protocol-epoch", value: "1"),
      .init(name: "x-synara-protocol-min-revision", value: "3"),
      .init(name: "x-synara-protocol-max-revision", value: "3"),
    ]
    let (data, response) = try await session.data(for: authorized(negotiate.url!))
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 401 { throw Failure.unauthorized }
    guard status == 200 else { throw Failure.server("The Mac answered \(status) while connecting.") }
    let negotiation = try JSONDecoder().decode(Negotiation.self, from: data)

    var url = URLComponents(string: "\(pairing.wsBase)/ws")!
    url.queryItems = [
      .init(name: "x-synara-client-build", value: Self.clientBuild),
      .init(name: "x-synara-protocol-epoch", value: "1"),
      .init(name: "x-synara-protocol-revision", value: String(negotiation.negotiatedRevision)),
      .init(name: "x-synara-server-instance", value: negotiation.serverInstanceId),
    ]
    let socket = session.webSocketTask(with: authorized(url.url!))
    // Thread snapshots can be several megabytes; the default limit is 1 MiB.
    socket.maximumMessageSize = 64 * 1024 * 1024
    socket.resume()
    self.socket = socket
    readTask = Task { [weak self] in await self?.readLoop(socket) }
    pingTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(20))
        self?.send(["_tag": "Ping"])
      }
    }
  }

  public func close() {
    fail(with: Failure.closed)
  }

  /// Starts a streaming RPC. Ending iteration (or the consuming task) interrupts it on the server.
  public func stream(_ method: String, payload: JSONValue) -> AsyncThrowingStream<JSONValue, any Error> {
    let id = makeId()
    let (stream, continuation) = AsyncThrowingStream<JSONValue, any Error>.makeStream()
    pending[id] = .stream(continuation)
    continuation.onTermination = { [weak self] termination in
      guard case .cancelled = termination else { return }
      Task { @MainActor in self?.cancel(id) }
    }
    send(request(id: id, method: method, payload: payload))
    return stream
  }

  public func call(_ method: String, payload: JSONValue) async throws -> JSONValue {
    let id = makeId()
    return try await withCheckedThrowingContinuation { continuation in
      pending[id] = .call(continuation)
      send(request(id: id, method: method, payload: payload))
    }
  }

  public func dispatch(_ command: JSONValue) async throws {
    _ = try await call("orchestration.dispatchCommand", payload: command)
  }

  /// GETs a bridged HTTP route (chat images) with the pairing token.
  public func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
    guard var components = URLComponents(string: pairing.httpBase + path) else { throw URLError(.badURL) }
    if !query.isEmpty { components.queryItems = query }
    guard let url = components.url else { throw URLError(.badURL) }
    let (data, response) = try await URLSession.shared.data(for: authorized(url))
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return data
  }

  /// POSTs a body to a bridged HTTP route (photo uploads) and returns the reply, which must be 2xx.
  public func post(_ path: String, query: [URLQueryItem] = [], body: Data, contentType: String) async throws
    -> Data
  {
    guard var components = URLComponents(string: pairing.httpBase + path) else { throw URLError(.badURL) }
    if !query.isEmpty { components.queryItems = query }
    guard let url = components.url else { throw URLError(.badURL) }
    var request = authorized(url)
    request.httpMethod = "POST"
    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
    // A few megabytes over Tailscale can take a while on a weak connection.
    request.timeoutInterval = 120
    let (data, response) = try await URLSession.shared.upload(for: request, from: body)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    // The bridge refuses routes it doesn't forward; an older Mac doesn't forward uploads.
    if status == 404 { throw Failure.server("Synara on your Mac is too old for this. Update it, then try again.") }
    guard (200..<300).contains(status) else {
      let message = (try? JSONDecoder().decode(JSONValue.self, from: data))?["error"]?.string
      throw Failure.server(message ?? "The Mac answered \(status).")
    }
    return data
  }

  // MARK: - Internals

  private func authorized(_ url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    request.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
    return request
  }

  private func makeId() -> String {
    nextId += 1
    return String(nextId)
  }

  private func request(id: String, method: String, payload: JSONValue) -> JSONValue {
    ["_tag": "Request", "id": .string(id), "tag": .string(method), "payload": payload, "headers": []]
  }

  private func cancel(_ id: String) {
    guard pending.removeValue(forKey: id) != nil else { return }
    send(["_tag": "Interrupt", "requestId": .string(id)])
  }

  private func send(_ frame: JSONValue) {
    guard let socket, let data = try? JSONEncoder().encode(frame), let text = String(data: data, encoding: .utf8)
    else { return }
    socket.send(.string(text)) { error in
      guard let error else { return }
      Task { @MainActor [weak self] in self?.fail(with: error) }
    }
  }

  private func readLoop(_ socket: URLSessionWebSocketTask) async {
    while true {
      do {
        let data: Data
        switch try await socket.receive() {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: continue
        }
        handle(try JSONDecoder().decode(JSONValue.self, from: data))
      } catch {
        fail(with: error)
        return
      }
    }
  }

  func handle(_ frame: JSONValue) {
    guard let requestId = frame["requestId"]?.string else { return }
    switch frame["_tag"]?.string {
    case "Chunk":
      send(["_tag": "Ack", "requestId": .string(requestId)])
      guard case .stream(let continuation) = pending[requestId] else { return }
      for value in frame["values"]?.array ?? [] { continuation.yield(value) }
    case "Exit":
      guard let entry = pending.removeValue(forKey: requestId) else { return }
      let exit = frame["exit"] ?? .null
      let failure: (any Error)? =
        exit["_tag"]?.string == "Success" ? nil : Failure.server(Self.describe(exit["cause"]))
      switch entry {
      case .stream(let continuation): continuation.finish(throwing: failure)
      case .call(let continuation):
        if let failure { continuation.resume(throwing: failure) } else {
          continuation.resume(returning: exit["value"] ?? .null)
        }
      }
    default:
      break
    }
  }

  /// Pulls the first readable message out of an Effect `Cause`.
  static func describe(_ cause: JSONValue?) -> String {
    for part in cause?.array ?? [cause ?? .null] {
      if let message = part["error"]?["message"]?.string ?? part["defect"]?["message"]?.string
        ?? part["message"]?.string
      {
        return message
      }
    }
    return "The Mac refused the request."
  }

  private func fail(with error: any Error) {
    guard socket != nil else { return }
    // Socket errors read like "Protocol error"; callers get one plain reason instead.
    let error = (error as? Failure) ?? Failure.closed
    socket?.cancel(with: .normalClosure, reason: nil)
    socket = nil
    readTask?.cancel()
    pingTask?.cancel()
    let entries = pending
    pending = [:]
    for entry in entries.values {
      switch entry {
      case .stream(let continuation): continuation.finish(throwing: error)
      case .call(let continuation): continuation.resume(throwing: error)
      }
    }
    onClose?(error)
  }
}
