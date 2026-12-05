import Foundation
import CryptoKit

/// 本机设备标识。
///
/// 授权系统移除后这里只保留一个用于支持与诊断的稳定标识：值写入 `persistentSerialNumber`，
/// 与旧版本完全一致，升级后既不改变已有设备的标识，也不再参与任何激活或联网校验。
enum DeviceIdentity {
    private static let persistenceKey = "persistentSerialNumber"
    private static let legacyKey = "serialNumber"
    private static let saltKey = "com.worktracker.serialSalt"
    private static var cached: String?

    static func serialNumber() -> String {
        if let saved = UserDefaults.standard.string(forKey: persistenceKey), !saved.isEmpty {
            cached = saved
            return saved
        }
        if let cached { return cached }

        let serial = hardwareBasedSerial()
        UserDefaults.standard.set(serial, forKey: persistenceKey)
        cached = serial
        return serial
    }

    /// 主机名 / CPU / 内存 / 系统版本 / BundleID + 本机随机盐 → SHA256 前 8 字节。
    private static func hardwareBasedSerial() -> String {
        let hostName = ProcessInfo.processInfo.hostName
        let cpuCount = ProcessInfo.processInfo.processorCount
        let memorySize = ProcessInfo.processInfo.physicalMemory
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let bundleId = Bundle.main.bundleIdentifier ?? "unknown"

        var salt = UserDefaults.standard.string(forKey: saltKey)
        if salt == nil || salt?.isEmpty == true {
            salt = UUID().uuidString
            UserDefaults.standard.set(salt, forKey: saltKey)
        }

        let raw = "\(hostName)|\(cpuCount)|\(memorySize)|\(osVersion)|\(bundleId)|\(salt ?? "")"
        let digest = SHA256.hash(data: Data(raw.utf8))
        let prefix = digest.map { String(format: "%02x", $0) }.joined().prefix(16)
        return "MAC-\(String(prefix).uppercased())"
    }
}
