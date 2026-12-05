import SwiftUI
import AppKit

/// WorkTracker 的视觉令牌。界面优先使用系统语义色，并在 macOS 26+
/// 自动采用 Liquid Glass；较低版本保留材质与描边作为兼容回退。
enum AppTheme {
    static let accent = Color(red: 0.08, green: 0.42, blue: 0.96)
    static let positive = Color(red: 0.16, green: 0.68, blue: 0.38)
    static let warning = Color(red: 0.96, green: 0.55, blue: 0.12)
    static let destructive = Color(red: 0.91, green: 0.24, blue: 0.27)

    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.065, alpha: 1)
            : NSColor(calibratedRed: 0.956, green: 0.965, blue: 0.980, alpha: 1)
    })

    static let sidebar = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.09, alpha: 0.94)
            : NSColor(calibratedWhite: 0.985, alpha: 0.90)
    })

    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.13, alpha: 0.96)
            : NSColor(calibratedWhite: 1, alpha: 0.94)
    })

    static let cardInset = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.18, alpha: 0.92)
            : NSColor(calibratedRed: 0.935, green: 0.946, blue: 0.965, alpha: 0.92)
    })

    static let content = canvas
    static let separator = Color.primary.opacity(0.075)
    static let cardRadius: CGFloat = 16
    static let insetRadius: CGFloat = 11
    static let cardShadow = Color.black.opacity(0.055)
}

private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

private struct GlassPanel: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

private struct SurfaceCard: ViewModifier {
    let padding: CGFloat
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(AppTheme.separator, lineWidth: 1)
            }
            .shadow(color: AppTheme.cardShadow, radius: 12, x: 0, y: 4)
    }
}

extension View {
    func glassCard(padding: CGFloat = 16) -> some View {
        modifier(SurfaceCard(padding: padding, radius: AppTheme.cardRadius))
    }

    func glassBar() -> some View {
        modifier(GlassCapsule())
    }

    func glassPanel(radius: CGFloat = AppTheme.cardRadius) -> some View {
        modifier(GlassPanel(radius: radius))
    }

    func surfaceCard(padding: CGFloat = 16, radius: CGFloat = AppTheme.cardRadius) -> some View {
        modifier(SurfaceCard(padding: padding, radius: radius))
    }
}

struct AppIconBadge: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.31, style: .continuous))
    }
}

struct AppSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var systemName: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let systemName {
                Image(systemName: systemName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// 功能面板与独立窗口共用的标题栏。
struct AppPanelHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let systemName: String
    var color: Color = AppTheme.accent
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            AppIconBadge(systemName: systemName, color: color, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(AppTheme.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.separator).frame(height: 1)
        }
    }
}

extension AppPanelHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, systemName: String, color: Color = AppTheme.accent) {
        self.init(title: title, subtitle: subtitle, systemName: systemName, color: color) { EmptyView() }
    }
}

/// 统一的状态提示条，用于成功、警告、错误和普通说明。
struct AppStatusBanner: View {
    let title: String
    var message: String? = nil
    let systemName: String
    var color: Color = AppTheme.accent

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: AppTheme.insetRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.insetRadius, style: .continuous)
                .stroke(color.opacity(0.15), lineWidth: 1)
        }
    }
}

struct AppEmptyStateView: View {
    let title: String
    let message: String
    let systemName: String
    var color: Color = AppTheme.accent

    var body: some View {
        VStack(spacing: 12) {
            AppIconBadge(systemName: systemName, color: color, size: 52)
            Text(title).font(.headline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(34)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
