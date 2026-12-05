import Foundation
import CryptoKit
import SwiftUI

// MARK: - 每日服务记录模型
struct DailyServiceLog: Codable, Identifiable {
    var id: String { date }
    let date: String
    var serviceMinutes: Int
    var afterSalesMinutes: Int
    var storeSupportMinutes: Int
    var publicClassCount: Int
    var privateClassCount: Int
    var quickStartCount: Int
    var onlineConsultCount: Int
    var storeSupportCount: Int
    var inStoreConsultCount: Int
    var afterSalesClassCount: Int
    // 各课程类型分钟数（用于异常时间剔除）
    var publicClassMinutes: Int
    var privateClassMinutes: Int
    var quickStartMinutes: Int
    var onlineConsultMinutes: Int
    var inStoreConsultMinutes: Int

    var totalMinutes: Int {
        serviceMinutes + afterSalesMinutes + storeSupportMinutes
    }

    var totalClassCount: Int {
        publicClassCount + privateClassCount + quickStartCount + onlineConsultCount + inStoreConsultCount
    }

    /// 根据异常时间剔除开关返回调整后的服务时长
    /// 各类型分钟数（xxxMinutes）在同步时已按每节课单独裁剪，直接求和即可
    func adjustedServiceMinutes(isCappingEnabled: Bool) -> Int {
        guard isCappingEnabled else { return serviceMinutes }
        return publicClassMinutes + privateClassMinutes + quickStartMinutes + onlineConsultMinutes + inStoreConsultMinutes
    }

    init(date: String, serviceMinutes: Int = 0, afterSalesMinutes: Int = 0, storeSupportMinutes: Int = 0, publicClassCount: Int = 0, privateClassCount: Int = 0, quickStartCount: Int = 0, onlineConsultCount: Int = 0, storeSupportCount: Int = 0, inStoreConsultCount: Int = 0, afterSalesClassCount: Int = 0, publicClassMinutes: Int = 0, privateClassMinutes: Int = 0, quickStartMinutes: Int = 0, onlineConsultMinutes: Int = 0, inStoreConsultMinutes: Int = 0) {
        self.date = date
        self.serviceMinutes = serviceMinutes
        self.afterSalesMinutes = afterSalesMinutes
        self.storeSupportMinutes = storeSupportMinutes
        self.publicClassCount = publicClassCount
        self.privateClassCount = privateClassCount
        self.quickStartCount = quickStartCount
        self.onlineConsultCount = onlineConsultCount
        self.storeSupportCount = storeSupportCount
        self.inStoreConsultCount = inStoreConsultCount
        self.afterSalesClassCount = afterSalesClassCount
        self.publicClassMinutes = publicClassMinutes
        self.privateClassMinutes = privateClassMinutes
        self.quickStartMinutes = quickStartMinutes
        self.onlineConsultMinutes = onlineConsultMinutes
        self.inStoreConsultMinutes = inStoreConsultMinutes
    }
}

// MARK: - 周目标模型
struct WeeklyTarget: Codable {
    var targetMinutes: Int = 600
    var publicClassTarget: Int = 1
    var privateClassTarget: Int = 2
    var weekStartDate: String = ""
}

// MARK: - 图表数据模型
struct DailyData: Identifiable {
    var id: String { date }
    let date: String
    let serviceMinutes: Int
    let afterSalesMinutes: Int
    let storeSupportMinutes: Int

    var totalMinutes: Int {
        serviceMinutes + afterSalesMinutes + storeSupportMinutes
    }
}

struct TimeCategory: Identifiable {
    let id = UUID()
    let name: String
    let value: Int
    let color: Color
}

struct ScheduleDay: Codable {
    let freeTime: FreeTime?
    let blockTimes: [BlockTime]?
}

struct FreeTime: Codable {
    let businessId: String?
    let businessDetailId: String?
    let blockTimeDetail: String?
    let dealDate: String
    let startTime: String
    let endTime: String
    let ruleStartTime: String?
    let ruleEndTime: String?
    let recordId: String?
    let tip: String?
}

struct BlockTime: Codable {
    let startTime: String
    let endTime: String
    let blockTimeDetail: [String: String]?
}

enum ScheduleTimeState: String, Codable {
    case awaitingCheckout
    case invalidEndTime
}

struct ScheduleEvent: Identifiable, Codable {
    let id = UUID()
    /// 事件实际所属日期。旧版本仅保存 weekday，容易把上周同一天误显示到本周。
    let date: String?
    let dayOfWeek: Int
    let startHour: Int
    let startMinute: Int
    let endHour: Int
    let endMinute: Int
    let durationMinutes: Int
    let title: String
    let type: ScheduleEventType
    /// nil = 真实结束时间（也兼容旧缓存）；非 nil 时 durationMinutes 仅供界面占块。
    var timeState: ScheduleTimeState? = nil

    enum CodingKeys: String, CodingKey {
        case date, dayOfWeek, startHour, startMinute, endHour, endMinute, durationMinutes, title, type, timeState
    }

    var recordedDurationMinutes: Int {
        timeState == nil ? durationMinutes : 0
    }

    var timeDescription: String {
        let start = String(format: "%02d:%02d", startHour, startMinute)
        switch timeState {
        case .awaitingCheckout:
            return "\(start) · 未迁出（仅占位 \(durationMinutes) 分钟）"
        case .invalidEndTime:
            return "\(start) · 结束时间异常（仅占位 \(durationMinutes) 分钟）"
        case nil:
            if startHour == endHour && startMinute == endMinute && durationMinutes == 1 {
                return "\(start) · 不足 1 分钟（按 1 分钟计）"
            }
            let end = String(format: "%02d:%02d", endHour, endMinute)
            return "\(start)–\(end)"
        }
    }

    func occurs(on day: Date) -> Bool {
        guard let date else { return false }
        return date == DateFormatter.ymd.string(from: day)
    }
}

struct WorkDay: Identifiable, Codable {
    let id = UUID()
    let dayOfWeek: Int
    /// yyyy-MM-dd；旧版本保存 dd，读取后会被视为过期缓存。
    let dateString: String
    let workTime: String?
    let isFree: Bool

    enum CodingKeys: String, CodingKey {
        case dayOfWeek, dateString, workTime, isFree
    }

    func occurs(on day: Date) -> Bool {
        dateString == DateFormatter.ymd.string(from: day)
    }
}

enum ScheduleEventType: String, Codable {
    case publicClass = "公开课"
    case privateClass = "私教课"
    case quickStart = "快速上手"
    case storeSupport = "门店支持"
    case onlineConsult = "线上答疑"
    case inStoreConsult = "到店答疑"
    case leave = "离开时段"
    case free = "休息"
    case work = "工作时间"

    var color: Color {
        switch self {
        case .publicClass: return .orange
        case .privateClass: return .pink
        case .quickStart: return .green
        case .storeSupport: return .purple
        case .onlineConsult: return .cyan
        case .inStoreConsult: return .blue
        case .leave: return .red.opacity(0.6)
        case .free: return .gray.opacity(0.2)
        case .work: return .green.opacity(0.7)
        }
    }
}

// MARK: - 差评记录模型
struct BadReview: Codable {
    let rateScore: String
    let rateTime: String
    let content: String?
}

// MARK: - 服务记录模型（用于检测重复顾客）
struct ServiceRecord: Codable, Identifiable {
    let id = UUID()
    let customerId: String
    let startTime: String
    let serviceDate: String

    var weekday: String {
        if let date = DateFormatter.ymdHms.date(from: startTime) {
            return DateFormatter.weekdayShort.string(from: date)
        }
        return ""
    }

    var dayOfMonth: String {
        if let date = DateFormatter.ymdHms.date(from: startTime) {
            return DateFormatter.dayOnly.string(from: date)
        }
        return ""
    }

    var formattedDateTime: String {
        if let date = DateFormatter.ymdHms.date(from: startTime) {
            return DateFormatter.hm.string(from: date)
        }
        return formattedTime
    }

    var formattedTime: String {
        if let date = DateFormatter.ymdHms.date(from: startTime) {
            return DateFormatter.hm.string(from: date)
        }
        return startTime
    }
}

// MARK: - 每周重复顾客数据模型
struct WeeklyDuplicateData: Codable {
    let weekStart: String
    let duplicateCustomers: [DuplicateCustomer]
    let badReviews: [BadReview]
    let customerCount: Int
    let lastUpdated: Date
}

struct DuplicateCustomer: Identifiable, Codable {
    let id: String
    let customerId: String
    let services: [ServiceRecord]

    init(customerId: String, services: [ServiceRecord]) {
        self.id = customerId
        self.customerId = customerId
        self.services = services
    }
}

// MARK: - 提醒事项模型
struct ReminderItem: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var isCompleted: Bool
    var createdAt: String
    var completedAt: String?
    var weekStartDate: String

    init(id: String = UUID().uuidString,
         title: String,
         isCompleted: Bool = false,
         createdAt: String = DateFormatter.ymdHms.string(from: Date()),
         completedAt: String? = nil,
         weekStartDate: String = Self.currentWeekStartString()) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.weekStartDate = weekStartDate
    }

    static func currentWeekStartString() -> String {
        let calendar = Calendar.current
        let today = Date()
        var components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
        components.weekday = 2  // 周一
        guard let monday = calendar.date(from: components) else {
            return DateFormatter.ymd.string(from: today)
        }
        return DateFormatter.ymd.string(from: monday)
    }
}
