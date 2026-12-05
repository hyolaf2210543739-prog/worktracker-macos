import SwiftUI
import AppKit

struct ContentView: View {
    @State private var selectedDate: Date = Date()
    @State private var currentWeekStart: Date = Date()
    @State private var showSettings = false
    @State private var showSyncSettings = false
    @State private var showDeviceInformation = false
    @State private var showRangeSummary = false
    @State private var showReminderPanel = false
    @State private var showMoreMenu = false
    @State private var showBarcodeGenerator = false
    @State private var showIPASigning = false
    @Environment(\.openWindow) private var openWindow
    @StateObject private var viewModel = WorkTrackerViewModel.shared
    /// 工具栏收纳状态（逗号分隔的被收纳按钮 id），AppStorage 实时跨视图同步
    @AppStorage(ToolbarConfig.storageKey) private var collapsedIDsRaw: String = ""

    init() {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        components.weekday = 1  // 周日（苹果周）
        self._currentWeekStart = State(initialValue: calendar.date(from: components) ?? Date())
    }

    private func openCoursePresentation() {
        NSApp.activate()
        openWindow(id: "coursePresentation")
    }

    /// 常驻外层的按钮列表（未收纳）
    private var pinnedButtons: [ToolbarButtonID] {
        let collapsed = ToolbarConfig.collapsedIDs(from: collapsedIDsRaw)
        return ToolbarButtonID.allCases.filter { !ToolbarConfig.isCollapsed($0, collapsedIDs: collapsed) }
    }

    /// 被收纳进「更多」的按钮列表
    private var collapsedButtons: [ToolbarButtonID] {
        let collapsed = ToolbarConfig.collapsedIDs(from: collapsedIDsRaw)
        return ToolbarButtonID.allCases.filter { ToolbarConfig.isCollapsed($0, collapsedIDs: collapsed) }
    }

    /// 「更多」下拉自定义面板：彩色图标 + 文字，留白充足。
    /// 内容由「被收纳的按钮」动态决定。
    private var moreMenuContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(collapsedButtons) { item in
                moreMenuRow(item)
            }
        }
        .padding(6)
    }

    private func moreMenuRow(_ item: ToolbarButtonID) -> some View {
        Button(action: { performAction(for: item) }) {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .foregroundStyle(item.color)
                    .frame(width: 20)
                Text(item.title)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 常驻外层的单个工具栏按钮。
    @ViewBuilder
    private func pinnedToolbarButton(_ item: ToolbarButtonID) -> some View {
        Button(action: { performAction(for: item) }) {
            Label(item.title, systemImage: item.icon)
                .labelStyle(.iconOnly)
                .foregroundStyle(item.color)
                .frame(width: 40, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(item.title)
    }

    /// 统一动作分发：工具栏外层按钮与「更多」菜单按钮共用同一套行为。
    private func performAction(for item: ToolbarButtonID) {
        switch item {
        case .reminder:
            showReminderPanel = true
        case .rangeSummary:
            showRangeSummary = true
        case .deviceInformation:
            showDeviceInformation = true
        case .coursePresentation:
            openCoursePresentation()
        case .syncSettings:
            showSyncSettings = true
        case .ipaSigning:
            showIPASigning = true
        case .appleCoverage:
            if let url = URL(string: "https://checkcoverage.apple.com") {
                NSWorkspace.shared.open(url)
            }
        case .barcodeGenerator:
            showBarcodeGenerator = true
        }
    }

    /// 「更多」按钮（有被收纳的按钮时才显示）
    @ViewBuilder
    private var moreToolbarButton: some View {
        if !collapsedButtons.isEmpty {
            Button(action: { showMoreMenu.toggle() }) {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.purple)
                    .frame(width: 40, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("更多功能")
            .popover(isPresented: $showMoreMenu, arrowEdge: .bottom) {
                moreMenuContent
            }
        }
    }

    /// 设置按钮（固定末尾）
    private var settingsToolbarButton: some View {
        Button(action: { showSettings = true }) {
            Label("设置", systemImage: "gear")
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("设置")
    }

    /// 工具栏整簇：常驻按钮 + 更多 + 设置，外面套一条长玻璃
    private var toolbarCluster: some View {
        HStack(spacing: 2) {
            ForEach(pinnedButtons) { item in
                pinnedToolbarButton(item)
            }
            moreToolbarButton
            settingsToolbarButton
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .glassBar()
    }

    var body: some View {
        NavigationSplitView {
            CalendarSidebarView(selectedDate: $selectedDate, currentWeekStart: $currentWeekStart, viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 230, ideal: 252, max: 280)
        } content: {
            DailyDataView(date: selectedDate, viewModel: viewModel, currentWeekStart: $currentWeekStart)
                .navigationSplitViewColumnWidth(min: 470, ideal: 560)
        } detail: {
            WeeklyInsightsView(viewModel: viewModel, weekStart: $currentWeekStart)
                .navigationSplitViewColumnWidth(min: 480, ideal: 590)
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle("WorkTracker")
        .tint(AppTheme.accent)
        .toolbar {
            // 工具栏整簇：功能按钮 + 更多 + 设置，包进一条长玻璃，钉右上角
            ToolbarItemGroup(placement: .primaryAction) {
                toolbarCluster
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(isPresented: $showSettings, viewModel: viewModel)
        }
        .sheet(isPresented: $showSyncSettings) {
            SyncSettingsView(isPresented: $showSyncSettings, viewModel: viewModel, currentWeekStart: $currentWeekStart)
        }
        .sheet(isPresented: $showDeviceInformation) {
            DeviceInformationView(isPresented: $showDeviceInformation)
        }
        .sheet(isPresented: $showRangeSummary) {
            CustomRangeSummaryView(viewModel: viewModel, isPresented: $showRangeSummary)
        }
        .sheet(isPresented: $showReminderPanel) {
            ReminderPanelView(isPresented: $showReminderPanel, viewModel: viewModel)
        }
        .sheet(isPresented: $showBarcodeGenerator) {
            BarcodeGeneratorView()
        }
        .sheet(isPresented: $showIPASigning) {
            IPASigningView(initialIPAURL: nil)
        }
        .onAppear {
            selectedDate = Date()
            currentWeekStart = {
                let calendar = Calendar.current
                var comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
                comps.weekday = 1  // 周日（苹果周）
                return calendar.date(from: comps) ?? Date()
            }()
        }
    }
}

#Preview {
    ContentView()
}
