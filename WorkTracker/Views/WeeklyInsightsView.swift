import SwiftUI
import Charts

struct WeeklyInsightsView: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var weekStart: Date

    private let calendar = Calendar.current

    private var weekEnd: Date { calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart }
    private var weekRange: String { "\(DateFormatter.cnMD.string(from: weekStart)) – \(DateFormatter.cnMD.string(from: weekEnd))" }
    private var total: Int { viewModel.weeklyTotalMinutes(for: weekStart) }
    private var target: Int { max(viewModel.weeklyTarget.targetMinutes, 1) }
    private var progress: Double { min(Double(total) / Double(target), 1) }
    private var weekKey: String { DateFormatter.ymd.string(from: weekStart) }
    private var duplicateCount: Int { viewModel.weeklyDuplicateData[weekKey]?.duplicateCustomers.count ?? 0 }
    private var badReviewCount: Int { viewModel.weeklyDuplicateData[weekKey]?.badReviews.count ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                goalHero
                trendCard
                timeMixCard
                qualityCard
                courseCard
            }
            .padding(20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.canvas)
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("本周洞察")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text(weekRange)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 2) {
                Button { moveWeek(-1) } label: { Image(systemName: "chevron.left") }
                Button("本周") { weekStart = startOfWeek(Date()) }
                    .font(.caption.weight(.medium))
                Button { moveWeek(1) } label: { Image(systemName: "chevron.right") }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .glassBar()
        }
    }

    private var goalHero: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(AppTheme.cardInset, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(AppTheme.accent.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("周目标")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 94, height: 94)

            VStack(alignment: .leading, spacing: 8) {
                Text("已完成 \(total) 分钟")
                    .font(.title3.weight(.semibold))
                Text(total >= target ? "目标已完成，保持节奏" : "距目标还差 \(target - total) 分钟")
                    .font(.caption)
                    .foregroundStyle(total >= target ? AppTheme.positive : Color.secondary)
                HStack(spacing: 18) {
                    Label("\(viewModel.weeklyClassCount(for: weekStart)) 场课程", systemImage: "person.2")
                    Label("\(viewModel.incompleteReminderCount) 项待办", systemImage: "checklist")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .surfaceCard(padding: 18)
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppSectionHeader(title: "每日时长趋势", subtitle: "服务、售后与门店支持", systemName: "chart.xyaxis.line")
            Chart(viewModel.weeklyDataForChart(for: weekStart)) { item in
                LineMark(x: .value("日期", shortDate(item.date)), y: .value("总时长", item.totalMinutes))
                    .foregroundStyle(AppTheme.accent.gradient)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                AreaMark(x: .value("日期", shortDate(item.date)), y: .value("总时长", item.totalMinutes))
                    .foregroundStyle(LinearGradient(colors: [AppTheme.accent.opacity(0.20), .clear], startPoint: .top, endPoint: .bottom))
                PointMark(x: .value("日期", shortDate(item.date)), y: .value("总时长", item.totalMinutes))
                    .foregroundStyle(AppTheme.accent)
                    .symbolSize(24)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(AppTheme.separator)
                    AxisValueLabel().font(.caption2)
                }
            }
            .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.caption2) } }
            .frame(height: 170)
        }
        .surfaceCard()
    }

    private var timeMixCard: some View {
        let service = viewModel.weeklyServiceMinutes(for: weekStart)
        let afterSales = viewModel.weeklyAfterSalesMinutes(for: weekStart)
        let store = viewModel.weeklyStoreMinutes(for: weekStart)

        return VStack(alignment: .leading, spacing: 14) {
            AppSectionHeader(title: "时间构成", subtitle: "本周投入分布", systemName: "chart.pie.fill")
            HStack(spacing: 18) {
                Chart([
                    TimeCategory(name: "服务", value: service, color: AppTheme.accent),
                    TimeCategory(name: "售后", value: afterSales, color: .teal),
                    TimeCategory(name: "门店", value: store, color: AppTheme.warning)
                ]) { item in
                    SectorMark(angle: .value("分钟", item.value), innerRadius: .ratio(0.68), angularInset: 2)
                        .cornerRadius(4)
                        .foregroundStyle(item.color)
                }
                .chartBackground { _ in
                    VStack(spacing: 0) {
                        Text("\(total)").font(.headline.monospacedDigit())
                        Text("分钟").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 130, height: 130)

                VStack(spacing: 9) {
                    MixRow(title: "服务时长", value: service, total: total, color: AppTheme.accent)
                    MixRow(title: "售后时长", value: afterSales, total: total, color: .teal)
                    MixRow(title: "门店支持", value: store, total: total, color: AppTheme.warning)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .surfaceCard()
    }

    private var qualityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "需要关注", subtitle: "风险与待办集中在这里", systemName: "sparkles")
            HStack(spacing: 10) {
                AttentionTile(title: "重复顾客", value: duplicateCount, unit: "人", icon: "person.2.badge.gearshape", warning: duplicateCount > 0)
                AttentionTile(title: "差评", value: badReviewCount, unit: "条", icon: "hand.thumbsdown.fill", warning: badReviewCount > 0)
                AttentionTile(title: "未完成提醒", value: viewModel.incompleteReminderCount, unit: "项", icon: "checklist", warning: viewModel.incompleteReminderCount > 0)
            }
        }
        .surfaceCard()
    }

    private var courseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(title: "课程结构", subtitle: "本周各类服务次数", systemName: "square.grid.2x2.fill")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                InsightValue(title: "公开课", value: viewModel.weeklyPublicClassCount(for: weekStart), color: .purple)
                InsightValue(title: "私教课", value: viewModel.weeklyPrivateClassCount(for: weekStart), color: .pink)
                InsightValue(title: "快速上手", value: viewModel.weeklyQuickStartCount(for: weekStart), color: AppTheme.positive)
                InsightValue(title: "到店答疑", value: viewModel.weeklyInStoreConsultCount(for: weekStart), color: .indigo)
                InsightValue(title: "门店支持", value: viewModel.weeklyStoreSupportCount(for: weekStart), color: AppTheme.warning)
                InsightValue(title: "线上答疑", value: viewModel.weeklyOnlineConsultCount(for: weekStart), color: .cyan)
            }
        }
        .surfaceCard()
    }

    private func moveWeek(_ value: Int) {
        if let date = calendar.date(byAdding: .weekOfYear, value: value, to: weekStart) { weekStart = date }
    }

    private func startOfWeek(_ date: Date) -> Date {
        var components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        components.weekday = 1
        return calendar.date(from: components) ?? date
    }

    private func shortDate(_ dateString: String) -> String {
        guard let date = DateFormatter.ymd.date(from: dateString) else { return dateString }
        return DateFormatter.mmdd.string(from: date)
    }
}

private struct MixRow: View {
    let title: String
    let value: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption).frame(width: 58, alignment: .leading)
            ProgressView(value: total == 0 ? 0 : Double(value) / Double(total))
                .tint(color)
            Text("\(value)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .frame(width: 38, alignment: .trailing)
        }
    }
}

private struct AttentionTile: View {
    let title: String
    let value: Int
    let unit: String
    let icon: String
    let warning: Bool

    private var color: Color { warning ? AppTheme.warning : AppTheme.positive }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppIconBadge(systemName: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", color: color, size: 28)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(warning ? "\(value) \(unit)" : "正常")
                .font(.headline)
                .foregroundStyle(color)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.075), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct InsightValue: View {
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text("\(value)").font(.title3.weight(.semibold).monospacedDigit())
            }
            Spacer()
            Circle().fill(color.opacity(0.13)).frame(width: 22, height: 22)
                .overlay { Circle().fill(color).frame(width: 7, height: 7) }
        }
        .padding(10)
        .background(AppTheme.cardInset, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

#Preview {
    WeeklyInsightsView(viewModel: WorkTrackerViewModel(), weekStart: .constant(Date()))
        .frame(width: 600, height: 900)
}
