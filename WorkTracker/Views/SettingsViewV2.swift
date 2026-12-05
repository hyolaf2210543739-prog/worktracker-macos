import SwiftUI

/// 与主程序统一视觉语言的 macOS 设置中心。
/// 左侧按任务分类，右侧只呈现当前配置，避免旧版超长单列滚动带来的迷失感。
struct SettingsView: View {
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: WorkTrackerViewModel

    @AppStorage(ToolbarConfig.storageKey) private var collapsedIDsRaw = ""

    @State private var selection: SettingsDestination = .goals
    @State private var targetInput = ""
    @State private var publicClassInput = ""
    @State private var privateClassInput = ""
    @State private var savedMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            AppPanelHeader(
                title: "设置",
                subtitle: selection.subtitle,
                systemName: "gearshape.fill",
                color: selection.color
            ) {
                Button(action: { isPresented = false }) {
                    Image(systemName: "xmark")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("关闭设置")
            }

            HStack(spacing: 0) {
                sidebar

                Divider()

                ScrollView {
                    detail
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(24)
                }
                .background(AppTheme.canvas)
            }
        }
        .frame(width: 860, height: 650)
        .background(AppTheme.canvas)
        .onAppear(perform: loadInputs)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("设置中心")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)

            ForEach(SettingsDestination.allCases) { item in
                Button(action: { withAnimation(.easeOut(duration: 0.16)) { selection = item } }) {
                    HStack(spacing: 11) {
                        Image(systemName: item.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(selection == item ? item.color : Color.secondary)
                            .frame(width: 22)
                        Text(item.title)
                            .font(.system(size: 13, weight: selection == item ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 38)
                    .contentShape(Rectangle())
                    .background(
                        selection == item ? item.color.opacity(0.11) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 5) {
                Text("日程管理系统")
                    .font(.caption.weight(.semibold))
                Text("版本 \(viewModel.currentAppVersion)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .padding(14)
        .frame(width: 190)
        .background(AppTheme.sidebar)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .goals: goalsPage
        case .dataRules: dataRulesPage
        case .toolbar: toolbarPage
        case .signing: signingPage
        case .system: systemPage
        }
    }

    private var goalsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageTitle("工作目标", subtitle: "设定清晰、可衡量的每周服务与课程目标", icon: "target")

            VStack(alignment: .leading, spacing: 16) {
                AppSectionHeader(title: "服务时长", subtitle: "以分钟保存，面板会自动换算为小时", systemName: "clock.fill")

                HStack(alignment: .bottom, spacing: 12) {
                    SettingsNumberField(title: "每周目标", value: $targetInput, suffix: "分钟")
                    Button("保存目标", action: saveTarget)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled((Int(targetInput) ?? 0) <= 0)
                }

                HStack(spacing: 8) {
                    ForEach([20, 30, 40, 50], id: \.self) { hours in
                        Button("\(hours) 小时") { targetInput = String(hours * 60) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Spacer()
                    Label(
                        "当前 \(formatHours(viewModel.weeklyTarget.targetMinutes)) 小时",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.positive)
                }
            }
            .surfaceCard(padding: 18)

            VStack(alignment: .leading, spacing: 16) {
                AppSectionHeader(title: "课程场次", subtitle: "分别设置公开课和私教课的周目标", systemName: "person.3.fill")

                HStack(alignment: .bottom, spacing: 14) {
                    SettingsNumberField(title: "公开课", value: $publicClassInput, suffix: "场 / 周", color: .purple)
                    SettingsNumberField(title: "私教课", value: $privateClassInput, suffix: "场 / 周", color: .pink)
                    Button("保存场次", action: saveClassTargets)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            }
            .surfaceCard(padding: 18)

            if let savedMessage {
                AppStatusBanner(title: savedMessage, systemName: "checkmark.circle.fill", color: AppTheme.positive)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var dataRulesPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageTitle("统计规则", subtitle: "控制异常时长处理，并集中查看所有计算口径", icon: "chart.bar.xaxis")

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    AppIconBadge(systemName: "scissors", color: AppTheme.destructive, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("异常时间剔除").font(.headline)
                        Text("同步时自动裁剪异常超时课程，避免统计被意外拉高")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $viewModel.enableOutlierTimeCapping)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                AppStatusBanner(
                    title: viewModel.enableOutlierTimeCapping ? "规则已启用" : "规则已停用",
                    message: viewModel.enableOutlierTimeCapping ? "公开课、私教课与快速上手封顶 90 分钟；答疑封顶 45 分钟。" : "所有同步时长将按原始数据计入统计。",
                    systemName: viewModel.enableOutlierTimeCapping ? "checkmark.shield.fill" : "pause.circle.fill",
                    color: viewModel.enableOutlierTimeCapping ? AppTheme.positive : AppTheme.warning
                )
            }
            .surfaceCard(padding: 18)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                SettingsRuleCard(icon: "person.2.fill", title: "公开课", value: "最多 90 分钟", color: .orange)
                SettingsRuleCard(icon: "person.crop.circle.fill", title: "私教课程", value: "最多 90 分钟", color: .pink)
                SettingsRuleCard(icon: "hare.fill", title: "快速上手", value: "最多 90 分钟", color: .green)
                SettingsRuleCard(icon: "bubble.left.and.bubble.right.fill", title: "线上答疑", value: "最多 45 分钟", color: .cyan)
                SettingsRuleCard(icon: "building.2.fill", title: "到店答疑", value: "最多 45 分钟", color: .blue)
                SettingsRuleCard(icon: "calendar", title: "自然周", value: "周日到周六", color: .purple)
            }

            VStack(alignment: .leading, spacing: 12) {
                AppSectionHeader(title: "其他计算口径", subtitle: "由系统自动计算，无需手动维护", systemName: "function")
                SettingsInfoRow(label: "售后课程额度", value: "本周总课程数 × 10%")
                Divider()
                SettingsInfoRow(label: "门店支持额度", value: "本周总课程数 × 30%")
                Divider()
                SettingsInfoRow(label: "总课程数", value: "公开课 + 私教课 + 快速上手 + 两类答疑")
            }
            .surfaceCard(padding: 18)
        }
    }

    private var toolbarPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageTitle("工具栏", subtitle: "决定哪些功能常驻顶部，哪些收进“更多”菜单", icon: "rectangle.topthird.inset.filled")

            AppStatusBanner(
                title: "常用功能放在眼前",
                message: "关闭“常驻工具栏”后，功能不会被禁用，只会移动到右上角的更多菜单。",
                systemName: "cursorarrow.click.2",
                color: AppTheme.accent
            )

            VStack(spacing: 0) {
                ForEach(Array(ToolbarButtonID.allCases.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) {
                        AppIconBadge(systemName: item.icon, color: item.color, size: 34)
                        Text(item.title).font(.subheadline.weight(.medium))
                        Spacer()
                        Text(isToolbarVisible(item) ? "常驻" : "更多")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle("", isOn: toolbarVisibilityBinding(item))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 52)

                    if index < ToolbarButtonID.allCases.count - 1 {
                        Divider().padding(.leading, 60)
                    }
                }
            }
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous).stroke(AppTheme.separator) }

            HStack {
                Button("全部常驻") { collapsedIDsRaw = "__none__" }
                    .buttonStyle(.bordered)
                Button("恢复默认") {
                    collapsedIDsRaw = ToolbarConfig.defaultCollapsedIDs().sorted().joined(separator: ",")
                }
                .buttonStyle(.bordered)
                Spacer()
            }
        }
    }

    private var signingPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageTitle("IPA 签名环境", subtitle: "使用 macOS 本机设备认证", icon: "signature")

            AppStatusBanner(
                title: "本机设备认证",
                message: "签名优先使用 macOS 系统认证数据。系统接口不可用时，应用在本机生成兼容身份。Apple 账号和验证码直接交给 Apple。",
                systemName: "signature",
                color: .indigo
            )
        }
    }

    private var systemPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageTitle("关于", subtitle: "版本信息与这台 Mac 的设备标识", icon: "info.circle")

            VStack(alignment: .leading, spacing: 14) {
                AppSectionHeader(title: "版本与设备", subtitle: "本地信息，不会上传", systemName: "macbook")
                SettingsInfoRow(label: "当前版本", value: viewModel.currentAppVersion)
                Divider()
                SettingsInfoRow(label: "设备标识", value: viewModel.getCurrentSerialNumber(), monospaced: true)
                Divider()
                SettingsInfoRow(label: "系统要求", value: "macOS 14 或更高版本 · 已适配 macOS 27")
            }
            .surfaceCard(padding: 18)

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "hand.wave.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                    Text("我叫 Olaf")
                        .font(.headline)
                }

                Text("我开发这个软件并非炫技，而是我真的来过，我体验过。\n\n大家都很累了，就不用再在记课程上浪费时间了。\n\n我虽已离开，但与你们同在。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 20)
        }
    }

    private func pageTitle(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 12) {
            AppIconBadge(systemName: icon, color: selection.color, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.bold())
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func loadInputs() {
        targetInput = String(viewModel.weeklyTarget.targetMinutes)
        publicClassInput = String(viewModel.weeklyTarget.publicClassTarget)
        privateClassInput = String(viewModel.weeklyTarget.privateClassTarget)
    }

    private func saveTarget() {
        guard let minutes = Int(targetInput), minutes > 0 else { return }
        viewModel.weeklyTarget.targetMinutes = minutes
        viewModel.saveData()
        showSavedMessage("服务时长目标已保存")
    }

    private func saveClassTargets() {
        guard let publicCount = Int(publicClassInput), publicCount >= 0,
              let privateCount = Int(privateClassInput), privateCount >= 0 else { return }
        viewModel.weeklyTarget.publicClassTarget = publicCount
        viewModel.weeklyTarget.privateClassTarget = privateCount
        viewModel.saveData()
        showSavedMessage("课程场次目标已保存")
    }

    private func showSavedMessage(_ message: String) {
        withAnimation { savedMessage = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { savedMessage = nil }
        }
    }

    private func formatHours(_ minutes: Int) -> String {
        String(format: "%.1f", Double(minutes) / 60)
    }

    private func isToolbarVisible(_ item: ToolbarButtonID) -> Bool {
        !ToolbarConfig.isCollapsed(item, collapsedIDs: ToolbarConfig.collapsedIDs(from: collapsedIDsRaw))
    }

    private func toolbarVisibilityBinding(_ item: ToolbarButtonID) -> Binding<Bool> {
        Binding(
            get: { isToolbarVisible(item) },
            set: { visible in
                var collapsed = ToolbarConfig.collapsedIDs(from: collapsedIDsRaw)
                if visible { collapsed.remove(item.rawValue) } else { collapsed.insert(item.rawValue) }
                // 特殊哨兵只用于表达“空集合”，避免空字符串被解析成默认值。
                collapsedIDsRaw = collapsed.isEmpty ? "__none__" : collapsed.sorted().joined(separator: ",")
            }
        )
    }
}

private enum SettingsDestination: String, CaseIterable, Identifiable {
    case goals, dataRules, toolbar, signing, system
    var id: String { rawValue }

    var title: String {
        switch self {
        case .goals: return "工作目标"
        case .dataRules: return "统计规则"
        case .toolbar: return "工具栏"
        case .signing: return "IPA 签名"
        case .system: return "关于"
        }
    }

    var subtitle: String {
        switch self {
        case .goals: return "每周目标与课程场次"
        case .dataRules: return "统计口径与异常数据"
        case .toolbar: return "整理常用功能入口"
        case .signing: return "本机设备认证"
        case .system: return "版本与设备标识"
        }
    }

    var icon: String {
        switch self {
        case .goals: return "target"
        case .dataRules: return "chart.bar.xaxis"
        case .toolbar: return "rectangle.topthird.inset.filled"
        case .signing: return "signature"
        case .system: return "info.circle"
        }
    }

    var color: Color {
        switch self {
        case .goals: return AppTheme.accent
        case .dataRules: return .purple
        case .toolbar: return .cyan
        case .signing: return .indigo
        case .system: return .teal
        }
    }
}

private struct SettingsNumberField: View {
    let title: String
    @Binding var value: String
    let suffix: String
    var color: Color = AppTheme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("0", text: $value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .frame(minWidth: 72)
                Text(suffix).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(color.opacity(0.18)) }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SettingsRuleCard: View {
    let icon: String
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            AppIconBadge(systemName: icon, color: color, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(value).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .surfaceCard(padding: 14)
    }
}

private struct SettingsInfoRow: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption)
                .fontWeight(.medium)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

private enum SettingsHealthState {
    case healthy, warning, error

    var color: Color {
        switch self {
        case .healthy: return AppTheme.positive
        case .warning: return AppTheme.warning
        case .error: return AppTheme.destructive
        }
    }

    var icon: String {
        switch self {
        case .healthy: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.circle.fill"
        case .error: return "xmark.circle.fill"
        }
    }
}

private struct SettingsStatusRow: View {
    let title: String
    let value: String
    let state: SettingsHealthState

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: state.icon).foregroundStyle(state.color)
            Text(value).font(.caption.weight(.semibold))
        }
    }
}

private struct SettingsChoiceCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AppIconBadge(systemName: icon, color: selected ? AppTheme.accent : .secondary, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AppTheme.accent : Color.secondary.opacity(0.5))
            }
            .padding(13)
            .contentShape(Rectangle())
            .background(selected ? AppTheme.accent.opacity(0.08) : AppTheme.cardInset.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? AppTheme.accent.opacity(0.35) : AppTheme.separator) }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    SettingsView(isPresented: .constant(true), viewModel: WorkTrackerViewModel())
}
