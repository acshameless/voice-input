import Foundation
import Security

public enum KeychainError: LocalizedError, Equatable, Sendable {
    case encodingFailed
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode secret as UTF-8."
        case .osStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (OSStatus \(status))."
        }
    }
}

public protocol SecretStoring: Sendable {
    func readSecret(account: String) -> Result<String?, KeychainError>
    func saveSecret(_ value: String, account: String) -> Result<Void, KeychainError>
    func deleteSecret(account: String) -> Result<Void, KeychainError>
}

/// Keychain-backed secret storage using kSecAttrAccessibleWhenUnlockedThisDeviceOnly.
public final class KeychainSecretStore: SecretStoring, @unchecked Sendable {
    private let service: String

    public init(service: String = "com.voiceinput.app") {
        self.service = service
    }

    public func readSecret(account: String) -> Result<String?, KeychainError> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return .success(nil)
        }
        guard status == errSecSuccess else {
            return .failure(.osStatus(status))
        }
        guard let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return .failure(.encodingFailed)
        }
        return .success(string)
    }

    public func saveSecret(_ value: String, account: String) -> Result<Void, KeychainError> {
        guard let data = value.data(using: .utf8) else {
            return .failure(.encodingFailed)
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return .success(())
        }

        // Only attempt SecItemAdd when the item does not yet exist; propagate all other errors.
        guard updateStatus == errSecItemNotFound else {
            return .failure(.osStatus(updateStatus))
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return .success(())
        }
        return .failure(.osStatus(addStatus))
    }

    public func deleteSecret(account: String) -> Result<Void, KeychainError> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return .success(())
        }
        return .failure(.osStatus(status))
    }
}
