import Foundation
import Security

/// The OpenAI API key. Read once per launch and cached, never on the main
/// thread's hot path, and stored where reading it can't block on a prompt:
/// the data-protection keychain, or a private file in Brauser's sandbox when
/// that keychain isn't available to this build. `OPENAI_API_KEY` in the
/// environment wins, which is handy when running from Xcode.
enum APIKeyStore {
    private static let service = "com.darasus.brauser.openai"
    private static let account = "api-key"
    private static var cache: String??

    static func load() -> String? {
        if let env = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !env.isEmpty { return env }
        if let cache { return cache }
        // The login keychain item from earlier builds is deliberately not read: its access
        // list changes with every rebuild and reading it blocks on a password prompt.
        let key = readKeychain(dataProtection: true) ?? readFile()
        cache = .some(key)
        return key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        delete()
        let saved = writeKeychain(key) || writeFile(key)
        if saved { cache = .some(key) }
        return saved
    }

    static func delete() {
        SecItemDelete(baseQuery(dataProtection: true) as CFDictionary)
        try? FileManager.default.removeItem(at: fileURL)
        cache = .some(nil)
    }

    // MARK: Keychain

    private static func baseQuery(dataProtection: Bool = true) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    private static func readKeychain(dataProtection: Bool) -> String? {
        var query = baseQuery(dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }

    private static func writeKeychain(_ key: String) -> Bool {
        var attributes = baseQuery(dataProtection: true)
        attributes[kSecValueData as String] = Data(key.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    // MARK: File fallback

    private static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "Brauser/openai-key", directoryHint: .notDirectory)
    }

    private static func readFile() -> String? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private static func writeFile(_ key: String) -> Bool {
        let url = fileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try Data(key.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}
