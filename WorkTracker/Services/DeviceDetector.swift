import Foundation

/// 检测已连接的 iOS 设备（用打包进 App 的 libimobiledevice，自给自足）。
enum DeviceDetector {

    /// 一台设备及其连接方式。
    struct Device: Identifiable, Sendable {
        /// 连接类型：有线 USB 或无线 Wi-Fi（网络）。
        enum ConnectionType: String, Sendable {
            case usb
            case wifi

            var label: String {
                switch self {
                case .usb: return "有线"
                case .wifi: return "无线"
                }
            }

            var icon: String {
                switch self {
                case .usb: return "cable.connector"
                case .wifi: return "wifi"
                }
            }
        }

        let udid: String
        let connection: ConnectionType

        var id: String { "\(connection.rawValue)-\(udid)" }
    }

    /// 返回当前可用的所有设备（USB 有线 + Wi-Fi 网络），并标注连接方式。
    /// - 有线：`idevice_id -l`（仅 USB）
    /// - 无线：`idevice_id -n`（仅网络，需设备已开「Wi-Fi 同步」+ 同网 + 亮屏）
    static func availableDevices(includeBothConnections: Bool = false,
                                 cancellation: DeviceOperationCancellation? = nil) -> [Device] {
        var devices: [Device] = []

        // USB 有线
        if let path = bundledCommand("idevice_id") {
            let usb = runCommand(path: path, arguments: ["-l"], cancellation: cancellation)
            for udid in parseUDIDs(usb) {
                devices.append(Device(udid: udid, connection: .usb))
            }
        }

        // Wi-Fi 网络（去重：若同一设备 USB 和网络都出现，优先保留 USB）
        if let path = bundledCommand("idevice_id") {
            let wifi = runCommand(path: path, arguments: ["-n"], cancellation: cancellation)
            let existingUDIDs = Set(devices.map { $0.udid })
            for udid in parseUDIDs(wifi) where includeBothConnections || !existingUDIDs.contains(udid) {
                devices.append(Device(udid: udid, connection: .wifi))
            }
        }

        return devices
    }

    /// 兼容旧接口：返回所有设备 UDID（不区分连接方式）。
    static func connectedUDIDs() -> [String] {
        availableDevices().map { $0.udid }
    }

    /// 读取某个设备的名称（优先 USB，网络设备需加 -n）。
    static func deviceName(forUDID udid: String, connection: Device.ConnectionType = .usb) -> String? {
        guard let path = bundledCommand("ideviceinfo") else { return nil }
        var args = ["-u", udid, "-k", "DeviceName"]
        if connection == .wifi {
            args.append("-n")
        }
        let name = runCommand(path: path, arguments: args)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    // MARK: - 内部

    /// 把命令输出（每行一个 UDID）解析成干净数组。
    static func parseUDIDs(_ output: String) -> [String] {
        output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: #"^(?:[0-9a-fA-F]{40}|[0-9a-fA-F]{8}-[0-9a-fA-F]{16})$"#, options: .regularExpression) != nil }
    }

    /// 优先找 App 打包进去的二进制（Contents/Resources/idevice/bin/），
    /// 找不到再回退到系统 PATH（开发机）。
    static func bundledCommand(_ name: String) -> String? {
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent("idevice/bin/\(name)")
            if FileManager.default.isExecutableFile(atPath: bundled.path) {
                return bundled.path
            }
        }
        // 回退：系统 PATH
        return findInPATH(name)
    }

    private static func runCommand(path: String, arguments: [String], cancellation: DeviceOperationCancellation? = nil) -> String {
        let result = DeviceCommandRunner.run(path: path, arguments: arguments, timeout: 12, cancellation: cancellation)
        return result.succeeded ? result.output : ""
    }

    private static func findInPATH(_ name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }
}
