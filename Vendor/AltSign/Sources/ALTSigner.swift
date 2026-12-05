//
//  ALTSigner.swift
//  AltSign
//

import Foundation
import SwiftBridge
#if os(macOS)
import CryptoKit
#endif


public final class ALTSigner: NSObject {

    // MARK: Properties

    public var team: ALTTeam
    public var certificate: ALTCertificate!
    private let keychainFingerprint: String?

    // MARK: Init

    public init(team: ALTTeam, certificate: ALTCertificate) {
        NSError.registerErrorProviders()
        self.team = team
        self.certificate = certificate
        self.keychainFingerprint = nil
        super.init()
    }

    #if os(macOS)
    public init(team: ALTTeam, keychainFingerprint: String) {
        NSError.registerErrorProviders()
        self.team = team
        self.keychainFingerprint = keychainFingerprint.uppercased()
        super.init()
    }
    #endif

    // MARK: Public API

    public func signApp(
        at appURL: URL,
        provisioningProfiles profiles: [ALTProvisioningProfile],
        completionHandler: @escaping (Bool, Error?) -> Void
    ) -> Progress {
        signApp(at: appURL, provisioningProfiles: profiles, appGroupsByBundleID: [:], completionHandler: completionHandler)
    }

    public func signApp(
        at appURL: URL,
        provisioningProfiles profiles: [ALTProvisioningProfile],
        appGroupsByBundleID: [String: [String]],
        completionHandler: @escaping (Bool, Error?) -> Void
    ) -> Progress {

        debugLog("[AltSign] ALTSigner.signApp called at URL: \(appURL.path)")
        debugLog("[AltSign] Provisioning profiles provided: \(profiles.map { "\($0.name) (\($0.bundleIdentifier))" })")

        let progress = Progress(totalUnitCount: 1)

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try self.performSigning(
                    appURL: appURL,
                    profiles: profiles,
                    appGroupsByBundleID: appGroupsByBundleID,
                    progress: progress
                )

                verboseLog("[AltSign] ALTSigner.signApp completed successfully for URL: \(appURL.path)")
                completionHandler(true, nil)
            } catch {
                verboseLog("[AltSign] ALTSigner.signApp failed with error: \(error)")
                completionHandler(false, error)
            }
        }

        return progress
    }
}

// MARK: - Core Signing Logic

private extension ALTSigner {

    func performSigning(
        appURL: URL,
        profiles: [ALTProvisioningProfile],
        appGroupsByBundleID: [String: [String]],
        progress: Progress
    ) throws {

        guard let application = ALTApplication(fileURL: appURL) else {
            debugLog("[AltSign] ALTSigner.performSigning error: Failed to parse ALTApplication at \(appURL.path)")
            throw NSError(
                domain: AltSignErrorDomain,
                code: ALTError.invalidApp.rawValue
            )
        }

        debugLog("[AltSign] ALTSigner.performSigning started for app: \(application.bundleIdentifier)")

        if let keychainFingerprint,
           keychainFingerprint.utf8.count != 40 || !keychainFingerprint.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) {
            throw NSError(domain: AltSignErrorDomain, code: ALTError.unknown.rawValue,
                          userInfo: [NSLocalizedDescriptionKey: "钥匙串签名证书指纹无效。"])
        }

        func profile(for app: ALTApplication) -> ALTProvisioningProfile? {
            for profile in profiles
            where profile.bundleIdentifier == app.bundleIdentifier {
                return profile
            }
            guard keychainFingerprint != nil else { return profiles.first }
            return profiles.filter { profile in
                profile.bundleIdentifier == "*" || (
                    profile.bundleIdentifier.hasSuffix(".*") &&
                    app.bundleIdentifier.hasPrefix(profile.bundleIdentifier.dropLast())
                )
            }.max { $0.bundleIdentifier.count < $1.bundleIdentifier.count }
        }

        var entitlementsByURL: [URL: String] = [:]

        func prepare(_ app: ALTApplication) throws {
            verboseLog("[AltSign] ALTSigner.prepare started for: \(app.bundleIdentifier)")

            guard let profile = profile(for: app) else {
                verboseLog("[AltSign] ALTSigner.prepare error: Missing provisioning profile for \(app.bundleIdentifier)")
                throw NSError(
                    domain: AltSignErrorDomain,
                    code: ALTError.missingProvisioningProfile.rawValue
                )
            }

            let requestedGroups = appGroupsByBundleID[app.bundleIdentifier]
            if let requestedGroups, !requestedGroups.isEmpty {
                let allowedGroups = profile.entitlements[ALTEntitlementAppGroups] as? [String] ?? []
                guard profile.bundleIdentifier == app.bundleIdentifier,
                      profile.teamIdentifier == team.identifier,
                      Set(requestedGroups).isSubset(of: allowedGroups) else {
                    throw NSError(
                        domain: AltSignErrorDomain,
                        code: ALTError.missingProvisioningProfile.rawValue,
                        userInfo: [NSLocalizedDescriptionKey: "Apple 描述文件未授权所选 App Group：\(app.bundleIdentifier)"]
                    )
                }
            }

            #if os(macOS)
            if let keychainFingerprint {
                guard profile.teamIdentifier == team.identifier,
                      profile.certificates.contains(where: { cert in
                          guard let data = cert.data else { return false }
                          let der: Data
                          if let pem = String(data: data, encoding: .utf8), pem.hasPrefix("-----BEGIN CERTIFICATE-----") {
                              let base64 = pem.split(whereSeparator: \.isNewline)
                                  .filter { !$0.hasPrefix("-----") }.joined()
                              guard let decoded = Data(base64Encoded: base64) else { return false }
                              der = decoded
                          } else {
                              der = data
                          }
                          return Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined() == keychainFingerprint
                      }) else {
                    throw NSError(
                        domain: AltSignErrorDomain,
                        code: ALTError.missingProvisioningProfile.rawValue,
                        userInfo: [NSLocalizedDescriptionKey: "描述文件不包含当前开发证书：\(app.bundleIdentifier)"]
                    )
                }
            }
            #endif

            let profileURL =
                app.fileURL.appendingPathComponent("embedded.mobileprovision")

            verboseLog("[AltSign] Writing mobileprovision to: \(profileURL.path)")
            try profile.data.write(to: profileURL)

            verboseLog("[AltSign] Original profile entitlements: \(profile.entitlements)")
            let applicationEntitlements = app.entitlements
            var filtered = profile.entitlements

            if keychainFingerprint != nil, profile.bundleIdentifier.hasSuffix("*"),
               let identifier = filtered[ALTEntitlementApplicationIdentifier] as? String,
               let separator = identifier.firstIndex(of: ".") {
                filtered[ALTEntitlementApplicationIdentifier] = String(identifier[...separator]) + app.bundleIdentifier
            }

            for (key, _) in profile.entitlements {
                if let applicationValue = applicationEntitlements[key] {
                    if key == ALTEntitlementKeychainAccessGroups {
                        guard let groups = applicationValue as? [String] else {
                            verboseLog("The app's keychain-access-groups entitlement is not an array of strings.")
                            continue
                        }
                        
                        filtered[key] = try groups.map { group in
                            guard let separator = group.firstIndex(of: ".") else {
                                throw NSError(
                                    domain: AltSignErrorDomain,
                                    code: ALTError.invalidApp.rawValue,
                                    userInfo: [NSLocalizedFailureReasonErrorKey: "The keychain access group '\(group)' does not contain a Team ID prefix."]
                                )
                            }
                            
                            return profile.teamIdentifier + group[separator...]
                        }
                    }
                } else if key != ALTEntitlementApplicationIdentifier &&
                            key != ALTEntitlementTeamIdentifier &&
                            key != ALTEntitlementGetTaskAllow {
                    filtered.removeValue(forKey: key)
                }
            }

            if let requestedGroups {
                filtered[ALTEntitlementAppGroups] = requestedGroups.isEmpty ? nil : requestedGroups
            }

            verboseLog("[AltSign] Filtered entitlements for signing: \(filtered)")

            let stringKeyed = Dictionary(uniqueKeysWithValues: filtered.map { ($0.key.rawValue, $0.value) })
            let plist = try PropertyListSerialization.data(
                fromPropertyList: stringKeyed,
                format: .xml,
                options: 0
            )

            guard let string = String(data: plist, encoding: .utf8) else {
                verboseLog("[AltSign] ALTSigner.prepare error: Failed to convert plist data to XML string")
                throw NSError(
                    domain: AltSignErrorDomain,
                    code: ALTError.unknown.rawValue
                )
            }

            verboseLog("[AltSign] Prepared Entitlements XML:\n\(string)")

            entitlementsByURL[
                app.fileURL.resolvingSymlinksInPath()
            ] = string
        }

        try prepare(application)

        for ext in application.appExtensions {
            verboseLog("[AltSign] Found app extension: \(ext.bundleIdentifier) at \(ext.fileURL.path)")
            try prepare(ext)
        }

        #if os(macOS)
        if let keychainFingerprint {
            try signWithKeychain(application.fileURL, fingerprint: keychainFingerprint, entitlements: entitlementsByURL, progress: progress)
            return
        }
        #endif

        // ---- LDID SIGNING VIA NATIVE BRIDGE ----

        guard let certificate else {
            throw NSError(domain: AltSignErrorDomain, code: ALTError.unknown.rawValue)
        }
        let keyData = try certificate.unencryptedP12Data()
        
        verboseLog("[AltSign] Invoking LdidBridge.sign for appPath: \(application.fileURL.path)")
        try LdidBridge.sign(
            appPath: application.fileURL.path,
            keyData: keyData,
            entitlementProvider: { path in
                let url: URL

                if path.isEmpty {
                    url = application.fileURL
                } else {
                    url = application.fileURL
                        .appendingPathComponent(path)
                }

                let xml = entitlementsByURL[
                    url.resolvingSymlinksInPath()
                ] ?? ""
                verboseLog("[AltSign] Ldid entitlementProvider queried path: '\(path)', returning xml (length: \(xml.count))")
                return xml
            },
            progress: {
                progress.completedUnitCount += 1
            }
        )
    }
}

#if os(macOS)
private extension ALTSigner {
    func signWithKeychain(
        _ appURL: URL,
        fingerprint: String,
        entitlements: [URL: String],
        progress: Progress
    ) throws {
        let fileManager = FileManager.default
        let workURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: workURL, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: workURL) }

        var enumerationError: Error?
        let fileKeys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let enumerator = fileManager.enumerator(at: appURL, includingPropertiesForKeys: Array(fileKeys), errorHandler: { _, error in
            enumerationError = error
            return false
        }) else {
            throw NSError(domain: AltSignErrorDomain, code: ALTError.invalidApp.rawValue)
        }
        var libraries: [URL] = []
        var bundles: [URL] = []

        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: fileKeys)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }

            switch url.pathExtension.lowercased() {
            case "framework" where values.isDirectory == true, "dylib" where values.isRegularFile == true:
                libraries.append(url)
            case "app" where values.isDirectory == true, "appex" where values.isDirectory == true:
                bundles.append(url)
            default:
                break
            }
        }
        if let enumerationError { throw enumerationError }

        func innerFirst(_ first: URL, _ second: URL) -> Bool {
            let firstDepth = first.pathComponents.count
            let secondDepth = second.pathComponents.count
            return firstDepth == secondDepth ? first.path < second.path : firstDepth > secondDepth
        }

        let logURL = workURL.appendingPathComponent("codesign.log")
        let plistURL = workURL.appendingPathComponent("entitlements.plist")
        let commonArguments = ["--force", "--sign", fingerprint, "--generate-entitlement-der", "--timestamp=none"]
        let targets = libraries.sorted(by: innerFirst) + bundles.sorted(by: innerFirst) + [appURL]
        progress.totalUnitCount = Int64(targets.count + 1)

        for target in targets {
            var arguments = commonArguments
            if ["app", "appex"].contains(target.pathExtension.lowercased()) {
                guard let plist = entitlements[target.resolvingSymlinksInPath()] else {
                    throw NSError(
                        domain: AltSignErrorDomain,
                        code: ALTError.missingProvisioningProfile.rawValue,
                        userInfo: [NSLocalizedDescriptionKey: "缺少组件的描述文件：\(target.lastPathComponent)"]
                    )
                }
                try Data(plist.utf8).write(to: plistURL)
                arguments += ["--entitlements", plistURL.path]
            }
            try runCodesign(arguments + [target.path], target: target, logURL: logURL)
            progress.completedUnitCount += 1
        }

        try runCodesign(["--verify", "--deep", "--strict"] + targets.map(\.path), target: appURL, logURL: logURL)
        progress.completedUnitCount += 1
    }

    func runCodesign(_ arguments: [String], target: URL, logURL: URL) throws {
        try Data().write(to: logURL)
        let output = try FileHandle(forWritingTo: logURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        if finished.wait(timeout: .now() + 60) == .timedOut, process.isRunning {
            process.terminate()
            throw NSError(
                domain: AltSignErrorDomain,
                code: ALTError.unknown.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "\(target.lastPathComponent) 签名超时，请检查 macOS 是否正在等待钥匙串授权。"]
            )
        }

        guard process.terminationStatus == 0 else {
            var message = "\(target.lastPathComponent) 签名工具退出，状态 \(process.terminationStatus)。"
            if let diagnostic = (try? String(contentsOf: logURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
               !diagnostic.isEmpty {
                message = diagnostic
            }
            throw NSError(
                domain: AltSignErrorDomain,
                code: ALTError.invalidApp.rawValue,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
    }
}
#endif
