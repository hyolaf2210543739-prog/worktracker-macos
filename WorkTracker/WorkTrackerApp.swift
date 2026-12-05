import SwiftUI
import AppKit

final class WorkTrackerAppDelegate: NSObject, NSApplicationDelegate {
    static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("worktracker.main-window")

    /// 点击 Dock 图标时恢复被红色关闭按钮隐藏的主窗口。
    /// 应用仍可在无可见窗口时维持后台刷新。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        restoreMainWindow(in: sender)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard let application = notification.object as? NSApplication,
              !application.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        restoreMainWindow(in: application)
    }

    private func restoreMainWindow(in application: NSApplication) {
        DispatchQueue.main.async {
            guard let mainWindow = application.windows.first(where: {
                $0.identifier == Self.mainWindowIdentifier
            }) else { return }

            application.activate(ignoringOtherApps: true)
            if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
            mainWindow.makeKeyAndOrderFront(nil)
        }
    }
}

@main
struct WorkTrackerApp: App {
    @NSApplicationDelegateAdaptor(WorkTrackerAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("日程管理系统") {
            ContentView()
                .frame(minWidth: 1200, minHeight: 600)
                .background(MainWindowConfigurator())
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    if #available(macOS 14.0, *) {
                        NSApp.activate()
                    } else {
                        NSApp.activate(ignoringOtherApps: false)
                    }
                    if let window = NSApp.windows.first {
                        window.titlebarAppearsTransparent = true
                        // 去掉 titlebar 与 content 之间的 hairline 分隔线
                        window.titlebarSeparatorStyle = .none
                        // 窗口底色与画布一致：拖拽/弹性滚动露底时不露黑
                        window.backgroundColor = NSColor(calibratedRed: 0.949, green: 0.949, blue: 0.968, alpha: 1)
                    }
                }
        }
        .defaultSize(width: 1400, height: 800)

        Window("课件演示", id: "coursePresentation") {
            CoursePresentationView()
        }
        .defaultSize(width: 1280, height: 800)
    }
}

/// 为 SwiftUI WindowGroup 的主窗口提供稳定标识，并阻止红色关闭按钮释放窗口实例。
/// 这样后台刷新可以继续，而 Dock 重开不需要重新创建整棵业务视图。
private struct MainWindowConfigurator: NSViewRepresentable {
    final class Coordinator: NSObject {
        weak var window: NSWindow?

        /// 红色关闭按钮只隐藏主窗口，不销毁 SwiftUI WindowGroup scene。
        @objc func hideMainWindow(_ sender: Any?) {
            window?.orderOut(sender)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        configureWindow(for: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configureWindow(for: nsView, coordinator: context.coordinator)
    }

    private func configureWindow(for view: NSView, coordinator: Coordinator) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.identifier = WorkTrackerAppDelegate.mainWindowIdentifier
            window.isReleasedWhenClosed = false
            coordinator.window = window

            if let closeButton = window.standardWindowButton(.closeButton) {
                closeButton.target = coordinator
                closeButton.action = #selector(Coordinator.hideMainWindow(_:))
            }
        }
    }
}
