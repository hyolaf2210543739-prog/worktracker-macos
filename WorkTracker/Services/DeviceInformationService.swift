import Foundation

enum DeviceInformationError: LocalizedError {
    case toolUnavailable
    case deviceUnavailable

    var errorDescription: String? {
        switch self {
        case .toolUnavailable:
            return "设备读取组件缺失，请使用完整安装的客户端。"
        case .deviceUnavailable:
            return "无法读取设备信息。请解锁 iPhone、保持连接，并在手机上选择“信任这台电脑”。"
        }
    }
}

struct DeviceInformationField: Identifiable, Sendable {
    let key: String
    let title: String
    let value: String
    let sensitive: Bool
    var id: String { key }

    /// 对容易误解的字段给出解释，不将规则解释伪装成设备的实测结果。
    var explanation: String? {
        switch key {
        case "ProductType", "HardwareModel":
            return "设备内部型号标识，不是屏幕或主板供应商。"
        case "ModelNumber":
            return "销售型号用于区分销售配置，不能单独证明组装工厂。"
        case "RegionInfo":
            return "销售地区不是整机或零件的生产地。"
        case "SerialNumber", "UniqueDeviceID":
            return "设备标识符；本页不据此猜测生产日期或零件真伪。"
        case "TotalDiskCapacity", "TotalDataCapacity", "AmountDataAvailable":
            return "设备返回的容量值；系统与格式化开销会影响可用空间。"
        case "BatteryCurrentCapacity":
            return "这是当前电量，不是电池健康度。"
        case "CycleCount", "BatteryCycleCount":
            return "设备报告的循环次数，不能单独证明电池是否原装。"
        case "BatteryManufacturer":
            return "仅表示设备电池域返回的厂商名称，未与出厂档案比对。"
        case "BatteryManufactureDate":
            return "设备返回的日期；未验证与整机出厂记录是否一致。"
        default:
            return nil
        }
    }
}

struct DeviceInformationSection: Identifiable, Sendable {
    let title: String
    let icon: String
    let fields: [DeviceInformationField]
    var id: String { title }
}

struct DeviceInstalledApp: Identifiable, Sendable {
    let name: String
    let bundleID: String
    let version: String?
    var id: String { bundleID }
}

struct DeviceInformationSnapshot: Sendable {
    let device: DeviceDetector.Device
    let name: String
    let productType: String
    let systemVersion: String
    let sections: [DeviceInformationSection]
    /// nil 表示查询失败；空数组表示确实没有返回用户 App。
    let userApps: [DeviceInstalledApp]?
    let notes: [String]
}

/// 只读设备查询。配对信息由 macOS/libimobiledevice 管理，不读取用户文件，也不上传服务器。
enum DeviceInformationService {
    static func read(device: DeviceDetector.Device) throws -> DeviceInformationSnapshot {
        guard let infoTool = DeviceDetector.bundledCommand("ideviceinfo") else {
            throw DeviceInformationError.toolUnavailable
        }
        let target = ["-u", device.udid] + (device.connection == .wifi ? ["-n"] : [])
        guard let root = queryPlist(infoTool, arguments: target + ["-x"]) as? [String: Any],
              !root.isEmpty else {
            throw DeviceInformationError.deviceUnavailable
        }

        let disk = queryPlist(infoTool, arguments: target + ["-q", "com.apple.disk_usage", "-x"]) as? [String: Any] ?? [:]
        let battery = queryPlist(infoTool, arguments: target + ["-q", "com.apple.mobile.battery", "-x"]) as? [String: Any] ?? [:]

        var notes: [String] = []
        if disk.isEmpty { notes.append("容量详情未由这台设备提供。") }
        if battery.isEmpty { notes.append("电池详情未由这台设备提供；循环次数等字段可能因机型或系统版本不可读取。") }

        var userApps: [DeviceInstalledApp]?
        if let installer = DeviceDetector.bundledCommand("ideviceinstaller"),
           let plist = queryPlist(installer, arguments: target + [
            "--user", "--xml",
            "-a", "CFBundleIdentifier",
            "-a", "CFBundleDisplayName",
            "-a", "CFBundleShortVersionString",
            "list"
           ]) {
            userApps = parseApps(plist)
        }
        if userApps == nil { notes.append("用户 App 清单暂时无法读取。") }

        return makeSnapshot(device: device, root: root, disk: disk, battery: battery,
                            userApps: userApps, notes: notes)
    }

    /// 独立映射层便于用脱敏样本做测试；只展示明确识别的标量字段，不暴露配对密钥等原始数据。
    static func makeSnapshot(device: DeviceDetector.Device, root: [String: Any],
                             disk: [String: Any], battery: [String: Any],
                             userApps: [DeviceInstalledApp]? = nil, notes: [String] = []) -> DeviceInformationSnapshot {
        func fields(_ definitions: [(String, String, Bool)], from source: [String: Any],
                    fallback: [String: Any] = [:], byteKeys: Set<String> = [], percentKeys: Set<String> = []) -> [DeviceInformationField] {
            definitions.compactMap { key, title, sensitive in
                guard let raw = source[key] ?? fallback[key],
                      let value = displayValue(raw, key: key, byteKeys: byteKeys, percentKeys: percentKeys) else { return nil }
                return DeviceInformationField(key: key, title: title, value: value, sensitive: sensitive)
            }
        }

        let identity = fields([
            ("DeviceName", "设备名称", false),
            ("ProductType", "产品标识", false),
            ("HardwareModel", "硬件型号", false),
            ("ModelNumber", "销售型号", false),
            ("RegionInfo", "销售地区", false),
            ("SerialNumber", "序列号", true),
            ("UniqueDeviceID", "设备 UDID", true)
        ], from: root)
        let system = fields([
            ("ProductVersion", "iOS 版本", false),
            ("BuildVersion", "系统构建号", false),
            ("FirmwareVersion", "固件版本", false),
            ("BasebandVersion", "基带版本", false),
            ("ActivationState", "激活状态", false),
            ("TimeZone", "时区", false)
        ], from: root)
        let storage = fields([
            ("TotalDiskCapacity", "设备总容量", false),
            ("TotalDataCapacity", "数据可用容量", false),
            ("AmountDataAvailable", "当前剩余容量", false),
            ("AmountDataReserved", "系统预留容量", false)
        ], from: disk, fallback: root,
        byteKeys: ["TotalDiskCapacity", "TotalDataCapacity", "AmountDataAvailable", "AmountDataReserved"])
        var batteryFields = battery
        if batteryFields["BatteryManufacturer"] == nil {
            batteryFields["BatteryManufacturer"] = batteryFields["Manufacturer"]
        }
        let power = fields([
            ("BatteryCurrentCapacity", "当前电量", false),
            ("BatteryIsCharging", "充电状态", false),
            ("ExternalConnected", "外部电源", false),
            ("FullyCharged", "充满状态", false),
            ("CycleCount", "循环次数", false),
            ("BatteryCycleCount", "电池循环次数", false),
            ("MaximumCapacityPercent", "最大容量", false),
            ("DesignCapacity", "设计容量（设备值）", false),
            ("NominalChargeCapacity", "标称容量（设备值）", false),
            ("BatteryManufacturer", "电池生产厂商", false),
            ("BatteryManufactureDate", "电池生产日期", false),
            ("BatterySerialNumber", "电池序列号", true)
        ], from: batteryFields,
        percentKeys: ["BatteryCurrentCapacity", "MaximumCapacityPercent"])
        let network = fields([
            ("WiFiAddress", "Wi-Fi 地址", true),
            ("BluetoothAddress", "蓝牙地址", true),
            ("InternationalMobileEquipmentIdentity", "IMEI", true),
            ("InternationalMobileEquipmentIdentity2", "IMEI 2", true),
            ("MobileEquipmentIdentifier", "MEID", true),
            ("IntegratedCircuitCardIdentity", "ICCID", true),
            ("PhoneNumber", "本机号码", true)
        ], from: root)
        let sections = [
            DeviceInformationSection(title: "设备身份", icon: "iphone.gen3", fields: identity),
            DeviceInformationSection(title: "系统与固件", icon: "cpu", fields: system),
            DeviceInformationSection(title: "存储容量", icon: "internaldrive", fields: storage),
            DeviceInformationSection(title: "电池与电源", icon: "battery.100", fields: power),
            DeviceInformationSection(title: "无线与移动网络", icon: "antenna.radiowaves.left.and.right", fields: network)
        ].filter { !$0.fields.isEmpty }
        return DeviceInformationSnapshot(
            device: device,
            name: string(root["DeviceName"]) ?? "iPhone / iPad",
            productType: string(root["ProductType"]) ?? "型号未提供",
            systemVersion: string(root["ProductVersion"]) ?? "版本未提供",
            sections: sections,
            userApps: userApps,
            notes: notes
        )
    }

    static func parseApps(_ plist: Any) -> [DeviceInstalledApp]? {
        let dictionaries: [[String: Any]]
        if let array = plist as? [[String: Any]] {
            dictionaries = array
        } else if let dictionary = plist as? [String: Any],
                  let array = dictionary["Apps"] as? [[String: Any]] ?? dictionary["CurrentList"] as? [[String: Any]] {
            dictionaries = array
        } else {
            return nil
        }
        var seenIDs = Set<String>()
        return dictionaries.compactMap { app in
            guard let bundleID = string(app["CFBundleIdentifier"]), !bundleID.isEmpty else { return nil }
            guard seenIDs.insert(bundleID).inserted else { return nil }
            return DeviceInstalledApp(
                name: string(app["CFBundleDisplayName"]) ?? string(app["CFBundleName"]) ?? bundleID,
                bundleID: bundleID,
                version: string(app["CFBundleShortVersionString"])
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func displayValue(_ raw: Any, key: String, byteKeys: Set<String>, percentKeys: Set<String>) -> String? {
        if byteKeys.contains(key), let number = raw as? NSNumber, number.int64Value >= 0 {
            return ByteCountFormatter.string(fromByteCount: number.int64Value, countStyle: .decimal)
        }
        if percentKeys.contains(key), let number = raw as? NSNumber {
            return "\(number.intValue)%"
        }
        if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            switch key {
            case "BatteryIsCharging": return number.boolValue ? "正在充电" : "未充电"
            case "ExternalConnected": return number.boolValue ? "已连接" : "未连接"
            case "FullyCharged": return number.boolValue ? "已充满" : "未充满"
            default: return number.boolValue ? "是" : "否"
            }
        }
        return string(raw)
    }

    private static func string(_ value: Any?) -> String? {
        let text: String
        if let value = value as? String { text = value }
        else if let value = value as? NSNumber { text = value.stringValue }
        else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(256))
    }

    private static func queryPlist(_ path: String, arguments: [String]) -> Any? {
        guard let data = run(path: path, arguments: arguments),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        return plist
    }

    private static func run(path: String, arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: timeout)
        var output = Data()
        do {
            while let chunk = try pipe.fileHandleForReading.read(upToCount: 64 * 1_024), !chunk.isEmpty {
                guard output.count + chunk.count <= 16 * 1_024 * 1_024 else {
                    if process.isRunning { process.terminate() }
                    break
                }
                output.append(chunk)
            }
        } catch {
            if process.isRunning { process.terminate() }
        }
        pipe.fileHandleForReading.closeFile()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0 else { return nil }
        return output
    }
}
