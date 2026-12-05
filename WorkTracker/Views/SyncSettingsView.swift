import SwiftUI
import WebKit

/// 私教经理专属组件（旧版同步设置页已随新版 SyncSettingsViewV2 移除）。
struct PrivateCoachWelcomeView: View {
    var onConfirm: () -> Void
    
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "crown.fill")
                .foregroundColor(.orange)
                .font(.system(size: 48))
            
            Text("欢迎您，私教经理！")
                .font(.title)
                .fontWeight(.bold)
            
            Text("您正在使用私教经理账号登录")
                .font(.body)
                .foregroundColor(.secondary)
            
            Button(action: onConfirm) {
                Text("确认")
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundColor(.white)
                    .frame(width: 120, height: 40)
                    .background(Color.blue)
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
        }
        .padding(32)
        .frame(width: 320)
    }
}

struct PrivateCoachDataWindow: View {
    @ObservedObject var viewModel: WorkTrackerViewModel
    @Binding var isPresented: Bool
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var storeCount = "1"
    @State private var isSyncing = false
    
    struct CourseResult: Identifiable {
        let id = UUID()
        let type: String
        let totalRecords: Int
        let validCourses: Int
        let totalMinutes: Int
        let avgPerCourse: Int
        let avgPerStore: Int
        let success: Bool
        let error: String?
    }
    
    @State private var courseResults: [CourseResult] = []
    
    // 后台更新后只剩两类导出：XPOS 服务数据（内含私教课程/私教答疑/公开课，按「服务类型」列区分）
    // 和门店支持。快速上手已被后台移除。点「同步数据」自动分析这两个表。
    let courseTypes = [
        "XPOS 服务数据": "XposRowData",
        "门店支持": "StoreSupportRowData"
    ]
    
    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 12) {
                Image(systemName: "building.2")
                    .foregroundColor(.purple)
                    .font(.system(size: 40))
                
                VStack(alignment: .leading) {
                    Text("获取私教经理数据")
                        .font(.title)
                        .fontWeight(.bold)
                    Text("同步所有课程类型数据并汇总统计")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            VStack(alignment: .leading) {
                Text("日期范围")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack(spacing: 16) {
                    DatePicker("", selection: $startDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(Color.white)
                        .cornerRadius(8)
                        .border(Color.gray.opacity(0.2))
                    Image(systemName: "arrow.right")
                        .foregroundColor(.secondary)
                        .font(.title2)
                    DatePicker("", selection: $endDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(Color.white)
                        .cornerRadius(8)
                        .border(Color.gray.opacity(0.2))
                }
            }
            .padding(16)
            .background(AppTheme.cardInset)
            .cornerRadius(12)
            .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
            
            VStack(alignment: .leading) {
                Text("数据板块")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack(spacing: 8) {
                    ForEach(["私教答疑", "公开课", "私教课程", "门店支持"], id: \.self) { type in
                        Text(type)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppTheme.cardInset)
                            .cornerRadius(6)
                    }
                }
            }
            .padding(16)
            .background(AppTheme.cardInset)
            .cornerRadius(12)
            .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
            
            
            if isSyncing {
                VStack(spacing: 12) {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .frame(height: 8)
                        .padding(.horizontal, 8)
                    Text("正在同步数据...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if !courseResults.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        ForEach(courseResults) { result in
                            CourseResultCard(result: result)
                        }
                    }
                    
                    VStack(spacing: 16) {
                        Divider()
                        
                        Text("汇总统计")
                            .font(.headline)
                            .fontWeight(.semibold)
                        
                        let totalMinutes = courseResults.reduce(0) { $0 + $1.totalMinutes }
                        let totalCourses = courseResults.reduce(0) { $0 + $1.validCourses }
                        let avgMinutes = totalCourses > 0 ? totalMinutes / totalCourses : 0
                        let storeCountInt = Int(storeCount) ?? 1
                        let avgPerStore = storeCountInt > 0 ? avgMinutes / storeCountInt : avgMinutes
                        
                        HStack(spacing: 24) {
                            StatItem(icon: "clock", label: "总服务时间", value: "\(totalMinutes)分钟", color: .blue)
                            StatItem(icon: "book.open", label: "有效课程", value: "\(totalCourses)节", color: .green)
                            StatItem(icon: "timer", label: "平均课时", value: "\(avgMinutes)分钟", color: .orange)
                            StatItem(icon: "building", label: "门店均值", value: "\(avgPerStore)分钟", color: .purple)
                        }
                    }
                }
                .frame(maxHeight: 500)
            }
            
            HStack(spacing: 16) {
                Button(action: {
                    isPresented = false
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark.circle")
                        Text("取消")
                    }
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundColor(.white)
                    .frame(width: 120, height: 40)
                    .background(Color.gray)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                
                
                Button(action: syncData) {
                    HStack(spacing: 8) {
                        if isSyncing {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.down.circle")
                        }
                        Text(isSyncing ? "同步中..." : "同步数据")
                    }
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundColor(.white)
                    .frame(width: 120, height: 40)
                    .background(isSyncing ? Color.gray : Color.purple)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .disabled(isSyncing)
            }
        }
        .padding(32)
        .frame(width: 700, height: 700)
    }
    
    private func syncData() {
        isSyncing = true
        courseResults = []
        
        Task {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let startStr = formatter.string(from: startDate)
            let endStr = formatter.string(from: endDate)
            let storeCountInt = Int(storeCount) ?? 1
            
            // 自动分析两个数据表（XPOS 表会按服务类型拆成 私教答疑/私教课程/公开课 三个板块）
            var allResults: [CourseResult] = []
            for (type, key) in courseTypes {
                let sections = await viewModel.fetchPrivateCoachManagerData(
                    rowDataKey: key,
                    startTime: startStr,
                    endTime: endStr,
                    storeCount: storeCount,
                    courseType: type
                )
                
                for section in sections {
                    let avgPerStore = storeCountInt > 0 ? section.avgPerCourse / storeCountInt : section.avgPerCourse
                    allResults.append(CourseResult(
                        type: section.type,
                        totalRecords: section.totalRecords,
                        validCourses: section.validCourses,
                        totalMinutes: section.totalMinutes,
                        avgPerCourse: section.avgPerCourse,
                        avgPerStore: avgPerStore,
                        success: true,
                        error: nil
                    ))
                }
            }
            
            courseResults = allResults
            isSyncing = false
        }
    }
    
    private func resetData() {
        courseResults = []
    }
    
}

struct CourseResultCard: View {
    let result: PrivateCoachDataWindow.CourseResult
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: result.success ? "check.circle" : "x.circle")
                    .foregroundColor(result.success ? .green : .red)
                Text(result.type)
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            
            if result.success {
                VStack(spacing: 8) {
                    HStack {
                        Text("总记录")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(result.totalRecords)")
                            .font(.body)
                            .fontWeight(.medium)
                    }
                    HStack {
                        Text("有效课程")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(result.validCourses)节")
                            .font(.body)
                            .fontWeight(.medium)
                    }
                    HStack {
                        Text("服务时间")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(result.totalMinutes)分钟")
                            .font(.body)
                            .fontWeight(.medium)
                    }
                    HStack {
                        Text("平均课时")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(result.avgPerCourse)分钟")
                            .font(.body)
                            .fontWeight(.medium)
                    }
                    HStack {
                        Text("门店均值")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(result.avgPerStore)分钟")
                            .font(.body)
                            .fontWeight(.medium)
                    }
                }
            } else {
                Text(result.error ?? "未知错误")
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding(16)
        .background(AppTheme.cardInset)
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
    }
}


extension View {
    func border(bottom color: Color, width: CGFloat) -> some View {
        return self
            .overlay(
                Rectangle()
                    .frame(height: width)
                    .foregroundColor(color)
                    .alignmentGuide(.bottom) { d in d[.bottom] }
            )
    }
}
