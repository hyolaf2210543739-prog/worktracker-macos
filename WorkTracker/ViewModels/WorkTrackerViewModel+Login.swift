import Foundation
import SwiftUI

// MARK: - 私教经理看板数据板块（parse_excel_v2 输出）
struct PrivateCoachSection: Codable {
    let type: String
    let totalRecords: Int
    let validCourses: Int
    let totalMinutes: Int
    let avgPerCourse: Int
}

// MARK: - 登录与 OAuth 流程
extension WorkTrackerViewModel {

    // MARK: - 用户凭证管理
    private func saveUserCredentials() {
        guard let credentials = userCredentials else { return }
        let url = getDocumentsDirectory().appendingPathComponent("userCredentials.json")
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        do {
            try CredentialVault.save(data.base64EncodedString(), account: "sync-login-credentials")
            try? FileManager.default.removeItem(at: url)
        } catch { loginStatus = .failed("账号保存失败：\(error.localizedDescription)") }
    }

    func loadUserCredentials() {
        let url = getDocumentsDirectory().appendingPathComponent("userCredentials.json")
        let encrypted = CredentialVault.load("sync-login-credentials").flatMap { Data(base64Encoded: $0) }
        guard let data = encrypted ?? (try? Data(contentsOf: url)),
              let credentials = try? JSONDecoder().decode(UserCredentials.self, from: data) else {
            return
        }
        userCredentials = credentials
        if encrypted == nil {
            do { try CredentialVault.save(data.base64EncodedString(), account: "sync-login-credentials"); try? FileManager.default.removeItem(at: url) }
            catch { return }
        }
    }

    func isLoggedIn() -> Bool { userLoggedIn }

    func getCurrentUser() -> UserInfo? { currentUser }

    func logout() {
        userLoggedIn = false
        currentUser = nil
        authToken = ""
        userCredentials = nil
        try? CredentialVault.save(nil, account: "sync-login-credentials")
        try? CredentialVault.save(nil, account: "sync-auth-token")
        lastLoginDate = nil
        saveLoginStatus()

        let dir = getDocumentsDirectory()
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("authToken.txt"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("userCredentials.json"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("userInfo.txt"))
    }

    // MARK: - 登录流程
    func login(username: String, password: String) async {
        loginStatus = .loggingIn
        userCredentials = UserCredentials(username: username, password: password)
        saveUserCredentials()

        guard let url = URL(string: "https://ondemand.china-dt.com/mvp/login") else {
            loginStatus = .failed("无效的登录地址")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applySafariHeaders(to: &request)

        let body = ["username": username, "password": password]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                loginStatus = .failed("登录失败：无效的服务器响应")
                return
            }

            if httpResponse.statusCode != 200 {
                // 打印非200响应的原始内容用于调试
                if let responseStr = String(data: data, encoding: .utf8) {
                    print("MyCoach登录失败 [HTTP \(httpResponse.statusCode)]: \(responseStr.prefix(500))")
                }
                loginStatus = .failed("登录失败：HTTP \(httpResponse.statusCode)")
                return
            }

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                // JSON 解析失败，打印原始响应用于调试
                let responseStr = String(data: data, encoding: .utf8) ?? "无法解码"
                print("MyCoach登录JSON解析失败，原始响应 (前500字符): \(responseStr.prefix(500))")
                loginStatus = .failed("登录失败：服务器返回了非JSON格式的数据")
                return
            }

            print("MyCoach登录响应JSON: \(json)")

            // 格式1: {"success": true, "data": {"token": "..."}}
            if let success = json["success"] as? Bool, success,
               let dataDict = json["data"] as? [String: Any],
               let token = dataDict["token"] as? String {

                setAuthToken(token)

                if let userId = dataDict["userId"] as? String,
                   let userName = dataDict["userName"] as? String,
                   let mail = dataDict["mail"] as? String,
                   let storeName = dataDict["storeName"] as? String {
                    let userImg = dataDict["userImg"] as? String
                    currentUser = UserInfo(userId: userId, userName: userName, mail: mail, storeName: storeName, userImg: userImg)
                }

                userLoggedIn = true
                saveLoginStatus()
                loginStatus = .success
                await cacheCurrentUserAvatarIfNeeded()

                checkAndAutoSync()
                scheduleAutoSync()
                return
            }

            // 格式2: {"code": 200, "data": {"token": "..."}}
            if let code = json["code"] as? Int, code == 200,
               let dataDict = json["data"] as? [String: Any],
               let token = dataDict["token"] as? String {

                setAuthToken(token)

                if let userId = dataDict["userId"] as? String,
                   let userName = dataDict["userName"] as? String,
                   let mail = dataDict["mail"] as? String,
                   let storeName = dataDict["storeName"] as? String {
                    let userImg = dataDict["userImg"] as? String
                    currentUser = UserInfo(userId: userId, userName: userName, mail: mail, storeName: storeName, userImg: userImg)
                }

                userLoggedIn = true
                saveLoginStatus()
                loginStatus = .success
                await cacheCurrentUserAvatarIfNeeded()

                checkAndAutoSync()
                scheduleAutoSync()
                return
            }

            // 格式3: {"access_token": "..."}（顶层 token）
            if let token = json["access_token"] as? String {
                setAuthToken(token)
                await fetchUserInfo()
                userLoggedIn = true
                saveLoginStatus()
                loginStatus = .success
                return
            }

            // 格式4: {"code": 200, "data": {"id_token": "..."}}（类似 MyWorkBench OAuth 格式）
            if let code = json["code"] as? Int, code == 200,
               let dataDict = json["data"] as? [String: Any],
               let token = dataDict["id_token"] as? String {

                setAuthToken(token)
                await fetchUserInfo()
                userLoggedIn = true
                saveLoginStatus()
                loginStatus = .success
                return
            }

            // 格式5: {"data": {"token": "..."}}（无 success 字段）
            if let dataDict = json["data"] as? [String: Any],
               let token = dataDict["token"] as? String {
                setAuthToken(token)
                await fetchUserInfo()
                userLoggedIn = true
                saveLoginStatus()
                loginStatus = .success
                return
            }

            // 所有格式都不匹配
            let msg = json["msg"] as? String ?? json["message"] as? String ?? "未知格式"
            print("MyCoach登录响应格式不匹配，完整响应: \(json)")
            loginStatus = .failed("登录失败：\(msg)")
        } catch {
            print("MyCoach登录网络请求失败: \(error.localizedDescription)")
            loginStatus = .failed(error.localizedDescription)
        }
    }

    // MARK: - 获取用户信息
    func fetchUserInfo() async {
        guard !authToken.isEmpty else { return }

        guard let url = URL(string: "https://ondemand.china-dt.com/mvp/backmanage/getUser") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        applySafariHeaders(to: &request)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                return
            }

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let success = json["success"] as? Bool, success,
               let dataDict = json["data"] as? [String: Any],
               let userId = dataDict["userId"] as? String,
               let userName = dataDict["userName"] as? String,
               let mail = dataDict["mail"] as? String,
               let storeName = dataDict["storeName"] as? String {

                let userImg = dataDict["userImg"] as? String
                currentUser = UserInfo(userId: userId, userName: userName, mail: mail, storeName: storeName, userImg: userImg)
                saveUserInfo()
                await cacheCurrentUserAvatarIfNeeded()
            }
        } catch {
            print("Failed to fetch user info: \(error)")
        }
    }

    /// 登录后仅下载一次头像；后续启动和界面展示都直接使用本地缓存。
    func cacheCurrentUserAvatarIfNeeded() async {
        guard let user = currentUser else { return }
        var headers = safariHeaders
        if !authToken.isEmpty {
            headers["Authorization"] = "Bearer \(authToken)"
        }
        if await UserAvatarCache.cacheIfNeeded(
            userID: user.userId,
            remoteValue: user.userImg,
            headers: headers
        ) {
            avatarRevision &+= 1
        }
    }

    // MARK: - 私教经理数据获取（通过Excel导出）
    func fetchPrivateCoachManagerData(rowDataKey: String, startTime: String, endTime: String, storeCount: String, courseType: String, progressCallback: ((Int, Int) -> Void)? = nil) async -> [PrivateCoachSection] {
        guard hasAuthToken() else {
            return []
        }
        
        let url = URL(string: "https://ondemand.china-dt.com/mvp/rowDataController/moduleExcelExport")!
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        
        safariHeaders.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        
        let body: [String: Any] = [
            "rowDataKey": rowDataKey,
            "rtmId": "",
            "dealerId": "",
            "storeId": "",
            "startTime": startTime,
            "endTime": endTime
        ]
        
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        
        print("=== 私教经理API调试 ===")
        print("Token长度: \(authToken.count)")
        print("开始时间: \(startTime)")
        print("结束时间: \(endTime)")
        print("rowDataKey: \(rowDataKey)")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            if let httpResponse = response as? HTTPURLResponse {
                print("HTTP状态码: \(httpResponse.statusCode)")
                if httpResponse.statusCode == 405 {
                    print("私教经理导出: API错误 方法不允许")
                    return []
                } else if httpResponse.statusCode != 200 {
                    print("私教经理导出: HTTP Error \(httpResponse.statusCode)")
                    return []
                }
            }
            
            let isExcel = data.starts(with: [0x50, 0x4B, 0x03, 0x04])
            print("数据长度: \(data.count) bytes")
            print("是否是Excel: \(isExcel)")
            if !isExcel {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let msg = json["msg"] as? String ?? "未知错误"
                    let code = json["code"] as? Int ?? -1
                    print("私教经理导出: API错误 [\(code)]: \(msg)")
                }
                return []
            }
            
            let tempDir = FileManager.default.temporaryDirectory
            let fileName = "export_\(rowDataKey)_\(startTime)_\(endTime).xlsx"
            let filePath = tempDir.appendingPathComponent(fileName)
            
            try data.write(to: filePath)
            
            // parse_excel 由 build_app.sh 打包到 Contents/MacOS/，用辅助可执行文件路径获取
            guard let scriptURL = Bundle.main.url(forAuxiliaryExecutable: "parse_excel") else {
                print("私教经理导出: 找不到 parse_excel")
                return []
            }
            
            let process = Process()
            process.executableURL = scriptURL
            process.arguments = [filePath.path]
            
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            
            try process.run()
            process.waitUntilExit()
            
            print("parse_excel退出码: \(process.terminationStatus)")
            
            let dataOutput = pipe.fileHandleForReading.readDataToEndOfFile()
            if let output = String(data: dataOutput, encoding: .utf8) {
                print("parse_excel输出: \(output)")
                if let json = try? JSONSerialization.jsonObject(with: output.data(using: .utf8)!) as? [String: Any] {
                    if let error = json["error"] as? String {
                        print("私教经理导出: 解析错误 \(error)")
                        return []
                    }
                    
                    // 解析 sections 数组（XPOS 表会拆成 私教答疑/私教课程/公开课 3 个板块）
                    var sections: [PrivateCoachSection] = []
                    if let rawSections = json["sections"] as? [[String: Any]] {
                        for raw in rawSections {
                            let type = raw["type"] as? String ?? courseType
                            let totalRecords = raw["totalRecords"] as? Int ?? 0
                            let validCourses = raw["validCourses"] as? Int ?? 0
                            let totalMinutes = raw["totalMinutes"] as? Int ?? 0
                            let avgPerCourse = raw["avgPerCourse"] as? Int ?? 0
                            sections.append(PrivateCoachSection(
                                type: type,
                                totalRecords: totalRecords,
                                validCourses: validCourses,
                                totalMinutes: totalMinutes,
                                avgPerCourse: avgPerCourse
                            ))
                        }
                    }
                    
                    try? FileManager.default.removeItem(at: filePath)
                    return sections
                } else {
                    print("私教经理导出: 解析失败 \(output)")
                    return []
                }
            } else {
                print("私教经理导出: 无输出")
                return []
            }
        } catch {
            print("私教经理导出: 请求失败 \(error.localizedDescription)")
            return []
        }
    }

    // MARK: - MyWorkBench OAuth 登录流程
    func loginWithMyWorkBench(username: String, password: String) async {
        // 通过 MyCoach 接口登录（MyWorkBench 账户使用相同凭证）
        await login(username: username, password: password)
    }

    func verifyOTP(otp: String) async {
        // OTP 验证在 MyWorkBench 流程中由 WebLoginView 处理
        // 此方法作为回调占位
        loginStatus = .success
    }

    func tryAutoLogin() async {
        guard let credentials = userCredentials else { return }
        await login(username: credentials.username, password: credentials.password)
    }

    /// 使用已保存的 token 恢复登录状态（适用于 MyWorkBench 等 token 登录方式）
    func tryAutoLoginWithToken() async {
        guard hasAuthToken() else { return }
        await fetchUserInfo()
        if currentUser != nil {
            userLoggedIn = true
            saveLoginStatus()
            loginStatus = .success
        }
    }

    var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
    }

    var hasCredentials: Bool {
        userCredentials != nil
    }

    var savedUsername: String? {
        userCredentials?.username
    }


}
