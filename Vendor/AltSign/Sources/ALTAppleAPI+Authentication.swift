//
//  ALTAppleAPI+Authentication.swift
//  AltSign
//
//  Created by Riley Testut on 8/15/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation
import OSLog
import SwiftBridge

private struct GrandSlamRoute {
    var service: URL
    var requestTrustedCode: URL
    var validateTrustedCode: URL
    var appTokenClaim: (deviceDescription: String, userAgent: String)?

    var usesLocalCompatibility: Bool { appTokenClaim != nil }

    static let legacy = GrandSlamRoute(
        service: URL(string: "https://gsa.apple.com/grandslam/GsService2")!,
        requestTrustedCode: URL(string: "https://gsa.apple.com/auth/verify/trusteddevice")!,
        validateTrustedCode: URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!,
        appTokenClaim: nil
    )
}

private final class GrandSlamSessionDelegate: NSObject, URLSessionTaskDelegate {
    private static let logger = Logger(subsystem: "com.worktracker.signing", category: "AppleAuthentication")
    private let stage: ALTAuthenticationHTTPError.Stage?

    init(stage: ALTAuthenticationHTTPError.Stage?) {
        self.stage = stage
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let stage, let transaction = metrics.transactionMetrics.last,
              let response = transaction.response as? HTTPURLResponse, response.statusCode == 503 else { return }
        let proxy = transaction.isProxyConnection
        let appleServerHeader = response.value(forHTTPHeaderField: "Server")?.caseInsensitiveCompare("Apple") == .orderedSame
        let hasRetryAfter = response.value(forHTTPHeaderField: "Retry-After") != nil
        let mediaType = response.mimeType ?? ""
        let responseFormat = mediaType == "text/html" ? "html" : "other"
        Self.logger.notice("Apple sign-in HTTP 503: stage=\(stage.rawValue, privacy: .public) proxied=\(proxy, privacy: .public) appleServerHeader=\(appleServerHeader, privacy: .public) retryAfterPresent=\(hasRetryAfter, privacy: .public) responseFormat=\(responseFormat, privacy: .public)")
    }
}

public struct ALTAuthenticationHTTPError: LocalizedError {
    public enum Stage: String {
        case lookup
        case signIn
        case passwordProof
        case developerToken
        case authentication
    }

    public let stage: Stage
    public let statusCode: Int
    public let retryAfterSeconds: Int?

    init(stage: Stage, response: HTTPURLResponse) {
        self.stage = stage
        self.statusCode = response.statusCode
        self.retryAfterSeconds = ALTAuthenticationRetryPolicy.retryAfterSeconds(
            response.value(forHTTPHeaderField: "Retry-After")
        )
    }

    public var errorDescription: String? {
        "Apple authentication (\(stage.rawValue)) returned HTTP \(statusCode)."
    }
}

enum ALTAuthenticationRetryPolicy {
    private static let backoff: [TimeInterval] = [1, 2, 4, 8]
    static let waitBudget: TimeInterval = 20

    static func retryAfterSeconds(_ header: String?, now: Date = Date()) -> Int? {
        guard let value = header?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if let seconds = Int(value), seconds >= 0 { return seconds }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss z", "EEEE, dd-MMM-yy HH:mm:ss z", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                return Int(exactly: max(0, date.timeIntervalSince(now).rounded(.up)))
            }
        }
        return nil
    }

    static func delay(stage: ALTAuthenticationHTTPError.Stage, statusCode: Int,
                      retryAfterSeconds: Int?, attempt: Int, remainingWait: TimeInterval) -> TimeInterval? {
        guard stage == .lookup || stage == .signIn,
              [500, 502, 503, 504].contains(statusCode), backoff.indices.contains(attempt) else { return nil }
        let serverDelay = TimeInterval(retryAfterSeconds ?? 0)
        let delay = max(backoff[attempt], serverDelay)
        return delay <= remainingWait ? delay : nil
    }

    static func passwordProofRestartDelay(for error: Error) -> TimeInterval? {
        guard let failure = error as? ALTAuthenticationHTTPError,
              failure.stage == .passwordProof, failure.statusCode == 503 else { return nil }
        let delay = max(2, TimeInterval(failure.retryAfterSeconds ?? 0))
        return delay <= waitBudget ? delay : nil
    }
}

public extension ALTAppleAPI
{
    @objc func authenticate(appleID unsanitizedAppleID: String,
                            password: String,
                            anisetteData: ALTAnisetteData,
                            xcodeVersion: String,
                            verificationHandler: ((@escaping (String?) -> Void) -> Void)?,
                            completionHandler: @escaping (ALTAccount?, ALTAppleAPISession?, Error?) -> Void) {
        authenticate(appleID: unsanitizedAppleID, password: password, anisetteData: anisetteData, xcodeVersion: xcodeVersion,
                     anisetteDataRefreshHandler: nil, verificationHandler: verificationHandler, completionHandler: completionHandler)
    }

    func authenticate(appleID: String,
                      password: String,
                      anisetteData: ALTAnisetteData,
                      xcodeVersion: String,
                      anisetteDataRefreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                      verificationHandler: ((@escaping (String?) -> Void) -> Void)?,
                      completionHandler: @escaping (ALTAccount?, ALTAppleAPISession?, Error?) -> Void) {
        authenticateAttempt(appleID: appleID, password: password, anisetteData: anisetteData, xcodeVersion: xcodeVersion,
                            route: .legacy, anisetteDataRefreshHandler: anisetteDataRefreshHandler, verificationHandler: verificationHandler,
                            twoFactorVerified: false, completionHandler: completionHandler)
    }

    func authenticate(appleID: String,
                      password: String,
                      anisetteData: ALTAnisetteData,
                      xcodeVersion: String,
                      appTokenDeviceDescription: String,
                      appTokenUserAgent: String,
                      anisetteDataRefreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                      verificationHandler: ((@escaping (String?) -> Void) -> Void)?,
                      completionHandler: @escaping (ALTAccount?, ALTAppleAPISession?, Error?) -> Void) {
        fetchLocalCompatibilityRoute(anisetteData: anisetteData,
                                     appTokenClaim: (appTokenDeviceDescription, appTokenUserAgent)) { result in
            switch result {
            case let .failure(error):
                completionHandler(nil, nil, error)
            case let .success(route):
                self.authenticateAttempt(appleID: appleID, password: password, anisetteData: anisetteData, xcodeVersion: xcodeVersion,
                                         route: route, anisetteDataRefreshHandler: anisetteDataRefreshHandler,
                                         verificationHandler: verificationHandler, twoFactorVerified: false,
                                         completionHandler: completionHandler)
            }
        }
    }

    private func authenticateAttempt(appleID unsanitizedAppleID: String,
                                     password: String,
                                     anisetteData: ALTAnisetteData,
                                     xcodeVersion: String,
                                     route: GrandSlamRoute,
                                     anisetteDataRefreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                                     verificationHandler: ((@escaping (String?) -> Void) -> Void)?,
                                     twoFactorVerified: Bool,
                                     didRestartPasswordProof: Bool = false,
                                     completionHandler: @escaping (ALTAccount?, ALTAppleAPISession?, Error?) -> Void) {
        // Authenticating only works with lowercase email address, even if Apple ID contains capital letters.
        let sanitizedAppleID = unsanitizedAppleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        debugLog("[AltSign] Starting Apple authentication")

        do {
            let clientDictionary = makeAuthenticationClientDictionary(anisetteData, route: route)

            let context = GSAContext(username: sanitizedAppleID, password: password)
            guard let publicKey = context.start() else {
                verboseLog("[AltSign] Failed to start GSAContext / generate public key A")
                throw ALTAppleAPIError.authenticationHandshakeFailed
            }

            let parameters = [
                "A2k": publicKey,
                "cpd": clientDictionary,
                "ps": ["s2k", "s2k_fo"],
                "o": "init",
                "u": sanitizedAppleID
            ] as [String: Any]

            debugLog("[AltSign] Sending authentication 'init' request...")
            sendAuthenticationRequest(parameters: parameters, anisetteData: anisetteData, route: route) { result in
                do {
                    let responseDictionary = try result.get()

                    guard let c = responseDictionary["c"] as? String,
                          let salt = responseDictionary["s"] as? Data,
                          let iterations = responseDictionary["i"] as? Int,
                          let serverPublicKey = responseDictionary["B"] as? Data
                    else {
                        throw ALTServerError.badServerResponse(reason: "Auth init response missing c/s/i/B parameters", jsonPayload: "")
                    }

                    context.salt = salt
                    context.serverPublicKey = serverPublicKey

                    let sp = responseDictionary["sp"] as? String
                    let isHexadecimal = (sp == "s2k_fo")

                    guard let verificationMessage = context.makeVerificationMessage(iterations: iterations, isHexadecimal: isHexadecimal) else {
                        verboseLog("[AltSign] Failed to generate verification message M1")
                        throw ALTAppleAPIError.authenticationHandshakeFailed
                    }

                    let parameters = [
                        "c": c,
                        "cpd": clientDictionary,
                        "M1": verificationMessage,
                        "o": "complete",
                        "u": sanitizedAppleID
                    ] as [String: Any]

                    debugLog("[AltSign] Sending authentication 'complete' request...")
                    self.sendAuthenticationRequest(parameters: parameters, anisetteData: anisetteData, route: route) { result in
                        do {
                            let responseDictionary = try result.get()

                            guard let serverVerificationMessage = responseDictionary["M2"] as? Data,
                                  let serverDictionary = responseDictionary["spd"] as? Data,
                                  let statusDictionary = responseDictionary["Status"] as? [String: Any]
                            else {
                                throw ALTServerError.badServerResponse(reason: "Auth complete response missing M2/spd/Status parameters", jsonPayload: "")
                            }

                            guard context.verifyServerVerificationMessage(serverVerificationMessage) else {
                                verboseLog("[AltSign] Server verification message M2 failed validation!")
                                throw ALTAppleAPIError.authenticationHandshakeFailed
                            }
                            verboseLog("[AltSign] Server verification message M2 validated successfully.")

                            guard let decryptedData = serverDictionary.decryptedCBC(context: context) else {
                                verboseLog("[AltSign] Failed to decrypt server dictionary (spd)")
                                throw ALTAppleAPIError.authenticationHandshakeFailed
                            }
                            verboseLog("[AltSign] Decrypted server dictionary successfully.")

                            guard let decryptedDictionary = self.parsePlistOrJSON(decryptedData) else {
                                throw ALTServerError.invalidResponseFormat(rawPayload: "")
                            }

                            guard let dsid = (decryptedDictionary["adsid"] as? String) ?? (decryptedDictionary["dsid"] as? CustomStringConvertible)?.description,
                                  let idmsToken = (decryptedDictionary["GsIdmsToken"] as? String) ?? (decryptedDictionary["idmsToken"] as? String)
                            else {
                                throw ALTServerError.missingKey(key: "adsid/GsIdmsToken", jsonPayload: "")
                            }

                            context.dsid = dsid

                            let authType = (statusDictionary["au"] as? String) ?? (responseDictionary["au"] as? String)
                            // GrandSlam now sometimes pushes the trusted-device code automatically.
                            let codeAlreadySent = (authType ?? "").isEmpty && (statusDictionary["hsc"] as? Int) == 409
                            let trustedDevice = authType == "trustedDeviceSecondaryAuth" || authType == "trustedDevice"
                            let sms = authType == "secondaryAuth" || authType == "sms" || authType == "phone"
                            if codeAlreadySent || trustedDevice || sms {
                                guard let verificationHandler else { throw ALTAppleAPIError.requiresTwoFactorAuthentication }
                                guard !twoFactorVerified else {
                                    throw ALTServerError.badServerResponse(reason: "Apple requested two-factor verification again after accepting the code", jsonPayload: "")
                                }

                                let resumeAuthentication: (Result<Void, Error>) -> Void = { result in
                                    do {
                                        try result.get()
                                        self.refreshAuthenticationAnisette(anisetteData, using: anisetteDataRefreshHandler) { result in
                                            switch result {
                                            case let .failure(error):
                                                completionHandler(nil, nil, error)
                                            case let .success(refreshedData):
                                                self.authenticateAttempt(appleID: unsanitizedAppleID, password: password, anisetteData: refreshedData,
                                                                         xcodeVersion: xcodeVersion, route: route, anisetteDataRefreshHandler: anisetteDataRefreshHandler,
                                                                         verificationHandler: verificationHandler, twoFactorVerified: true, completionHandler: completionHandler)
                                            }
                                        }
                                    } catch {
                                        completionHandler(nil, nil, error)
                                    }
                                }

                                if sms {
                                    self.requestSMSTwoFactorCode(dsid: dsid, idmsToken: idmsToken, anisetteData: anisetteData, xcodeVersion: xcodeVersion,
                                                                 route: route,
                                                                 anisetteDataRefreshHandler: anisetteDataRefreshHandler,
                                                                 verificationHandler: verificationHandler, completionHandler: resumeAuthentication)
                                } else {
                                    self.requestTrustedDeviceTwoFactorCode(dsid: dsid, idmsToken: idmsToken, anisetteData: anisetteData, xcodeVersion: xcodeVersion,
                                                                           route: route,
                                                                           codeAlreadySent: codeAlreadySent, anisetteDataRefreshHandler: anisetteDataRefreshHandler,
                                                                           verificationHandler: verificationHandler, completionHandler: resumeAuthentication)
                                }
                            } else {
                                guard let sessionKey = decryptedDictionary["sk"] as? Data,
                                      let c = decryptedDictionary["c"] as? Data
                                else { throw ALTServerError.missingKey(key: "sk/c", jsonPayload: "") }

                                context.sessionKey = sessionKey

                                let app = "com.apple.gs.xcode.auth"
                                guard let checksum = context.makeChecksum(appName: app) else { throw ALTAppleAPIError.authenticationHandshakeFailed }

                                self.refreshAuthenticationAnisette(anisetteData, using: anisetteDataRefreshHandler) { result in
                                    do {
                                        let refreshedData = try result.get()
                                        let sessionData: ALTAnisetteData
                                        if let claim = route.appTokenClaim {
                                            let copy = refreshedData.copy() as! ALTAnisetteData
                                            copy.deviceDescription = claim.deviceDescription
                                            copy.userAgent = claim.userAgent
                                            sessionData = copy
                                        } else {
                                            sessionData = refreshedData
                                        }
                                        let parameters = [
                                            "app": [app],
                                            "c": c,
                                            "checksum": checksum,
                                            "cpd": self.makeAuthenticationClientDictionary(refreshedData, route: route),
                                            "o": "apptokens",
                                            "t": idmsToken,
                                            "u": dsid
                                        ] as [String: Any]

                                        self.fetchAuthToken(app: app, parameters: parameters, context: context, anisetteData: sessionData, route: route) { result in
                                            switch result {
                                            case let .failure(error): completionHandler(nil, nil, error)
                                            case let .success(token):
                                                let session = ALTAppleAPISession(dsid: dsid, authToken: token, anisetteData: sessionData,
                                                                                xcodeVersion: route.usesLocalCompatibility ? Self.grandSlamXcodeVersion : xcodeVersion)
                                                self.fetchAccount(session: session) { result in
                                                    switch result {
                                                    case let .failure(error): completionHandler(nil, nil, error)
                                                    case let .success(account): completionHandler(account, session, nil)
                                                    }
                                                }
                                            }
                                        }
                                    } catch {
                                        completionHandler(nil, nil, error)
                                    }
                                }
                            }
                        } catch {
                            guard !twoFactorVerified, !didRestartPasswordProof,
                                  let refresh = anisetteDataRefreshHandler,
                                  let delay = ALTAuthenticationRetryPolicy.passwordProofRestartDelay(for: error) else {
                                completionHandler(nil, nil, error)
                                return
                            }

                            // Start a new handshake with fresh device authentication. The old proof is tied to its challenge.
                            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) {
                                refresh { result in
                                    switch result {
                                    case let .success(refreshedData):
                                        self.authenticateAttempt(appleID: unsanitizedAppleID, password: password,
                                                                 anisetteData: refreshedData, xcodeVersion: xcodeVersion,
                                                                 route: route, anisetteDataRefreshHandler: refresh,
                                                                 verificationHandler: verificationHandler, twoFactorVerified: false,
                                                                 didRestartPasswordProof: true, completionHandler: completionHandler)
                                    case let .failure(refreshError):
                                        completionHandler(nil, nil, refreshError)
                                    }
                                }
                            }
                        }
                    }
                } catch {
                    completionHandler(nil, nil, error)
                }
            }
        } catch {
            completionHandler(nil, nil, error)
        }
    }
}

private extension ALTAppleAPI {
    func fetchLocalCompatibilityRoute(anisetteData: ALTAnisetteData, appTokenClaim: (String, String),
                                      completion: @escaping (Result<GrandSlamRoute, Error>) -> Void) {
        let lookup = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!
        guard let userAgent = anisetteData.userAgent, !userAgent.isEmpty else {
            completion(.failure(ALTAppleAPIError.invalidAnisetteData))
            return
        }

        var request = URLRequest(url: lookup)
        request.allHTTPHeaderFields = localGrandSlamHeaders(deviceDescription: anisetteData.deviceDescription, userAgent: userAgent)
        sendGrandSlamRequest(request, retrying: .lookup) { data, response, error in
            do {
                if let error { throw error }
                guard let response = response as? HTTPURLResponse else {
                    throw ALTServerError.badServerResponse(reason: "Apple endpoint lookup returned no HTTP response", jsonPayload: "")
                }
                guard (200..<300).contains(response.statusCode) else {
                    throw ALTAuthenticationHTTPError(stage: .lookup, response: response)
                }
                guard let data, let payload = self.parsePlistOrJSON(data),
                      let urls = payload["urls"] as? [String: Any],
                      let service = self.grandSlamEndpoint(urls["gsService"]),
                      let requestCode = self.grandSlamEndpoint(urls["trustedDeviceSecondaryAuth"]),
                      let validateCode = self.grandSlamEndpoint(urls["validateCode"]) else {
                    throw ALTServerError.badServerResponse(reason: "Apple endpoint lookup is missing valid authentication URLs", jsonPayload: "")
                }

                completion(.success(GrandSlamRoute(service: service, requestTrustedCode: requestCode,
                                                    validateTrustedCode: validateCode, appTokenClaim: appTokenClaim)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func grandSlamEndpoint(_ value: Any?) -> URL? {
        guard let value = value as? String,
              let url = URL(string: value),
              url.scheme == "https",
              let host = url.host, ["gsa.apple.com", "gsd.apple.com"].contains(host),
              url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        return url
    }

    func localGrandSlamHeaders(deviceDescription: String, userAgent: String) -> [String: String] {
        [
            "Content-Type": "text/xml",
            "Accept": "text/x-xml-plist",
            "X-MMe-Client-Info": deviceDescription,
            "User-Agent": userAgent,
            "X-Xcode-Version": Self.grandSlamXcodeVersion,
            "X-Apple-App-Info": "com.apple.gs.xcode.auth",
            "Connection": "close"
        ]
    }

    static let grandSlamXcodeVersion = "27.0 (27A5218g)"

    func makeAuthenticationClientDictionary(_ anisetteData: ALTAnisetteData, route: GrandSlamRoute) -> [String: Any] {
        if anisetteData.userAgent != nil {
            var parameters = [
                "bootstrap": "true",
                "icscrec": "true",
                "pbe": "false",
                "prkgen": "true",
                "svct": "iCloud",
                "loc": "en_US",
                "X-Apple-I-MD": anisetteData.oneTimePassword,
                "X-Apple-I-MD-M": anisetteData.machineID,
                "X-Mme-Device-Id": anisetteData.deviceUniqueIdentifier
            ]
            if route.usesLocalCompatibility {
                parameters["X-Apple-I-MD-LU"] = anisetteData.localUserID
                parameters["X-Apple-I-MD-RINFO"] = String(anisetteData.routingInfo)
                parameters["X-Apple-I-SRL-NO"] = anisetteData.deviceSerialNumber
                parameters["X-Apple-I-Client-Time"] = dateFormatter.string(from: anisetteData.date)
                parameters["X-Apple-Locale"] = anisetteData.locale.sanitizedIdentifier
                parameters["X-Apple-I-TimeZone"] = anisetteData.timeZone.abbreviation() ?? "UTC"
            }
            return parameters
        }

        return [
            "bootstrap": true,
            "icscrec": true,
            "loc": anisetteData.locale.sanitizedIdentifier,
            "pbe": false,
            "prkgen": true,
            "svct": "iCloud",
            "X-Apple-I-Client-Time": dateFormatter.string(from: anisetteData.date),
            "X-Apple-Locale": anisetteData.locale.sanitizedIdentifier,
            "X-Apple-I-TimeZone": anisetteData.timeZone.abbreviation() ?? "PST",
            "X-Apple-I-MD": anisetteData.oneTimePassword,
            "X-Apple-I-MD-LU": anisetteData.localUserID,
            "X-Apple-I-MD-M": anisetteData.machineID,
            "X-Apple-I-MD-RINFO": anisetteData.routingInfo,
            "X-Mme-Device-Id": anisetteData.deviceUniqueIdentifier,
            "X-Apple-I-SRL-NO": anisetteData.deviceSerialNumber
        ]
    }


    func refreshAuthenticationAnisette(_ anisetteData: ALTAnisetteData,
                                        using refreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                                        completion: @escaping (Result<ALTAnisetteData, Error>) -> Void) {
        guard let refreshHandler else {
            completion(.success(anisetteData))
            return
        }
        refreshHandler { result in
            completion(result.flatMap { refreshedData in
                guard refreshedData.deviceUniqueIdentifier == anisetteData.deviceUniqueIdentifier,
                      refreshedData.localUserID == anisetteData.localUserID,
                      refreshedData.deviceDescription == anisetteData.deviceDescription,
                      refreshedData.userAgent == anisetteData.userAgent else {
                    return .failure(ALTAppleAPIError.invalidAnisetteData)
                }
                return .success(refreshedData)
            })
        }
    }

    func fetchAuthToken(app: String, parameters: [String: Any], context: GSAContext, anisetteData: ALTAnisetteData,
                        route: GrandSlamRoute, completionHandler: @escaping (Result<String, Error>) -> Void) {
        sendAuthenticationRequest(parameters: parameters, anisetteData: anisetteData, route: route) { result in
            do {
                let responseDictionary = try result.get()

                guard let encryptedToken = responseDictionary["et"] as? Data else {
                    throw ALTServerError.missingKey(key: "et", jsonPayload: "")
                }
                guard let token = encryptedToken.decryptedGCM(context: context) else { throw ALTAppleAPIError.authenticationHandshakeFailed }

                guard let tokensDictionary = self.parsePlistOrJSON(token) else {
                    throw ALTServerError.invalidResponseFormat(rawPayload: "")
                }

                guard let appTokens = tokensDictionary["t"] as? [String: Any],
                      let tokens = appTokens[app] as? [String: Any],
                      let authToken = tokens["token"] as? String
                else { throw ALTServerError.missingKey(key: "t/\(app)/token", jsonPayload: "") }

                completionHandler(.success(authToken))
            } catch {
                completionHandler(.failure(error))
            }
        }
    }

    func requestTrustedDeviceTwoFactorCode(dsid: String,
                                           idmsToken: String,
                                           anisetteData: ALTAnisetteData,
                                           xcodeVersion: String,
                                           route: GrandSlamRoute,
                                           codeAlreadySent: Bool,
                                           anisetteDataRefreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                                           verificationHandler: @escaping (@escaping (String?) -> Void) -> Void,
                                           completionHandler: @escaping (Result<Void, Error>) -> Void) {
        func submitCode(_ verificationCode: String?) {
            guard let verificationCode else {
                completionHandler(.failure(ALTAppleAPIError.requiresTwoFactorAuthentication))
                return
            }

            refreshAuthenticationAnisette(anisetteData, using: anisetteDataRefreshHandler) { result in
                do {
                    let refreshedData = try result.get()
                    var request = self.makeTwoFactorCodeRequest(url: route.validateTrustedCode, dsid: dsid, idmsToken: idmsToken, anisetteData: refreshedData,
                                                                xcodeVersion: xcodeVersion, route: route)
                    request.setValue(verificationCode, forHTTPHeaderField: "security-code")

                    self.sendGrandSlamRequest(request) { data, response, error in
                        do {
                            let httpResponse = try self.checkTwoFactorResponse(data: data, response: response, error: error)
                            if httpResponse.value(forHTTPHeaderField: "X-Apple-PE-Token") == nil,
                               data.flatMap(self.parsePlistOrJSON) == nil {
                                throw ALTServerError.badServerResponse(reason: "Apple returned no verification result", jsonPayload: "")
                            }
                            completionHandler(.success(()))
                        } catch {
                            completionHandler(.failure(error))
                        }
                    }
                } catch {
                    completionHandler(.failure(error))
                }
            }
        }

        if codeAlreadySent {
            verificationHandler(submitCode)
            return
        }

        let request = makeTwoFactorCodeRequest(url: route.requestTrustedCode, dsid: dsid, idmsToken: idmsToken, anisetteData: anisetteData,
                                               xcodeVersion: xcodeVersion, route: route)
        sendGrandSlamRequest(request) { data, response, error in
            do {
                _ = try self.checkTwoFactorResponse(data: data, response: response, error: error)
                verificationHandler(submitCode)
            } catch {
                completionHandler(.failure(error))
            }
        }
    }

    func checkTwoFactorResponse(data: Data?, response: URLResponse?, error: Error?) throws -> HTTPURLResponse {
        if let error { throw error }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ALTServerError.badServerResponse(reason: "Missing Apple verification HTTP response", jsonPayload: "")
        }

        if let payload = data.flatMap(parsePlistOrJSON) {
            let status = payload["Status"] as? [String: Any] ?? payload
            if let errors = payload["serviceErrors"] as? [[String: Any]],
               errors.contains(where: { ($0["code"] as? String) == "-21669" || ($0["code"] as? Int) == -21669 }) {
                throw ALTAppleAPIError.incorrectVerificationCode
            }
            if let errorCode = status["ec"] as? Int, errorCode != 0 {
                if errorCode == -21669 { throw ALTAppleAPIError.incorrectVerificationCode }
                let message = status["em"] as? String ?? "Apple verification failed"
                throw NSError(domain: ALTUnderlyingAppleAPIErrorDomain, code: errorCode, userInfo: [NSLocalizedDescriptionKey: "\(message) (\(errorCode))"])
            }
        }

        if httpResponse.statusCode == 429 { throw ALTAppleAPIError.rateLimited }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ALTServerError.badServerResponse(reason: "Apple verification returned HTTP \(httpResponse.statusCode)", jsonPayload: "")
        }
        return httpResponse
    }

    func requestSMSTwoFactorCode(dsid: String,
                                 idmsToken: String,
                                 anisetteData: ALTAnisetteData,
                                 xcodeVersion: String,
                                 route: GrandSlamRoute,
                                 anisetteDataRefreshHandler: ((@escaping (Result<ALTAnisetteData, Error>) -> Void) -> Void)?,
                                 verificationHandler: @escaping (@escaping (String?) -> Void) -> Void,
                                 completionHandler: @escaping (Result<Void, Error>) -> Void) {
        let requestURL = URL(string: route.usesLocalCompatibility ? "https://gsa.apple.com/auth/verify/phone" : "https://gsa.apple.com/auth/verify/phone/put?mode=sms")!
        let verifyURL = URL(string: route.usesLocalCompatibility ? "https://gsa.apple.com/auth/verify/phone/securitycode" : "https://gsa.apple.com/auth/verify/phone/securitycode?referrer=/auth/verify/phone/put")!

        var request = makeTwoFactorCodeRequest(url: requestURL, dsid: dsid, idmsToken: idmsToken, anisetteData: anisetteData,
                                               xcodeVersion: xcodeVersion, route: route)

        do {
            if route.usesLocalCompatibility {
                request.httpMethod = "PUT"
                try setSMSVerificationBody(on: &request, code: nil)
            } else {
                request.httpMethod = "POST"
                let body = ["serverInfo": ["phoneNumber.id": "1"]]
                request.httpBody = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
            }
        } catch {
            verboseLog("[AltSign] requestSMSTwoFactorCode serialization failed: \(error)")
            completionHandler(.failure(error))
            return
        }

        sendGrandSlamRequest(request) { data, response, error in
            do {
                _ = try self.checkTwoFactorResponse(data: data, response: response, error: error)
                verificationHandler { verificationCode in
                    guard let verificationCode else {
                        completionHandler(.failure(ALTAppleAPIError.requiresTwoFactorAuthentication))
                        return
                    }

                    self.refreshAuthenticationAnisette(anisetteData, using: anisetteDataRefreshHandler) { result in
                        do {
                            let refreshedData = try result.get()
                            var request = self.makeTwoFactorCodeRequest(url: verifyURL, dsid: dsid, idmsToken: idmsToken, anisetteData: refreshedData,
                                                                        xcodeVersion: xcodeVersion, route: route)
                            request.httpMethod = "POST"

                            if route.usesLocalCompatibility {
                                try self.setSMSVerificationBody(on: &request, code: verificationCode)
                            } else {
                                let body = [
                                    "securityCode.code": verificationCode,
                                    "serverInfo": ["mode": "sms", "phoneNumber.id": "1"]
                                ] as [String: Any]
                                request.httpBody = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
                            }

                            self.sendGrandSlamRequest(request) { data, response, error in
                                do {
                                    let httpResponse = try self.checkTwoFactorResponse(data: data, response: response, error: error)
                                    guard route.usesLocalCompatibility || httpResponse.value(forHTTPHeaderField: "X-Apple-PE-Token") != nil else {
                                        throw ALTAppleAPIError.incorrectVerificationCode
                                    }
                                    completionHandler(.success(()))
                                } catch {
                                    completionHandler(.failure(error))
                                }
                            }
                        } catch {
                            completionHandler(.failure(error))
                        }
                    }
                }
            } catch {
                completionHandler(.failure(error))
            }
        }
    }

    func setSMSVerificationBody(on request: inout URLRequest, code: String?) throws {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["phoneNumber": ["id": 1], "mode": "sms"]
        if let code {
            body["securityCode"] = ["code": code]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }

    public func fetchAccount(
        session: ALTAppleAPISession,
        completionHandler: @escaping (Result<ALTAccount, Error>) -> Void
    ) {
        let url = URL(string: "viewDeveloper.action", relativeTo: self.baseURL)!

        self.sendRequest(url: url,
                         additionalParameters: nil,
                         session: session,
                         team: nil) { responseDictionary, requestError in
            do {
                if let requestError {
                    verboseLog("[AltSign] fetchAccount request failed: \(requestError)")
                }

                guard let responseDictionary = responseDictionary else {
                    if let requestError { throw requestError }
                    throw ALTAppleAPIError.unknown
                }

                var processError: Error?

                guard let account = self.processResponse(
                    responseDictionary,
                    parseHandler: {
                        guard let dictionary =
                            responseDictionary["developer"] as? [String: Any]
                        else { return nil }
                        return ALTAccount(responseDictionary: dictionary)
                    },
                    resultCodeHandler: nil,
                    error: &processError
                ) as? ALTAccount else {
                    verboseLog("[AltSign] fetchAccount parsing response failed: \(processError ?? ALTAppleAPIError.unknown)")
                    throw processError ?? ALTAppleAPIError.unknown
                }

                verboseLog("[AltSign] fetchAccount succeeded")
                completionHandler(.success(account))

            } catch {
                completionHandler(.failure(error))
            }
        }
    }
}

private extension ALTAppleAPI {
    func sendGrandSlamRequest(_ request: URLRequest, tracking stage: ALTAuthenticationHTTPError.Stage? = nil,
                              completion: @escaping (Data?, URLResponse?, Error?) -> Void) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: configuration, delegate: GrandSlamSessionDelegate(stage: stage), delegateQueue: nil)
        session.dataTask(with: request) { data, response, error in
            completion(data, response, error)
        }.resume()
        session.finishTasksAndInvalidate()
    }

    func sendAuthenticationRequest(parameters requestParameters: [String: Any], anisetteData: ALTAnisetteData, route: GrandSlamRoute,
                                   completionHandler: @escaping (Result<[String: Any], Error>) -> Void) {
        do {
            let parameters = [
                "Header": ["Version": "1.0.1"],
                "Request": requestParameters
            ]

            var httpHeaders = [
                "Content-Type": "text/x-xml-plist",
                "X-MMe-Client-Info": anisetteData.deviceDescription,
                "Accept": "*/*",
                "User-Agent": anisetteData.userAgent ?? ProcessInfo.processInfo.environment["UA_OVERRIDE"] ?? "akd/1.0 CFNetwork/978.0.7 Darwin/18.7.0"
            ]
            if route.usesLocalCompatibility, let userAgent = anisetteData.userAgent {
                httpHeaders = localGrandSlamHeaders(deviceDescription: anisetteData.deviceDescription, userAgent: userAgent)
            } else if anisetteData.userAgent != nil {
                httpHeaders["Accept"] = "text/x-xml-plist"
                httpHeaders["X-Xcode-Version"] = Self.grandSlamXcodeVersion
                httpHeaders["X-Apple-App-Info"] = "com.apple.gs.xcode.auth"
                httpHeaders["Connection"] = "close"
            }

            let bodyData = try PropertyListSerialization.data(fromPropertyList: parameters, format: .xml, options: 0)

            let stage: ALTAuthenticationHTTPError.Stage
            switch requestParameters["o"] as? String {
            case "init": stage = .signIn
            case "complete": stage = .passwordProof
            case "apptokens": stage = .developerToken
            default: stage = .authentication
            }

            var request = URLRequest(url: route.service)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            request.allHTTPHeaderFields = httpHeaders

            sendGrandSlamRequest(request, retrying: stage) { data, response, error in
                do {
                    if let error { throw error }
                    guard let http = response as? HTTPURLResponse else {
                        throw ALTServerError.badServerResponse(reason: "Apple authentication returned no HTTP response", jsonPayload: "")
                    }
                    let statusCode = http.statusCode
                    if statusCode == 429 || statusCode >= 500 {
                        throw ALTAuthenticationHTTPError(stage: stage, response: http)
                    }

                    guard let data, !data.isEmpty else {
                        if !(200..<300).contains(statusCode) {
                            throw ALTAuthenticationHTTPError(stage: stage, response: http)
                        }
                        throw ALTServerError.badServerResponse(reason: "Apple authentication returned an empty response", jsonPayload: "")
                    }

                    guard let responseDictionary = self.parsePlistOrJSON(data),
                          let dictionary = responseDictionary["Response"] as? [String: Any] ?? responseDictionary["response"] as? [String: Any] ?? (responseDictionary["Status"] != nil ? responseDictionary : nil),
                          let status = dictionary["Status"] as? [String: Any] ?? responseDictionary["Status"] as? [String: Any]
                    else {
                        guard (200..<300).contains(statusCode) else {
                            throw ALTAuthenticationHTTPError(stage: stage, response: http)
                        }
                        let rawResponse = self.formatPayloadJSON(data)
                        throw ALTServerError.invalidResponseFormat(rawPayload: rawResponse)
                    }

                    if (status["hsc"] as? Int) == 434 { throw ALTAppleAPIError.invalidAnisetteData }
                    let errorCode = status["ec"] as? Int ?? 0
                    guard errorCode != 0 else {
                        guard (200..<300).contains(statusCode) || (statusCode == 409 && (status["hsc"] as? Int) == 409) else {
                            throw ALTAuthenticationHTTPError(stage: stage, response: http)
                        }
                        var response = dictionary
                        response["Status"] = status
                        return completionHandler(.success(response))
                    }

                    verboseLog("[AltSign] sendAuthenticationRequest status returned error code: \(errorCode)")

                    switch errorCode
                    {
                    case -20101, -22406: throw ALTAppleAPIError.incorrectCredentials
                    case -22421: throw ALTAppleAPIError.invalidAnisetteData
                    default:
                        guard let errorDescription = status["em"] as? String else { throw ALTAppleAPIError.unknown }

                        let localizedDescription = errorDescription + " (\(errorCode))"
                        throw NSError(domain: ALTUnderlyingAppleAPIErrorDomain, code: errorCode, userInfo: [NSLocalizedDescriptionKey: localizedDescription])
                    }
                } catch {
                    completionHandler(.failure(error))
                }
            }
        } catch {
            completionHandler(.failure(error))
        }
    }

    func sendGrandSlamRequest(
        _ request: URLRequest,
        retrying stage: ALTAuthenticationHTTPError.Stage,
        attempt: Int = 0,
        remainingWait: TimeInterval = ALTAuthenticationRetryPolicy.waitBudget,
        completion: @escaping (Data?, URLResponse?, Error?) -> Void
    ) {
        sendGrandSlamRequest(request, tracking: stage) { data, response, error in
            guard error == nil, let http = response as? HTTPURLResponse,
                  let delay = ALTAuthenticationRetryPolicy.delay(
                    stage: stage, statusCode: http.statusCode,
                    retryAfterSeconds: ALTAuthenticationRetryPolicy.retryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After")),
                    attempt: attempt, remainingWait: remainingWait
                  ) else {
                completion(data, response, error)
                return
            }

            verboseLog("[AltSign] Apple authentication \(stage.rawValue) returned HTTP \(http.statusCode), retrying in \(delay)s")
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) {
                self.sendGrandSlamRequest(request, retrying: stage, attempt: attempt + 1,
                                          remainingWait: remainingWait - delay, completion: completion)
            }
        }
    }

    func makeTwoFactorCodeRequest(url: URL,
                                  dsid: String,
                                  idmsToken: String,
                                  anisetteData: ALTAnisetteData,
                                  xcodeVersion: String,
                                  route: GrandSlamRoute) -> URLRequest {
        let identityToken = dsid + ":" + idmsToken

        let identityTokenData = identityToken.data(using: .utf8)!
        let encodedIdentityToken = identityTokenData.base64EncodedString()
        var request = URLRequest(url: url)
        if route.usesLocalCompatibility, let userAgent = anisetteData.userAgent {
            var headers = localGrandSlamHeaders(deviceDescription: anisetteData.deviceDescription, userAgent: userAgent)
            headers["X-Apple-Identity-Token"] = encodedIdentityToken
            headers["X-Apple-I-MD-M"] = anisetteData.machineID
            headers["X-Apple-I-MD"] = anisetteData.oneTimePassword
            headers["X-Apple-I-MD-LU"] = anisetteData.localUserID
            headers["X-Apple-I-MD-RINFO"] = String(anisetteData.routingInfo)
            headers["X-Mme-Device-Id"] = anisetteData.deviceUniqueIdentifier
            headers["X-Apple-I-SRL-NO"] = anisetteData.deviceSerialNumber
            request.allHTTPHeaderFields = headers
            return request
        }

        // 对齐 rileytestut/AltSign 原始实现（requestTwoFactorCodeForDSID）。
        // 之前排查 503 时误删了 X-MMe-Client-Info 头、且 Content-Type/Accept 改错，
        // 导致信任设备端点（auth/verify/trusteddevice）无法识别设备 → 不推送 2FA 验证码。
        // 关键：2FA 请求【必须】带 X-MMe-Client-Info（设备描述），Content-Type/Accept 用 text/x-xml-plist。
        var httpHeaders = [
            "Content-Type": "text/x-xml-plist",
            "User-Agent": anisetteData.userAgent ?? "Xcode",
            "Accept": "text/x-xml-plist",
            "Accept-Language": "en-us",
            "X-Apple-App-Info": "com.apple.gs.xcode.auth",
            "X-Xcode-Version": anisetteData.userAgent == nil ? xcodeVersion : Self.grandSlamXcodeVersion,
            "X-Apple-Identity-Token": encodedIdentityToken,
            "X-Apple-I-MD-M": anisetteData.machineID,
            "X-Apple-I-MD": anisetteData.oneTimePassword,
            "X-Apple-I-MD-LU": anisetteData.localUserID,
            "X-Apple-I-MD-RINFO": "\(anisetteData.routingInfo)",
            "X-Mme-Device-Id": anisetteData.deviceUniqueIdentifier,
            "X-MMe-Client-Info": anisetteData.deviceDescription,
            "X-Apple-I-Client-Time": dateFormatter.string(from: anisetteData.date),
            "X-Apple-Locale": anisetteData.locale.sanitizedIdentifier,
            "X-Apple-I-TimeZone": anisetteData.timeZone.abbreviation() ?? "PST"
        ]
        if anisetteData.userAgent != nil {
            httpHeaders["Connection"] = "close"
        }

        httpHeaders.forEach { request.addValue($0.value, forHTTPHeaderField: $0.key) }

        return request
    }
}

private extension ALTAppleAPI {
    func parsePlistOrJSON(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            ?? (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any]
    }

    func formatPayloadJSON(_ payload: Any) -> String {
        if JSONSerialization.isValidJSONObject(payload),
           let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let jsonString = String(data: data, encoding: .utf8) {
            return jsonString
        }
        if let data = payload as? Data {
            if let str = String(data: data, encoding: .utf8) {
                return formatPayloadString(str)
            }
            return data.hexEncodedString()
        }
        if let str = payload as? String {
            return formatPayloadString(str)
        }
        return "\(payload)"
    }

    private func formatPayloadString(_ str: String) -> String {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") {
            return prettyPrintXML(trimmed)
        }
        return trimmed
    }

    private func prettyPrintXML(_ rawXML: String) -> String {
        let pattern = "(<[^>]+>)|([^<]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return rawXML
        }

        let nsString = rawXML as NSString
        let matches = regex.matches(in: rawXML, options: [], range: NSRange(location: 0, length: nsString.length))

        var result: [String] = []
        var indentLevel = 0

        for match in matches {
            var token = nsString.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty { continue }

            // Collapse internal newlines and multiple spaces inside XML tags
            if token.hasPrefix("<") && !token.hasPrefix("<![CDATA[") {
                token = token.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            }

            if token.hasPrefix("</") {
                indentLevel = max(0, indentLevel - 1)
                let indent = String(repeating: "  ", count: indentLevel)
                result.append("\(indent)\(token)")
            } else if token.hasPrefix("<?") || token.hasPrefix("<!") || token.hasSuffix("/>") {
                let indent = String(repeating: "  ", count: indentLevel)
                result.append("\(indent)\(token)")
            } else if token.hasPrefix("<") {
                let indent = String(repeating: "  ", count: indentLevel)
                result.append("\(indent)\(token)")
                indentLevel += 1
            } else {
                let baseIndent = String(repeating: "  ", count: indentLevel)
                let subLines = token.components(separatedBy: .newlines)
                var cssIndent = 0
                for subLine in subLines {
                    let subTrimmed = subLine.trimmingCharacters(in: .whitespaces)
                    if subTrimmed.isEmpty { continue }

                    if subTrimmed.hasPrefix("}") {
                        cssIndent = max(0, cssIndent - 1)
                    }

                    let extraIndent = String(repeating: "  ", count: cssIndent)
                    result.append("\(baseIndent)\(extraIndent)\(subTrimmed)")

                    if subTrimmed.hasSuffix("{") {
                        cssIndent += 1
                    }
                }
            }
        }

        return result.joined(separator: "\n")
    }
}

// MARK: - Data decryption helpers (used only within this file)

private extension Data {

    /* AES-CBC-PKCS7: key and IV derived from the SRP session via HMAC */
    func decryptedCBC(context: GSAContext) -> Data? {
        guard let key = context.makeHMACKey("extra data key:"),
              let iv  = context.makeHMACKey("extra data iv:")
        else { return nil }

        return CoreCryptoBridge.aesCBCDecrypt(key: key, iv: iv, ciphertext: self)
    }

    /* AES-GCM: layout is [3-byte version | 16-byte IV | ciphertext | 16-byte tag] */
    func decryptedGCM(context: GSAContext) -> Data? {
        guard let sessionKey = context.sessionKey else { return nil }

        let versionSize = 3   // version prefix — treated as AAD
        let ivSize      = 16  // nonce
        let tagSize     = 16  // GCM authentication tag

        guard self.count > versionSize + ivSize + tagSize else { return nil }

        let aad        = Data(self[..<versionSize])
        let nonce      = Data(self[versionSize ..< versionSize + ivSize])
        let ciphertext = Data(self[versionSize + ivSize ..< self.count - tagSize])
        let tag        = Data(self[(self.count - tagSize)...])

        return CoreCryptoBridge.aesGCMDecrypt(key: sessionKey, nonce: nonce, aad: aad, ciphertext: ciphertext, tag: tag)
    }
}
