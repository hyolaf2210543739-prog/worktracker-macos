import AltSign
import Darwin
import Foundation

/// Generates a stable Mac-compatible identity in an isolated local CoreADI process.
actor MacSigningAnisetteProvider {
    static let shared = MacSigningAnisetteProvider()

    // Apple authentication currently accepts the legacy spelling of the macOS label.
    private static let clientInfo = "<MacBookPro13,2> <Mac OS X;13.1;22C65> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    private static let authenticationUserAgent = "akd/1.0 CFNetwork/1404.0.5 Darwin/22.2.0"
    private static let lookup = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!

    private struct Identity: Codable {
        let deviceID: String
        let localUserUUID: String
        let hostUUID: String
        let serial: String

        static func generate() -> Self {
            func randomHex() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "") }
            return Identity(deviceID: "00006000-" + String(randomHex().prefix(16)),
                            localUserUUID: randomHex(), hostUUID: randomHex().lowercased(),
                            serial: "0WTRKMAC" + String(randomHex().prefix(4)))
        }
    }

    private let session = URLSession(configuration: .ephemeral, delegate: MacSigningRedirectDelegate(), delegateQueue: nil)
    private var inFlight: Task<[String: String], Error>?

    func fetchHeaders() async throws -> [String: String] {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await generateHeaders() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private func generateHeaders() async throws -> [String: String] {
        let fileManager = FileManager.default
        let support = try fileManager.url(for: .applicationSupportDirectory,
                                          in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("WorkTracker/SigningMacCompatibility", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        let store = directory.appendingPathComponent("State", isDirectory: true)
        try fileManager.createDirectory(at: store, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        let helperURL = try Self.helperURL()
        let library = try await MacSigningLibrary.load(in: directory, session: session)
        let identity = try Self.loadIdentity(in: directory)
        let helper = try MacSigningHelper(executable: helperURL)
        _ = try helper.request([
            "op": "initialize", "libraryPath": library.path,
            "storePath": store.path, "hostUUID": identity.hostUUID,
        ])
        if try helper.request(["op": "status"]).provisioned != true {
            try await provision(identity, helper: helper)
        }
        let credentials = try helper.request(["op": "otp"])
        guard let mid = credentials.mid, !mid.isEmpty, let otp = credentials.otp, !otp.isEmpty,
              let routing = credentials.routing, routing != 0 else { throw MacSigningError.invalidResponse }
        return [
            "machineID": mid, "oneTimePassword": otp,
            "localUserID": Data(identity.localUserUUID.utf8).base64EncodedString(),
            "routingInfo": String(routing), "deviceUniqueIdentifier": identity.deviceID,
            "deviceSerialNumber": identity.serial, "deviceDescription": Self.clientInfo,
            "userAgent": Self.authenticationUserAgent,
            "date": ISO8601DateFormatter().string(from: .now), "locale": "en_US", "timeZone": "UTC",
        ]
    }

    private static func helperURL() throws -> URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["WORKTRACKER_MAC_SIGNING_HELPER"],
           FileManager.default.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        #endif
        guard let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("mac-signing-adi"),
              FileManager.default.isExecutableFile(atPath: bundled.path) else {
            throw MacSigningError.helperUnavailable
        }
        return bundled
    }

    private static func loadIdentity(in directory: URL) throws -> Identity {
        let file = directory.appendingPathComponent("Identity.json")
        if FileManager.default.fileExists(atPath: file.path) {
            return try JSONDecoder().decode(Identity.self, from: Data(contentsOf: file))
        }
        let identity = Identity.generate()
        try JSONEncoder().encode(identity).write(to: file, options: .atomic)
        return identity
    }

    private func provision(_ identity: Identity, helper: MacSigningHelper) async throws {
        let bag = try await appleRequest(Self.lookup, identity: identity, fields: nil)
        guard let urls = bag["urls"] as? [String: String],
              let start = urls["midStartProvisioning"].flatMap(URL.init(string:)),
              let finish = urls["midFinishProvisioning"].flatMap(URL.init(string:)) else {
            throw MacSigningError.invalidResponse
        }
        let initial = try await appleRequest(start, identity: identity, fields: [:])
        guard let spim = encoded(initial["spim"]),
              let cpim = try helper.request(["op": "start", "spim": spim]).cpim else {
            throw MacSigningError.invalidResponse
        }
        let final = try await appleRequest(finish, identity: identity, fields: ["cpim": cpim])
        guard let ptm = encoded(final["ptm"]), let token = encoded(final["tk"]) else {
            throw MacSigningError.invalidResponse
        }
        let routing = (final["X-Apple-I-MD-RINFO"] as? NSNumber)?.uint64Value
            ?? (final["X-Apple-I-MD-RINFO"] as? String).flatMap(UInt64.init) ?? 0
        _ = try helper.request(["op": "finish", "ptm": ptm, "tk": token, "routing": routing])
    }

    private func encoded(_ value: Any?) -> String? {
        if let data = value as? Data, !data.isEmpty { return data.base64EncodedString() }
        guard let string = value as? String, let data = Data(base64Encoded: string), !data.isEmpty else { return nil }
        return string
    }

    private func appleRequest(_ url: URL, identity: Identity, fields: [String: String]?) async throws -> [String: Any] {
        guard url.scheme == "https", ["gsa.apple.com", "gsd.apple.com"].contains(url.host ?? ""),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil, url.fragment == nil else {
            throw MacSigningError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.allHTTPHeaderFields = [
            "User-Agent": "akd/1.0 CFNetwork/1404.0.5 Darwin/22.3.0",
            "Content-Type": "application/x-www-form-urlencoded", "Accept": "*/*",
            "X-Mme-Device-Id": identity.deviceID, "X-MMe-Client-Info": Self.clientInfo,
            "X-Apple-I-MD-LU": identity.localUserUUID, "X-Apple-Client-App-Name": "Setup",
            "X-Apple-I-SRL-NO": identity.serial,
        ]
        if let fields {
            request.httpMethod = "POST"
            request.setValue(ISO8601DateFormatter().string(from: .now), forHTTPHeaderField: "X-Apple-I-Client-Time")
            request.httpBody = try PropertyListSerialization.data(
                fromPropertyList: ["Header": [:], "Request": fields], format: .xml, options: 0
            )
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MacSigningError.invalidResponse }
        guard http.statusCode == 200 else { throw MacSigningError.provisioningHTTP(http.statusCode) }
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw MacSigningError.invalidResponse
        }
        let result = plist["Response"] as? [String: Any] ?? plist
        if let status = result["Status"] as? [String: Any], let code = status["ec"] as? Int, code != 0 {
            throw MacSigningError.provisioningRejected(code)
        }
        return result
    }
}

private final class MacSigningRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class MacSigningHelper {
    struct Response: Decodable {
        let ok: Bool
        let code: String?
        let provisioned: Bool?
        let cpim: String?
        let mid: String?
        let otp: String?
        let routing: UInt64?
    }

    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private var buffer = Data()

    init(executable: URL) throws {
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        input = inputPipe.fileHandleForWriting
        output = outputPipe.fileHandleForReading
        process.executableURL = executable
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        try inputPipe.fileHandleForReading.close()
        try outputPipe.fileHandleForWriting.close()
        guard fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) >= 0 else {
            process.terminate()
            throw MacSigningError.helperUnavailable
        }
    }

    deinit {
        try? input.close()
        if process.isRunning { process.terminate() }
        try? output.close()
    }

    func request(_ value: [String: Any]) throws -> Response {
        var data = try JSONSerialization.data(withJSONObject: value)
        data.append(10)
        try input.write(contentsOf: data)
        let deadline = DispatchTime.now().uptimeNanoseconds + 35_000_000_000
        if let end = buffer.firstIndex(of: 10) { return try decode(until: end) }
        var chunk = [UInt8](repeating: 0, count: 4_096)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw MacSigningError.helperUnavailable }
            var descriptor = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let remaining = deadline - now
            let ready = poll(&descriptor, 1, Int32(min(remaining / 1_000_000 + 1, 35_000)))
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { throw MacSigningError.helperUnavailable }
            let received = chunk.withUnsafeMutableBytes {
                Darwin.read(output.fileDescriptor, $0.baseAddress, $0.count)
            }
            if received < 0, errno == EINTR { continue }
            guard received > 0 else { throw MacSigningError.helperUnavailable }
            buffer.append(contentsOf: chunk.prefix(received))
            guard buffer.count <= 64 * 1024 else { throw MacSigningError.invalidResponse }
            if let end = buffer.firstIndex(of: 10) { return try decode(until: end) }
        }
    }

    private func decode(until end: Data.Index) throws -> Response {
        let result = try JSONDecoder().decode(Response.self, from: buffer.prefix(upTo: end))
        buffer.removeSubrange(...end)
        guard result.ok else { throw MacSigningError.helperRejected(result.code ?? "unknown") }
        return result
    }
}

enum MacSigningError: LocalizedError {
    case libraryDownload, invalidLibrary, helperUnavailable, invalidResponse
    case helperRejected(String), provisioningHTTP(Int), provisioningRejected(Int)

    var errorDescription: String? {
        switch self {
        case .libraryDownload: return "无法从 Apple 下载本机签名认证库。"
        case .invalidLibrary: return "Apple 签名认证库校验失败。"
        case .helperUnavailable: return "本机 Mac 认证组件未能启动或响应。"
        case .invalidResponse: return "本机 Mac 设备认证返回的数据不完整。"
        case .helperRejected(let code): return "本机 Mac 认证组件返回错误（\(code)）。"
        case .provisioningHTTP(let code): return "Apple 设备初始化返回 HTTP \(code)。"
        case .provisioningRejected(let code): return "Apple 拒绝初始化本机兼容身份（\(code)）。"
        }
    }
}
