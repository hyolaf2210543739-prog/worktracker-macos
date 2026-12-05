import Foundation

/// Apple ID 历史和密码一起进入 Support AES-256-GCM vault，不写入钥匙串。
/// XOR 仅用于读取旧版本；整个历史列表成功加密后才删除旧文件。
final class CredentialStore {

    static let shared = CredentialStore()

    /// 固定混淆密钥（仅用于简单打散，非安全密钥）。
    private let xorKey: [UInt8] = Array("WorkTracker.Credential.Obfuscation.2026".utf8)

    /// 单个账号记录。
    struct Entry: Codable, Identifiable {
        let appleID: String
        /// Base64 编码的混淆后密码字节。
        let obfuscated: String
        /// 最近使用时间（用于排序）。
        var lastUsed: Date

        var id: String { appleID }
    }

    private var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("WorkTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("credentials.json")
    }

    private init() {}

    // MARK: - 读写

    /// 读取全部已保存的账号（按最近使用倒序）。
    func allEntries() -> [Entry] {
        if let encoded = CredentialVault.load("ipa-signing-history"),
           let data = Data(base64Encoded: encoded),
           let entries = try? JSONDecoder().decode([Entry].self, from: data) {
            return entries.sorted { $0.lastUsed > $1.lastUsed }
        }
        guard let data = try? Data(contentsOf: storeURL),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        let migrated = entries.compactMap { entry -> Entry? in
            guard let password = deobfuscate(entry.obfuscated) else { return nil }
            return Entry(appleID: entry.appleID, obfuscated: Data(password.utf8).base64EncodedString(), lastUsed: entry.lastUsed)
        }
        guard migrated.count == entries.count else { return [] }
        if persist(migrated) { try? FileManager.default.removeItem(at: storeURL) }
        return migrated.sorted { $0.lastUsed > $1.lastUsed }
    }

    /// 保存（或更新）一个账号的密码。
    func savePassword(_ password: String, for appleID: String) {
        var entries = allEntries()
        let obfuscated = Data(password.utf8).base64EncodedString()
        if let idx = entries.firstIndex(where: { $0.appleID == appleID }) {
            entries[idx] = Entry(appleID: appleID, obfuscated: obfuscated, lastUsed: Date())
        } else {
            entries.append(Entry(appleID: appleID, obfuscated: obfuscated, lastUsed: Date()))
        }
        persist(entries)
    }

    /// 读取某账号的密码（解密）。没有或解析失败返回 nil。
    func password(for appleID: String) -> String? {
        guard let entry = allEntries().first(where: { $0.appleID == appleID }) else { return nil }
        guard let bytes = Data(base64Encoded: entry.obfuscated) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    /// 删除某账号的密码。
    func removePassword(for appleID: String) {
        var entries = allEntries()
        entries.removeAll { $0.appleID == appleID }
        persist(entries)
    }

    /// 历史账号列表（不含密码），按最近使用倒序。供「账号下拉 + 历史」用。
    func recentAppleIDs(limit: Int = 10) -> [String] {
        allEntries().prefix(limit).map { $0.appleID }
    }

    // MARK: - 内部

    @discardableResult private func persist(_ entries: [Entry]) -> Bool {
        do {
            let data = try JSONEncoder().encode(entries)
            try CredentialVault.save(data.base64EncodedString(), account: "ipa-signing-history")
            return true
        } catch { return false }
    }

    /// XOR 混淆：每个字节与密钥循环异或，结果 Base64 编码。
    private func obfuscate(_ plain: String) -> String {
        let bytes = Array(plain.utf8)
        let obf = bytes.enumerated().map { (i, b) in b ^ xorKey[i % xorKey.count] }
        return Data(obf).base64EncodedString()
    }

    /// 解混淆：Base64 解码后再次 XOR。
    private func deobfuscate(_ base64: String) -> String? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        let bytes = Array(data)
        let plain = bytes.enumerated().map { (i, b) in b ^ xorKey[i % xorKey.count] }
        return String(bytes: plain, encoding: .utf8)
    }
}
