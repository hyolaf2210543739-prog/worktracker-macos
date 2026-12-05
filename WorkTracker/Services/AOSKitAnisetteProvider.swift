import Foundation
import Darwin

/// 只读取当前 Mac 的系统设备认证数据。AOSKit 可能因系统权限限制返回空值。
enum AOSKitAnisetteProvider {

    // MARK: - 入口

    /// 返回 AltSign 使用的本机设备认证字段。
    static func fetchHeaders() throws -> [String: String] {
        // 1. 加载私有框架
        guard loadFramework("/System/Library/PrivateFrameworks/AOSKit.framework/AOSKit") != nil else {
            throw AOSAnisetteError.frameworkUnavailable("AOSKit")
        }
        guard loadFramework("/System/Library/PrivateFrameworks/AuthKit.framework/AuthKit") != nil else {
            throw AOSAnisetteError.frameworkUnavailable("AuthKit")
        }

        // 2. 拿 AOSUtilities 类
        guard let aosUtilities: AnyClass = NSClassFromString("AOSUtilities") else {
            throw AOSAnisetteError.classNotFound("AOSUtilities")
        }

        // 3. 拿 OTP 头（X-Apple-MD / X-Apple-MD-M）
        //    注意语义（参考 OpenHaystack / AltStore 官方 AnisetteDataManager 的映射）：
        //      - oneTimePassword = X-Apple-MD（短值，AAAABQAAAB... 开头）
        //      - machineID       = X-Apple-MD-M（长值）
        let otpHeaders = callClassMethod(on: aosUtilities,
                                         selector: "retrieveOTPHeadersForDSID:",
                                         with: "-2" as NSString) as? NSDictionary
        guard let oneTimePassword = otpHeaders?["X-Apple-MD"] as? String,
              let machineID = otpHeaders?["X-Apple-MD-M"] as? String,
              !machineID.isEmpty, !oneTimePassword.isEmpty else {
            throw AOSAnisetteError.otpHeadersEmpty
        }

        // 4. 序列号 + UDID（machineSerialNumber / machineUDID）
        guard let serial = callClassMethod(on: aosUtilities,
                                           selector: "machineSerialNumber") as? String, !serial.isEmpty else {
            throw AOSAnisetteError.missingField("deviceSerialNumber")
        }
        guard let machineUDID = callClassMethod(on: aosUtilities,
                                                selector: "machineUDID") as? String,
              !machineUDID.isEmpty else {
            throw AOSAnisetteError.missingField("machineUDID")
        }

        // 5. AKDevice 信息（deviceUniqueIdentifier / deviceDescription）
        guard let akDevice: AnyClass = NSClassFromString("AKDevice") else {
            throw AOSAnisetteError.classNotFound("AKDevice")
        }
        guard let device = callClassMethod(on: akDevice, selector: "currentDevice") as AnyObject? else {
            throw AOSAnisetteError.missingField("AKDevice.currentDevice")
        }

        let deviceUniqueIdentifier = callInstanceMethod(on: device, selector: "uniqueDeviceIdentifier") as? String
        let deviceDescription = callInstanceMethod(on: device, selector: "serverFriendlyDescription") as? String
        let localeObj = callInstanceMethod(on: device, selector: "locale") as AnyObject?
        let localeIdentifier = localeObj.flatMap { callInstanceMethod(on: $0, selector: "localeIdentifier") as? String }

        guard let deviceUniqueIdentifier, !deviceUniqueIdentifier.isEmpty else {
            throw AOSAnisetteError.missingField("deviceUniqueIdentifier")
        }

        // 6. localUserID：OpenHaystack 用 machineUDID 的 base64 编码（非 AKDevice.localUserUUID）。
        //    这是 AltStore 官方验证过的做法。
        let localUserID = machineUDID.data(using: .utf8)?.base64EncodedString() ?? ""
        guard !localUserID.isEmpty else {
            throw AOSAnisetteError.missingField("localUserID")
        }

        // 7. 组装（时间 / locale / timezone 本机直接拿）
        let formatter = ISO8601DateFormatter()
        let dateString = formatter.string(from: Date())
        let tzAbbr = TimeZone.current.abbreviation() ?? "GMT+8"

        guard let deviceDescription, !deviceDescription.isEmpty else {
            throw AOSAnisetteError.missingField("deviceDescription")
        }

        return [
            "machineID": machineID,
            "oneTimePassword": oneTimePassword,
            "localUserID": localUserID,
            "routingInfo": "84215040", // AltServer 权威值（其它已知值：17106176、50660608）
            "deviceUniqueIdentifier": deviceUniqueIdentifier,
            "deviceSerialNumber": serial,
            "deviceDescription": deviceDescription,
            "date": dateString,
            "locale": localeIdentifier ?? Locale.current.identifier,
            "timeZone": tzAbbr,
        ]
    }

    // MARK: - dlopen / ObjC runtime 桥接

    /// 用 dlopen 加载一个私有框架（若已加载会复用）。返回 handle，失败返回 nil。
    private static func loadFramework(_ path: String) -> UnsafeMutableRawPointer? {
        dlopen(path, RTLD_NOW)
    }

    /// 调用类方法（class method），返回 Objective-C 对象（autoreleased）。
    private static func callClassMethod(on cls: AnyClass, selector selName: String, with arg: Any? = nil) -> Any? {
        let sel = NSSelectorFromString(selName)
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        let imp = method_getImplementation(method)
        return invokeIMP(imp, target: cls, sel: sel, arg: arg)
    }

    /// 调用实例方法，返回 Objective-C 对象。
    private static func callInstanceMethod(on object: AnyObject, selector selName: String, with arg: Any? = nil) -> Any? {
        let sel = NSSelectorFromString(selName)
        guard let method = class_getInstanceMethod(type(of: object), sel) else { return nil }
        let imp = method_getImplementation(method)
        return invokeIMP(imp, target: object, sel: sel, arg: arg)
    }

    /// 通用 IMP 调用：支持 0 参数和 1 个对象参数两种方法签名，返回对象。
    private static func invokeIMP(_ imp: IMP, target: AnyObject, sel: Selector, arg: Any? = nil) -> Any? {
        typealias MsgSend0 = @convention(c) (AnyObject, Selector) -> AnyObject
        typealias MsgSend1 = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject

        if let arg {
            let fn = unsafeBitCast(imp, to: MsgSend1.self)
            return fn(target, sel, arg as AnyObject)
        } else {
            let fn = unsafeBitCast(imp, to: MsgSend0.self)
            return fn(target, sel)
        }
    }
}

enum AOSAnisetteError: LocalizedError {
    case frameworkUnavailable(String)
    case classNotFound(String)
    case otpHeadersEmpty
    case missingField(String)

    var errorDescription: String? {
        switch self {
        case .frameworkUnavailable(let name): return "无法加载私有框架 \(name)"
        case .classNotFound(let name): return "找不到类 \(name)"
        case .otpHeadersEmpty: return "macOS 未向应用提供本机设备认证数据，Apple 账号登录尚未开始。"
        case .missingField(let field): return "本机 anisette 缺少字段 \(field)"
        }
    }
}
