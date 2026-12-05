import Foundation
import Security
import CryptoKit
import Darwin

/// 本机加密凭据容器（AES-256-GCM + HKDF）。
/// 原名 WorkTracker 中转模块的 CredentialVault，中转功能移除后独立保留：
/// 品牌方登录凭据、IPA 签名历史与证书都存放在这里。
struct CredentialVaultError: LocalizedError {
    let message: String
    var status: Int = 0
    var errorDescription: String? { message }
}

enum CredentialVault {
    private static let lock = NSRecursiveLock()
    // Tests redirect to a temporary directory and disable Keychain migration entirely.
    static var storageDirectoryOverrideForTesting: URL?
    private static var lockDepth = 0
    private static var lockFD: Int32 = -1
    private struct Envelope: Codable { let version: Int; let salt: Data; let sealed: Data }
    static var storageDirectory: URL {
        if let override = storageDirectoryOverrideForTesting { return override }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("WorkTracker/Support", isDirectory: true)
    }
    private static func acquire() throws {
        lock.lock()
        if lockDepth == 0 {
            do {
                try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                lockFD = Darwin.open(storageDirectory.appendingPathComponent("vault.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, mode_t(0o600))
                guard lockFD >= 0, flock(lockFD, LOCK_EX) == 0 else { throw CredentialVaultError(message: "无法锁定本机加密存储", status: 0) }
            } catch {
                if lockFD >= 0 { Darwin.close(lockFD); lockFD = -1 }
                lock.unlock()
                throw error
            }
        }
        lockDepth += 1
    }
    private static func release() {
        lockDepth -= 1
        if lockDepth == 0 { flock(lockFD, LOCK_UN); Darwin.close(lockFD); lockFD = -1 }
        lock.unlock()
    }
    private static var vaultURL: URL { storageDirectory.appendingPathComponent("credentials.aes256") }
    private static func material() throws -> Data {
        let fm = FileManager.default
        try fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storageDirectory.path)
        let url = storageDirectory.appendingPathComponent("auto-unlock.material")
        if fm.fileExists(atPath: url.path) {
            let bytes = try Data(contentsOf: url)
            guard bytes.count == 32 else { throw CredentialVaultError(message: "本机解锁材料损坏，请恢复 Support 备份", status: 0) }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return bytes
        }
        // Never generate a replacement key over an existing vault: that would lose its contents.
        guard !fm.fileExists(atPath: vaultURL.path) else { throw CredentialVaultError(message: "缺少本机解锁材料，请恢复 Support 备份", status: 0) }
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw CredentialVaultError(message: "无法生成加密材料", status: 0) }
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return bytes
    }
    private static func key(_ material: Data, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: salt,
                              info: Data("WorkTracker.Support.AES256.v1".utf8), outputByteCount: 32)
    }
    private static func readVault() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: vaultURL.path) else { return [:] }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: vaultURL))
        guard envelope.version == 1, envelope.salt.count == 32 else { throw CredentialVaultError(message: "加密凭据格式无效", status: 0) }
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key(try material(), salt: envelope.salt), authenticating: Data("WorkTracker.Support.v1".utf8))
        return try JSONDecoder().decode([String: String].self, from: data)
    }
    private static func writeVault(_ values: [String: String]) throws {
        let local = try material()
        // 每次写入重新加密整个容器。盐固定在文件里，因此换盐不会影响已存的旧容器解封。
        // 自动解锁材料只保护静态文件，不构成反调试保护。
        let context = "WorkTracker.Support.context.v1"
        let salt = Data(SHA256.hash(data: Data(context.utf8)))
        let sealed = try AES.GCM.seal(JSONEncoder().encode(values), using: key(local, salt: salt), authenticating: Data("WorkTracker.Support.v1".utf8))
        let envelope = Envelope(version: 1, salt: salt, sealed: sealed.combined!)
        try JSONEncoder().encode(envelope).write(to: vaultURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }
    static func load(_ account: String) -> String? {
        guard (try? acquire()) != nil else { return nil }; defer { release() }
        // Fail closed on corruption; never replace an unreadable encrypted vault.
        guard let values = try? readVault() else { return nil }
        if let value = values[account] { return value }
        guard storageDirectoryOverrideForTesting == nil else { return nil }
        // Read-only migration from earlier builds. No new Keychain entries are written.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.mycoach.mobile-relay", kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        guard let value = String(data: data, encoding: .utf8) else { return nil }
        do { try save(value, account: account); return value } catch { return nil }
    }
    static func save(_ value: String?, account: String) throws {
        try acquire(); defer { release() }
        var values = try readVault()
        values[account] = value
        try writeVault(values)
        guard storageDirectoryOverrideForTesting == nil else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.mycoach.mobile-relay", kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary) // Only after the encrypted save succeeded.
    }
    static func accounts(prefix: String) -> [String] {
        guard (try? acquire()) != nil else { return [] }; defer { release() }
        return ((try? readVault()) ?? [:]).keys.filter { $0.hasPrefix(prefix) }.sorted()
    }
}
