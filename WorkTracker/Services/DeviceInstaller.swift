import Foundation

enum DeviceInstallTransport: String, CaseIterable, Identifiable {
    case automatic, usb, wifi
    var id: String { rawValue }
    var label: String { self == .automatic ? "自动" : self == .usb ? "USB 有线" : "Wi-Fi 无线" }
    var requiredConnection: DeviceDetector.Device.ConnectionType? { self == .automatic ? nil : self == .usb ? .usb : .wifi }
}

struct DeviceInstallationResult: Sendable {
    let success: Bool
    let cancelled: Bool
    let connection: DeviceDetector.Device.ConnectionType?
    let detail: String
}

/// 通过 USB 或 Wi‑Fi 安装 IPA 到 iOS 设备（用打包进 App 的 ideviceinstaller，自给自足）。
enum DeviceInstaller {
    /// 把签名好的 IPA 安装到指定 UDID 的设备。
    /// - Parameters:
    ///   - ipaURL: 签名后的 .ipa 文件路径
    ///   - udid: 目标设备 UDID
    ///   - onOutput: 每读到一个进度行就回调一次（用于 UI 显示进度）
    /// - Returns: 安装是否成功
    @discardableResult
    static func installIPA(
        _ ipaURL: URL,
        toUDID udid: String,
        connection: DeviceDetector.Device.ConnectionType = .usb,
        onOutput: @escaping (String) -> Void
    ) -> Bool {
        installIPAResult(ipaURL, toUDID: udid, transport: connection == .wifi ? .wifi : .usb,
                         cancellation: DeviceOperationCancellation(), onOutput: onOutput).success
    }

    static func resolveConnection(udid: String, transport: DeviceInstallTransport,
                                  devices: [DeviceDetector.Device]) -> DeviceDetector.Device.ConnectionType? {
        let connections = devices.filter { $0.udid == udid }.map(\.connection)
        if let required = transport.requiredConnection { return connections.contains(required) ? required : nil }
        return connections.contains(.usb) ? .usb : connections.contains(.wifi) ? .wifi : nil
    }

    static func installIPAResult(_ ipaURL: URL, toUDID udid: String, transport: DeviceInstallTransport,
                                 cancellation: DeviceOperationCancellation,
                                 onOutput: @escaping (String) -> Void) -> DeviceInstallationResult {
        func failed(_ detail: String, connection: DeviceDetector.Device.ConnectionType? = nil) -> DeviceInstallationResult {
            onOutput(detail)
            return DeviceInstallationResult(success: false, cancelled: cancellation.isCancelled, connection: connection, detail: detail)
        }
        guard FileManager.default.fileExists(atPath: ipaURL.path) else { return failed("签名后的 IPA 文件不存在，请重新签名或选择文件。") }
        guard let path = DeviceDetector.bundledCommand("ideviceinstaller") else { return failed("未找到 ideviceinstaller，请使用完整打包的客户端。") }
        let target = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        onOutput("正在重新检测设备连接（\(transport.label)）…")
        let devices = DeviceDetector.availableDevices(includeBothConnections: true, cancellation: cancellation)
        guard !cancellation.isCancelled else { return failed("安装已取消。") }
        guard let connection = resolveConnection(udid: target, transport: transport, devices: devices) else {
            let hint = transport == .usb ? "请插入 USB 并信任 Mac。" : "请解锁手机，确认同一局域网，并在 Finder 开启“在 Wi-Fi 上显示此 iPhone”。"
            return failed("目标设备当前没有可用的\(transport.label)连接。\(hint)")
        }
        let channel = connection == .wifi ? "Wi-Fi" : "USB"
        onOutput("本次实际使用 \(channel)，目标 \(target.prefix(8))…")
        if connection == .wifi {
            guard let info = DeviceDetector.bundledCommand("ideviceinfo") else { return failed("缺少无线连接检查组件。", connection: connection) }
            onOutput("正在检查无线信任会话…")
            let probe = DeviceCommandRunner.run(path: info, arguments: ["-u", target, "-n", "-k", "ProductType"],
                timeout: 15, cancellation: cancellation)
            guard probe.succeeded, !probe.output.isEmpty else {
                return failed(probe.cancelled ? "安装已取消。" : "无线设备可发现，但无法建立信任会话。\(probe.timedOut ? "连接检查超时。" : probe.output) 请先用 USB 信任一次，并检查 Wi-Fi 同步与网络隔离。", connection: connection)
            }
        }
        onOutput("正在通过 \(channel) 传输 IPA 并安装。较大文件无线传输可能需要几分钟。")
        let result = DeviceCommandRunner.run(path: path, arguments: installationArguments(ipaURL: ipaURL, udid: target, connection: connection),
            timeout: nil, cancellation: cancellation, onOutput: onOutput, onWaiting: { elapsed in
                onOutput("\(channel) 安装仍在运行（\(elapsed) 秒），正在等待传输或 iOS 安装反馈；可点击“停止安装”。")
            })
        if result.cancelled { return failed("安装已停止。设备端可能已完成部分处理，请检查手机后再重试。", connection: connection) }
        let errorLine = result.lines.last { $0.localizedCaseInsensitiveContains("ERROR:") || $0.localizedCaseInsensitiveContains("failed") }
        guard result.succeeded, errorLine == nil else {
            return failed(errorLine ?? result.lines.last ?? "安装工具退出码 \(result.exitCode)。", connection: connection)
        }
        guard hasCompletionConfirmation(result.lines) else {
            return failed("安装工具已结束，但未收到 iOS 的 Complete 确认，不能判定成功。请查看手机与安装日志。", connection: connection)
        }
        return DeviceInstallationResult(success: true, cancelled: false, connection: connection, detail: "\(channel) 安装完成。")
    }

    static func hasCompletionConfirmation(_ lines: [String]) -> Bool {
        lines.contains { $0.contains("Install: Complete") || $0.contains("Upgrade: Complete") }
    }

    static func installationArguments(
        ipaURL: URL,
        udid: String,
        connection: DeviceDetector.Device.ConnectionType
    ) -> [String] {
        var arguments = ["-u", udid]
        if connection == .wifi {
            // libimobiledevice 不会仅凭 UDID 自动切换到网络 transport；缺少 -n 时
            // 会继续查找 USB 设备，表现为“无线设备能检测到，但安装没有反应/找不到设备”。
            arguments.append("-n")
        }
        arguments.append(contentsOf: ["install", ipaURL.path])
        return arguments
    }

}
