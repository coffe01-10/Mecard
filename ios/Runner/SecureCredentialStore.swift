import Foundation
import Security

/// 基于 iOS 系统钥匙串（Keychain）加密持久化存储敏感凭据（如 WebDAV 密码）。
/// 仅限本机访问，不随未加密备份迁移。
enum SecureCredentialStore {
  private static let serviceName = "dev.mecard.mecard"

  static func write(key: String, value: String) throws {
    guard let data = value.data(using: .utf8) else {
      throw NSError(
        domain: "MecardSecureStorage",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "凭据 UTF-8 编码失败"]
      )
    }

    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
    ]

    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]

    let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess {
      return
    }
    if updateStatus == errSecItemNotFound {
      var addQuery = query
      addQuery[kSecValueData as String] = data
      addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
      guard addStatus == errSecSuccess else {
        throw keychainError(addStatus, operation: "写入钥匙串失败")
      }
      return
    }
    throw keychainError(updateStatus, operation: "更新钥匙串失败")
  }

  static func read(key: String) throws -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else {
      throw keychainError(status, operation: "读取钥匙串失败")
    }
    guard let data = item as? Data else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  static func delete(key: String) throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
    ]
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw keychainError(status, operation: "删除钥匙串项失败")
    }
  }

  private static func keychainError(_ status: OSStatus, operation: String) -> NSError {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus=\(status)"
    return NSError(
      domain: "MecardSecureStorage",
      code: Int(status),
      userInfo: [NSLocalizedDescriptionKey: "\(operation)：\(message)"]
    )
  }
}
