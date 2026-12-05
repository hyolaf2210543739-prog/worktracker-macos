import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 在应用内登录 Apple 账号，使用 macOS 的本机设备认证签出 IPA。
struct IPASigningView: View {
    @Environment(\.dismiss) private var dismiss

    // 输入
    @State private var ipaURL: URL?
    @State private var appleID: String = ""
    @State private var password: String = ""
    @State private var deviceUDID: String = ""
    @State private var customBundleID: String = ""

    // 状态
    @State private var isSigning = false
    @State private var signingViewVisible = false
    @State private var statusText: String?
    @State private var needsVerification = false
    @State private var verificationCode = ""
    @State private var verificationContinuation: CheckedContinuation<String?, Never>?
    @State private var resultMessage: String?
    @State private var outputURL: URL?
    @State private var detectedDevices: [DeviceDetector.Device] = []
    @State private var deviceNames: [String: String] = [:]
    @State private var logs: [String] = []
    @State private var isInstalling = false
    @State private var isDetectingDevices = false
    @State private var installTransport: DeviceInstallTransport = .automatic
    @State private var installationCancellation: DeviceOperationCancellation?
    @State private var installationID = UUID()
    @State private var installMessage: String?
    // 签名历史：命中 7 天内签过的记录（同 IPA + 同设备），可直接安装跳过签名
    @State private var reusableRecord: SignHistoryRecord?
    // 记住密码
    @State private var rememberPassword = false
    // 账号历史（最近 10 + 全部）
    @State private var showAllAccounts = false
    // 签名历史（最近 10 + 全部）
    @State private var showAllHistory = false
    private let service = IPASigningService()

    init(initialIPAURL: URL? = nil) {
        _ipaURL = State(initialValue: initialIPAURL)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    workflowOverview

                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            ipaSection
                            accountSection
                            bundleIDSection
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 16) {
                            deviceSection
                            reusableRecordSection
                            historySection
                        }
                        .frame(maxWidth: .infinity)
                    }

                    if let statusText {
                        AppStatusBanner(title: "当前状态", message: statusText, systemName: "info.circle.fill", color: .indigo)
                    }

                    if !logs.isEmpty {
                        logSection
                    }

                    if resultMessage != nil {
                        resultView
                    }
                }
                .padding(20)
            }
            footer
        }
        .frame(width: 860, height: 760)
        .background(AppTheme.canvas)
        .sheet(isPresented: $needsVerification) {
            VerificationCodeSheet(
                code: $verificationCode,
                onConfirm: completeVerification,
                onCancel: cancelVerification
            )
            .interactiveDismissDisabled()
        }
        .onAppear { signingViewVisible = true }
        .onDisappear {
            signingViewVisible = false
            installationCancellation?.cancel()
            cancelVerification()
        }
    }

    // MARK: - 顶部
    private var header: some View {
        AppPanelHeader(
            title: "IPA 签名与安装",
            subtitle: "用 Apple 账号签名并导出 IPA",
            systemName: "signature",
            color: .indigo
        ) {
            if isSigning {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("签名进行中").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.indigo)
            }
            Button(action: closeSigningWindow) { Image(systemName: "xmark").frame(width: 18, height: 18) }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }

    private var workflowOverview: some View {
        HStack(spacing: 10) {
            workflowStep(number: "1", title: "选择 IPA", active: ipaURL != nil)
            Capsule().fill(AppTheme.separator).frame(height: 2)
            workflowStep(number: "2", title: "账号与设备", active: !appleID.isEmpty && !deviceUDID.isEmpty)
            Capsule().fill(AppTheme.separator).frame(height: 2)
            workflowStep(number: "3", title: "签名安装", active: outputURL != nil)
        }
        .surfaceCard(padding: 14)
    }

    private func workflowStep(number: String, title: String, active: Bool) -> some View {
        HStack(spacing: 7) {
            Text(active ? "✓" : number)
                .font(.caption.bold())
                .foregroundStyle(active ? .white : .indigo)
                .frame(width: 24, height: 24)
                .background(active ? Color.indigo : Color.indigo.opacity(0.12), in: Circle())
            Text(title).font(.caption.weight(.semibold))
        }
    }

    // MARK: - 选 IPA
    private var ipaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppSectionHeader(title: "IPA 文件", subtitle: "选择需要重新签名的安装包", systemName: "doc.badge.plus")

            Button(action: pickIPA) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.badge.plus")
                        .foregroundStyle(.indigo)
                    Text(ipaURL?.lastPathComponent ?? "选择 IPA 文件")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(Color(.controlBackgroundColor))
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
        }
        .surfaceCard(padding: 15)
    }

    // MARK: - 账号
    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppSectionHeader(title: "Apple ID", subtitle: "在本机生成设备认证，直接登录 Apple", systemName: "person.crop.circle.badge.checkmark")

            // 可输入账号 + 历史下拉（修复：之前用 Picker 导致「输入新账号」无法打字）
            HStack(spacing: 6) {
                TextField("输入邮箱（Apple ID）", text: $appleID)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isSigning)

                // 历史账号下拉菜单
                if !allAccounts.isEmpty {
                    Menu {
                        ForEach(allAccounts, id: \.self) { id in
                            Button(id) {
                                appleID = id
                                if let saved = CredentialStore.shared.password(for: id) {
                                    password = saved
                                    rememberPassword = true
                                }
                            }
                        }
                        Divider()
                        Button("查看全部历史…") {
                            showAllAccounts = true
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14))
                            .foregroundStyle(.indigo)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .help("选择历史账号")
                    .disabled(isSigning)
                }
            }

            SecureField("密码", text: $password)
                .textFieldStyle(.roundedBorder)
                .disabled(isSigning)

            // 记住密码
            Toggle(isOn: $rememberPassword) {
                Text("记住密码（本机简单加密保存）")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .toggleStyle(.checkbox)
            .disabled(isSigning)

        }
        .surfaceCard(padding: 15)
        .sheet(isPresented: $showAllAccounts) {
            allAccountsView
        }
    }

    /// 全部历史账号。
    private var allAccounts: [String] {
        CredentialStore.shared.recentAppleIDs(limit: Int.max)
    }

    /// 「全部历史账号」弹窗。
    private var allAccountsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("全部签名账号")
                .font(.title3.bold())

            if allAccounts.isEmpty {
                Text("暂无历史账号")
                    .foregroundColor(.secondary)
            } else {
                List(allAccounts, id: \.self) { id in
                    HStack {
                        Text(id)
                        Spacer()
                        Button("使用") {
                            appleID = id
                            if let saved = CredentialStore.shared.password(for: id) {
                                password = saved
                                rememberPassword = true
                            }
                            showAllAccounts = false
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(height: 300)
            }

            Button("关闭") {
                showAllAccounts = false
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(width: 420, height: 400)
    }

    // MARK: - Bundle ID
    private var bundleIDSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppSectionHeader(title: "Bundle ID", subtitle: "可选 · 留空则沿用原应用标识", systemName: "number.square.fill")

            HStack(spacing: 6) {
                TextField("留空使用原 Bundle ID；被占用时可改，如 com.xxx.ios2", text: $customBundleID)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isSigning)

                // 历史 bundle id 下拉（按当前账号过滤）
                if !historicalBundleIDs.isEmpty {
                    Menu {
                        ForEach(historicalBundleIDs, id: \.self) { id in
                            Button(id) {
                                customBundleID = id
                            }
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14))
                            .foregroundStyle(.indigo)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .help("选择历史 Bundle ID")
                    .disabled(isSigning)
                }
            }

            Text("提示：原 Bundle ID 若已被其他账号注册，会报「already registered by another developer account」，此时填一个新 ID 即可绕过（改后与原 App 无法共存）。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .surfaceCard(padding: 15)
    }

    /// 当前账号签过的历史 Bundle ID（去重，按时间倒序）。
    private var historicalBundleIDs: [String] {
        guard !appleID.isEmpty else { return [] }
        let records = SignHistoryStore.shared.records(forAppleID: appleID)
        var seen = Set<String>()
        var result: [String] = []
        for record in records {
            guard let bundleID = record.bundleID, !bundleID.isEmpty else { continue }
            if seen.contains(bundleID) { continue }
            seen.insert(bundleID)
            result.append(bundleID)
        }
        return result
    }

    // MARK: - 设备
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                AppSectionHeader(title: "目标设备", subtitle: "选择有线、无线设备或手动输入 UDID", systemName: "iphone.gen3")
                Spacer()
                Button(action: detectDevices) {
                    HStack(spacing: 4) {
                        Image(systemName: "iphone.gen3")
                        Text(isDetectingDevices ? "检测中…" : "检测已连接设备")
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.indigo)
                .disabled(isSigning || isInstalling || isDetectingDevices)
            }

            if !detectedDevices.isEmpty {
                Picker("", selection: $deviceUDID) {
                    Text("手动输入").tag("")
                    ForEach(detectedDevices) { device in
                        let name = deviceNames[device.udid] ?? ""
                        let title = name.isEmpty ? device.udid : "\(name)（\(device.udid.prefix(8))…）"
                        Text("\(title) · \(device.connection.label)").tag(device.udid)
                    }
                }
                .labelsHidden()
                .disabled(isSigning || isInstalling || isDetectingDevices)
            }

            TextField("或手动输入 UDID", text: $deviceUDID)
                .textFieldStyle(.roundedBorder)
                .disabled(isSigning || isInstalling || isDetectingDevices)

            Picker("安装方式", selection: $installTransport) {
                ForEach(DeviceInstallTransport.allCases) { transport in Text(transport.label).tag(transport) }
            }
            .pickerStyle(.segmented)
            .disabled(isInstalling)

            if isInstalling {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("安装前会重新确认当前连接").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("停止安装", role: .destructive) { installationCancellation?.cancel() }
                }
            }

            Text("设备会标注「有线 / 无线」。无线安装需先插线开启「Wi-Fi 同步」（Finder → 设备 → 勾选「在 Wi-Fi 上显示」），并与 Mac 处于同一局域网、设备亮屏。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Button("检查 Mac 的本地网络权限") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link).font(.caption)
        }
        .surfaceCard(padding: 15)
        .onChange(of: deviceUDID) { _ in
            checkReusableRecord()
        }
    }

    // MARK: - 签名历史（可复用）提示
    private var reusableRecordSection: some View {
        Group {
            if let record = reusableRecord {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("7 天内已签名，可直接安装")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.green)
                    }

                    Text("上次签名：\(record.signedAt.formatted(date: .abbreviated, time: .shortened))，无需重新签名。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Button(action: { installToDevice(URL(fileURLWithPath: record.outputPath)) }) {
                        HStack(spacing: 6) {
                            if isInstalling {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.down.circle.fill")
                            }
                            Text(isInstalling ? "安装中…" : "直接安装到设备")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(isInstalling || isSigning || isDetectingDevices)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08))
                .cornerRadius(8)
            }
        }
    }

    // MARK: - 签名历史
    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                AppSectionHeader(title: "签名历史", subtitle: "最近签名的软件", systemName: "clock.arrow.circlepath")
                Spacer()
                if !recentHistory.isEmpty {
                    Button("全部历史") {
                        showAllHistory = true
                    }
                    .font(.system(size: 11))
                    .buttonStyle(.plain)
                    .foregroundStyle(.indigo)
                }
            }

            if recentHistory.isEmpty {
                Text("该账号暂无签名记录")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(recentHistory) { record in
                        historyRow(record)
                        if record.id != recentHistory.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(8)
                .background(Color(.controlBackgroundColor))
                .cornerRadius(8)
            }
        }
        .surfaceCard(padding: 15)
        .sheet(isPresented: $showAllHistory) {
            allHistoryView
        }
    }

    /// 当前账号最近 10 条签名历史（去重软件）。
    private var recentHistory: [SignHistoryRecord] {
        guard !appleID.isEmpty else { return [] }
        return SignHistoryStore.shared.recentSoftware(forAppleID: appleID, limit: 10)
    }

    private func historyRow(_ record: SignHistoryRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "app.badge")
                .foregroundStyle(.indigo)
                .font(.system(size: 12))

            VStack(alignment: .leading, spacing: 2) {
                Text(record.softwareName ?? record.sourceFileName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if let bundleID = record.bundleID {
                    Text(bundleID)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Text("\(record.signedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.deviceUDID.prefix(8))…")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    /// 「全部历史」弹窗。
    private var allHistoryView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("全部签名历史")
                .font(.title3.bold())

            let all = SignHistoryStore.shared.records(forAppleID: appleID.isEmpty ? nil : appleID)
            if all.isEmpty {
                Text("暂无签名记录")
                    .foregroundColor(.secondary)
            } else {
                List(all) { record in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "app.badge")
                            .foregroundStyle(.indigo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.softwareName ?? record.sourceFileName)
                                .font(.system(size: 13, weight: .medium))
                            if let bundleID = record.bundleID {
                                Text(bundleID)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Text("\(record.appleID) · \(record.signedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                }
                .frame(height: 360)
            }

            Button("关闭") {
                showAllHistory = false
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(width: 480, height: 460)
    }

    // MARK: - 日志
    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("签名进度")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(logs.enumerated()), id: \.offset) { _, log in
                            HStack(alignment: .top, spacing: 6) {
                                Text("·")
                                    .foregroundColor(.secondary)
                                Text(log)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(log)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 140)
                .background(Color(.textBackgroundColor))
                .cornerRadius(8)
                .onChange(of: logs) { newLogs in
                    if let last = newLogs.last {
                        withAnimation {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .surfaceCard(padding: 15)
    }

    // MARK: - 结果
    private var resultView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            Image(systemName: outputURL != nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(outputURL != nil ? .green : .red)

            Text(resultMessage ?? "")
                .font(.system(size: 12))

            if let outputURL {
                HStack(spacing: 10) {
                    Button(action: { NSWorkspace.shared.activateFileViewerSelecting([outputURL]) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                            Text("在 Finder 中显示")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.indigo)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)

                    // 有线安装按钮（仅当填了 UDID 时显示）
                    if !deviceUDID.isEmpty {
                        Button(action: { installToDevice(outputURL) }) {
                            HStack(spacing: 6) {
                                if isInstalling {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.down.circle")
                                }
                                Text(isInstalling ? "安装中…" : "安装到设备")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .disabled(isInstalling || isSigning || isDetectingDevices)
                    }
                }
            }

            if let installMessage {
                Text(installMessage)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .surfaceCard(padding: 15)
    }

    // MARK: - 底部
    private var footer: some View {
        HStack {
            Button(isInstalling ? "停止安装并关闭" : "关闭", action: closeSigningWindow)
                .buttonStyle(.bordered)

            Spacer()

            Button(action: startSigning) {
                HStack(spacing: 8) {
                    if isSigning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "signature")
                    }
                    Text(isSigning ? "签名中…" : "开始签名")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSigning || isInstalling || isDetectingDevices || !canSign)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AppTheme.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(AppTheme.separator).frame(height: 1) }
    }

    private var canSign: Bool {
        ipaURL != nil && !appleID.isEmpty && !password.isEmpty
    }

    @MainActor
    private func requestVerificationCode() async -> String? {
        guard signingViewVisible else { return nil }
        return await withCheckedContinuation { continuation in
            verificationContinuation = continuation
            needsVerification = true
        }
    }

    private func completeVerification() {
        let code = verificationCode.trimmingCharacters(in: .whitespacesAndNewlines)
        verificationCode = ""
        needsVerification = false
        verificationContinuation?.resume(returning: code.isEmpty ? nil : code)
        verificationContinuation = nil
    }

    private func cancelVerification() {
        verificationCode = ""
        needsVerification = false
        verificationContinuation?.resume(returning: nil)
        verificationContinuation = nil
    }

    // MARK: - 动作
    private func pickIPA() {
        guard !isSigning, !isInstalling else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "ipa") ?? .item]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            ipaURL = panel.url
            checkReusableRecord()
        }
    }

    /// 检查当前「选中的 IPA + 设备」是否在 7 天内签过名，命中则可跳过签名直接安装。
    private func checkReusableRecord() {
        guard let ipaURL, !deviceUDID.isEmpty else {
            reusableRecord = nil
            return
        }
        if let record = SignHistoryStore.shared.findValidRecord(ipaURL: ipaURL, deviceUDID: deviceUDID) {
            reusableRecord = record
        } else {
            reusableRecord = nil
        }
    }

    private func detectDevices() {
        guard !isDetectingDevices, !isInstalling else { return }
        isDetectingDevices = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                let devices = DeviceDetector.availableDevices()
                var names: [String: String] = [:]
                for device in devices {
                    names[device.udid] = DeviceDetector.deviceName(forUDID: device.udid, connection: device.connection) ?? ""
                }
                return (devices, names)
            }.value
            detectedDevices = result.0
            deviceNames = result.1
            isDetectingDevices = false
            let devices = result.0

            if devices.isEmpty {
                statusText = "未检测到设备，请用数据线连接 iPhone 并点击「信任」；无线设备请先开启「Wi-Fi 同步」"
            } else if devices.count == 1 {
                deviceUDID = devices[0].udid
                let type = devices[0].connection.label
                statusText = "已检测到 1 台设备（\(type)）"
            } else {
                let usbCount = devices.filter { $0.connection == .usb }.count
                let wifiCount = devices.filter { $0.connection == .wifi }.count
                statusText = "检测到 \(devices.count) 台设备（有线 \(usbCount) / 无线 \(wifiCount)），请选择"
            }
            checkReusableRecord()
        }
    }

    private func closeSigningWindow() {
        signingViewVisible = false
        cancelVerification()
        installationCancellation?.cancel()
        dismiss()
    }

    private func startSigning() {
        guard !isInstalling, !isSigning, canSign, let ipaURL else { return }
        let udid = deviceUDID.isEmpty ? nil : deviceUDID
        let bundleID = customBundleID.isEmpty ? nil : customBundleID
        isSigning = true
        statusText = "正在签名…"
        resultMessage = nil
        outputURL = nil
        logs = []

        if rememberPassword {
            CredentialStore.shared.savePassword(password, for: appleID)
        } else {
            CredentialStore.shared.removePassword(for: appleID)
        }

        func appendLog(_ message: String) {
            Task { @MainActor in logs.append(message) }
        }

        Task {
            do {
                let url = try await service.sign(
                    ipaURL: ipaURL, appleID: appleID, password: password, deviceUDID: udid,
                    customBundleID: bundleID, onProgress: appendLog,
                    onNeedVerification: { await requestVerificationCode() }
                )
                await MainActor.run {
                    isSigning = false
                    outputURL = url
                    resultMessage = "签名完成！"
                    statusText = nil
                }
            } catch {
                await MainActor.run {
                    isSigning = false
                    outputURL = nil
                    resultMessage = "签名失败：\(error.localizedDescription)"
                    statusText = nil
                }
            }
        }
    }

    private func installToDevice(_ ipaURL: URL) {
        guard !isSigning, !isInstalling, !isDetectingDevices else { return }
        let udid = deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty else {
            installMessage = "请先填写目标设备 UDID"
            return
        }

        isInstalling = true
        installMessage = nil
        let transport = installTransport
        let cancellation = DeviceOperationCancellation()
        installationCancellation = cancellation
        let id = UUID()
        installationID = id
        logs.append("开始安装：\(transport.label)，安装前重新检测设备连接")

        // 在后台线程执行安装（ideviceinstaller 是阻塞式命令行）
        // 进度行通过 onOutput 实时回显到 installMessage（主线程），失败时也能看到最后一条真实原因。
        Task.detached(priority: .userInitiated) {
            let result = DeviceInstaller.installIPAResult(ipaURL, toUDID: udid, transport: transport, cancellation: cancellation) { line in
                DispatchQueue.main.async {
                    guard installationID == id, isInstalling else { return }
                    logs.append(line)
                    installMessage = line
                }
            }

            await MainActor.run {
                isInstalling = false
                installationCancellation = nil
                if result.success {
                    installMessage = "✅ 安装完成！请在 iPhone 上打开「设置 → 通用 → VPN 与设备管理」信任开发者证书后即可使用。"
                } else if result.cancelled {
                    installMessage = result.detail
                } else {
                    let hint = result.connection == .wifi || transport == .wifi
                        ? "请确认 iPhone 已开启 Finder 的“在 Wi‑Fi 上显示”、与 Mac 同网且保持亮屏。"
                        : "若设备未连接或未点“信任此电脑”，请重新连接后重试。"
                    installMessage = "❌ 安装失败。\(hint)\n\n实际原因：\(result.detail)"
                }
                logs.append(installMessage ?? result.detail)
            }
        }
    }
}

private struct VerificationCodeSheet: View {
    @Binding var code: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            AppPanelHeader(
                title: "双重认证",
                subtitle: "确认是你本人正在进行签名",
                systemName: "lock.shield.fill",
                color: .indigo
            )

            VStack(spacing: 18) {
                AppStatusBanner(
                    title: "查看受信任的 Apple 设备",
                    message: "输入设备上显示的六位验证码。验证码仅用于完成本次 Apple ID 登录。",
                    systemName: "iphone.and.arrow.forward",
                    color: .indigo
                )

                TextField("六位验证码", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2.monospacedDigit())
                    .multilineTextAlignment(.center)

                HStack {
                    Button("取消", action: onCancel).buttonStyle(.bordered)
                    Spacer()
                    Button("继续签名", action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .frame(width: 500)
        .background(AppTheme.canvas)
    }
}
