import SwiftUI

struct CustomRangeSummaryView: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var isPresented: Bool

    @State private var startDate: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var endDate: Date = Date()
    @State private var summary: WorkTrackerViewModel.CustomRangeSummaryData? = nil
    @State private var selectedQuickRange: QuickRange? = .last7Days
    @State private var hoveredQuickRange: QuickRange? = nil

    private let dateFormatter = DateFormatter.ymd
    private let shortDateFormatter = DateFormatter.cnMD

    /// 快捷范围
    enum QuickRange: String, CaseIterable, Identifiable {
        case today
        case thisWeek
        case last7Days
        case last30Days

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: return "今天"
            case .thisWeek: return "本周"
            case .last7Days: return "近7天"
            case .last30Days: return "近30天"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "chart.bar.doc.horizontal")
                    .foregroundColor(.purple)
                    .font(.title)

                Text("自定义范围汇总")
                    .font(.title)
                    .fontWeight(.bold)

                Spacer()

                Button(action: { isPresented = false }) {
                    Image(systemName: "xmark")
                        .font(.title)
                        .foregroundColor(.secondary)
                        .frame(width: 32, height: 32)
                        .background(AppTheme.cardInset)
                        .cornerRadius(16)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(AppTheme.card)

            Divider()

            ScrollView {
                VStack(spacing: 20) {
                    dateRangeSection

                    if let data = summary {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: "list.clipboard")
                                    .foregroundColor(.purple)
                                Text("汇总结果")
                                    .font(.headline)
                                Spacer()
                                Text("\(shortDateFormatter.string(from: startDate)) - \(shortDateFormatter.string(from: endDate))")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            VStack(spacing: 12) {
                                SummaryDataRow(
                                    icon: "clock",
                                    title: "总服务时长",
                                    value: "\(data.totalServiceMinutes) 分钟",
                                    color: .blue
                                )

                                SummaryDataRow(
                                    icon: "person.3",
                                    title: "公开课",
                                    value: "\(data.publicClassCount) 节",
                                    color: .orange
                                )

                                SummaryDataRow(
                                    icon: "person",
                                    title: "到店私教课",
                                    value: "\(data.privateClassCount) 节",
                                    color: .pink
                                )

                                SummaryDataRow(
                                    icon: "square.grid.2x2",
                                    title: "总课程数",
                                    value: "\(data.totalClassCount) 节",
                                    color: .purple
                                )

                                Divider()

                                HStack(spacing: 12) {
                                    SummaryDataRow(
                                        icon: "building.2",
                                        title: "门店支持",
                                        value: "\(data.storeSupportCount) 节 / \(data.storeSupportMinutes) 分钟",
                                        color: .orange
                                    )

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("额度上限 · 总时间的 30%")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Text("\(data.storeSupportQuotaMinutes) 分钟")
                                            .font(.subheadline)
                                            .fontWeight(.medium)
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(12)
                                    .background(AppTheme.cardInset)
                                    .cornerRadius(8)
                                }

                                HStack(spacing: 8) {
                                    Image(systemName: data.storeSupportOverQuota ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                        .foregroundColor(data.storeSupportOverQuota ? .red : .green)

                                    if data.storeSupportOverQuota {
                                        Text(storeSupportWarning(data))
                                            .font(.body)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.red)
                                    } else {
                                        Text("门店支持在额度内，剩余 \(data.storeSupportQuotaMinutes - data.storeSupportMinutes) 分钟")
                                            .font(.body)
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(data.storeSupportOverQuota ? Color.red.opacity(0.1) : Color.green.opacity(0.1))
                                .cornerRadius(8)

                                Text("总时间 \(data.totalMinutes) 分钟 = 服务 + 售后 + 门店支持。额度只作区间预估，实际剔除以系统结算为准。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(20)
                        .background(AppTheme.card)
                        .cornerRadius(12)
                        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 520, height: 650)
    }

    private func generateSummary() {
        let effectiveStart = min(startDate, endDate)
        let effectiveEnd = max(startDate, endDate)
        summary = viewModel.customRangeSummary(from: effectiveStart, to: effectiveEnd)
    }

    private func storeSupportWarning(_ data: WorkTrackerViewModel.CustomRangeSummaryData) -> String {
        let excess = data.storeSupportMinutes - data.storeSupportQuotaMinutes
        if data.exclusionEstimateUnavailable {
            return "门店支持超出额度 \(excess) 分钟。缺少逐节次数与日程，暂无法可靠估算最新一节的剔除时长。"
        }
        let estimate = data.exclusionUsesAverage ? "，按最新一天的每节平均时长估算"
            : data.exclusionUsesDailyTotal ? "，按最新一天唯一一节的缓存时长计算" : ""
        let furtherReview = data.stillOverAfterOneExclusion ? "剔除后可能仍超额，需继续复核。" : ""
        return "门店支持超出额度 \(excess) 分钟。预计剔除最新一节（\(data.estimatedExcludedMinutes) 分钟）\(estimate)。\(furtherReview)"
    }

    // MARK: - 选择日期范围（卡片式，对齐汇总结果的 SummaryDataRow 风格）

    private var dateRangeSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 标题区：与「汇总结果」一致
            HStack(alignment: .center, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.blue.opacity(0.1))
                        .frame(width: 36, height: 36)
                    Image(systemName: "calendar")
                        .foregroundColor(.blue)
                        .font(.body)
                }
                Text("选择日期范围")
                    .font(.headline)
                Spacer()
            }

            // 快捷范围按钮
            HStack(spacing: 6) {
                ForEach(QuickRange.allCases) { range in
                    Button(action: { applyQuickRange(range) }) {
                        Text(range.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(selectedQuickRange == range ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(quickRangeBackground(for: range))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.12)) {
                            hoveredQuickRange = hovering ? range : nil
                        }
                    }
                }
                Spacer()
            }

            // 起止日期（卡片式，对齐 SummaryDataRow）
            HStack(spacing: 12) {
                dateCard(icon: "play.fill", label: "开始日期", color: .blue, date: $startDate)
                Image(systemName: "arrow.right")
                    .foregroundColor(.secondary)
                    .padding(.top, 14)
                dateCard(icon: "flag.checkered", label: "结束日期", color: .purple, date: $endDate)
            }

            // 开始汇总按钮
            Button(action: generateSummary) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("开始汇总")
                }
                .font(.body)
                .fontWeight(.medium)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(Color.blue)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(AppTheme.card)
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
    }

    /// 单个日期卡片：图标 + 标签 + DatePicker，视觉对齐 SummaryDataRow。
    private func dateCard(icon: String, label: String, color: Color, date: Binding<Date>) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(color.opacity(0.1))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.system(size: 13))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundColor(.secondary)
                DatePicker("", selection: date, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .onChange(of: date.wrappedValue) { _ in
                        // 手动改日期时，取消快捷范围高亮
                        selectedQuickRange = nil
                    }
            }

            Spacer()
        }
        .padding(10)
        .background(AppTheme.cardInset)
        .cornerRadius(8)
    }

    /// 快捷范围按钮的背景色（三态：选中蓝 / 悬停淡蓝 / 普通浅灰）。
    private func quickRangeBackground(for range: QuickRange) -> Color {
        if selectedQuickRange == range {
            return .blue
        }
        if hoveredQuickRange == range {
            return Color.blue.opacity(0.15)
        }
        return AppTheme.cardInset
    }

    /// 应用快捷范围：设置起止日期 + 高亮对应按钮。
    private func applyQuickRange(_ range: QuickRange) {
        let calendar = Calendar.current
        let today = Date()
        let startOfToday = calendar.startOfDay(for: today)

        switch range {
        case .today:
            startDate = startOfToday
            endDate = today
        case .thisWeek:
            // 苹果周：周日为一周开始
            let weekday = calendar.component(.weekday, from: today) // 1=周日 ... 7=周六
            let sundayOffset = weekday - 1 // 周日→0，周一→1 ... 周六→6
            startDate = calendar.date(byAdding: .day, value: -sundayOffset, to: startOfToday) ?? startOfToday
            endDate = today
        case .last7Days:
            startDate = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            endDate = today
        case .last30Days:
            startDate = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            endDate = today
        }

        selectedQuickRange = range
    }
}

struct SummaryDataRow: View {
    let icon: String
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(color.opacity(0.1))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.body)
            }

            Text(title)
                .font(.body)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)

            Spacer()

            Text(value)
                .font(.body)
                .fontWeight(.medium)
                .foregroundColor(.primary)
        }
        .padding(12)
        .background(AppTheme.cardInset)
        .cornerRadius(8)
    }
}

#Preview {
    CustomRangeSummaryView(viewModel: WorkTrackerViewModel(), isPresented: .constant(true))
}
