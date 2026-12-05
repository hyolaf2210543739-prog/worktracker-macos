import Foundation
import CryptoKit

/// 一条 IPA 签名历史记录。
struct SignHistoryRecord: Codable, Identifiable {
    let id: UUID
    /// IPA 源文件路径（用于快速匹配，实际判定靠 hash）
    let sourcePath: String
    /// IPA 源文件名
    let sourceFileName: String
    /// IPA 源文件大小（字节）
    let sourceFileSize: Int64
    /// IPA 源文件 SHA256（判断「是不是同一个 IPA」的权威依据）
    let sourceHash: String
    /// 目标设备 UDID
    let deviceUDID: String
    /// 使用的 Apple ID
    let appleID: String
    /// 签名时间
    let signedAt: Date
    /// 签名后的 IPA 输出路径
    let outputPath: String
    /// 签名时用的 Bundle ID（可能被改过）
    let bundleID: String?
    /// 签名后的软件名（去掉 .ipa 后缀的源文件名，供历史列表友好展示）
    let softwareName: String?
    let validUntil: Date?
    let checkedAppGroups: Bool?

    private var expiresAt: Date {
        let reuseLimit = signedAt.addingTimeInterval(7 * 24 * 60 * 60)
        return min(reuseLimit, validUntil ?? reuseLimit)
    }

    var isWithin7Days: Bool { Date() <= expiresAt }
    var remaining: TimeInterval { expiresAt.timeIntervalSinceNow }

}

/// IPA 签名历史记录存储（本地，按 App 沙盒/Application Support 目录）。
///
/// 用途：同一个 IPA（同源 hash）+ 同一台设备，7 天内签过名就复用上次签好的产物，
/// 避免重复走 Apple ID 认证 + 证书 + 描述文件流程。
final class SignHistoryStore {

    static let shared = SignHistoryStore()

    private let fileManager = FileManager.default

    /// 记录文件路径：~/Library/Application Support/WorkTracker/sign_history.json
    private var storeURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WorkTracker", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sign_history.json")
    }

    /// 读取全部历史记录（按签名时间倒序）。
    func allRecords() -> [SignHistoryRecord] {
        guard let data = try? Data(contentsOf: storeURL),
              let records = try? JSONDecoder().decode([SignHistoryRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.signedAt > $1.signedAt }
    }

    /// 保存一条记录（追加）。
    func save(_ record: SignHistoryRecord) {
        var records = allRecords()
        // 去重：同源 hash + 同设备，覆盖旧记录
        records.removeAll { $0.sourceHash == record.sourceHash && $0.deviceUDID == record.deviceUDID }
        records.append(record)
        records.sort { $0.signedAt > $1.signedAt }
        persist(records)
    }

    /// 查询：这个 IPA（同源 hash）+ 设备，在 7 天内是否签过名。
    /// - Returns: 命中的记录（含输出路径），nil 表示需要重新签名。
    func findValidRecord(ipaURL: URL, deviceUDID: String) -> SignHistoryRecord? {
        // 先算 hash，才能精确匹配（文件名/大小相同但内容不同不算）
        guard let hash = Self.hash(of: ipaURL) else { return nil }
        return allRecords().first { record in
            record.sourceHash == hash
                && record.deviceUDID == deviceUDID
                && record.checkedAppGroups == true
                && record.isWithin7Days
                && fileManager.fileExists(atPath: record.outputPath)
        }
    }

    /// 删除某条记录（可选：供「清除历史」用）。
    func delete(_ record: SignHistoryRecord) {
        var records = allRecords()
        records.removeAll { $0.id == record.id }
        persist(records)
    }

    /// 查询某个账号签过的所有软件历史（按签名时间倒序）。
    /// - Parameter appleID: 账号；为空表示查全部。
    func records(forAppleID appleID: String? = nil) -> [SignHistoryRecord] {
        let all = allRecords()
        guard let appleID, !appleID.isEmpty else { return all }
        return all.filter { $0.appleID == appleID }
    }

    /// 某账号最近签过的软件（去重后的软件名 + bundle id，供「最近 10 个」展示）。
    /// 同一软件名只保留最新一条。
    func recentSoftware(forAppleID appleID: String, limit: Int = 10) -> [SignHistoryRecord] {
        var seen = Set<String>()
        var result: [SignHistoryRecord] = []
        for record in records(forAppleID: appleID) {
            let key = (record.softwareName ?? record.sourceFileName) + "|" + (record.bundleID ?? "")
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(record)
            if result.count >= limit { break }
        }
        return result
    }

    /// 构造一条签名历史记录（签名成功后调用）。hash 失败返回 nil（不记录）。
    func makeRecord(ipaURL: URL,
                    outputURL: URL,
                    appleID: String,
                    deviceUDID: String?,
                    bundleID: String?,
                    validUntil: Date? = nil) -> SignHistoryRecord? {
        guard let hash = Self.hash(of: ipaURL) else { return nil }
        let attrs = try? fileManager.attributesOfItem(atPath: ipaURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return SignHistoryRecord(
            id: UUID(),
            sourcePath: ipaURL.path,
            sourceFileName: ipaURL.lastPathComponent,
            sourceFileSize: size,
            sourceHash: hash,
            deviceUDID: deviceUDID ?? "",
            appleID: appleID,
            signedAt: Date(),
            outputPath: outputURL.path,
            bundleID: bundleID,
            softwareName: Self.displayName(from: ipaURL.lastPathComponent),
            validUntil: validUntil,
            checkedAppGroups: true
        )
    }

    /// 从源文件名提取「软件名」（去掉 .ipa 后缀，尽量友好）。
    private static func displayName(from fileName: String) -> String {
        var name = fileName
        if name.lowercased().hasSuffix(".ipa") {
            name = String(name.dropLast(4))
        }
        return name.isEmpty ? fileName : name
    }

    // MARK: - 内部

    private func persist(_ records: [SignHistoryRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    /// 计算文件的 SHA256（大文件也安全，分块读）。
    static func hash(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let data = handle.readData(ofLength: 1024 * 1024) // 1MB 分块
            if data.isEmpty { return false }
            hasher.update(data: data)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
