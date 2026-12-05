import Foundation
import AltSign

/// 本机证书缓存：把「带私钥的开发证书（P12）」持久化到本地，避免重复 addCertificate 消耗免费证书配额。
///
/// 背景：免费 Apple ID 的开发证书上限是 2 个，且证书私钥只在 addCertificate 生成时返回一次，
/// Apple 服务器不保存私钥（fetchCertificates 只能拿到公钥）。所以要「复用证书」只能在**本机缓存私钥**：
///   - 首次签名：addCertificate 新建证书，把返回的 ALTCertificate 序列化成 P12 存到本地
///   - 后续签名（同一账号 + 团队）：直接读本地 P12 反序列化成 ALTCertificate，不再新建
///
/// 缓存 key = teamID + appleID（证书是「账号 + 团队」维度，同一账号同一团队复用同一张）。
final class CertificateCache {

    // MARK: - 单例

    static let shared = CertificateCache()

    private init() { migrateLegacyCertificates() }

    private let encryptedPrefix = "p12-cache:"
    private func encryptedAccount(teamID: String, appleID: String) -> String {
        encryptedPrefix + sanitize("\(teamID)_\(appleID)")
    }
    private func migrateLegacyCertificates() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheRootDirectory, includingPropertiesForKeys: nil) else { return }
        for file in files {
            let url = file.hasDirectoryPath ? file.appendingPathComponent("certificate.p12") : file
            guard url.pathExtension == "p12", let data = try? Data(contentsOf: url),
                  (try? ALTCertificate(p12Data: data, password: nil)) != nil else { continue }
            let name = file.hasDirectoryPath ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
            do {
                // If both old formats exist, do not replace the already migrated certificate.
                if CredentialVault.load(encryptedPrefix + name) == nil {
                    try CredentialVault.save(data.base64EncodedString(), account: encryptedPrefix + name)
                }
                try FileManager.default.removeItem(at: url)
            } catch { continue } // Keep the only copy if encrypted migration failed.
        }
    }

    // MARK: - 缓存目录

    /// 缓存根目录：~/Library/Application Support/WorkTracker/Certificates/
    private var cacheRootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WorkTracker/Certificates", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 每个账号一个独立子文件夹：Certificates/{teamID}_{appleID}/
    /// 这样不同 Apple 账号的证书互不干扰，也方便手动查看/删除某个账号的缓存。
    private func accountDirectory(teamID: String, appleID: String) -> URL {
        let raw = "\(teamID)_\(appleID)"
        let safe = sanitize(raw)
        let dir = cacheRootDirectory.appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 证书文件路径：Certificates/{teamID}_{appleID}/certificate.p12
    private func cacheFileURL(teamID: String, appleID: String) -> URL {
        accountDirectory(teamID: teamID, appleID: appleID)
            .appendingPathComponent("certificate.p12")
    }

    /// 去掉路径非法字符（/ : 等），并防止目录名穿越。
    private func sanitize(_ raw: String) -> String {
        var safe = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        // 防穿越：去掉 .. 和首尾空白
        safe = safe.replacingOccurrences(of: "..", with: "_")
        safe = safe.trimmingCharacters(in: .whitespacesAndNewlines)
        return safe.isEmpty ? "unknown" : safe
    }

    // MARK: - 读写

    /// 读取缓存的证书（P12 反序列化）。没有缓存或解析失败返回 nil。
    ///
    /// 向后兼容：优先读新格式（Certificates/{teamID}_{appleID}/certificate.p12），
    /// 若不存在，回退读旧格式（Certificates/{teamID}_{appleID}.p12 平铺文件），
    /// 命中旧格式时自动迁移到新格式（下次就走新格式，旧文件保留无害）。
    func loadCertificate(teamID: String, appleID: String) -> ALTCertificate? {
        if let value = CredentialVault.load(encryptedAccount(teamID: teamID, appleID: appleID)),
           let data = Data(base64Encoded: value), let certificate = try? ALTCertificate(p12Data: data, password: nil) { return certificate }
        let newURL = cacheFileURL(teamID: teamID, appleID: appleID)
        if let cert = loadP12(from: newURL) {
            saveCertificate(cert, teamID: teamID, appleID: appleID)
            return cert
        }

        // 回退旧格式
        let legacyURL = legacyCacheFileURL(teamID: teamID, appleID: appleID)
        if let cert = loadP12(from: legacyURL) {
            // 迁移到新格式
            saveCertificate(cert, teamID: teamID, appleID: appleID)
            return cert
        }
        return nil
    }

    /// 旧格式（平铺文件）路径：Certificates/{teamID}_{appleID}.p12
    private func legacyCacheFileURL(teamID: String, appleID: String) -> URL {
        let raw = "\(teamID)_\(appleID)"
        let safe = sanitize(raw)
        return cacheRootDirectory.appendingPathComponent("\(safe).p12")
    }

    /// 从指定路径读 P12 反序列化。
    private func loadP12(from url: URL) -> ALTCertificate? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        // P12 不带密码
        return try? ALTCertificate(p12Data: data, password: nil)
    }

    /// 保存证书到缓存（序列化成 P12）。写入新格式子文件夹。
    func saveCertificate(_ certificate: ALTCertificate, teamID: String, appleID: String) {
        guard let p12Data = try? certificate.unencryptedP12Data() else { return }
        do {
            try CredentialVault.save(p12Data.base64EncodedString(), account: encryptedAccount(teamID: teamID, appleID: appleID))
            try? FileManager.default.removeItem(at: cacheFileURL(teamID: teamID, appleID: appleID))
            try? FileManager.default.removeItem(at: legacyCacheFileURL(teamID: teamID, appleID: appleID))
        } catch { NSLog("[CertificateCache] 加密保存失败，保留已有证书") }
    }

    /// 删除某个账号的整个缓存（新格式子文件夹 + 旧格式平铺文件都删）。
    func removeCertificate(teamID: String, appleID: String) {
        try? CredentialVault.save(nil, account: encryptedAccount(teamID: teamID, appleID: appleID))
        try? FileManager.default.removeItem(at: accountDirectory(teamID: teamID, appleID: appleID))
        try? FileManager.default.removeItem(at: legacyCacheFileURL(teamID: teamID, appleID: appleID))
    }

    /// 列出所有已缓存的账号目录名（调试/管理用）。
    func listCachedAccounts() -> [String] {
        CredentialVault.accounts(prefix: encryptedPrefix).map { String($0.dropFirst(encryptedPrefix.count)) }
    }
}
