import Foundation
import SwiftUI
import Combine
import WebKit

@MainActor
class WorkTrackerViewModel: ObservableObject {
    @Published var dailyLogs: [String: DailyServiceLog] = [:]
    @Published var weeklyTarget: WeeklyTarget = WeeklyTarget(targetMinutes: 600)
    @Published var syncStatus: SyncStatus = .idle
    @Published var loginStatus: LoginStatus = .idle
    @Published var lastSyncTime: Date? = nil
    @Published var currentUser: UserInfo? = nil
    /// 本地头像写入后递增，用于刷新依赖磁盘缓存的头像视图。
    @Published var avatarRevision: Int = 0
    @Published var scheduleEvents: [ScheduleEvent] = []
    @Published var workDays: [WorkDay] = []
    @Published var duplicateCustomers: [DuplicateCustomer] = []
    @Published var badReviews: [BadReview] = []
    @Published var incompleteReminderCount: Int = 0
    /// 本周顾客数（重复顾客检测用，纯本地统计）
    var weeklyCustomerCount: Int = 0
    @Published var enableOutlierTimeCapping: Bool = UserDefaults.standard.bool(forKey: "enableOutlierTimeCapping") {
        didSet {
            UserDefaults.standard.set(enableOutlierTimeCapping, forKey: "enableOutlierTimeCapping")
            // 开关变化时刷新所有数据
            invalidateWeeklySummaryCache()
            objectWillChange.send()
        }
    }
    var weeklyDuplicateData: [String: WeeklyDuplicateData] = [:]

    /// 返回当前是否启用异常时间剔除（供 View 层调用）
    var isOutlierCappingEnabled: Bool { enableOutlierTimeCapping }

    private let fileManager = FileManager.default
    var authToken: String = ""
    var userCredentials: UserCredentials? = nil
    private var lastManualSyncDate: Date? = nil
    var userLoggedIn: Bool = false
    private var cancellables = Set<AnyCancellable>()

    // MARK: - 每日登录限制
    /// 上次登录的日期（仅日期，不含时间），用于跨天强制登出
    var lastLoginDate: String? {
        get { UserDefaults.standard.string(forKey: "LastLoginDate") }
        set { UserDefaults.standard.set(newValue, forKey: "LastLoginDate") }
    }

    /// 记录当前登录日期
    func recordLoginDate() {
        lastLoginDate = Self.dateFormatter.string(from: Date())
    }

    /// 检查登录是否已过期（跨天），过期则强制登出
    private func checkLoginExpiration() {
        guard userLoggedIn, let lastDate = lastLoginDate else { return }
        let today = Self.dateFormatter.string(from: Date())
        if lastDate != today {
            print("[登录限制] 检测到跨天登录（上次: \(lastDate), 今日: \(today)），强制登出")
            performLoginExpirationLogout()
        }
    }

    /// 因登录过期而强制登出
    private func performLoginExpirationLogout() {
        userLoggedIn = false
        currentUser = nil
        authToken = ""
        userCredentials = nil
        try? CredentialVault.save(nil, account: "sync-login-credentials")
        try? CredentialVault.save(nil, account: "sync-auth-token")
        loginStatus = .idle
        saveLoginStatus()

        let dir = getDocumentsDirectory()
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("authToken.txt"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("userCredentials.json"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("userInfo.txt"))

        // 清除内置浏览器所有数据，防止旧会话状态导致 OAuth 流程崩溃
        WKWebsiteDataStore.default().fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records) {
                print("[登录限制] 已清除WebView所有数据，共 \(records.count) 条记录")
            }
        }
    }

    /// 设置午夜登出定时器：每60秒检查一次日期是否变化
    private func setupMidnightLogoutTimer() {
        Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.checkLoginExpiration()
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - 静态工具（避免重复创建）
    private static let calendar: Calendar = {
        var calendar = Calendar.current
        calendar.firstWeekday = 1 // 与主界面及 Agent 一致：周日到周六
        return calendar
    }()
    private static let dateFormatter = DateFormatter.ymd

    /// 主窗口和独立功能窗口共享同一份登录与业务状态。
    static let shared = WorkTrackerViewModel()
    private static let timeFormatter = DateFormatter.ymdHms

    init() {
        migrateDataIfNeeded()
        loadData()
        loadAuthToken()
        loadUserCredentials()
        loadSyncRecord()
        loadLoginStatus()
        // 兼容旧版本已经保存用户信息、但尚未建立本地头像缓存的情况。
        if userLoggedIn, currentUser != nil, hasAuthToken() {
            Task { await cacheCurrentUserAvatarIfNeeded() }
        }
        // 启动时检查登录是否跨天过期（必须在 setupAutoSync 之前，防止过期登录触发自动登录）
        checkLoginExpiration()
        setupAutoSync()
        setupMidnightLogoutTimer()
    }

    // MARK: - 类型定义
    enum LoginStatus: Equatable {
        case idle
        case loggingIn
        case needOTP
        case success
        case failed(String)
    }

    struct UserInfo: Codable, Equatable {
        let userId: String
        let userName: String
        let mail: String
        let storeName: String
        let userImg: String?
    }

    struct UserCredentials: Codable {
        let username: String
        let password: String
    }

    enum SyncStatus: Equatable {
        case idle
        case syncing
        case success
        case failed(String)
    }

    // MARK: - 数据存取
    private var appSupportDir: URL {
        let paths = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        let dir = paths[0].appendingPathComponent("WorkTracker")
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var documentsDir: URL {
        let paths = fileManager.urls(for: .documentDirectory, in: .userDomainMask)
        return paths[0].appendingPathComponent("WorkTracker")
    }

    /// 数据迁移：首次启动时，如果 Application Support 无数据但 Documents 有数据，则从 Documents 拷贝
    private func migrateDataIfNeeded() {
        let appSupportDir = self.appSupportDir
        let documentsDir = self.documentsDir

        let appSupportLogs = appSupportDir.appendingPathComponent("dailyServiceLogs.json")
        let documentsLogs = documentsDir.appendingPathComponent("dailyServiceLogs.json")

        // Application Support 已有数据，无需迁移
        if fileManager.fileExists(atPath: appSupportLogs.path) {
            print("[数据迁移] Application Support 已有数据，跳过迁移")
            return
        }

        // Documents 有旧数据，迁移到 Application Support
        if fileManager.fileExists(atPath: documentsLogs.path) {
            print("[数据迁移] 检测到 Documents 中有旧数据，正在迁移到 Application Support...")
            let files = ["dailyServiceLogs.json", "weeklyTarget.json", "scheduleEvents.json",
                         "workDays.json", "weeklyDuplicateData.json", "syncRecord.json",
                         "serverMessages.json", "reminders.json",
                         "userCredentials.json", "authToken.txt",
                         "loginStatus.txt", "userInfo.txt"]
            var migrated = 0
            for file in files {
                let source = documentsDir.appendingPathComponent(file)
                let dest = appSupportDir.appendingPathComponent(file)
                if fileManager.fileExists(atPath: source.path) {
                    try? fileManager.copyItem(at: source, to: dest)
                    migrated += 1
                }
            }
            print("[数据迁移] 迁移完成，共 \(migrated) 个文件")
        } else {
            print("[数据迁移] Documents 中无数据，全新启动")
        }
    }

    func getDocumentsDirectory() -> URL {
        return appSupportDir
    }

    private func loadData() {
        let dir = getDocumentsDirectory()
        let logsURL = dir.appendingPathComponent("dailyServiceLogs.json")
        let targetURL = dir.appendingPathComponent("weeklyTarget.json")
        let scheduleURL = dir.appendingPathComponent("scheduleEvents.json")
        let workDaysURL = dir.appendingPathComponent("workDays.json")
        let duplicateDataURL = dir.appendingPathComponent("weeklyDuplicateData.json")

        if let data = try? Data(contentsOf: logsURL),
           let logs = try? JSONDecoder().decode([String: DailyServiceLog].self, from: data) {
            dailyLogs = logs
        }

        if let data = try? Data(contentsOf: targetURL),
           let target = try? JSONDecoder().decode(WeeklyTarget.self, from: data) {
            weeklyTarget = target
        }

        if let data = try? Data(contentsOf: scheduleURL),
           let events = try? JSONDecoder().decode([ScheduleEvent].self, from: data) {
            scheduleEvents = events
        }

        if let data = try? Data(contentsOf: workDaysURL),
           let days = try? JSONDecoder().decode([WorkDay].self, from: data) {
            workDays = days
        }

        if let data = try? Data(contentsOf: duplicateDataURL),
           let dupData = try? JSONDecoder().decode([String: WeeklyDuplicateData].self, from: data) {
            weeklyDuplicateData = dupData
        }
    }

    func saveData() {
        let dir = getDocumentsDirectory()

        let writes: [(URL, Data?)] = [
            (dir.appendingPathComponent("dailyServiceLogs.json"), try? JSONEncoder().encode(dailyLogs)),
            (dir.appendingPathComponent("weeklyTarget.json"), try? JSONEncoder().encode(weeklyTarget)),
            (dir.appendingPathComponent("scheduleEvents.json"), try? JSONEncoder().encode(scheduleEvents)),
            (dir.appendingPathComponent("workDays.json"), try? JSONEncoder().encode(workDays)),
            (dir.appendingPathComponent("weeklyDuplicateData.json"), try? JSONEncoder().encode(weeklyDuplicateData)),
        ]

        for (url, data) in writes {
            if let data = data {
                try? data.write(to: url)
            }
        }

        invalidateWeeklySummaryCache()
    }

    private func loadAuthToken() {
        let tokenURL = getDocumentsDirectory().appendingPathComponent("authToken.txt")
        if let token = CredentialVault.load("sync-auth-token") { authToken = token; try? FileManager.default.removeItem(at: tokenURL); return }
        if let token = try? String(contentsOf: tokenURL) {
            do { try CredentialVault.save(token, account: "sync-auth-token"); authToken = token; try? FileManager.default.removeItem(at: tokenURL) }
            catch { return }
        }
    }

    private func saveAuthToken() {
        let tokenURL = getDocumentsDirectory().appendingPathComponent("authToken.txt")
        do { try CredentialVault.save(authToken.isEmpty ? nil : authToken, account: "sync-auth-token"); try? FileManager.default.removeItem(at: tokenURL) }
        catch { loginStatus = .failed("登录状态保存失败：\(error.localizedDescription)") }
    }

    func setAuthToken(_ token: String) {
        authToken = token
        saveAuthToken()
    }

    func hasAuthToken() -> Bool {
        !authToken.isEmpty
    }

    // MARK: - 同步记录管理
    private func loadSyncRecord() {
        let recordURL = getDocumentsDirectory().appendingPathComponent("syncRecord.txt")
        if let recordString = try? String(contentsOf: recordURL),
           let timestamp = Double(recordString) {
            lastManualSyncDate = Date(timeIntervalSince1970: timestamp)
        }
    }

    private func saveSyncRecord(_ date: Date) {
        let recordURL = getDocumentsDirectory().appendingPathComponent("syncRecord.txt")
        try? "\(date.timeIntervalSince1970)".write(to: recordURL, atomically: true, encoding: .utf8)
        lastManualSyncDate = date
    }

    private func isTodaySynced() -> Bool {
        guard let lastSync = lastManualSyncDate else { return false }
        return Calendar.current.isDateInToday(lastSync)
    }

    private func isAfterNoon() -> Bool {
        Calendar.current.component(.hour, from: Date()) >= 12
    }

    // MARK: - 登录状态管理
    private func loadLoginStatus() {
        let statusURL = getDocumentsDirectory().appendingPathComponent("loginStatus.txt")
        if let statusString = try? String(contentsOf: statusURL),
           let status = Bool(statusString) {
            userLoggedIn = status
        }
        loadUserInfo()
    }

    func saveLoginStatus() {
        let statusURL = getDocumentsDirectory().appendingPathComponent("loginStatus.txt")
        try? "\(userLoggedIn)".write(to: statusURL, atomically: true, encoding: .utf8)
        saveUserInfo()
        // 登录成功时记录当日日期，用于跨天强制登出
        if userLoggedIn {
            recordLoginDate()
        }
    }

    func saveUserInfo() {
        guard let user = currentUser else { return }
        let userURL = getDocumentsDirectory().appendingPathComponent("userInfo.txt")
        if let data = try? JSONEncoder().encode(user) {
            try? data.write(to: userURL)
        }
    }

    private func loadUserInfo() {
        let userURL = getDocumentsDirectory().appendingPathComponent("userInfo.txt")
        guard let data = try? Data(contentsOf: userURL),
              let user = try? JSONDecoder().decode(UserInfo.self, from: data) else {
            return
        }
        currentUser = user

    }

    // MARK: - 自动登录和同步
    private func setupAutoSync() {
        if userLoggedIn && hasAuthToken() {
            Task {
                if let credentials = userCredentials {
                    await login(username: credentials.username, password: credentials.password)
                } else {
                    // 无凭证但有 token（如 MyWorkBench 登录），用 token 恢复
                    await tryAutoLoginWithToken()
                }
            }
        }
    }

    func checkAndAutoSync() {
        guard userLoggedIn && hasAuthToken() else { return }
        guard !isTodaySynced() && isAfterNoon() else { return }

        Task {
            await syncData(withWeekStart: Date())
        }
    }

    func scheduleAutoSync() {
        let calendar = Calendar.current
        var dateComponents = DateComponents()
        dateComponents.hour = 12
        dateComponents.minute = 0

        if let noon = calendar.nextDate(after: Date(), matching: dateComponents, matchingPolicy: .nextTime) {
            let delay = noon.timeIntervalSince(Date())
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in
                    self?.checkAndAutoSync()
                }
            }
        }
    }

    // MARK: - 日期处理
    private func dateToString(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private func weekDays(for date: Date) -> [String] {
        let weekStart = Self.calendar.date(from: Self.calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))!
        var days: [String] = []
        for offset in 0..<7 {
            if let day = Self.calendar.date(byAdding: .day, value: offset, to: weekStart) {
                days.append(Self.dateFormatter.string(from: day))
            }
        }
        return days
    }

    /// 返回本周内「今天及之前」的日期，用于请求接口时排除未来日期，
    /// 避免当天为周日（本周第一天）时请求整周中的未来几天导致后端返回异常。
    private func weekDaysUpToToday(for date: Date) -> [String] {
        let today = Self.dateFormatter.string(from: Date())
        return weekDays(for: date).filter { $0 <= today }
    }

    // MARK: - 数据查询方法
    func getLog(for date: Date) -> DailyServiceLog {
        dailyLogs[dateToString(date)] ?? DailyServiceLog(date: dateToString(date))
    }

    func updateLog(for date: Date, serviceMinutes: Int, afterSalesMinutes: Int, storeSupportMinutes: Int, publicClassCount: Int, privateClassCount: Int, afterSalesClassCount: Int = 0) {
        let existingLog = dailyLogs[dateToString(date)]
        // 用户手动编辑时，总服务时长由用户输入，各类型分钟数保持原值（不重新计算）
        // 对于新增记录，各类型分钟数默认分配为 0
        let log = DailyServiceLog(
            date: dateToString(date),
            serviceMinutes: serviceMinutes,
            afterSalesMinutes: afterSalesMinutes,
            storeSupportMinutes: storeSupportMinutes,
            publicClassCount: publicClassCount,
            privateClassCount: privateClassCount,
            quickStartCount: existingLog?.quickStartCount ?? 0,
            onlineConsultCount: existingLog?.onlineConsultCount ?? 0,
            storeSupportCount: existingLog?.storeSupportCount ?? 0,
            inStoreConsultCount: existingLog?.inStoreConsultCount ?? 0,
            afterSalesClassCount: afterSalesClassCount,
            publicClassMinutes: existingLog?.publicClassMinutes ?? 0,
            privateClassMinutes: existingLog?.privateClassMinutes ?? 0,
            quickStartMinutes: existingLog?.quickStartMinutes ?? 0,
            onlineConsultMinutes: existingLog?.onlineConsultMinutes ?? 0,
            inStoreConsultMinutes: existingLog?.inStoreConsultMinutes ?? 0
        )
        dailyLogs[dateToString(date)] = log
        saveData()
    }

    func deleteLog(for date: Date) {
        dailyLogs.removeValue(forKey: dateToString(date))
        saveData()
    }

    // MARK: - HTTP 请求工具
    var safariHeaders: [String: String] {
        [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Safari/605.1.15",
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "zh-CN,zh-Hans;q=0.9,en;q=0.8",
            "Accept-Encoding": "gzip, deflate, br, zstd",
            "Connection": "keep-alive",
            "Sec-Fetch-Site": "cross-site",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Dest": "empty",
            "Referer": "https://mycoach.cn/",
            "Origin": "https://mycoach.cn",
            "Cache-Control": "no-cache",
            "Pragma": "no-cache",
            "platform": "coach"
        ]
    }

    func applySafariHeaders(to request: inout URLRequest) {
        safariHeaders.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    }

    // MARK: - 数据同步
    func syncData(withWeekStart date: Date) async {
        guard syncStatus != .syncing else { return }
        syncStatus = .syncing
        guard hasAuthToken() else {
            syncStatus = .failed("请先登录")
            return
        }

        // 一次性并发拉取整周 coachServiceList（Coach Workstation 是完整课程源）
        let weeklyServices = await fetchWeeklyCoachServiceList(for: date)
        let requestedDays = weekDaysUpToToday(for: date)
        guard !requestedDays.isEmpty, requestedDays.allSatisfy({ weeklyServices[$0] != nil }) else {
            syncStatus = .failed("课程接口未返回完整日期，原有缓存已保留")
            return
        }

        // 清零本周数据
        let weekDateStrings = weekDays(for: date)
        for dateStr in weekDateStrings {
            let existingLog = dailyLogs[dateStr]
            dailyLogs[dateStr] = DailyServiceLog(
                date: dateStr,
                serviceMinutes: 0,
                afterSalesMinutes: existingLog?.afterSalesMinutes ?? 0,
                storeSupportMinutes: 0,
                publicClassCount: 0,
                privateClassCount: 0,
                afterSalesClassCount: existingLog?.afterSalesClassCount ?? 0
            )
        }

        // 完整映射并统计课程（门店支持单独计入 storeSupportMinutes，其余计入服务时长）
        for svc in parseCoachServices(from: weeklyServices) {
            guard svc.isCountable else { continue }  // 预约未开始（status 0）只进日历，不计入统计
            guard var log = dailyLogs[svc.date] else { continue }
            switch svc.type {
            case .publicClass:
                log.publicClassCount += 1
                log.publicClassMinutes += svc.durationMinutes
                log.serviceMinutes += svc.durationMinutes
            case .privateClass:
                log.privateClassCount += 1
                log.privateClassMinutes += svc.durationMinutes
                log.serviceMinutes += svc.durationMinutes
            case .quickStart:
                log.quickStartCount += 1
                log.quickStartMinutes += svc.durationMinutes
                log.serviceMinutes += svc.durationMinutes
            case .onlineConsult:
                log.onlineConsultCount += 1
                log.onlineConsultMinutes += svc.durationMinutes
                log.serviceMinutes += svc.durationMinutes
            case .inStoreConsult:
                log.inStoreConsultCount += 1
                log.inStoreConsultMinutes += svc.durationMinutes
                log.serviceMinutes += svc.durationMinutes
            case .storeSupport:
                log.storeSupportCount += 1
                log.storeSupportMinutes += svc.durationMinutes
            default:
                break
            }
            dailyLogs[svc.date] = log
        }

        saveData()
        lastSyncTime = Date()
        fetchServiceListAndDetectDuplicates(from: weeklyServices)

        saveSyncRecord(Date())
        await fetchBadReviews(for: date)
        saveWeeklyDuplicateData(for: date)
        syncStatus = .success
    }

    @discardableResult
    func syncSchedule(withWeekStart date: Date) async -> Bool {
        guard hasAuthToken() else { return false }

        // 工作时间/排班（freeTime、离开）来自 Schedule Manager，请求未来日期也是正常的，
        // 因此用完整周，避免「今天以前」过滤导致切到下周时工作时间栏缺失
        let dates = weekDays(for: date).joined(separator: ",")
        guard let url = URL(string: "https://ondemand.china-dt.com/mvp/icoachpc/coachBusinessTimeWeek") else { return false }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        applySafariHeaders(to: &request)

        request.httpBody = try? JSONSerialization.data(withJSONObject: ["dates": dates])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else { return false }

            let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let dataDict = result?["data"] as? [String: [String: Any]] else { return false }

            var events: [ScheduleEvent] = []
            var tempWorkDays: [WorkDay] = []

            for (dateStr, dayData) in dataDict {
                guard let date = Self.dateFormatter.date(from: dateStr) else { continue }

                let dayOfWeek = Self.calendar.component(.weekday, from: date)
                let parsed = parseDaySchedule(dayData: dayData, dayOfWeek: dayOfWeek, date: date)
                events.append(contentsOf: parsed.events)
                tempWorkDays.append(parsed.workDay)
            }

            // 补充 ShopexMP 外部课程的日历块（日程中心此前不显示这些课程）
            let weeklyServices = await fetchWeeklyCoachServiceList(for: date)
            let coachServices = parseCoachServices(from: weeklyServices)
            let coachEvents = coachServices.map { svc in
                ScheduleEvent(
                    date: svc.date,
                    dayOfWeek: svc.dayOfWeek,
                    startHour: svc.startHour, startMinute: svc.startMinute,
                    endHour: svc.endHour, endMinute: svc.endMinute,
                    durationMinutes: svc.displayDurationMinutes,
                    title: svc.title,
                    type: svc.type,
                    timeState: svc.timeState
                )
            }

            scheduleEvents = events + coachEvents
            workDays = tempWorkDays.sorted { $0.dayOfWeek < $1.dayOfWeek }
            saveData()
            return true
        } catch {
            print("Schedule sync error: \(error)")
            return false
        }
    }

    private struct ParsedDaySchedule {
        let events: [ScheduleEvent]
        let workDay: WorkDay
    }

    private func parseDaySchedule(dayData: [String: Any], dayOfWeek: Int, date: Date) -> ParsedDaySchedule {
        var events: [ScheduleEvent] = []
        var workTime: String?
        var isFree = true

        // 解析 freeTime
        if let freeTime = dayData["freeTime"] as? [String: Any],
           let startTime = freeTime["startTime"] as? String,
           let endTime = freeTime["endTime"] as? String,
           let start = Self.timeFormatter.date(from: startTime),
           let end = Self.timeFormatter.date(from: endTime) {

            let startComponents = Self.calendar.dateComponents([.hour, .minute], from: start)
            let endComponents = Self.calendar.dateComponents([.hour, .minute], from: end)
            let startHour = startComponents.hour ?? 0
            let startMinute = startComponents.minute ?? 0
            let endHour = endComponents.hour ?? 0
            let endMinute = endComponents.minute ?? 0
            let durationMinutes = Int(end.timeIntervalSince(start) / 60)

            if startHour == 12 && startMinute == 0 && endHour == 20 && endMinute == 0 {
                events.append(ScheduleEvent(
                    date: Self.dateFormatter.string(from: date),
                    dayOfWeek: dayOfWeek, startHour: 12, startMinute: 0,
                    endHour: 20, endMinute: 0, durationMinutes: 480,
                    title: "工作时间", type: .work
                ))
                workTime = "12:00-20:00"
                isFree = false
            } else if !(startHour == 0 && startMinute == 0 && endHour == 0 && endMinute == 0) && durationMinutes > 0 {
                workTime = String(format: "%02d:%02d-%02d:%02d", startHour, startMinute, endHour, endMinute)
                isFree = false
            }
        }

        // 解析 blockTimes
        if let blockTimes = dayData["blockTimes"] as? [[String: Any]] {
            for block in blockTimes {
                guard let detail = block["blockTimeDetail"] as? [String: String],
                      let startTime = block["startTime"] as? String,
                      let endTime = block["endTime"] as? String,
                      let start = Self.timeFormatter.date(from: startTime),
                      let end = Self.timeFormatter.date(from: endTime) else { continue }

                let startComponents = Self.calendar.dateComponents([.hour, .minute], from: start)
                let endComponents = Self.calendar.dateComponents([.hour, .minute], from: end)
                let durationMinutes = Int(end.timeIntervalSince(start) / 60)

                guard durationMinutes > 0 else { continue }

                let (title, type) = parseBlockType(
                    blockType: detail["blockType"] ?? "",
                    blockValue: detail["blockValue"] ?? ""
                )

                // 课程块统一从 Coach Workstation（coachServiceList）获取，
                // blockTimes 仅保留「离开/休息」等排班状态，避免与课程重复显示
                guard type == .leave || type == .free else { continue }

                events.append(ScheduleEvent(
                    date: Self.dateFormatter.string(from: date),
                    dayOfWeek: dayOfWeek,
                    startHour: startComponents.hour ?? 0,
                    startMinute: startComponents.minute ?? 0,
                    endHour: endComponents.hour ?? 0,
                    endMinute: endComponents.minute ?? 0,
                    durationMinutes: durationMinutes,
                    title: title,
                    type: type
                ))
            }
        }

        let workDay = WorkDay(
            dayOfWeek: dayOfWeek,
            dateString: Self.dateFormatter.string(from: date),
            workTime: workTime,
            isFree: isFree
        )

        return ParsedDaySchedule(events: events, workDay: workDay)
    }

    private func parseBlockType(blockType: String, blockValue: String) -> (String, ScheduleEventType) {
        if blockType == "workshop" || blockValue.contains("公开课") {
            return ("公开课", .publicClass)
        } else if blockType == "oneToOne" || blockType == "in-store coaching" || (blockValue.contains("私教") && !blockValue.contains("答疑")) {
            return ("到店私教课程", .privateClass)
        } else if blockType == "in-store consultation" || (blockValue.contains("私教") && blockValue.contains("答疑") && blockValue.contains("到店")) {
            return ("到店私教答疑", .inStoreConsult)
        } else if blockValue.contains("私教") && blockValue.contains("答疑") && blockValue.contains("线上") {
            return ("线上私教答疑", .onlineConsult)
        } else if blockType == "data_migration" || blockValue.contains("快速上手") {
            return ("快速上手", .quickStart)
        } else if blockType == "storeSupport" || blockValue.contains("门店支持") {
            return ("门店支持", .storeSupport)
        } else if blockValue.contains("离开") {
            return ("离开时段", .leave)
        } else if blockValue.contains("休息") {
            return ("休息时间", .free)
        }
        return (blockValue.isEmpty ? "其他" : blockValue, .free)
    }

    // MARK: - 当日/本周数据查询
    func dailyServiceMinutes(date: Date) -> Int { getLog(for: date).adjustedServiceMinutes(isCappingEnabled: enableOutlierTimeCapping) }
    func dailyAfterSalesMinutes(date: Date) -> Int { getLog(for: date).afterSalesMinutes }
    func dailyStoreMinutes(date: Date) -> Int { getLog(for: date).storeSupportMinutes }
    func dailyPublicClassCount(date: Date) -> Int { getLog(for: date).publicClassCount }
    func dailyPrivateClassCount(date: Date) -> Int { getLog(for: date).privateClassCount }
    func dailyTotalMinutes(date: Date) -> Int { dailyServiceMinutes(date: date) + dailyAfterSalesMinutes(date: date) + dailyStoreMinutes(date: date) }

    func weeklyServiceMinutes() -> Int { weeklyServiceMinutes(for: Date()) }
    func weeklyAfterSalesMinutes() -> Int { weeklyAfterSalesMinutes(for: Date()) }
    func weeklyStoreMinutes() -> Int { weeklyStoreMinutes(for: Date()) }
    func weeklyTotalMinutes() -> Int { weeklyTotalMinutes(for: Date()) }
    func weeklyClassCount() -> Int { weeklyClassCount(for: Date()) }
    func weeklyPublicClassCount() -> Int { weeklyPublicClassCount(for: Date()) }
    func weeklyPrivateClassCount() -> Int { weeklyPrivateClassCount(for: Date()) }
    func weeklyDataForChart() -> [DailyData] { weeklyDataForChart(for: Date()) }

    // MARK: - 周汇总缓存
    private var weeklySummaryCache: [String: WeeklySummary] = [:]

    struct WeeklySummary {
        let serviceMinutes: Int
        let afterSalesMinutes: Int
        let storeMinutes: Int
        let totalMinutes: Int
        let classCount: Int
        let publicClassCount: Int
        let privateClassCount: Int
        let quickStartCount: Int
        let onlineConsultCount: Int
        let storeSupportCount: Int
        let inStoreConsultCount: Int
        let afterSalesClassCount: Int
        let totalClassCount: Int
    }

    private func getWeeklySummary(for date: Date) -> WeeklySummary {
        let key = Self.dateFormatter.string(from: date)
        if let cached = weeklySummaryCache[key] { return cached }

        let days = weekDays(for: date)
        var svc = 0, asMin = 0, store = 0
        var pub = 0, priv = 0, qs = 0
        var online = 0, ss = 0, inStore = 0, asClass = 0

        let capping = enableOutlierTimeCapping

        for day in days {
            let log = dailyLogs[day] ?? DailyServiceLog(date: day)
            svc += log.adjustedServiceMinutes(isCappingEnabled: capping)
            asMin += log.afterSalesMinutes
            store += log.storeSupportMinutes
            pub += log.publicClassCount
            priv += log.privateClassCount
            qs += log.quickStartCount
            online += log.onlineConsultCount
            ss += log.storeSupportCount
            inStore += log.inStoreConsultCount
            asClass += log.afterSalesClassCount
        }

        let summary = WeeklySummary(
            serviceMinutes: svc, afterSalesMinutes: asMin, storeMinutes: store,
            totalMinutes: svc + asMin + store,
            classCount: pub + priv, publicClassCount: pub, privateClassCount: priv,
            quickStartCount: qs, onlineConsultCount: online,
            storeSupportCount: ss, inStoreConsultCount: inStore,
            afterSalesClassCount: asClass,
            totalClassCount: pub + priv + qs + online + ss + inStore + asClass
        )
        weeklySummaryCache[key] = summary
        return summary
    }

    private func invalidateWeeklySummaryCache() {
        weeklySummaryCache.removeAll()
    }

    func weeklyServiceMinutes(for date: Date) -> Int { getWeeklySummary(for: date).serviceMinutes }
    func weeklyAfterSalesMinutes(for date: Date) -> Int { getWeeklySummary(for: date).afterSalesMinutes }
    func weeklyStoreMinutes(for date: Date) -> Int { getWeeklySummary(for: date).storeMinutes }
    func weeklyTotalMinutes(for date: Date) -> Int { getWeeklySummary(for: date).totalMinutes }
    func weeklyClassCount(for date: Date) -> Int { getWeeklySummary(for: date).classCount }
    func weeklyPublicClassCount(for date: Date) -> Int { getWeeklySummary(for: date).publicClassCount }
    func weeklyPrivateClassCount(for date: Date) -> Int { getWeeklySummary(for: date).privateClassCount }
    func weeklyQuickStartCount(for date: Date) -> Int { getWeeklySummary(for: date).quickStartCount }
    func weeklyOnlineConsultCount(for date: Date) -> Int { getWeeklySummary(for: date).onlineConsultCount }
    func weeklyStoreSupportCount(for date: Date) -> Int { getWeeklySummary(for: date).storeSupportCount }
    func weeklyInStoreConsultCount(for date: Date) -> Int { getWeeklySummary(for: date).inStoreConsultCount }
    func weeklyAfterSalesClassCount(for date: Date) -> Int { getWeeklySummary(for: date).afterSalesClassCount }
    func weeklyTotalClassCount(for date: Date) -> Int { getWeeklySummary(for: date).totalClassCount }

    func weeklyStoreSupportQuota(for date: Date) -> Int {
        Int(Double(weeklyTotalClassCount(for: date)) * 0.3)
    }

    func weeklyAfterSalesQuota(for date: Date) -> Int {
        Int(Double(weeklyTotalClassCount(for: date)) * 0.1)
    }

    func dailyAfterSalesClassCount(date: Date) -> Int { getLog(for: date).afterSalesClassCount }

    func customRangeSummary(from startDate: Date, to endDate: Date) -> CustomRangeSummaryData {
        let calendar = Calendar.current
        var current = calendar.startOfDay(for: startDate)
        let endDay = calendar.startOfDay(for: endDate)

        var totalServiceMinutes = 0, publicClassCount = 0, privateClassCount = 0
        var quickStartCount = 0, onlineConsultCount = 0, inStoreConsultCount = 0
        var storeSupportCount = 0, storeSupportMinutes = 0, totalAfterSalesMinutes = 0

        let capping = enableOutlierTimeCapping

        while current <= endDay {
            let dateStr = dateToString(current)
            let log = dailyLogs[dateStr] ?? DailyServiceLog(date: dateStr)

            totalServiceMinutes += log.adjustedServiceMinutes(isCappingEnabled: capping)
            publicClassCount += log.publicClassCount
            privateClassCount += log.privateClassCount
            quickStartCount += log.quickStartCount
            onlineConsultCount += log.onlineConsultCount
            inStoreConsultCount += log.inStoreConsultCount
            storeSupportCount += log.storeSupportCount
            storeSupportMinutes += log.storeSupportMinutes
            totalAfterSalesMinutes += log.afterSalesMinutes

            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }

        let totalClassCount = publicClassCount + privateClassCount + quickStartCount + onlineConsultCount + inStoreConsultCount
        // 门店支持按全部服务时间占比计算；额度取整到分钟，避免展示小数分钟。
        let totalMinutes = totalServiceMinutes + totalAfterSalesMinutes + storeSupportMinutes
        let storeSupportQuotaMinutes = Int(Double(totalMinutes) * 0.3)
        let isOverQuota = storeSupportMinutes > storeSupportQuotaMinutes
        let startDay = dateToString(calendar.startOfDay(for: startDate))
        let endDayString = dateToString(endDay)
        let newestLoggedDate = dailyLogs.keys
            .filter {
                $0 >= startDay && $0 <= endDayString &&
                (dailyLogs[$0]?.storeSupportCount ?? 0) > 0 &&
                (dailyLogs[$0]?.storeSupportMinutes ?? 0) > 0
            }
            .max()
        let newestLog = newestLoggedDate.flatMap { dailyLogs[$0] }
        let newestSupport = scheduleEvents
            .filter {
                $0.type == .storeSupport && $0.date == newestLoggedDate && $0.recordedDurationMinutes > 0
            }
            .max { left, right in
                (left.date ?? "", left.startHour, left.startMinute) < (right.date ?? "", right.startHour, right.startMinute)
            }
        // 旧周逐节日程可能已被覆盖，但每日汇总仍保留该日时长和节数。
        // 最新一天仅一节时可直接还原时长；多节时只估算该日每节平均值。
        let fallbackMinutes = (newestLog?.storeSupportCount ?? 0) > 0
            ? Int(ceil(Double(newestLog?.storeSupportMinutes ?? 0) / Double(newestLog?.storeSupportCount ?? 1))) : 0
        let estimatedExcludedMinutes = isOverQuota ? min(storeSupportMinutes, newestSupport?.recordedDurationMinutes ?? fallbackMinutes) : 0
        let remainingAfterOneExclusion = storeSupportMinutes - estimatedExcludedMinutes
        let totalAfterOneExclusion = totalMinutes - estimatedExcludedMinutes
        let stillOverAfterOneExclusion = isOverQuota &&
            remainingAfterOneExclusion > Int(Double(totalAfterOneExclusion) * 0.3)

        return CustomRangeSummaryData(
            totalServiceMinutes: totalServiceMinutes,
            publicClassCount: publicClassCount,
            privateClassCount: privateClassCount,
            totalClassCount: totalClassCount,
            storeSupportCount: storeSupportCount,
            storeSupportMinutes: storeSupportMinutes,
            totalMinutes: totalMinutes,
            storeSupportQuotaMinutes: storeSupportQuotaMinutes,
            storeSupportOverQuota: isOverQuota,
            estimatedExcludedMinutes: estimatedExcludedMinutes,
            exclusionUsesAverage: newestSupport == nil && (newestLog?.storeSupportCount ?? 0) > 1,
            exclusionUsesDailyTotal: newestSupport == nil && newestLog?.storeSupportCount == 1,
            exclusionEstimateUnavailable: isOverQuota && newestSupport == nil && newestLog == nil,
            stillOverAfterOneExclusion: stillOverAfterOneExclusion,
            totalAfterSalesMinutes: totalAfterSalesMinutes
        )
    }

    struct CustomRangeSummaryData {
        let totalServiceMinutes: Int
        let publicClassCount: Int
        let privateClassCount: Int
        let totalClassCount: Int
        let storeSupportCount: Int
        let storeSupportMinutes: Int
        let totalMinutes: Int
        let storeSupportQuotaMinutes: Int
        let storeSupportOverQuota: Bool
        let estimatedExcludedMinutes: Int
        let exclusionUsesAverage: Bool
        let exclusionUsesDailyTotal: Bool
        let exclusionEstimateUnavailable: Bool
        let stillOverAfterOneExclusion: Bool
        let totalAfterSalesMinutes: Int
    }

    func weeklyDataForChart(for date: Date) -> [DailyData] {
        let capping = enableOutlierTimeCapping
        return weekDays(for: date).map { dateStr in
            let log = dailyLogs[dateStr] ?? DailyServiceLog(date: dateStr)
            return DailyData(
                date: dateStr,
                serviceMinutes: log.adjustedServiceMinutes(isCappingEnabled: capping),
                afterSalesMinutes: log.afterSalesMinutes,
                storeSupportMinutes: log.storeSupportMinutes
            )
        }
    }

    /// 本机设备标识（沿用旧版持久化 key，升级后保持同一个值）。
    func getCurrentSerialNumber() -> String {
        DeviceIdentity.serialNumber()
    }

    // MARK: - coachServiceList 整周并发拉取（性能优化）
    /// 并发拉取整周 coachServiceList（7 天并行），返回 [日期字符串: 该日记录数组]。
    /// 原先 parseCoachServices / fetchUnstartedBusinessIds / fetchServiceListAndDetectDuplicates
    /// 各按天串行请求同一接口，导致一次同步请求多达 20+ 次且串行排队。
    /// 现改为并发一次性拉取，交由各解析逻辑复用。
    private func fetchWeeklyCoachServiceList(for weekStart: Date) async -> [String: [[String: Any]]] {
        guard hasAuthToken() else { return [:] }
        let dates = weekDaysUpToToday(for: weekStart)
        let token = authToken
        let headers = safariHeaders
        var result: [String: [[String: Any]]] = [:]

        await withTaskGroup(of: (String, Data)?.self) { group in
            for dateStr in dates {
                group.addTask {
                    guard let url = URL(string: "https://ondemand.china-dt.com/mvp/icoachpc/coachServiceList?serviceDate=\(dateStr)&app=2") else { return nil }
                    var request = URLRequest(url: url)
                    request.httpMethod = "GET"
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else { return nil }
                        return (dateStr, data)
                    } catch {
                        return nil
                    }
                }
            }
            for await item in group {
                guard let (dateStr, data) = item,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let services = Self.extractCoachServiceList(from: json) else { continue }
                result[dateStr] = services
            }
        }
        return result
    }

    /// 从 coachServiceList 响应中提取记录数组（无状态，可在任意隔离域调用）
    nonisolated private static func extractCoachServiceList(from json: [String: Any]) -> [[String: Any]]? {
        if let dataArray = json["data"] as? [[String: Any]] {
            return dataArray
        } else if let obj = json["data"] as? [String: Any] {
            if let l = obj["coachServiceList"] as? [[String: Any]] { return l }
            else if let l = obj["list"] as? [[String: Any]] { return l }
            else if let l = obj["data"] as? [[String: Any]] { return l }
        }
        return nil
    }

    /// 从记录中提取 status 字符串（无状态，可在任意隔离域调用）
    nonisolated private static func statusString(from item: [String: Any]) -> String {
        if let s = item["status"] as? String { return s }
        if let i = item["status"] as? Int { return String(i) }
        if let d = item["status"] as? Double { return String(Int(d)) }
        return ""
    }

    // MARK: - 课程解析（Coach Workstation coachServiceList）
    struct CoachService {
        let date: String          // yyyy-MM-dd
        let dayOfWeek: Int
        let startHour: Int
        let startMinute: Int
        let endHour: Int
        let endMinute: Int
        let durationMinutes: Int       // 真实服务分钟数；未迁出或时间异常时为 0
        let displayDurationMinutes: Int // 仅供日历和当日课程块占位
        let timeState: ScheduleTimeState?
        let title: String
        let type: ScheduleEventType
        let isCountable: Bool     // true=已开始/结束(status 1/2，计入统计)；false=预约未开始(status 0，仅映射日历)
    }

    /// 从已拉取的整周 coachServiceList 数据解析全部课程（Coach Workstation 是完整课程源）。
    /// 类型判定：
    ///   businessType=storeSupport → 门店支持
    ///   type=COACHQA → 到店答疑；type=COACHLESSON / businessType=coachingService → 私教课；type=COACHCLASS → 公开课
    ///   type=storecoach：consultationType=data_migration → 快速上手，否则 → 到店答疑
    /// 公开课按「serviceName + endTime」去重，取 startTime 最早（时长最长）的一条。
    /// 无 endTime 只为日程占位：答疑 15 分钟，其余 30 分钟；统计分钟数为 0。
    func parseCoachServices(from weekly: [String: [[String: Any]]]) -> [CoachService] {
        var services: [CoachService] = []

        for (_, listArray) in weekly {
            // 公开课去重：同 serviceName + endTime 只保留 startTime 最早（时长最长）的一条
            var classDedup: [String: (startTime: String, service: CoachService)] = [:]

            for item in listArray {
                let status = Self.statusString(from: item)
                let isCountable: Bool
                if status == "1" || status == "2" {
                    isCountable = true
                } else if status == "0" {
                    isCountable = false   // 预约未开始：只映射日历块，不计数
                } else {
                    continue
                }

                let typeStr = (item["type"] as? String) ?? ""
                let businessType = (item["businessType"] as? String) ?? ""

                let eventType: ScheduleEventType
                if businessType == "storeSupport" {
                    eventType = .storeSupport
                } else if typeStr == "COACHQA" {
                    eventType = .inStoreConsult
                } else if typeStr == "COACHLESSON" || businessType == "coachingService" {
                    eventType = .privateClass
                } else if typeStr == "COACHCLASS" {
                    eventType = .publicClass
                } else if typeStr == "storecoach" {
                    let ct = (item["consultationType"] as? String) ?? ""
                    eventType = (ct == "data_migration") ? .quickStart : .inStoreConsult
                } else {
                    continue
                }

                guard let startTimeStr = item["startTime"] as? String,
                      let startDate = Self.timeFormatter.date(from: startTimeStr) else { continue }

                let dayOfWeek = Self.calendar.component(.weekday, from: startDate)
                let startHour = Self.calendar.component(.hour, from: startDate)
                let startMinute = Self.calendar.component(.minute, from: startDate)

                let placeholderMinutes = (eventType == .inStoreConsult || eventType == .onlineConsult) ? 15 : 30
                var actualMinutes = 0
                var displayMinutes = placeholderMinutes
                var timeState: ScheduleTimeState? = .awaitingCheckout
                var endDate = Self.calendar.date(byAdding: .minute, value: placeholderMinutes, to: startDate) ?? startDate
                if let endTimeStr = item["endTime"] as? String,
                   !endTimeStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let end = Self.timeFormatter.date(from: endTimeStr), end > startDate {
                        // 只从实际迁入/迁出时间取时长。正时长不足一分钟按 1 分钟计。
                        actualMinutes = Int(ceil(end.timeIntervalSince(startDate) / 60))
                        displayMinutes = actualMinutes
                        endDate = end
                        timeState = nil
                    } else {
                        timeState = .invalidEndTime
                    }
                }

                let endHour = Self.calendar.component(.hour, from: endDate)
                let endMinute = Self.calendar.component(.minute, from: endDate)

                // 标题：xpos 有 serviceName（取【】内），其余用类型名
                var title = eventType.rawValue
                if let serviceName = item["serviceName"] as? String, !serviceName.isEmpty {
                    var name = serviceName
                    if let open = name.firstIndex(of: "【"), let close = name.firstIndex(of: "】"), open < close {
                        name = String(name[name.index(after: open)..<close])
                    }
                    title = name
                }

                let service = CoachService(
                    date: Self.dateFormatter.string(from: startDate),
                    dayOfWeek: dayOfWeek,
                    startHour: startHour, startMinute: startMinute,
                    endHour: endHour, endMinute: endMinute,
                    durationMinutes: actualMinutes,
                    displayDurationMinutes: displayMinutes,
                    timeState: timeState,
                    title: title,
                    type: eventType,
                    isCountable: isCountable
                )

                if eventType == .publicClass {
                    let serviceName = (item["serviceName"] as? String) ?? ""
                    let endTimeRaw = (item["endTime"] as? String) ?? ""
                    let key = "\(serviceName)|\(endTimeRaw)|\(status)"
                    if let existing = classDedup[key] {
                        if startTimeStr < existing.startTime {
                            classDedup[key] = (startTimeStr, service)
                        }
                    } else {
                        classDedup[key] = (startTimeStr, service)
                    }
                } else {
                    services.append(service)
                }
            }

            for (_, entry) in classDedup {
                services.append(entry.service)
            }
        }

        return services
    }

    // MARK: - 重复顾客检测
    func fetchServiceListAndDetectDuplicates(from weekly: [String: [[String: Any]]]) {
        // 先清零，避免解析失败时保留旧值
        duplicateCustomers = []
        weeklyCustomerCount = 0

        var allServices: [ServiceRecord] = []
        for (dateStr, listArray) in weekly {
            for item in listArray {
                let customerIdStr: String? = {
                    if let id = item["customerId"] as? String { return id }
                    if let id = item["customerId"] as? Int { return String(id) }
                    if let id = item["customerId"] as? Double { return String(Int(id)) }
                    return nil
                }()

                let startTimeStr: String? = {
                    if let time = item["startTime"] as? String { return time }
                    if let time = item["serviceTime"] as? String { return time }
                    if let time = item["createTime"] as? String { return time }
                    return nil
                }()

                if let customerId = customerIdStr, let startTime = startTimeStr {
                    allServices.append(ServiceRecord(
                        customerId: customerId,
                        startTime: startTime,
                        serviceDate: dateStr
                    ))
                }
            }
        }

        duplicateCustomers = detectDuplicateCustomers(in: allServices)
        let uniqueCustomerIds = Set(allServices.map { $0.customerId })
        weeklyCustomerCount = uniqueCustomerIds.count
    }

    private func detectDuplicateCustomers(in services: [ServiceRecord]) -> [DuplicateCustomer] {
        var customerCounts: [String: [ServiceRecord]] = [:]

        for service in services {
            customerCounts[service.customerId, default: []].append(service)
        }

        return customerCounts
            .filter { $0.value.count >= 2 }
            .map { DuplicateCustomer(customerId: $0.key, services: $0.value.sorted { $0.startTime < $1.startTime }) }
    }

    // MARK: - 差评检测
    func fetchBadReviews(for weekStart: Date) async {
        guard hasAuthToken() else {
            badReviews = []
            return
        }

        guard let url = URL(string: "https://ondemand.china-dt.com/mvp/ci/getList") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applySafariHeaders(to: &request)

        let body: [String: String] = [
            "pageNum": "1", "pageSize": "10",
            "businessType": "", "connectionType": "",
            "rateScore": "", "approvalStatus": "",
            "rateTime": "", "dealerId": "",
            "storeId": "", "feedbackStatus": ""
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataArray = json["data"] as? [[String: Any]] else { return }

            var reviews: [BadReview] = []
            for item in dataArray {
                if let rateScore = item["rateScore"] as? String,
                   let rateTime = item["rateTime"] as? String {
                    reviews.append(BadReview(
                        rateScore: rateScore,
                        rateTime: rateTime,
                        content: item["content"] as? String
                    ))
                }
            }

            badReviews = reviews.filter { Int($0.rateScore) ?? 5 < 4 }
        } catch {
            print("Failed to fetch bad reviews: \(error)")
        }
    }

    // MARK: - 每周重复顾客数据管理
    func loadWeeklyDuplicateData(for weekStart: Date) {
        let weekKey = Self.dateFormatter.string(from: weekStart)
        if let data = weeklyDuplicateData[weekKey] {
            duplicateCustomers = data.duplicateCustomers
            badReviews = data.badReviews
            weeklyCustomerCount = data.customerCount
        } else {
            duplicateCustomers = []
            badReviews = []
            weeklyCustomerCount = 0
            }
    }

    func saveWeeklyDuplicateData(for weekStart: Date) {
        let weekKey = Self.dateFormatter.string(from: weekStart)
        weeklyDuplicateData[weekKey] = WeeklyDuplicateData(
            weekStart: weekKey,
            duplicateCustomers: duplicateCustomers,
            badReviews: badReviews,
            customerCount: weeklyCustomerCount,
            lastUpdated: Date()
        )
        saveData()
    }

    // MARK: - 提醒事项
    func refreshIncompleteReminderCount(for weekStart: Date) {
        let url = getDocumentsDirectory().appendingPathComponent("reminders.json")
        guard let data = try? Data(contentsOf: url),
              let reminders = try? JSONDecoder().decode([ReminderItem].self, from: data) else {
            incompleteReminderCount = 0
            return
        }
        let weekKey = Self.dateFormatter.string(from: weekStart)
        incompleteReminderCount = reminders.filter { $0.weekStartDate == weekKey && !$0.isCompleted }.count
    }
}
