import SwiftUI
import Charts

struct WeeklyDashboardView: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    @State private var dashboardWeekStart: Date = Date()
    
    private let calendar = Calendar.current
    
    init(viewModel: WorkTrackerViewModel) {
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        let calendar = Calendar.current
        var components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        components.weekday = 1  // 周日（苹果周）
        if let weekStart = calendar.date(from: components) {
            self._dashboardWeekStart = State(initialValue: weekStart)
        }
    }
    
    private func weekRangeString() -> String {
        guard let weekEnd = calendar.date(byAdding: .day, value: 6, to: dashboardWeekStart) else {
            return ""
        }
        return "\(DateFormatter.cnMD.string(from: dashboardWeekStart)) - \(DateFormatter.cnMD.string(from: weekEnd))"
    }
    
    private func previousWeek() {
        if let newWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: dashboardWeekStart) {
            dashboardWeekStart = newWeekStart
        }
    }
    
    private func nextWeek() {
        if let newWeekStart = calendar.date(byAdding: .weekOfYear, value: 1, to: dashboardWeekStart) {
            dashboardWeekStart = newWeekStart
        }
    }
    
    private var currentDuplicateCustomers: [DuplicateCustomer] {
        let weekKey = DateFormatter.ymd.string(from: dashboardWeekStart)
        return viewModel.weeklyDuplicateData[weekKey]?.duplicateCustomers ?? []
    }
    
    private func formatDate(_ dateStr: String) -> String {
        guard let date = DateFormatter.ymd.date(from: dateStr) else { return dateStr }
        return DateFormatter.mmdd.string(from: date)
    }
    
    // 本周趋势分析
    private var currentWeekTrendAnalysis: String {
        let total = viewModel.weeklyTotalMinutes(for: dashboardWeekStart)
        if total == 0 {
            return "暂无数据"
        } else if total < 300 {
            return "需要努力"
        } else if total < 600 {
            return "进度正常"
        } else {
            return "表现优秀"
        }
    }
    
    // 本周趋势颜色
    private var currentWeekTrendColor: Color {
        let total = viewModel.weeklyTotalMinutes(for: dashboardWeekStart)
        if total == 0 {
            return .blue
        } else if total < 300 {
            return .orange
        } else if total < 600 {
            return .blue
        } else {
            return .green
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 标题栏
                HStack(alignment: .center, spacing: 12) {
                    Text("周数据图表")
                        .font(.headline)
                    Spacer()
                    
                    Button(action: previousWeek) {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 28)
                            .background(AppTheme.card)
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)

                    Text(weekRangeString())
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Button(action: nextWeek) {
                        Image(systemName: "chevron.right")
                            .frame(width: 28, height: 28)
                            .background(AppTheme.card)
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
                        dashboardWeekStart = calendar.date(from: components)!
                    }) {
                        Text("本周")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(AppTheme.card)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                
                // 每日时长趋势卡片
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "trending.up")
                            .foregroundColor(.blue)
                        Text("每日时长趋势")
                            .font(.subheadline)
                        Spacer()
                        HStack(spacing: 16) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 8, height: 8)
                                Text("服务时长")
                                    .font(.caption)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 8, height: 8)
                                Text("售后时长")
                                    .font(.caption)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 8, height: 8)
                                Text("门店支持")
                                    .font(.caption)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.purple)
                                    .frame(width: 8, height: 8)
                                Text("总时长")
                                    .font(.caption)
                            }
                        }
                    }
                    
                    DailyTrendChart(weeklyData: viewModel.weeklyDataForChart(for: dashboardWeekStart), formatDate: formatDate)
                }
                .padding()
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
                .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                
                // 时长占比结构卡片
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "piechart")
                            .foregroundColor(.blue)
                        Text("时长占比结构")
                            .font(.subheadline)
                    }
                    
                    HStack(spacing: 20) {
                        PieChartView(
                            serviceMinutes: viewModel.weeklyServiceMinutes(for: dashboardWeekStart),
                            afterSalesMinutes: viewModel.weeklyAfterSalesMinutes(for: dashboardWeekStart),
                            storeSupportMinutes: viewModel.weeklyStoreMinutes(for: dashboardWeekStart)
                        )
                        
                        VStack(alignment: .leading, spacing: 8) {
                            let total = viewModel.weeklyTotalMinutes(for: dashboardWeekStart)
                            
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 8, height: 8)
                                Text("服务时长: \(viewModel.weeklyServiceMinutes(for: dashboardWeekStart)) 分钟")
                                    .font(.caption)
                                if total > 0 {
                                    Text(String(format: "(%0.f%%)", Double(viewModel.weeklyServiceMinutes(for: dashboardWeekStart)) / Double(total) * 100))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 8, height: 8)
                                Text("售后时长: \(viewModel.weeklyAfterSalesMinutes(for: dashboardWeekStart)) 分钟")
                                    .font(.caption)
                                if total > 0 {
                                    Text(String(format: "(%0.f%%)", Double(viewModel.weeklyAfterSalesMinutes(for: dashboardWeekStart)) / Double(total) * 100))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 8, height: 8)
                                Text("门店支持: \(viewModel.weeklyStoreMinutes(for: dashboardWeekStart)) 分钟")
                                    .font(.caption)
                                if total > 0 {
                                    Text(String(format: "(%0.f%%)", Double(viewModel.weeklyStoreMinutes(for: dashboardWeekStart)) / Double(total) * 100))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            
                            Divider()
                            
                            Text("总计: \(total) 分钟")
                            .font(.headline)
                            .foregroundColor(.blue)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding()
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
                .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                
                // 周数据汇总卡片
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "barChart")
                            .foregroundColor(.blue)
                        Text("周数据汇总")
                            .font(.subheadline)
                    }
                    
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        SummaryCard(title: "本周总时长", value: "\(viewModel.weeklyTotalMinutes(for: dashboardWeekStart)) 分钟", color: .green)
                        SummaryCard(title: "服务时长", value: "\(viewModel.weeklyServiceMinutes(for: dashboardWeekStart)) 分钟", color: .blue)
                        SummaryCard(title: "售后时长", value: "\(viewModel.weeklyAfterSalesMinutes(for: dashboardWeekStart)) 分钟", color: .green)
                        SummaryCard(title: "门店支持时长", value: "\(viewModel.weeklyStoreMinutes(for: dashboardWeekStart)) 分钟", color: .orange)
                        SummaryCard(title: "售后参考额度", value: "\(viewModel.weeklyAfterSalesQuota(for: dashboardWeekStart)) 节", color: .green)
                        SummaryCard(title: "门店参考额度", value: "\(viewModel.weeklyStoreSupportQuota(for: dashboardWeekStart)) 节", color: .orange)
                        SummaryCard(title: "未完成提醒", value: "\(viewModel.incompleteReminderCount) 项", color: .orange)
                        SummaryCard(title: "趋势分析", value: currentWeekTrendAnalysis, color: currentWeekTrendColor)
                    }
                }
                .padding()
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
                .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                
                // 周课程数量统计卡片
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "calendar")
                            .foregroundColor(.purple)
                        Text("周课程数量统计")
                            .font(.subheadline)
                    }
                    
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        SummaryCard(title: "公开课", value: "\(viewModel.weeklyPublicClassCount(for: dashboardWeekStart)) 场", color: .purple)
                        SummaryCard(title: "到店私教", value: "\(viewModel.weeklyPrivateClassCount(for: dashboardWeekStart)) 场", color: .pink)
                        SummaryCard(title: "快速上手", value: "\(viewModel.weeklyQuickStartCount(for: dashboardWeekStart)) 次", color: .teal)
                        SummaryCard(title: "到店答疑", value: "\(viewModel.weeklyInStoreConsultCount(for: dashboardWeekStart)) 次", color: .indigo)
                        SummaryCard(title: "门店支持", value: "\(viewModel.weeklyStoreSupportCount(for: dashboardWeekStart)) 次", color: .orange)
                        SummaryCard(title: "线上答疑", value: "\(viewModel.weeklyOnlineConsultCount(for: dashboardWeekStart)) 次", color: .blue)
                    }
                }
                .padding()
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
                .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
                
                // 重复顾客检测卡片
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(Color.red.opacity(0.1))
                                .frame(width: 28, height: 28)
                            Image(systemName: "person.2")
                                .foregroundColor(.red)
                                .font(.caption)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("重复顾客检测")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            if !currentDuplicateCustomers.isEmpty {
                                Text("发现 \(currentDuplicateCustomers.count) 位顾客重复预约")
                                    .font(.caption)
                                    .foregroundColor(.red)
                            }
                        }
                        Spacer()
                    }
                    
                    if currentDuplicateCustomers.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "check.circle")
                                .foregroundColor(.green)
                                .font(.title)
                            Text("\(weekRangeString()) 暂无重复顾客")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: 80)
                        .background(Color.green.opacity(0.05))
                        .cornerRadius(12)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(currentDuplicateCustomers) { customer in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(alignment: .center, spacing: 6) {
                                        Image(systemName: "alert.triangle")
                                            .foregroundColor(.orange)
                                            .font(.caption)
                                        Text("顾客 ID: \(customer.customerId.prefix(10))...")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.primary)
                                        Spacer()
                                        Text("重复 \(customer.services.count) 次")
                                            .font(.caption2)
                                            .foregroundColor(.red)
                                            .padding(4)
                                            .background(Color.red.opacity(0.1))
                                            .cornerRadius(4)
                                    }
                                    
                                    VStack(spacing: 6) {
                                        ForEach(customer.services, id: \.startTime) { service in
                                            HStack(alignment: .center, spacing: 8) {
                                                VStack(alignment: .center, spacing: 2) {
                                                    Text(service.weekday)
                                                        .font(.caption2)
                                                        .foregroundColor(.secondary)
                                                    Text(service.dayOfMonth)
                                                        .font(.caption)
                                                        .fontWeight(.semibold)
                                                        .foregroundColor(.primary)
                                                }
                                                .frame(width: 40, height: 40)
                                                .background(AppTheme.cardInset)
                                                .cornerRadius(8)
                                                
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(service.formattedDateTime)
                                                        .font(.caption)
                                                        .fontWeight(.medium)
                                                    Text(service.serviceDate)
                                                        .font(.caption2)
                                                        .foregroundColor(.secondary)
                                                }
                                                
                                                Spacer()
                                                
                                                Image(systemName: "clock")
                                                    .foregroundColor(.secondary)
                                                    .font(.caption)
                                            }
                                        }
                                    }
                                }
                                .padding(12)
                                .background(AppTheme.card)
                                .cornerRadius(12)
                                .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
                            }
                        }
                    }
                }
                .padding()
                .background(AppTheme.card)
                .cornerRadius(AppTheme.cardRadius)
                .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
            }
            .padding()
        }
        .onChange(of: dashboardWeekStart) { _, newWeekStart in
            viewModel.loadWeeklyDuplicateData(for: newWeekStart)
            viewModel.refreshIncompleteReminderCount(for: newWeekStart)
        }
        .onAppear {
            let calendar = Calendar.current
            var comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
            comps.weekday = 1  // 周日（苹果周）
            dashboardWeekStart = calendar.date(from: comps) ?? Date()
            viewModel.loadWeeklyDuplicateData(for: dashboardWeekStart)
            viewModel.refreshIncompleteReminderCount(for: dashboardWeekStart)
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.content)
    }
}

struct DailyTrendChart: View {
    let weeklyData: [DailyData]
    let formatDate: (String) -> String
    
    private var maxValue: Int {
        let allValues = weeklyData.flatMap { 
            [$0.serviceMinutes, $0.afterSalesMinutes, $0.storeSupportMinutes, $0.totalMinutes] 
        }
        guard !allValues.isEmpty else { return 100 }
        let maxValue = allValues.max() ?? 100
        let paddedMax = Int(Double(maxValue) * 1.1)
        return Swift.max(paddedMax, 50)
    }
    
    var body: some View {
        Chart {
            ForEach(weeklyData) { data in
                BarMark(
                    x: .value("日期", formatDate(data.date)),
                    y: .value("服务时长", data.serviceMinutes),
                    width: .fixed(20)
                )
                .foregroundStyle(.blue)
                .cornerRadius(4)
                
                BarMark(
                    x: .value("日期", formatDate(data.date)),
                    y: .value("售后时长", data.afterSalesMinutes),
                    width: .fixed(20)
                )
                .foregroundStyle(.green)
                .cornerRadius(4)
                .position(by: .value("类别", "售后"))
                
                BarMark(
                    x: .value("日期", formatDate(data.date)),
                    y: .value("门店支持", data.storeSupportMinutes),
                    width: .fixed(20)
                )
                .foregroundStyle(.orange)
                .cornerRadius(4)
                .position(by: .value("类别", "门店"))
                
                BarMark(
                    x: .value("日期", formatDate(data.date)),
                    y: .value("总时长", data.totalMinutes),
                    width: .fixed(20)
                )
                .foregroundStyle(.purple)
                .cornerRadius(4)
                .position(by: .value("类别", "总计"))
            }
        }
        .frame(height: 220)
        .chartYScale(domain: 0...maxValue)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: .init(lineWidth: 0.5, dash: [2, 2]))
                AxisTick(length: 4)
                AxisValueLabel()
            }
        }
        .chartXAxis {
            AxisMarks(position: .bottom) { _ in
                AxisGridLine(stroke: .init(lineWidth: 0.5, dash: [2, 2]))
                AxisTick(length: 4)
                AxisValueLabel()
            }
        }
        .overlay {
            if weeklyData.isEmpty {
                Text("暂无数据")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
        }
    }
}

struct PieChartView: View {
    let serviceMinutes: Int
    let afterSalesMinutes: Int
    let storeSupportMinutes: Int
    
    var total: Int {
        serviceMinutes + afterSalesMinutes + storeSupportMinutes
    }
    
    var data: [TimeCategory] {
        [
            TimeCategory(name: "服务时长", value: serviceMinutes, color: .blue),
            TimeCategory(name: "售后时长", value: afterSalesMinutes, color: .green),
            TimeCategory(name: "门店支持", value: storeSupportMinutes, color: .orange)
        ]
    }
    
    var body: some View {
        Chart(data) { category in
            SectorMark(
                angle: .value("时长", category.value),
                innerRadius: .ratio(0.5),
                angularInset: 2
            )
            .foregroundStyle(category.color)
            .annotation(position: .overlay) {
                if category.value > 0 && total > 0 {
                    let percent = Int(Double(category.value) / Double(total) * 100)
                    Text("\(percent)%")
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: 180, height: 180)
        .chartLegend(.hidden)
    }
}

struct SummaryCard: View {
    let title: String
    let value: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .center, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline)
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
    }
}

#Preview {
    WeeklyDashboardView(viewModel: WorkTrackerViewModel())
}
