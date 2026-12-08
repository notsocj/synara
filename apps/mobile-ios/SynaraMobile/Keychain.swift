import Foundation
import Security
import SynaraKit

/// The pairing lives only in the Keychain, on this device, never in backups or iCloud.
enum PairingStore {
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "com.cjsacdalan.synara-mobile",
    kSecAttrAccount as String: "pairing",
  ]

  static func load() -> Pairing? {
    var item: CFTypeRef?
    var lookup = query
    lookup[kSecReturnData as String] = true
    guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
      return nil
    }
    return try? JSONDecoder().decode(Pairing.self, from: data)
  }

  static func save(_ pairing: Pairing) throws {
    delete()
    var item = query
    item[kSecValueData as String] = try JSONEncoder().encode(pairing)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }

  static func delete() {
    SecItemDelete(query as CFDictionary)
  }
}
