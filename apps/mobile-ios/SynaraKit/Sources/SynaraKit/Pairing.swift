import Foundation

/// How the phone reaches one Mac: its Tailscale address and the pairing token.
/// The Mac shows this as a QR code (`synara-pair`); the phone keeps it in the Keychain.
public struct Pairing: Codable, Hashable, Sendable {
  public var host: String
  public var port: Int
  public var token: String

  public init(host: String, port: Int, token: String) {
    self.host = host
    self.port = port
    self.token = token
  }

  public enum ParseError: Error, Equatable {
    case notPairingCode
    case notTailscaleAddress
  }

  /// Reads the QR payload `{"host": "100.x.y.z", "port": 3774, "token": "…"}`.
  public init(code: String) throws(ParseError) {
    guard let data = code.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
      let pairing = try? JSONDecoder().decode(Pairing.self, from: data),
      (1...65535).contains(pairing.port), pairing.token.count >= 32
    else { throw .notPairingCode }
    // The bridge only listens on Tailscale; refusing other hosts keeps the token off any other network.
    guard Self.isTailscaleIPv4(pairing.host) else { throw .notTailscaleAddress }
    self = pairing
  }

  static func isTailscaleIPv4(_ host: String) -> Bool {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
    return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
  }

  var httpBase: String { "http://\(host):\(port)" }
  var wsBase: String { "ws://\(host):\(port)" }
}
