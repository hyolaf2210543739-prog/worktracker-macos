import SwiftUI
import WebKit

struct SyncSettingsView: View {
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var currentWeekStart: Date

    @State private var loginType: LoginType = .myCoach
    @State private var username = ""
    @State private var password = ""
    @State private var token = ""
    @State private var syncWeekStart = Date()
    @State private var workbenchLoginActive = false
    @State private var showWorkbenchBrowser = false
    @State private var browserRevealTask: Task<Void, Never>?
    @State private var webLoginSuccess = false
    @State private var webLoginStage: WebLoginStage = .idle
    @State private var showPrivateCoachWelcome = false
    @State private var showPrivateCoachDataWindow = false

    private let workbenchLoginURL = URL(string: "https://login-keycloak.myworkbench.com/realms/persona/protocol/openid-connect/auth?client_id=Myworkbench&redirect_uri=https%3A%2F%2Fmyworkbench.com&response_type=code&scope=openid")!

    private enum LoginType: String, CaseIterable, Identifiable {
        case myCoach
        case myWorkbench
        case manualToken

        var id: String { rawValue }
        var title: String {
            switch self {
            case .myCoach: return "MyCoach"
            case .myWorkbench: return "MyWorkbench"
            case .manualToken: return "高级"
            }
        }
        var subtitle: String {
            switch self {
            case .myCoach: return "Apple 账号直连"
            case .myWorkbench: return "品牌方安全登录"
            case .manualToken: return "手动配置 Token"
            }
        }
        var icon: String {
            switch self {
            case .myCoach: return "person.crop.circle.badge.checkmark"
            case .myWorkbench: return "building.2.crop.circle"
            case .manualToken: return "key.horizontal.fill"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AppPanelHeader(
                title: "数据同步",
                subtitle: "连接账号，把课程、排班与服务记录保持在最新状态",
                systemName: "arrow.triangle.2.circlepath.icloud.fill"
            ) {
                Button { isPresented = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(AppTheme.cardInset, in: Circle())
                }
                .buttonStyle(.plain)
                .help("关闭")
            }

            ScrollView {
                VStack(spacing: 16) {
                    if let user = viewModel.currentUser {
                        signedInCard(user)
                    } else {
                        connectionCard
                    }

                    syncCard
                }
                .padding(20)
            }
            .background(AppTheme.canvas)
        }
        .frame(width: 720, height: 760)
        .sheet(isPresented: $showPrivateCoachWelcome) {
            PrivateCoachWelcomeView(onConfirm: {
                showPrivateCoachWelcome = false
                showPrivateCoachDataWindow = true
            })
        }
        .sheet(isPresented: $showPrivateCoachDataWindow) {
            PrivateCoachDataWindow(viewModel: viewModel, isPresented: $showPrivateCoachDataWindow)
        }
        .onChange(of: webLoginSuccess) { _, success in
            if success && !token.isEmpty {
                browserRevealTask?.cancel()
                showWorkbenchBrowser = false
                completeWebLogin()
            }
        }
        .onChange(of: viewModel.currentUser) { _, user in
            if isPrivateCoachManager(user) { showPrivateCoachWelcome = true }
        }
        .onAppear {
            syncWeekStart = currentWeekStart
            username = viewModel.savedUsername ?? ""
            if viewModel.hasAuthToken() { token = "已配置" }
            if isPrivateCoachManager(viewModel.currentUser) { showPrivateCoachWelcome = true }
        }
        .onDisappear { browserRevealTask?.cancel() }
    }

    private func signedInCard(_ user: WorkTrackerViewModel.UserInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                CachedUserAvatarView(user: user, revision: viewModel.avatarRevision, size: 52)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(user.userName).font(.headline)
                        Label("已连接", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.positive)
                    }
                    Text(user.storeName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("退出登录", role: .destructive) { performLogout() }
                    .buttonStyle(.borderless)
            }

            AppStatusBanner(
                title: "账号连接正常",
                message: "课程与排班将从 MyCoach 服务同步到这台 Mac。",
                systemName: "lock.shield.fill",
                color: AppTheme.positive
            )
        }
        .surfaceCard()
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(title: "连接数据源", subtitle: "选择你平时使用的入口", systemName: "link")

            HStack(spacing: 10) {
                ForEach(LoginType.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            loginType = item
                            if item != .myWorkbench {
                                browserRevealTask?.cancel()
                                workbenchLoginActive = false
                                showWorkbenchBrowser = false
                                webLoginStage = .idle
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: item.icon)
                                    .foregroundStyle(loginType == item ? AppTheme.accent : .secondary)
                                Spacer()
                                if loginType == item {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.accent)
                                }
                            }
                            Text(item.title).font(.subheadline.weight(.semibold))
                            Text(item.subtitle).font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                        .background(loginType == item ? AppTheme.accent.opacity(0.09) : AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(loginType == item ? AppTheme.accent.opacity(0.42) : AppTheme.separator, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Group {
                switch loginType {
                case .myCoach: myCoachLogin
                case .myWorkbench: myWorkbenchLogin
                case .manualToken: manualTokenLogin
                }
            }

            if case .failed(let error) = viewModel.loginStatus {
                AppStatusBanner(title: "登录未完成", message: error, systemName: "exclamationmark.triangle.fill", color: AppTheme.destructive)
            }
        }
        .surfaceCard()
    }

    private var myCoachLogin: some View {
        VStack(alignment: .leading, spacing: 13) {
            labeledCredentials

            HStack {
                Label("通过 MyCoach 官方接口安全登录", systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    guard !username.isEmpty, !password.isEmpty else { return }
                    Task { await viewModel.login(username: username, password: password) }
                } label: {
                    if viewModel.loginStatus == .loggingIn {
                        ProgressView().controlSize(.small)
                        Text("正在登录")
                    } else {
                        Text("连接 MyCoach")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(username.isEmpty || password.isEmpty || viewModel.loginStatus == .loggingIn)
            }
        }
    }

    private var myWorkbenchLogin: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !workbenchLoginActive {
                labeledCredentials

                AppStatusBanner(
                    title: "后台完成品牌方验证",
                    message: "登录会先在后台浏览器中完成并自动捕获状态。仅当 15 秒仍未完成时，才显示品牌方页面供你继续操作。",
                    systemName: "lock.shield.fill",
                    color: .indigo
                )

                HStack {
                    Label("密码仅用于当前登录，不写入本地", systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("安全登录") {
                        startWorkbenchLogin()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(username.isEmpty || password.isEmpty)
                }
            } else {
                WorkbenchLoginProgress(stage: webLoginStage)

                if !showWorkbenchBrowser {
                    AppStatusBanner(
                        title: "正在后台登录",
                        message: "无需操作。若 15 秒内未能捕获登录状态，品牌方页面会自动显示。",
                        systemName: "eye.slash.fill",
                        color: .indigo
                    )
                }

                // WKWebView 始终存在以维持完整浏览器登录链路；前 15 秒只隐藏画面，
                // 超时后再展开，避免用户看到自动填表和页面跳转过程。
                WebLoginView(
                    url: workbenchLoginURL,
                    token: $token,
                    isLoggedIn: $webLoginSuccess,
                    username: username,
                    password: password,
                    automaticallySubmit: true,
                    stage: $webLoginStage
                )
                .frame(height: showWorkbenchBrowser ? 360 : 1)
                .opacity(showWorkbenchBrowser ? 1 : 0.001)
                .allowsHitTesting(showWorkbenchBrowser)
                .accessibilityHidden(!showWorkbenchBrowser)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppTheme.separator, lineWidth: 1)
                }

                HStack {
                    Text(showWorkbenchBrowser ? "请在上方完成验证码或品牌方要求的额外验证。" : "密码仅用于当前浏览器会话，不写入本地。")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(showWorkbenchBrowser ? "重新开始" : "取消登录", action: resetWorkbenchLogin)
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var manualTokenLogin: some View {
        VStack(alignment: .leading, spacing: 13) {
            AppStatusBanner(
                title: "高级连接方式",
                message: "仅在支持人员指导下使用。Token 会保存在本机，用于访问 MyCoach 数据接口。",
                systemName: "wrench.and.screwdriver.fill",
                color: AppTheme.warning
            )
            SecureField("Bearer Token", text: $token)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("保存 Token") { saveToken() }
                    .buttonStyle(.borderedProminent)
                    .disabled(token.isEmpty || token == "已配置")
            }
        }
    }

    private var labeledCredentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("账号或邮箱", text: $username)
                .textFieldStyle(.roundedBorder)
            SecureField("密码", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if loginType == .myCoach, !username.isEmpty, !password.isEmpty {
                        Task { await viewModel.login(username: username, password: password) }
                    }
                }
        }
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(title: "同步范围", subtitle: "日程、课程与统计数据会一起更新", systemName: "calendar.badge.clock")

            HStack(spacing: 12) {
                Button { moveWeek(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)

                VStack(spacing: 3) {
                    Text(formatWeekRange()).font(.headline)
                    Text("周日开始 · 共 7 天").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                Button { moveWeek(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                Button("本周") { syncWeekStart = currentWeekStart }
                    .buttonStyle(.bordered)
                Button("上周") { syncWeekStart = Calendar.current.date(byAdding: .weekOfYear, value: -1, to: currentWeekStart) ?? currentWeekStart }
                    .buttonStyle(.bordered)
                Spacer()
                if let lastSync = viewModel.lastSyncTime {
                    Text("上次拉取课程 \(DateFormatter.ymdHms.string(from: lastSync))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.syncStatus == .success {
                AppStatusBanner(title: "课程同步完成", message: "课程与排班已写入本机，数据只保存在这台 Mac。", systemName: "checkmark.circle.fill", color: AppTheme.positive)
            } else if case .failed(let error) = viewModel.syncStatus {
                AppStatusBanner(title: "同步失败", message: error, systemName: "exclamationmark.triangle.fill", color: AppTheme.destructive)
            }

            Button(action: syncData) {
                HStack(spacing: 9) {
                    if viewModel.syncStatus == .syncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                    Text(viewModel.syncStatus == .syncing ? "正在同步课程与排班…" : "立即同步所选周")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!viewModel.hasAuthToken() || viewModel.syncStatus == .syncing)

            if !viewModel.hasAuthToken() {
                Text("连接账号后即可同步")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .surfaceCard()
    }

    private func moveWeek(_ offset: Int) {
        syncWeekStart = Calendar.current.date(byAdding: .weekOfYear, value: offset, to: syncWeekStart) ?? syncWeekStart
    }

    private func saveToken() {
        guard !token.isEmpty, token != "已配置" else { return }
        viewModel.setAuthToken(token)
        token = "已配置"
    }

    private func completeWebLogin() {
        guard !token.isEmpty else { return }
        viewModel.setAuthToken(token)
        viewModel.userLoggedIn = true
        viewModel.saveLoginStatus()
        viewModel.loginStatus = .success
        Task {
            await viewModel.fetchUserInfo()
            if viewModel.currentUser != nil {
                viewModel.saveUserInfo()
                webLoginStage = .success
                workbenchLoginActive = false
            } else {
                viewModel.loginStatus = .failed("登录已完成，但暂时无法读取 MyCoach 账户信息")
            }
        }
    }

    private func performLogout() {
        viewModel.logout()
        token = ""
        password = ""
        webLoginSuccess = false
        workbenchLoginActive = false
        showWorkbenchBrowser = false
        webLoginStage = .idle

        let dataStore = WKWebsiteDataStore.default()
        dataStore.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records) {}
        }
    }

    private func startWorkbenchLogin() {
        guard !username.isEmpty, !password.isEmpty else { return }
        browserRevealTask?.cancel()
        token = ""
        webLoginSuccess = false
        webLoginStage = .loading
        workbenchLoginActive = true
        showWorkbenchBrowser = false

        browserRevealTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, workbenchLoginActive, !webLoginSuccess else { return }
            withAnimation(.easeInOut(duration: 0.2)) { showWorkbenchBrowser = true }
        }
    }

    private func resetWorkbenchLogin() {
        browserRevealTask?.cancel()
        workbenchLoginActive = false
        showWorkbenchBrowser = false
        webLoginSuccess = false
        token = ""
        webLoginStage = .idle
    }

    private func syncData() {
        Task {
            await viewModel.syncData(withWeekStart: syncWeekStart)
            await viewModel.syncSchedule(withWeekStart: syncWeekStart)
        }
    }

    private func formatWeekRange() -> String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: syncWeekStart) ?? syncWeekStart
        return "\(DateFormatter.cnMD.string(from: syncWeekStart)) – \(DateFormatter.cnMD.string(from: end))"
    }

    private func isPrivateCoachManager(_ user: WorkTrackerViewModel.UserInfo?) -> Bool {
        guard let user else { return false }
        return user.userName.contains("北京尚派正品科技有限公司") && user.storeName.contains("北京尚派正品科技有限公司")
    }
}

private struct WorkbenchLoginProgress: View {
    let stage: WebLoginStage

    private var presentation: (String, String, Color, Bool) {
        switch stage {
        case .idle, .loading: return ("正在安全打开 MyWorkbench", "建立品牌方浏览器会话", AppTheme.accent, true)
        case .filling: return ("正在填写登录信息", "账号密码仅映射到当前页面", .indigo, true)
        case .waitingForVerification: return ("等待品牌方验证", "如需验证码，请在浏览器中完成", .orange, true)
        case .openingMyCoach: return ("正在进入 MyCoach", "验证成功，正在打开课程服务", .purple, true)
        case .capturingToken: return ("正在建立数据连接", "即将读取课程与排班", .teal, true)
        case .success: return ("连接成功", "MyCoach 数据源已经就绪", AppTheme.positive, false)
        case .failed(let message): return ("需要你继续操作", message, AppTheme.warning, false)
        }
    }

    var body: some View {
        let info = presentation
        HStack(spacing: 13) {
            ZStack {
                Circle().fill(info.2.opacity(0.12)).frame(width: 34, height: 34)
                Image(systemName: info.3 ? "arrow.triangle.2.circlepath" : (stage == .success ? "checkmark" : "hand.tap.fill"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(info.2)
                    .frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(info.0).font(.subheadline.weight(.semibold))
                Text(info.1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if info.3 { ProgressView().controlSize(.small) }
        }
        .padding(12)
        .background(info.2.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}
