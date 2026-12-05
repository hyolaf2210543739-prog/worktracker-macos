import SwiftUI

/// 本机读取的设备概览。没有服务器验机档案时，不对产地、零件原装性做推断。
struct DeviceInformationView: View {
    @Binding var isPresented: Bool
    @State private var devices: [DeviceDetector.Device] = []
    @State private var selectedDeviceID: String?
    @State private var snapshot: DeviceInformationSnapshot?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showIdentifiers = false
    @State private var requestID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            AppPanelHeader(
                title: "设备信息",
                subtitle: "连接并信任 iPhone 后，读取本机可访问的信息",
                systemName: "iphone.gen3",
                color: .cyan
            ) {
                Button(action: refresh) {
                    Label("重新读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)

                Button { isPresented = false } label: {
                    Image(systemName: "xmark").frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .help("关闭")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AppStatusBanner(
                        title: "只读 · 仅在这台 Mac 显示",
                        message: "不会备份手机、修改设备或把序列号上传服务器。敏感标识默认隐藏；销售地区不等于生产地。",
                        systemName: "lock.shield.fill",
                        color: AppTheme.accent
                    )

                    if !devices.isEmpty { deviceSelector }

                    if isLoading {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text("正在读取设备信息、电池、容量与 App 清单…")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                        .surfaceCard()
                    } else if let errorMessage {
                        AppStatusBanner(title: "读取失败", message: errorMessage,
                                        systemName: "exclamationmark.triangle.fill", color: AppTheme.destructive)
                    } else if let snapshot {
                        deviceSummary(snapshot)
                        HStack {
                            AppSectionHeader(title: "设备返回的数据", subtitle: "未返回的字段不会标为正常", systemName: "list.bullet.rectangle")
                            Spacer()
                            Button(showIdentifiers ? "隐藏标识" : "显示标识") { showIdentifiers.toggle() }
                                .buttonStyle(.bordered)
                        }
                        ForEach(snapshot.sections) { section in
                            sectionCard(section)
                        }
                        hardwareAttribution(snapshot)
                        appsCard(snapshot)
                        if !snapshot.notes.isEmpty {
                            AppStatusBanner(title: "读取说明", message: snapshot.notes.joined(separator: "\n"),
                                            systemName: "info.circle.fill", color: AppTheme.warning)
                        }
                    } else {
                        AppEmptyStateView(
                            title: "尚未发现设备",
                            message: "请连接 iPhone、解锁并点击“信任这台电脑”，然后点右上角“重新读取”。无线设备还需启用 Wi-Fi 同步。",
                            systemName: "iphone.gen3",
                            color: .cyan
                        )
                        .frame(minHeight: 220)
                        .surfaceCard()
                    }
                }
                .padding(20)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(width: 800, height: 720)
        .background(AppTheme.canvas)
        .onAppear(perform: refresh)
        .onDisappear { requestID = UUID() }
    }

    private var deviceSelector: some View {
        HStack(spacing: 12) {
            AppIconBadge(systemName: "cable.connector", color: .cyan, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("已连接设备").font(.subheadline.weight(.semibold))
                Text("共 \(devices.count) 台 · 选择要查看的设备")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(devices) { device in
                    Button("\(device.connection.label) · \(shortUDID(device.udid))") {
                        selectedDeviceID = device.id
                        read(device)
                    }
                }
            } label: {
                Label(selectedDeviceLabel, systemImage: "chevron.down")
            }
            .disabled(isLoading)
        }
        .surfaceCard(padding: 14)
    }

    private var selectedDeviceLabel: String {
        guard let device = devices.first(where: { $0.id == selectedDeviceID }) else { return "选择设备" }
        return "\(device.connection.label) · \(shortUDID(device.udid))"
    }

    private func deviceSummary(_ item: DeviceInformationSnapshot) -> some View {
        HStack(spacing: 18) {
            AppIconBadge(systemName: "iphone.gen3", color: .cyan, size: 54)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.name).font(.title2.bold())
                Text("\(item.productType) · iOS \(item.systemVersion)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("\(item.device.connection.label)连接 · 信息来自当前设备")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.positive)
                .font(.title2)
        }
        .surfaceCard(padding: 18)
    }

    private func sectionCard(_ section: DeviceInformationSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AppSectionHeader(title: section.title, subtitle: "直接读取 · \(section.fields.count) 项", systemName: section.icon)
            ForEach(Array(section.fields.enumerated()), id: \.element.id) { index, field in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(field.title).foregroundStyle(.secondary)
                        if let explanation = field.explanation {
                            Text(explanation)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(width: 205, alignment: .leading)
                    Spacer(minLength: 8)
                    Text(displayValue(field))
                        .font(.subheadline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                .font(.subheadline)
                if index < section.fields.count - 1 { Divider() }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func hardwareAttribution(_ item: DeviceInformationSnapshot) -> some View {
        let batteryMaker = item.sections.flatMap(\.fields).first(where: { $0.key == "BatteryManufacturer" || $0.key == "Manufacturer" })?.value
        return VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "硬件解读", subtitle: "区分设备实测和无法核实的信息", systemName: "wrench.and.screwdriver.fill")
            attributionRow("电池生产厂商", batteryMaker ?? "设备未提供")
            Divider()
            attributionRow("整机生产地", "设备未提供 · 不能由销售地区推断")
            Divider()
            attributionRow("屏幕 / 摄像头供应商", "当前接口未提供，暂不推断")
            Divider()
            attributionRow("部件与维修历史", "请在 iPhone“设置 → 通用 → 关于本机”核对")
            Text("本页不是“原装／非原装”验机报告；缺少出厂档案或部件数据时，不给零件下结论。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .surfaceCard(padding: 16)
    }

    private func attributionRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
                .frame(width: 138, alignment: .leading)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func appsCard(_ item: DeviceInformationSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "用户安装的 App", subtitle: "只列出应用名称，不读取应用内部数据", systemName: "square.grid.2x2.fill")
            if let apps = item.userApps {
                Text("设备返回 \(apps.count) 个用户 App")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !apps.isEmpty {
                    DisclosureGroup("查看应用列表") {
                        LazyVStack(spacing: 0) {
                            ForEach(apps) { app in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).font(.subheadline.weight(.medium))
                                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if let version = app.version {
                                        Text(version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 6)
                                Divider()
                            }
                        }
                    }
                }
            } else {
                Text("当前设备未提供用户 App 清单。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .surfaceCard(padding: 16)
    }

    private func displayValue(_ field: DeviceInformationField) -> String {
        guard field.sensitive && !showIdentifiers else { return field.value }
        return "•••• \(field.value.suffix(4))"
    }

    private func shortUDID(_ value: String) -> String {
        "•••• \(value.suffix(6))"
    }

    private func refresh() {
        let token = UUID()
        requestID = token
        isLoading = true
        errorMessage = nil
        snapshot = nil
        Task {
            let found = await Task.detached(priority: .userInitiated) { DeviceDetector.availableDevices() }.value
            guard requestID == token else { return }
            devices = found
            guard let device = found.first(where: { $0.id == selectedDeviceID }) ?? found.first else {
                isLoading = false
                return
            }
            selectedDeviceID = device.id
            await read(device, token: token)
        }
    }

    private func read(_ device: DeviceDetector.Device) {
        let token = UUID()
        requestID = token
        isLoading = true
        errorMessage = nil
        snapshot = nil
        Task { await read(device, token: token) }
    }

    private func read(_ device: DeviceDetector.Device, token: UUID) async {
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try DeviceInformationService.read(device: device)
            }.value
            guard requestID == token else { return }
            snapshot = result
        } catch {
            guard requestID == token else { return }
            errorMessage = error.localizedDescription
        }
        if requestID == token { isLoading = false }
    }
}
