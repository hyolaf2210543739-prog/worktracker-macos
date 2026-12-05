import Foundation
import AltSign
import CryptoKit
import Security

/// IPA 签名服务：用免费 Apple ID 完成「认证 → 证书 → AppID → 描述文件 → 签名」完整流程。
///
/// 通过 AltSign 完成 Apple 认证和本机签名。设备认证数据在 Mac 上生成。
/// UI 和流程编排完全自己控制。
final class IPASigningService {

    private enum SigningIdentity {
        case cached(ALTCertificate)
        case keychain(certificate: ALTX509Certificate, fingerprint: String)

        var certificate: ALTX509Certificate {
            switch self {
            case .cached(let certificate): return certificate.x509
            case .keychain(let certificate, _): return certificate
            }
        }
    }

    /// 认证时上报的 Xcode 版本号（Apple 认证服务校验的版本字符串）。
    /// SideStore 新版把该参数显式化了；固定用当前 Xcode 的兼容版本号。
    private static let xcodeVersion = "16.0"

    /// 执行完整签名流程。
    /// - Parameters:
    ///   - ipaURL: 待签名的 IPA 文件
    ///   - appleID: Apple ID 邮箱
    ///   - password: Apple ID 密码
    ///   - deviceUDID: 目标设备 UDID（用于注册设备 + 生成描述文件）
    ///   - onProgress: 进度回调（实时报告当前步骤，供 UI 滚动日志展示）
    ///   - onNeedVerification: 2FA 验证码回调（返回用户输入的验证码，nil 表示取消）
    /// - Returns: 签名后的 IPA 文件 URL
    func sign(ipaURL: URL,
              appleID: String,
              password: String,
              deviceUDID: String?,
              customBundleID: String? = nil,
              onProgress: @escaping (String) -> Void,
              onNeedVerification: @escaping () async -> String?) async throws -> URL {

        let api = ALTAppleAPI.sharedAPI
        let deviceUDID = deviceUDID?.trimmingCharacters(in: .whitespacesAndNewlines)

        let (appURL, workDir, originalBundleID) = try prepareIPA(ipaURL: ipaURL, customBundleID: customBundleID, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: workDir) }

        // 2. 读 .app 的 bundle identifier + app extensions（用解压后的 .app 路径）
        guard let app = ALTApplication(fileURL: appURL) else {
            throw SignError.invalidIPA
        }
        onProgress("读取 App 信息：\(app.bundleIdentifier)")

        // 3. 分别报告设备认证数据获取和 Apple 账号验证。
        let (account, session) = try await authenticateWithLocalDevice(api: api, appleID: appleID,
                                                                       password: password, onProgress: onProgress,
                                                                       onNeedVerification: onNeedVerification)
        onProgress("Apple ID 认证成功")

        // 4. 选团队
        onProgress("获取开发者团队…")
        let teams = try await fetchTeams(api: api, account: account, session: session)
        guard let team = teams.first else { throw SignError.noTeam }
        onProgress("已选择团队：\(team.name)（\(team.identifier)）")

        let identity = try await fetchOrCreateIdentity(api: api, account: account, team: team, session: session, onProgress: onProgress)

        // 6. 准备设备（可选，若提供了 UDID 则注册）
        if let udid = deviceUDID, !udid.isEmpty {
            try await ensureDeviceRegistered(api: api, team: team, session: session, udid: udid, onProgress: onProgress)
        }

        // 7. 为每个 app + extension 准备 AppID + 描述文件
        let allApps = [app] + Array(app.appExtensions)
        let requestedGroups = Self.requestedAppGroups(for: allApps, originalBundleID: originalBundleID)
        let registeredGroups = try await registerAppGroups(Set(requestedGroups.values.flatMap { $0 }),
                                                           api: api, team: team, session: session, onProgress: onProgress)
        var signedGroups: [String: [String]] = [:]
        var profiles: [ALTProvisioningProfile] = []

        for currentApp in allApps {
            let bundleID = currentApp.bundleIdentifier
            let appID = try await fetchOrCreateAppID(api: api, team: team, session: session, bundleID: bundleID, onProgress: onProgress)
            let groups = (requestedGroups[bundleID] ?? []).compactMap { registeredGroups[$0] }
            let profile = try await prepareProvisioningProfile(api: api, appID: appID, groups: groups,
                                                                team: team, session: session, onProgress: onProgress)
            guard profile.bundleIdentifier == bundleID, profile.teamIdentifier == team.identifier,
                  profile.expirationDate > Date(),
                  profile.certificates.contains(where: { Self.sameCertificate($0, identity.certificate) }) else {
                throw SignError.profileDoesNotAuthorizeSigning(bundleID)
            }
            if let deviceUDID, !deviceUDID.isEmpty,
               !profile.deviceIDs.contains(where: { Self.deviceIdentifier($0) == Self.deviceIdentifier(deviceUDID) }) {
                throw SignError.profileDoesNotAuthorizeDevice(bundleID)
            }
            if !groups.isEmpty { signedGroups[bundleID] = groups.map(\.groupIdentifier) }
            profiles.append(profile)
        }

        // 8. 签名（在解压后的 .app 目录上），签名后打包回 .ipa
        let outputURL = try await signApp(appURL: appURL,
                                          team: team,
                                          identity: identity,
                                          profiles: profiles,
                                          appGroupsByBundleID: signedGroups,
                                          onProgress: onProgress)

        // 9. 记录签名历史：同源 IPA + 同设备 7 天内可复用，避免重复签名
        if let record = SignHistoryStore.shared.makeRecord(
            ipaURL: ipaURL,
            outputURL: outputURL,
            appleID: appleID,
            deviceUDID: deviceUDID,
            bundleID: customBundleID,
            validUntil: profiles.map(\.expirationDate).min()
        ) {
            SignHistoryStore.shared.save(record)
            onProgress("已记录签名历史（7 天内同 IPA 同设备可跳过签名）")
        }

        return outputURL
    }

    // MARK: - 各步骤

    private func prepareIPA(ipaURL: URL, customBundleID: String?, onProgress: (String) -> Void) throws -> (appURL: URL, workDirectory: URL, originalBundleID: String) {
        // 1. 先解压 IPA → .app 目录（ALTApplication 和 ALTSigner 都期望 .app 目录，不是 .ipa 压缩包）
        onProgress("解压 IPA 文件…")
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPASigning_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        var prepared = false
        defer { if !prepared { try? FileManager.default.removeItem(at: workDir) } }

        let appURL: URL
        do {
            appURL = try FileManager.default.unzipAppBundle(at: ipaURL, to: workDir)
        } catch {
            throw SignError.invalidIPA
        }

        // 1.4 剥离 Apple Watch 组件（Watch/*.app）。
        //     免费 Apple ID 证书无法签名 Watch 组件（需要 Apple Watch 专用 provisioning），
        //     且 Watch 组件的二进制含 arm64_32 架构，即使 ldid 能识别，签出来也会导致
        //     安装时报 0xe8008017（签名资源被修改）。业界标准做法（AltStore/Sideloadly）是
        //     直接删除 Watch 目录，让 iPhone 主 App 正常签名安装。
        //     微信等带 Watch 组件的 IPA 都会经过这里。
        let watchDir = appURL.appendingPathComponent("Watch", isDirectory: true)
        if FileManager.default.fileExists(atPath: watchDir.path) {
            onProgress("检测到 Apple Watch 组件，已剥离…")
            try FileManager.default.removeItem(at: watchDir)
        }

        // 1.5 若指定了自定义 Bundle ID，先重写 .app 及其扩展的 Info.plist 的 CFBundleIdentifier。
        //     场景：原 bundle ID（如 com.worktracker.ios）已被另一个 Apple 账号注册，
        //     addAppID 会报 9401「already registered by another developer account」。
        //     此时允许用户改 bundle ID 绕过冲突（注意：改后 App 与正式版无法共存）。
        guard let originalID = try readBundleIdentifier(at: appURL) else { throw SignError.invalidIPA }
        if let customBundleID, !customBundleID.isEmpty {
            onProgress("修改 Bundle ID：\(originalID) → \(customBundleID)")
            try rewriteBundleIdentifier(from: originalID, to: customBundleID, at: appURL)
        }
        prepared = true
        return (appURL, workDir, originalID)
    }

    private func authenticateWithLocalDevice(
        api: ALTAppleAPI,
        appleID: String,
        password: String,
        onProgress: @escaping (String) -> Void,
        onNeedVerification: @escaping () async -> String?
    ) async throws -> (ALTAccount, ALTAppleAPISession) {
        onProgress("读取 macOS 本机设备认证…")
        let anisette: ALTAnisetteData
        let useCompatibility: Bool
        if let native = try? AOSKitAnisetteProvider.fetchHeaders(),
           let data = ALTAnisetteData(json: native) {
            anisette = data
            useCompatibility = false
        } else {
            onProgress("macOS 未提供系统认证数据，正在用本机 Mac 认证组件生成设备身份…")
            anisette = try await Self.loadCompatibleAnisette()
            useCompatibility = true
        }
        onProgress("本机设备认证数据已就绪，正在向 Apple 验证账号…")
        do {
            return try await authenticate(api: api, appleID: appleID, password: password,
                                          anisette: anisette, useCompatibility: useCompatibility) {
                onProgress("等待 Apple 双重认证验证码…")
                return await onNeedVerification()
            }
        } catch let http as ALTAuthenticationHTTPError {
            throw SignError.appleAuthenticationHTTP(http)
        } catch {
            if let code = Self.providerRejectionCode(error) {
                throw SignError.appleRejectedAnisette(code)
            }
            throw error
        }
    }

    private static func providerRejectionCode(_ error: Error) -> String? {
        if case ALTAppleAPIError.invalidAnisetteData = error { return "设备认证数据失效" }
        let underlying = error as NSError
        if underlying.domain == ALTUnderlyingAppleAPIErrorDomain,
           [-80045, -29004, -23782].contains(underlying.code) {
            return String(underlying.code)
        }
        return nil
    }

    static func loadCompatibleAnisette() async throws -> ALTAnisetteData {
        let headers = try await MacSigningAnisetteProvider.shared.fetchHeaders()
        guard let data = ALTAnisetteData(json: headers) else {
            throw SignError.anisetteFailed
        }
        return data
    }

    private func authenticate(api: ALTAppleAPI,
                              appleID: String,
                              password: String,
                              anisette: ALTAnisetteData,
                              useCompatibility: Bool,
                              onNeedVerification: @escaping () async -> String?) async throws -> (ALTAccount, ALTAppleAPISession) {
        try await withCheckedThrowingContinuation { continuation in
            let refresh: (@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void = { completion in
                Task {
                    do {
                        if useCompatibility {
                            completion(.success(try await Self.loadCompatibleAnisette()))
                        } else if let data = ALTAnisetteData(json: try AOSKitAnisetteProvider.fetchHeaders()) {
                            completion(.success(data))
                        } else {
                            completion(.failure(SignError.anisetteFailed))
                        }
                    } catch { completion(.failure(error)) }
                }
            }
            let verify: (@escaping (String?) -> Void) -> Void = { submitCode in
                Task { submitCode(await onNeedVerification()) }
            }
            let complete: (ALTAccount?, ALTAppleAPISession?, Error?) -> Void = { account, session, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let account, let session {
                    continuation.resume(returning: (account, session))
                } else {
                    continuation.resume(throwing: SignError.authenticateFailed)
                }
            }
            if useCompatibility {
                api.authenticate(appleID: appleID, password: password, anisetteData: anisette,
                                 xcodeVersion: "27.0 (27A5218g)",
                                 appTokenDeviceDescription: anisette.deviceDescription,
                                 appTokenUserAgent: anisette.userAgent ?? "akd/1.0 CFNetwork/1404.0.5 Darwin/22.2.0",
                                 anisetteDataRefreshHandler: refresh, verificationHandler: verify, completionHandler: complete)
            } else {
                api.authenticate(appleID: appleID, password: password, anisetteData: anisette, xcodeVersion: Self.xcodeVersion,
                                 anisetteDataRefreshHandler: refresh, verificationHandler: verify, completionHandler: complete)
            }
        }
    }

    private func fetchTeams(api: ALTAppleAPI, account: ALTAccount, session: ALTAppleAPISession) async throws -> [ALTTeam] {
        try await withCheckedThrowingContinuation { continuation in
            api.fetchTeams(for: account, session: session) { teams, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: teams ?? []) }
            }
        }
    }

    private func fetchOrCreateIdentity(
        api: ALTAppleAPI, account: ALTAccount, team: ALTTeam, session: ALTAppleAPISession,
        onProgress: @escaping (String) -> Void
    ) async throws -> SigningIdentity {
        onProgress("核对 Apple 开发证书与本机签名身份…")
        let active = try await fetchCertificates(api: api, team: team, session: session)
        if let cached = CertificateCache.shared.loadCertificate(teamID: team.identifier, appleID: account.appleID),
           active.contains(where: { Self.sameCertificate($0, cached.x509) }) {
            onProgress("复用 WorkTracker 保存的开发证书…")
            return .cached(cached)
        }
        if let keychain = Self.findKeychainIdentity(authorizedBy: active) {
            onProgress("复用 macOS 钥匙串中的开发证书…")
            return keychain
        }

        onProgress("申请新的开发者证书…")
        let certificate: ALTCertificate = try await withCheckedThrowingContinuation { continuation in
            api.addCertificate(machineName: "WorkTracker", to: team, session: session) { certificate, error in
                if let error {
                    let apiError = error as NSError
                    if apiError.domain == ALTAppleAPIErrorDomain,
                       apiError.code == ALTAppleAPIError.tooManyCertificates.rawValue {
                        continuation.resume(throwing: SignError.certificateLimitReached)
                    } else {
                        continuation.resume(throwing: error)
                    }
                } else if let certificate {
                    continuation.resume(returning: certificate)
                } else {
                    continuation.resume(throwing: SignError.noCertificate)
                }
            }
        }

        // Apple can return the serial number before returning the issued certificate itself.
        if certificate.data == nil {
            let issued = try await fetchCertificates(api: api, team: team, session: session)
            certificate.data = issued.first(where: { Self.sameCertificate($0, certificate.x509) })?.data
        }
        guard certificate.data != nil else { throw SignError.noCertificate }
        CertificateCache.shared.saveCertificate(certificate, teamID: team.identifier, appleID: account.appleID)
        onProgress("已获取新开发证书…")
        return .cached(certificate)
    }

    private func fetchCertificates(api: ALTAppleAPI, team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTX509Certificate] {
        try await withCheckedThrowingContinuation { continuation in
            api.fetchCertificates(for: team, session: session) { certificates, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: certificates ?? []) }
            }
        }
    }

    private static func findKeychainIdentity(authorizedBy active: [ALTX509Certificate]) -> SigningIdentity? {
        guard !active.isEmpty else { return nil }
        let query: [CFString: Any] = [
            kSecClass: kSecClassIdentity,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else { return nil }

        for identity in identities {
            var reference: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &reference) == errSecSuccess,
                  let reference else { continue }
            let der = SecCertificateCopyData(reference) as Data
            guard let certificate = ALTX509Certificate(data: der), certificate.expiryDate > Date(),
                  active.contains(where: { sameCertificate($0, certificate) }) else { continue }

            // codesign selects the exact identity by the SHA-1 hash of its public certificate.
            let fingerprint = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined()
            return .keychain(certificate: certificate, fingerprint: fingerprint)
        }
        return nil
    }

    private static func sameCertificate(_ left: ALTX509Certificate, _ right: ALTX509Certificate) -> Bool {
        if let lhs = left.data, let rhs = right.data {
            return certificateDER(lhs) == certificateDER(rhs)
        }
        let lhs = left.serialNumber.drop(while: { $0 == "0" })
        let rhs = right.serialNumber.drop(while: { $0 == "0" })
        return !lhs.isEmpty && lhs.caseInsensitiveCompare(String(rhs)) == .orderedSame
    }

    private static func certificateDER(_ data: Data) -> Data {
        guard let pem = String(data: data, encoding: .utf8),
              pem.hasPrefix("-----BEGIN CERTIFICATE-----") else { return data }
        let body = pem.replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
        return Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? data
    }

    private static func deviceIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func ensureDeviceRegistered(
        api: ALTAppleAPI, team: ALTTeam, session: ALTAppleAPISession, udid: String,
        onProgress: (String) -> Void
    ) async throws {
        try await Self.ensureDeviceRegistered(udid: udid, fetchDevices: {
            try await withCheckedThrowingContinuation { continuation in
                api.fetchDevices(for: team, types: [.iPhone, .iPad], session: session) { devices, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: devices ?? []) }
                }
            }
        }, registerDevice: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                api.registerDevice(name: "iPhone", identifier: udid, type: .iPhone, team: team, session: session) { device, error in
                    if let error { continuation.resume(throwing: error) }
                    else if device != nil { continuation.resume() }
                    else { continuation.resume(throwing: SignError.registerDeviceFailed) }
                }
            }
        }, onProgress: onProgress)
    }

    static func ensureDeviceRegistered(
        udid: String,
        fetchDevices: () async throws -> [ALTDevice],
        registerDevice: () async throws -> Void,
        onProgress: (String) -> Void
    ) async throws {
        onProgress("检查设备是否已注册…")
        let devices = try await fetchDevices()
        let target = deviceIdentifier(udid)
        if let device = devices.first(where: { deviceIdentifier($0.identifier) == target }) {
            onProgress("设备已注册：\(device.name)")
            return
        }

        onProgress("向 Apple 注册目标设备…")
        do {
            try await registerDevice()
        } catch let error as NSError where
            error.domain == ALTAppleAPIErrorDomain && error.code == ALTAppleAPIError.deviceAlreadyRegistered.rawValue {
            // A device absent from the list can already be registered, including
            // when another request registered it. Profiles still have to authorize its UDID.
            onProgress("Apple 确认设备已注册，继续核对描述文件…")
        }
    }

    private func fetchOrCreateAppID(api: ALTAppleAPI, team: ALTTeam, session: ALTAppleAPISession, bundleID: String, onProgress: @escaping (String) -> Void) async throws -> ALTAppID {
        onProgress("检查 App ID：\(bundleID)")
        let appIDs = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[ALTAppID], Error>) in
            api.fetchAppIDs(for: team, session: session) { appIDs, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: appIDs ?? []) }
            }
        }
        if let appID = appIDs.first(where: { $0.bundleIdentifier == bundleID }) {
            onProgress("复用已有 App ID：\(bundleID)")
            return appID
        }

        onProgress("创建 App ID：\(bundleID)")
        return try await withCheckedThrowingContinuation { continuation in
            api.addAppID(withName: bundleID, bundleIdentifier: bundleID, team: team, session: session) { appID, error in
                if let error { continuation.resume(throwing: error) }
                else if let appID { continuation.resume(returning: appID) }
                else { continuation.resume(throwing: SignError.createAppIDFailed) }
            }
        }
    }

    static func requestedAppGroups(for apps: [ALTApplication], originalBundleID: String) -> [String: [String]] {
        let gestaltBundleID = "com.huami.gestultx"
        let shareExtensionID = apps.first.map { $0.bundleIdentifier + ".ShareExtension" }
        var requested: [String: [String]] = [:]
        for (index, app) in apps.enumerated() {
            var groups = (app.entitlements[ALTEntitlementAppGroups] as? [String] ?? []).filter { $0.hasPrefix("group.") }
            // Some GestaltX IPAs are fully unsigned. Its iOS app and share target
            // both declare this group in the upstream project.
            if groups.isEmpty, originalBundleID == gestaltBundleID,
               index == 0 || app.bundleIdentifier == shareExtensionID {
                groups = ["group." + gestaltBundleID]
            }
            if !groups.isEmpty { requested[app.bundleIdentifier] = groups }
        }
        return requested
    }

    private func registerAppGroups(
        _ requested: Set<String>, api: ALTAppleAPI, team: ALTTeam,
        session: ALTAppleAPISession, onProgress: (String) -> Void
    ) async throws -> [String: ALTAppGroup] {
        guard !requested.isEmpty else { return [:] }
        onProgress("检查 Apple 开发者团队的 App Group…")
        let existing = try await api.fetchAppGroups(for: team, session: session)
        let suffix = "." + team.identifier
        var registered: [String: ALTAppGroup] = [:]
        for group in requested.sorted() {
            let scopedID = group.hasSuffix(suffix) ? group : group + suffix
            if let existingGroup = existing.first(where: { $0.groupIdentifier == scopedID }) {
                registered[group] = existingGroup
                continue
            }
            onProgress("注册 App Group：\(scopedID)")
            let name = scopedID.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "-", with: " ")
            registered[group] = try await api.addAppGroup(withName: name, groupIdentifier: scopedID, team: team, session: session)
        }
        return registered
    }

    private func prepareProvisioningProfile(
        api: ALTAppleAPI, appID: ALTAppID, groups: [ALTAppGroup],
        team: ALTTeam, session: ALTAppleAPISession, onProgress: @escaping (String) -> Void
    ) async throws -> ALTProvisioningProfile {
        let current = try await fetchProvisioningProfile(api: api, appID: appID, team: team, session: session, onProgress: onProgress)
        let required = Set(groups.map(\.groupIdentifier))
        guard !required.isEmpty else { return current }
        let currentGroups = Set(current.entitlements[ALTEntitlementAppGroups] as? [String] ?? [])
        if required.isSubset(of: currentGroups) { return current }

        // The assignment endpoint sets the whole list, so keep the groups already
        // authorized for this App ID when adding the requested groups.
        var assignments = groups
        let remaining = currentGroups.subtracting(required)
        if !remaining.isEmpty {
            let preserved = try await api.fetchAppGroups(for: team, session: session).filter { remaining.contains($0.groupIdentifier) }
            guard Set(preserved.map { $0.groupIdentifier }) == remaining else {
                throw SignError.appGroupAssignmentIncomplete(appID.bundleIdentifier)
            }
            assignments += preserved
        }

        var configuredAppID = appID
        onProgress("绑定 App Group：\(appID.bundleIdentifier)")
        do {
            try await api.assign(appID, to: assignments, team: team, session: session)
        } catch let error as NSError where
            error.domain == ALTUnderlyingAppleAPIErrorDomain && error.code == 1200 {
            onProgress("启用 App Groups 能力：\(appID.bundleIdentifier)")
            let appGroupsUpdate = ALTAppID(name: appID.name, identifier: appID.identifier,
                                          bundleIdentifier: appID.bundleIdentifier,
                                          expirationDate: appID.expirationDate,
                                          features: [ALTFeatureAppGroups: true])
            do {
                configuredAppID = try await api.update(appGroupsUpdate, team: team, session: session)
                onProgress("重新绑定 App Group：\(appID.bundleIdentifier)")
                try await api.assign(configuredAppID, to: assignments, team: team, session: session)
            } catch {
                throw SignError.appGroupOperationFailed("授权", appID.bundleIdentifier, error)
            }
        } catch {
            throw SignError.appGroupOperationFailed("绑定", appID.bundleIdentifier, error)
        }

        let updated = try await fetchProvisioningProfile(api: api, appID: configuredAppID, team: team, session: session, onProgress: onProgress)
        let authorized = Set(updated.entitlements[ALTEntitlementAppGroups] as? [String] ?? [])
        guard required.isSubset(of: authorized) else { throw SignError.profileDoesNotAuthorizeAppGroups(appID.bundleIdentifier) }
        return updated
    }

    private func fetchProvisioningProfile(api: ALTAppleAPI, appID: ALTAppID, team: ALTTeam, session: ALTAppleAPISession, onProgress: @escaping (String) -> Void) async throws -> ALTProvisioningProfile {
        onProgress("获取描述文件：\(appID.bundleIdentifier)")
        return try await withCheckedThrowingContinuation { continuation in
            api.fetchProvisioningProfile(for: appID, deviceType: .iPhone, team: team, session: session) { profile, error in
                if let error { continuation.resume(throwing: error) }
                else if let profile { continuation.resume(returning: profile) }
                else { continuation.resume(throwing: SignError.noProvisioningProfile) }
            }
        }
    }

    private func signApp(appURL: URL, team: ALTTeam, identity: SigningIdentity,
                         profiles: [ALTProvisioningProfile], appGroupsByBundleID: [String: [String]],
                         onProgress: @escaping (String) -> Void) async throws -> URL {
        onProgress("开始签名（含扩展组件）…")
        let signer: ALTSigner
        switch identity {
        case .cached(let certificate):
            signer = ALTSigner(team: team, certificate: certificate)
        case .keychain(_, let fingerprint):
            signer = ALTSigner(team: team, keychainFingerprint: fingerprint)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            _ = signer.signApp(at: appURL, provisioningProfiles: profiles, appGroupsByBundleID: appGroupsByBundleID) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: SignError.signFailed)
                }
            }
        }

        return try packageSignedApp(appURL: appURL, onProgress: onProgress)
    }

    private func packageSignedApp(appURL: URL, onProgress: (String) -> Void) throws -> URL {
        onProgress("签名完成，重新打包为 IPA…")
        let ipaURL = try FileManager.default.zipAppBundle(at: appURL)

        // 把签名后的 .ipa 复制到 Downloads 目录
        let signedName = ipaURL.deletingPathExtension().lastPathComponent + "_signed"
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        var outputURL = downloads.appendingPathComponent(signedName + ".ipa")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            outputURL = downloads.appendingPathComponent(signedName + "-" + UUID().uuidString.prefix(8) + ".ipa")
        }
        try FileManager.default.copyItem(at: ipaURL, to: outputURL)

        onProgress("✅ 签名完成：\(outputURL.lastPathComponent)")
        return outputURL
    }

    // MARK: - Bundle ID 重写

    /// 读取 .app 主目录 Info.plist 里的 CFBundleIdentifier。
    private func readBundleIdentifier(at appURL: URL) throws -> String? {
        let plistURL = appURL.appendingPathComponent("Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return nil }
        return dict[kCFBundleIdentifierKey as String] as? String
    }

    /// 把 .app 及其所有扩展（.appex）的 Info.plist 里的 CFBundleIdentifier 从 originalID 改为 newID。
    ///
    /// 规则：
    ///   - 主 App：CFBundleIdentifier 直接改成 newID
    ///   - 扩展（.appex）：其 bundle id 通常是「主 ID + .扩展名」，这里把「主 ID」前缀替换成 newID，
    ///     保留扩展后缀（例如 com.worktracker.ios.messages → com.worktracker.ios2.messages）。
    private func rewriteBundleIdentifier(from originalID: String, to newID: String, at appURL: URL) throws {
        let fm = FileManager.default

        // 1. 主 App 的 Info.plist
        let mainPlistURL = appURL.appendingPathComponent("Info.plist")
        try rewriteBundleIdentifier(inPlistAt: mainPlistURL, from: originalID, to: newID)

        // 2. 所有扩展（PlugIns/*.appex）的 Info.plist
        let pluginsURL = appURL.appendingPathComponent("PlugIns")
        if fm.fileExists(atPath: pluginsURL.path),
           let exts = try? fm.contentsOfDirectory(at: pluginsURL, includingPropertiesForKeys: nil) {
            for extURL in exts where extURL.pathExtension.lowercased() == "appex" {
                let extPlistURL = extURL.appendingPathComponent("Info.plist")
                if fm.fileExists(atPath: extPlistURL.path) {
                    try rewriteBundleIdentifier(inPlistAt: extPlistURL, from: originalID, to: newID)
                }
            }
        }
    }

    /// 修改单个 Info.plist 的 CFBundleIdentifier：把以 originalID 为前缀的 bundle id 替换成 newID 前缀。
    private func rewriteBundleIdentifier(inPlistAt plistURL: URL, from originalID: String, to newID: String) throws {
        guard var dict = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return }

        let key = kCFBundleIdentifierKey as String
        if let currentID = dict[key] as? String {
            if currentID == originalID {
                dict[key] = newID
            } else if currentID.hasPrefix(originalID + ".") {
                // 扩展：com.worktracker.ios.xxx → newID.xxx
                let suffix = currentID.dropFirst(originalID.count)
                dict[key] = newID + suffix
            }
        }

        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)
    }
}

enum SignError: LocalizedError {
    case anisetteFailed
    case appleRejectedAnisette(String)
    case appleAuthenticationHTTP(ALTAuthenticationHTTPError)
    case noTeam
    case authenticateFailed
    case noCertificate
    case certificateLimitReached
    case profileDoesNotAuthorizeSigning(String)
    case profileDoesNotAuthorizeDevice(String)
    case profileDoesNotAuthorizeAppGroups(String)
    case appGroupAssignmentIncomplete(String)
    case appGroupOperationFailed(String, String, Error)
    case invalidIPA
    case registerDeviceFailed
    case createAppIDFailed
    case noProvisioningProfile
    case signFailed

    var errorDescription: String? {
        switch self {
        case .anisetteFailed: return "设备认证数据无效"
        case .appleRejectedAnisette(let code):
            return "Apple 拒绝了本机设备认证（\(code)）。"
        case .appleAuthenticationHTTP(let error):
            let stage: String
            switch error.stage {
            case .lookup: stage = "登录地址查询"
            case .signIn: stage = "登录初始化"
            case .passwordProof: stage = "密码验证"
            case .developerToken: stage = "开发者授权"
            case .authentication: stage = "认证"
            }
            let failure = "Apple \(stage)返回 HTTP \(error.statusCode)。"
            let beforePassword = error.stage == .signIn ? "本次请求尚未发送密码校验证明。" : ""
            switch error.statusCode {
            case 429, 500, 502, 503, 504:
                if let retryAfterSeconds = error.retryAfterSeconds, retryAfterSeconds > 0 {
                    return failure + beforePassword + "Apple 要求等待 \(retryAfterSeconds) 秒后重试。"
                }
                return failure + beforePassword + "请稍后重新签名。"
            default:
                return failure + beforePassword
            }
        case .noTeam: return "未找到开发者团队"
        case .authenticateFailed: return "Apple ID 认证失败"
        case .noCertificate: return "未找到签名证书"
        case .certificateLimitReached:
            return "Apple 开发证书已达到上限，本机没有找到该团队可用的签名身份。请在 macOS 钥匙串导入现有证书及其私钥后重试。"
        case .profileDoesNotAuthorizeSigning(let bundleID):
            return "Apple 返回的描述文件未授权当前签名证书，或已经失效（\(bundleID)）。"
        case .profileDoesNotAuthorizeDevice(let bundleID):
            return "Apple 返回的描述文件未包含目标设备（\(bundleID)）。"
        case .profileDoesNotAuthorizeAppGroups(let bundleID):
            return "Apple 返回的描述文件未授权所需的 App Group（\(bundleID)）。"
        case .appGroupAssignmentIncomplete(let bundleID):
            return "无法核对 App ID 已绑定的共享组（\(bundleID)）。"
        case .appGroupOperationFailed(let operation, let bundleID, let error):
            return "App Group \(operation)失败（\(bundleID)）。\(error.localizedDescription)"
        case .invalidIPA: return "IPA 文件无效"
        case .registerDeviceFailed: return "设备注册失败"
        case .createAppIDFailed: return "AppID 创建失败"
        case .noProvisioningProfile: return "描述文件获取失败"
        case .signFailed: return "签名失败"
        }
    }
}
