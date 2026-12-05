import SwiftUI

struct DailyDataView: View {
    let date: Date
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var currentWeekStart: Date

    @State private var isEditing = false
    @State private var showFullSchedule = false
    @State private var serviceMinutes = "0"
    @State private var afterSalesMinutes = "0"
    @State private var storeSupportMinutes = "0"
    @State private var publicClassCount = 0
    @State private var privateClassCount = 0
    @State private var afterSalesClassCount = 0

    private let calendar = Calendar.current

    private var dateTitle: String {
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return "\(DateFormatter.cnYMD.string(from: date)) · \(weekdays[calendar.component(.weekday, from: date) - 1])"
    }

    private var isToday: Bool { calendar.isDateInToday(date) }
    private var totalMinutes: Int {
        (Int(serviceMinutes) ?? 0) + (Int(afterSalesMinutes) ?? 0) + (Int(storeSupportMinutes) ?? 0)
    }
    private var weeklyTotal: Int { viewModel.weeklyTotalMinutes(for: currentWeekStart) }
    private var targetMinutes: Int { max(viewModel.weeklyTarget.targetMinutes, 1) }
    private var weeklyProgress: Double { min(Double(weeklyTotal) / Double(targetMinutes), 1) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader

                if isEditing {
                    editor
                } else {
                    weeklyFocus
                    dailySummary
                    courseSummary
                    selectedDaySchedule
                }
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.canvas)
        .sheet(isPresented: $showFullSchedule) {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("整周日程")
                            .font(.headline)
                        Text("查看工作时间与全部课程安排")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("完成") { showFullSchedule = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(.bar)

                ScrollView {
                    WeeklyScheduleView(viewModel: viewModel, currentWeekStart: $currentWeekStart)
                        .padding(24)
                }
            }
            .frame(minWidth: 1050, minHeight: 680)
            .background(AppTheme.canvas)
        }
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(isToday ? "今天" : "每日记录")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                    if isToday {
                        Text("TODAY")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppTheme.accent.opacity(0.11), in: Capsule())
                    }
                }
                Text(dateTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            if !isEditing {
                Button {
                    startEditing()
                } label: {
                    Label("编辑记录", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    private var weeklyFocus: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                AppSectionHeader(title: "本周目标", subtitle: "持续记录，进度会自动汇总", systemName: "target")
                Spacer()
                Text("\(Int(weeklyProgress * 100))%")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.accent)
            }

            ProgressView(value: weeklyProgress)
                .tint(AppTheme.accent)
                .scaleEffect(x: 1, y: 1.35, anchor: .center)

            HStack {
                Label("已完成 \(weeklyTotal) 分钟", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.positive)
                Spacer()
                Text("目标 \(targetMinutes) 分钟")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .surfaceCard()
    }

    private var dailySummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "当日数据", subtitle: "三类工作时长自动合并", systemName: "chart.bar.fill")

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    AppIconBadge(systemName: "timer", color: AppTheme.positive, size: 38)
                    Spacer(minLength: 8)
                    Text("\(viewModel.dailyTotalMinutes(date: date))")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("总分钟")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(width: 142, height: 148, alignment: .leading)
                .background(AppTheme.positive.opacity(0.105), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(spacing: 10) {
                    DailyMetricRow(icon: "person.crop.circle.badge.clock", title: "服务时长", value: viewModel.dailyServiceMinutes(date: date), color: AppTheme.accent)
                    DailyMetricRow(icon: "headphones", title: "售后时长", value: viewModel.dailyAfterSalesMinutes(date: date), color: .teal)
                    DailyMetricRow(icon: "building.2", title: "门店支持", value: viewModel.dailyStoreMinutes(date: date), color: AppTheme.warning)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .surfaceCard()
    }

    private var courseSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "课程与服务", subtitle: "当日场次", systemName: "person.2.fill")
            HStack(spacing: 10) {
                CourseCountTile(title: "公开课", value: viewModel.dailyPublicClassCount(date: date), icon: "person.3.fill", color: .purple)
                CourseCountTile(title: "私教课", value: viewModel.dailyPrivateClassCount(date: date), icon: "person.fill", color: .pink)
                CourseCountTile(title: "售后课", value: viewModel.dailyAfterSalesClassCount(date: date), icon: "wrench.and.screwdriver.fill", color: .teal)
            }
        }
        .surfaceCard()
    }

    private var selectedDaySchedule: some View {
        let events = viewModel.scheduleEvents
            .filter { $0.occurs(on: date) && $0.type != .work && $0.type != .free && !$0.title.contains("休息") }
            .sorted { lhs, rhs in
                (lhs.startHour, lhs.startMinute) < (rhs.startHour, rhs.startMinute)
            }
        let workDay = viewModel.workDays.first { $0.occurs(on: date) }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppSectionHeader(title: "当天日程", subtitle: workDay?.isFree == true ? "休息日" : (workDay?.workTime ?? "尚未同步排班"), systemName: "calendar.day.timeline.left")
                Button("查看整周") { showFullSchedule = true }
                    .buttonStyle(.borderless)
            }

            if events.isEmpty {
                HStack(spacing: 10) {
                    AppIconBadge(systemName: workDay?.isFree == true ? "cup.and.heat.waves" : "calendar.badge.checkmark", color: workDay?.isFree == true ? .orange : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workDay?.isFree == true ? "今天休息" : "没有安排事项")
                            .font(.subheadline.weight(.medium))
                        Text("同步后，课程与支持安排会显示在这里")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ForEach(events) { event in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(event.type.color)
                            .frame(width: 4, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                                .font(.subheadline.weight(.medium))
                            Text(event.timeDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(event.type.rawValue)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(event.type.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(event.type.color.opacity(0.1), in: Capsule())
                    }
                }
            }
        }
        .surfaceCard()
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(title: "编辑当日记录", subtitle: "可输入分钟，或使用快捷时长", systemName: "slider.horizontal.3")

            VStack(spacing: 10) {
                DurationEditor(icon: "person.crop.circle.badge.clock", title: "服务时长", value: $serviceMinutes, color: AppTheme.accent, presets: [30, 60, 120, 240])
                DurationEditor(icon: "headphones", title: "售后时长", value: $afterSalesMinutes, color: .teal, presets: [30, 60, 120])
                DurationEditor(icon: "building.2", title: "门店支持", value: $storeSupportMinutes, color: AppTheme.warning, presets: [30, 60, 120, 240])
            }

            Divider()

            Text("课程场次")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                CountEditor(title: "公开课", count: $publicClassCount, color: .purple)
                CountEditor(title: "私教课", count: $privateClassCount, color: .pink)
                CountEditor(title: "售后课", count: $afterSalesClassCount, color: .teal)
            }

            HStack(spacing: 8) {
                Text("预计总时长")
                    .foregroundStyle(.secondary)
                Text("\(totalMinutes) 分钟")
                    .font(.headline)
                Spacer()
                Button("删除记录", role: .destructive) { deleteRecord() }
                    .buttonStyle(.borderless)
                Button("取消") { isEditing = false }
                Button("保存") { saveChanges() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .surfaceCard(padding: 18)
    }

    private func startEditing() {
        let log = viewModel.getLog(for: date)
        serviceMinutes = String(log.serviceMinutes)
        afterSalesMinutes = String(log.afterSalesMinutes)
        storeSupportMinutes = String(log.storeSupportMinutes)
        publicClassCount = log.publicClassCount
        privateClassCount = log.privateClassCount
        afterSalesClassCount = log.afterSalesClassCount
        isEditing = true
    }

    private func saveChanges() {
        viewModel.updateLog(
            for: date,
            serviceMinutes: Int(serviceMinutes) ?? 0,
            afterSalesMinutes: Int(afterSalesMinutes) ?? 0,
            storeSupportMinutes: Int(storeSupportMinutes) ?? 0,
            publicClassCount: publicClassCount,
            privateClassCount: privateClassCount,
            afterSalesClassCount: afterSalesClassCount
        )
        isEditing = false
    }

    private func deleteRecord() {
        viewModel.deleteLog(for: date)
        isEditing = false
    }
}

private struct DailyMetricRow: View {
    let icon: String
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            AppIconBadge(systemName: icon, color: color, size: 30)
            Text(title)
                .font(.subheadline)
            Spacer()
            Text("\(value)")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
            Text("分钟")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct CourseCountTile: View {
    let title: String
    let value: Int
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppIconBadge(systemName: icon, color: color, size: 30)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(value)")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                Text("场")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.075), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct DurationEditor: View {
    let icon: String
    let title: String
    @Binding var value: String
    let color: Color
    let presets: [Int]

    var body: some View {
        HStack(spacing: 10) {
            AppIconBadge(systemName: icon, color: color, size: 32)
            Text(title)
                .font(.subheadline.weight(.medium))
                .frame(width: 76, alignment: .leading)
            TextField("0", text: $value)
                .textFieldStyle(.roundedBorder)
                .frame(width: 70)
            Text("分钟")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            ForEach(presets, id: \.self) { preset in
                Button(preset >= 60 ? "\(preset / 60)h" : "\(preset)m") {
                    value = String(preset)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct CountEditor: View {
    let title: String
    @Binding var count: Int
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Stepper(value: $count, in: 0...99) {
                Text("\(count)")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    func border(edge: Edge, color: Color = Color(.separatorColor)) -> some View {
        modifier(BorderModifier(edge: edge, color: color))
    }
}

struct BorderModifier: ViewModifier {
    let edge: Edge
    let color: Color

    func body(content: Content) -> some View {
        ZStack(alignment: alignment) {
            content
            Rectangle()
                .fill(color)
                .frame(height: edge == .bottom || edge == .top ? 1 : nil)
                .frame(width: edge == .leading || edge == .trailing ? 1 : nil)
        }
    }

    private var alignment: Alignment {
        switch edge {
        case .leading: return .leading
        case .trailing: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }
}

#Preview {
    DailyDataView(date: Date(), viewModel: WorkTrackerViewModel(), currentWeekStart: .constant(Date()))
        .frame(width: 620, height: 860)
}
