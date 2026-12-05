import SwiftUI

struct WeeklyHeaderStats: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var currentWeekStart: Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return calendar.date(from: components)!
    }
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                // 本周服务时长
                StatItem(
                    icon: "clock",
                    label: "本周服务时长",
                    value: "\(viewModel.weeklyServiceMinutes()) 分钟",
                    color: .blue
                )
                
                // 本周售后时长
                StatItem(
                    icon: "headphones",
                    label: "本周售后时长",
                    value: "\(viewModel.weeklyAfterSalesMinutes()) 分钟",
                    color: .green
                )
                
                // 本周门店支持
                StatItem(
                    icon: "building.2",
                    label: "本周门店支持",
                    value: "\(viewModel.weeklyStoreMinutes()) 分钟",
                    color: .orange
                )
                
                // 本周总时长
                StatItem(
                    icon: "timer",
                    label: "本周总时长",
                    value: "\(viewModel.weeklyTotalMinutes()) 分钟",
                    color: .green
                )
                
                // 本周公开课
                PublicClassCard(viewModel: viewModel)
                
                // 本周私教课
                PrivateClassCard(viewModel: viewModel)
                
                // 售后可使用额度（动态警告）
                AfterSalesCard(viewModel: viewModel)
                
                // 门店支持额度（动态警告）
                StoreSupportCard(viewModel: viewModel)
                
                // 重复顾客检测
                DuplicateCustomerCard(viewModel: viewModel)
                
                // 当周评价检测
                WeeklyReviewCard(viewModel: viewModel)
                
                // 差评检测
                BadReviewCard(viewModel: viewModel)
                
                // 周目标进度
                ProgressCard(viewModel: viewModel)
            }
            .padding()
        }
        .background(AppTheme.card)
        .cornerRadius(AppTheme.cardRadius)
        .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 2)
    }
}

// MARK: - 单个统计项组件
struct StatItem: View {
    let icon: String
    let label: String
    let value: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(label)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Text(value)
                .font(.headline)
                .foregroundColor(color)
        }
        .padding(12)
        .background(AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
    }
}

// MARK: - 额度卡片组件
struct CreditCard: View {
    let title: String
    let value: String
    let subtitle: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.title)
                .fontWeight(.bold)
                .foregroundColor(color)
            Text(subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(color.opacity(0.1))
        .cornerRadius(AppTheme.insetRadius)
    }
}

// MARK: - 警告卡片组件
struct AlertCard: View {
    let isWarning: Bool
    let title: String
    let status: String
    let detail: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Image(systemName: "warning")
                    .foregroundColor(.orange)
            }
            Text(status)
                .font(.headline)
                .fontWeight(.bold)
                .foregroundColor(.orange)
            Text(detail)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(Color.orange.opacity(0.1))
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(Color.orange.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - 进度卡片组件
struct ProgressCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var progress: Double {
        min(Double(viewModel.weeklyTotalMinutes()) / Double(viewModel.weeklyTarget.targetMinutes), 1.0)
    }
    
    private var progressPercent: Double {
        progress * 100
    }
    
    private var remainingMinutes: Int {
        max(viewModel.weeklyTarget.targetMinutes - viewModel.weeklyTotalMinutes(), 0)
    }
    
    private var remainingTimeString: String {
        let hours = remainingMinutes / 60
        let minutes = remainingMinutes % 60
        if hours > 0 {
            return "还需 \(hours)小时\(minutes)分钟"
        } else {
            return "还需 \(minutes)分钟"
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "target")
                    .foregroundColor(.orange)
                Text("周目标进度")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            ProgressView(value: progress)
                .progressViewStyle(LinearProgressViewStyle(tint: .blue))
                .frame(height: 8)
            
            HStack(alignment: .bottom, spacing: 16) {
                Text(String(format: "%.1f%%", progressPercent))
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.blue)
                
                Text(remainingTimeString)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Text("目标: \(viewModel.weeklyTarget.targetMinutes) 分钟")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
    }
}

// MARK: - 售后额度卡片（动态警告）
struct AfterSalesCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var actualCount: Int {
        viewModel.weeklyAfterSalesClassCount(for: Date())
    }
    
    private var referenceCount: Int {
        // 参考额度 = 总课程数 × 10%（售后比例）
        viewModel.weeklyAfterSalesQuota(for: Date())
    }
    
    private var isOverBudget: Bool {
        actualCount > referenceCount
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("售后课程额度")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if isOverBudget {
                    Image(systemName: "warning")
                        .foregroundColor(.orange)
                }
            }
            
            if isOverBudget {
                Text("已超标！")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.orange)
            } else {
                Text("\(actualCount) 节")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.green)
            }
            
            Text("实际: \(actualCount) / 参考: \(referenceCount) 节")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(isOverBudget ? Color.orange.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(isOverBudget ? Color.orange.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 门店支持额度卡片（动态警告）
struct StoreSupportCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var actualCount: Int {
        viewModel.weeklyStoreSupportCount(for: Date())
    }
    
    private var referenceCount: Int {
        // 参考额度 = 总课程数 × 30%（门店支持比例）
        viewModel.weeklyStoreSupportQuota(for: Date())
    }
    
    private var isOverBudget: Bool {
        actualCount > referenceCount
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("门店支持额度")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if isOverBudget {
                    Image(systemName: "warning")
                        .foregroundColor(.orange)
                }
            }
            
            if isOverBudget {
                Text("已超标！")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.orange)
            } else {
                Text("\(actualCount) 节")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.orange)
            }
            
            Text("实际: \(actualCount) / 参考: \(referenceCount) 节")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(isOverBudget ? Color.orange.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(isOverBudget ? Color.orange.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 公开课卡片（动态警告）
struct PublicClassCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var actualCount: Int {
        viewModel.weeklyPublicClassCount()
    }
    
    private var requiredCount: Int {
        viewModel.weeklyTarget.publicClassTarget
    }
    
    private var isBelowTarget: Bool {
        actualCount < requiredCount
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("本周公开课")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if isBelowTarget {
                    Image(systemName: "warning")
                        .foregroundColor(.orange)
                }
            }
            
            if isBelowTarget {
                Text("未达标！")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.orange)
            } else {
                Text("\(actualCount) 场")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.purple)
            }
            
            Text("实际: \(actualCount) / 要求: \(requiredCount) 场")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(isBelowTarget ? Color.orange.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(isBelowTarget ? Color.orange.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 私教课卡片（动态警告）
struct PrivateClassCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var actualCount: Int {
        viewModel.weeklyPrivateClassCount()
    }
    
    private var requiredCount: Int {
        viewModel.weeklyTarget.privateClassTarget
    }
    
    private var isBelowTarget: Bool {
        actualCount < requiredCount
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("本周私教课")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if isBelowTarget {
                    Image(systemName: "warning")
                        .foregroundColor(.orange)
                }
            }
            
            if isBelowTarget {
                Text("未达标！")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.orange)
            } else {
                Text("\(actualCount) 场")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.pink)
            }
            
            Text("实际: \(actualCount) / 要求: \(requiredCount) 场")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(isBelowTarget ? Color.orange.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(isBelowTarget ? Color.orange.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 重复顾客检测卡片
struct DuplicateCustomerCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var currentWeekStart: Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return calendar.date(from: components)!
    }
    
    private var weekKey: String {
        DateFormatter.ymd.string(from: currentWeekStart)
    }
    
    private var duplicateCount: Int {
        viewModel.weeklyDuplicateData[weekKey]?.duplicateCustomers.count ?? 0
    }
    
    private var hasDuplicates: Bool {
        duplicateCount > 0
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("重复顾客检测")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if hasDuplicates {
                    Image(systemName: "alert.circle")
                        .foregroundColor(.red)
                }
            }
            
            if hasDuplicates {
                Text("⚠️ \(duplicateCount) 人异常")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.red)
            } else {
                Text("暂无")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.green)
            }
            
            Text(hasDuplicates ? "注意重复顾客异常" : "暂无重复顾客")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(hasDuplicates ? Color.red.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(hasDuplicates ? Color.red.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 差评检测卡片
struct BadReviewCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var currentWeekStart: Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return calendar.date(from: components)!
    }
    
    private var badReviewWeekKey: String {
        DateFormatter.ymd.string(from: currentWeekStart)
    }
    
    private var badReviewCount: Int {
        viewModel.weeklyDuplicateData[badReviewWeekKey]?.badReviews.count ?? 0
    }
    
    private var hasBadReviews: Bool {
        badReviewCount > 0
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("差评检测")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if hasBadReviews {
                    Image(systemName: "xmark.circle")
                        .foregroundColor(.red)
                }
            }
            
            if hasBadReviews {
                Text("⚠️ \(badReviewCount) 条差评")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.red)
            } else {
                Text("暂无")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.green)
            }
            
            Text(hasBadReviews ? "注意有差评需要处理" : "暂无差评")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(hasBadReviews ? Color.red.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(hasBadReviews ? Color.red.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

// MARK: - 当周评价检测卡片
struct WeeklyReviewCard: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    
    private var hasNoReviews: Bool {
        viewModel.weeklyCustomerCount == 0
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("当周评价检测")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if hasNoReviews {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundColor(.red)
                }
            }
            
            if hasNoReviews {
                Text("⚠️ 0 条评价")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.red)
            } else {
                Text("\(viewModel.weeklyCustomerCount) 条")
                    .font(.title)
                    .fontWeight(.bold)
                    .foregroundColor(.green)
            }
            
            Text(hasNoReviews ? "本周无评价数据，请检查课程数据" : "本周评价数据正常")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(hasNoReviews ? Color.red.opacity(0.1) : AppTheme.card)
        .cornerRadius(AppTheme.insetRadius)
        .shadow(color: .black.opacity(0.04), radius: 4, x: 0, y: 1)
        .overlay(RoundedRectangle(cornerRadius: AppTheme.insetRadius).stroke(hasNoReviews ? Color.red.opacity(0.35) : Color.clear, lineWidth: 1))
    }
}

#Preview {
    WeeklyHeaderStats(viewModel: WorkTrackerViewModel())
}
