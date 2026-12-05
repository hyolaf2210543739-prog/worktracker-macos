import SwiftUI

/// 工具栏按钮的统一定义：一处声明，同时驱动「工具栏渲染」与「设置里的勾选收纳」。
/// 避免两处硬编码不一致。
enum ToolbarButtonID: String, CaseIterable, Identifiable {
    case reminder
    case rangeSummary
    case deviceInformation
    case coursePresentation
    case syncSettings
    case ipaSigning
    case appleCoverage
    case barcodeGenerator

    var id: String { rawValue }

    /// 标题（设置勾选列表 + 更多菜单里用）
    var title: String {
        switch self {
        case .reminder:           return "提醒"
        case .rangeSummary:       return "区间汇总"
        case .deviceInformation:  return "设备信息"
        case .coursePresentation: return "课件演示"
        case .syncSettings:       return "同步设置"
        case .ipaSigning:         return "IPA 签名"
        case .appleCoverage:      return "Apple 保修查询"
        case .barcodeGenerator:   return "条码生成"
        }
    }

    /// SF Symbol 图标名
    var icon: String {
        switch self {
        case .reminder:           return "checklist"
        case .rangeSummary:       return "chart.bar.doc.horizontal"
        case .deviceInformation:  return "iphone.gen3"
        case .coursePresentation: return "rectangle.on.rectangle"
        case .syncSettings:       return "arrow.triangle.2.circlepath"
        case .ipaSigning:         return "signature"
        case .appleCoverage:      return "checkmark.seal"
        case .barcodeGenerator:   return "qrcode"
        }
    }

    /// 图标颜色
    var color: Color {
        switch self {
        case .reminder:           return .orange
        case .rangeSummary:       return .purple
        case .deviceInformation:  return .cyan
        case .coursePresentation: return .orange
        case .syncSettings:       return .blue
        case .ipaSigning:         return .indigo
        case .appleCoverage:      return .teal
        case .barcodeGenerator:   return .mint
        }
    }

    /// 高频入口常驻，其余功能收纳进「更多」。
    var defaultCollapsed: Bool {
        switch self {
        case .deviceInformation, .coursePresentation:
            return false
        default:
            return true
        }
    }
}

/// 工具栏收纳配置的解析与持久化（key 与旧版本保持一致，避免用户自定义被重置）。
enum ToolbarConfig {
    static let storageKey = "toolbar.collapsedIDs"

    static func defaultCollapsedIDs() -> Set<String> {
        Set(ToolbarButtonID.allCases.filter(\.defaultCollapsed).map(\.rawValue))
    }

    /// `__none__` 是「全部常驻」的哨兵值；空串表示用户从未设置过，回落到默认布局。
    static func collapsedIDs(from raw: String) -> Set<String> {
        if raw.isEmpty { return defaultCollapsedIDs() }
        if raw == "__none__" { return [] }
        return Set(raw.split(separator: ",").map(String.init))
    }

    static func isCollapsed(_ id: ToolbarButtonID, collapsedIDs: Set<String>) -> Bool {
        collapsedIDs.contains(id.rawValue)
    }

    static func serialize(_ ids: Set<String>) -> String {
        ids.sorted().joined(separator: ",")
    }
}
