import SwiftUI
import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

/// 选页、课件和手机同处一个可全屏的独立窗口，便于连接投影仪或外接屏幕。
struct CoursePresentationView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var deck: CoursePresentationDeck
    @StateObject private var phone = IPhonePresentationMirror()
    @StateObject private var windowReference = CoursePresentationWindowReference()
    @State private var showsPhone = true
    @State private var showsPagePicker = true
    @State private var fitID = UUID()

    init(deck: CoursePresentationDeck? = nil) {
        _deck = StateObject(wrappedValue: deck ?? CoursePresentationDeck())
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HSplitView {
                if !deck.isPresenting && showsPagePicker && deck.document != nil {
                    pagePicker.frame(minWidth: 190, idealWidth: 220, maxWidth: 285)
                }
                stage.frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                if showsPhone {
                    phonePanel.frame(minWidth: 240, idealWidth: 300, maxWidth: 460)
                }
            }
            footer
        }
        .frame(minWidth: 1000, minHeight: 640)
        .background(AppTheme.canvas)
        .tint(AppTheme.accent)
        .background(CoursePresentationWindowReader(reference: windowReference))
        .onAppear { phone.startDiscovery() }
        .onDisappear { deck.stop(); phone.stop() }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil, perform: receiveDrop)
        .sheet(isPresented: $deck.needsPassword) { passwordSheet }
        .alert("无法打开课件", isPresented: Binding(
            get: { deck.errorMessage != nil && !deck.needsPassword },
            set: { if !$0 { deck.errorMessage = nil } }
        )) {
            Button("好") { deck.errorMessage = nil }
        } message: { Text(deck.errorMessage ?? "") }
    }

    private var header: some View {
        AppPanelHeader(title: "课件演示", subtitle: "只讲顾客感兴趣的页面，边讲边演示 iPhone",
                       systemName: "rectangle.on.rectangle", color: .orange) {
            Button(action: deck.choosePDF) {
                Label(deck.document == nil ? "导入 PDF" : "更换课件", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.bordered)
            .disabled(deck.isLoading || deck.isPresenting)
            Menu {
                if !deck.isPresenting {
                    Toggle("显示选页栏", isOn: $showsPagePicker)
                }
                Toggle("显示 iPhone", isOn: $showsPhone)
                Button("适合窗口") { fitID = UUID() }
                Button("全屏 / 退出全屏") { windowReference.window?.toggleFullScreen(nil) }
            } label: { Label("布局", systemImage: "rectangle.3.group") }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button {
                deck.stop()
                phone.stop()
                dismiss()
            } label: { Image(systemName: "xmark").frame(width: 18, height: 18) }
            .buttonStyle(.bordered)
            .help("关闭课件演示")
        }
    }

    private var pagePicker: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("选讲页面").font(.headline)
                    Spacer()
                    Text("\(deck.selectedCount) / \(deck.pageCount)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Button("全选", action: deck.selectAll)
                    Button("清空", action: deck.clearSelection)
                    Button("反选", action: deck.invertSelection)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accent)
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(0..<deck.pageCount, id: \.self) { index in
                        CoursePageSelectionRow(deck: deck, index: index)
                    }
                }
                .padding(12)
            }
            .id(deck.document.map(ObjectIdentifier.init))
        }
        .background(AppTheme.sidebar)
    }

    private var stage: some View {
        VStack(spacing: 0) {
            if let document = deck.document {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext").foregroundStyle(.secondary)
                    Text(deck.fileName).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer()
                    Text(deck.isPresenting ? "原第 \((deck.plan.currentPage ?? 0) + 1) 页" : "预览第 \(deck.previewPage + 1) 页")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                Divider()
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    CoursePDFPageView(
                        document: deck.playbackDocument ?? document,
                        index: deck.isPresenting ? deck.plan.position : deck.previewPage,
                        fitID: fitID
                    ) { index in
                        if deck.isPresenting {
                            if index != deck.plan.position { deck.move(to: index) }
                        } else if index != deck.previewPage {
                            deck.previewPage = index
                        }
                    }
                    .padding(12)
                    if deck.isLoading { loadingOverlay }
                }
            } else if deck.isLoading {
                loadingOverlay
            } else {
                VStack(spacing: 20) {
                    AppIconBadge(systemName: "rectangle.stack.badge.plus", color: .orange, size: 72)
                    VStack(spacing: 8) {
                        Text("为这位顾客，选一份课件").font(.title2.weight(.semibold))
                        Text("导入 PDF，勾选要讲的页面。\n演示时只按原顺序显示这些页。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button(action: deck.choosePDF) { Label("选择 PDF", systemImage: "folder") }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    Text("也可以将 PDF 拖到这个窗口")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var loadingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在读取课件…").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.canvas.opacity(0.94))
    }

    private var phonePanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 9) {
                AppIconBadge(systemName: "iphone.gen3", color: .cyan, size: 32)
                Text("iPhone 演示").font(.headline)
                Spacer()
                Button(action: phone.refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(phone.isRefreshing)
                    .help("刷新连接的 iPhone")
            }
            if !phone.devices.isEmpty {
                Picker("设备", selection: $phone.selectedDeviceID) {
                    ForEach(phone.devices) { item in Text(item.name).tag(Optional(item.id)) }
                }
                .labelsHidden().disabled(phone.isConnected)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(.black)
                CoursePhonePreview(session: phone.session)
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                if phone.state != .live {
                    VStack(spacing: 14) {
                        if phone.state == .preparing {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: phone.state == .failed ? "exclamationmark.circle" : "cable.connector")
                                .font(.system(size: 34, weight: .light))
                        }
                        Text(phone.state == .preparing ? "连接中" : "连接 iPhone")
                            .font(.headline)
                        Text(phone.message)
                            .font(.caption).foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.white)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { RoundedRectangle(cornerRadius: 22).stroke(.primary.opacity(0.10), lineWidth: 1) }
            if phone.state == .live {
                Label(phone.message, systemImage: "circle.fill")
                    .font(.caption).foregroundStyle(AppTheme.positive)
            }
            if phone.needsCameraPermission {
                Button("打开系统权限设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
            }
            Button(action: phone.isConnected ? phone.disconnect : phone.connect) {
                Label(phone.isConnected ? "停止投屏" : "连接画面",
                      systemImage: phone.isConnected ? "stop.circle" : "play.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large)
            .disabled(!phone.isConnected && phone.selectedDeviceID == nil)
            Text("操作在手机上完成 · 画面在这里实时显示")
                .font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .background(AppTheme.sidebar)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            if deck.isPresenting {
                playbackControls
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.square").foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deck.selectedCount > 0 ? "已选 \(deck.selectedCount) 页" : "勾选这次要讲的页面")
                            .font(.subheadline.weight(.semibold))
                        Text("按 PDF 原始页序播放，未选页面会跳过")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        deck.beginPresentation()
                    } label: {
                        Label("开始演示", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(deck.selectedCount == 0 || deck.isLoading)
                    .keyboardShortcut(.return, modifiers: [.command])
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }
        }
        .background(AppTheme.sidebar)
    }

    private var playbackControls: some View {
        HStack(spacing: 16) {
            Button {
                deck.endPresentation()
            } label: { Label("返回选页", systemImage: "square.grid.2x2") }
            .buttonStyle(.bordered)
            .keyboardShortcut(.escape, modifiers: [])
            Spacer(minLength: 4)
            Button(action: deck.previous) { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
                .buttonStyle(.bordered).disabled(!deck.plan.hasPrevious)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("上一张 · 左方向键")
            VStack(spacing: 5) {
                Menu {
                    ForEach(Array(deck.plan.playingPages.enumerated()), id: \.offset) { position, page in
                        Button("\(position + 1). 原第 \(page + 1) 页") { deck.move(to: position) }
                    }
                } label: {
                    Text("\(deck.plan.position + 1) / \(deck.plan.playingPages.count)")
                        .font(.headline.monospacedDigit())
                }
                .menuStyle(.borderlessButton).fixedSize()
                Text(deck.plan.hasNext ? "方向键翻页" : "已到最后一页")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Button(action: deck.next) { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
                .buttonStyle(.bordered).disabled(!deck.plan.hasNext)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("下一张 · 右方向键")
            Spacer(minLength: 4)
            Toggle("自动翻页", isOn: $deck.automaticAdvance).toggleStyle(.switch).controlSize(.small)
            if deck.automaticAdvance {
                Picker("间隔", selection: $deck.advanceInterval) {
                    ForEach([5.0, 10, 15, 30, 60], id: \.self) { seconds in
                        Text("\(Int(seconds)) 秒").tag(seconds)
                    }
                }
                .labelsHidden().frame(width: 82)
                Button(action: deck.toggleAutoPause) {
                    Image(systemName: deck.isAutoPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered).disabled(!deck.plan.hasNext)
                .help(deck.isAutoPaused ? "继续自动翻页" : "暂停自动翻页")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var passwordSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(title: "这份课件需要密码", subtitle: "输入 PDF 的打开密码", systemName: "lock.doc")
            SecureField("PDF 密码", text: $deck.password)
                .textFieldStyle(.roundedBorder)
                .onSubmit(deck.unlockPDF)
            if let error = deck.errorMessage {
                Text(error).font(.caption).foregroundStyle(AppTheme.destructive)
            }
            HStack {
                Spacer()
                Button("取消", action: deck.cancelUnlock)
                Button("打开", action: deck.unlockPDF).buttonStyle(.borderedProminent)
                    .disabled(deck.password.isEmpty)
            }
        }
        .padding(26).frame(width: 380)
    }

    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !deck.isPresenting, let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else { url = item as? URL }
            guard let url, url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return }
            Task { @MainActor in deck.load(url) }
        }
        return true
    }
}

private struct CoursePageSelectionRow: View {
    @ObservedObject var deck: CoursePresentationDeck
    let index: Int
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 7) {
            Button { deck.previewPage = index } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.white)
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit().padding(5)
                    } else { ProgressView().controlSize(.small) }
                }
                .frame(height: 120)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(deck.previewPage == index ? AppTheme.accent : AppTheme.separator,
                                lineWidth: deck.previewPage == index ? 2 : 1)
                }
            }
            .buttonStyle(.plain)
            .help("预览第 \(index + 1) 页")
            Toggle("第 \(index + 1) 页", isOn: Binding(
                get: { deck.plan.selectedPages.contains(index) },
                set: { _ in deck.togglePage(index) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption.weight(.medium))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9)
        .background(deck.plan.selectedPages.contains(index) ? AppTheme.accent.opacity(0.07) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 12))
        .task {
            await Task.yield()
            thumbnail = deck.thumbnail(at: index)
        }
    }
}

private struct CoursePDFPageView: NSViewRepresentable {
    let document: PDFDocument
    let index: Int
    let fitID: UUID
    let onPageChange: (Int) -> Void

    final class Coordinator {
        var onPageChange: (Int) -> Void
        var observer: NSObjectProtocol?
        var fitID: UUID?
        var isUpdating = false
        init(_ callback: @escaping (Int) -> Void) { onPageChange = callback }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(onPageChange) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displayBox = .cropBox
        view.displayDirection = .horizontal
        view.autoScales = true
        view.backgroundColor = .clear
        view.minScaleFactor = 0.1
        view.maxScaleFactor = 8
        let coordinator = context.coordinator
        coordinator.observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged,
                                                                        object: view, queue: .main) {
            [weak view, weak coordinator] _ in
            guard let view, let coordinator, !coordinator.isUpdating,
                  let document = view.document, let page = view.currentPage else { return }
            let index = document.index(for: page)
            guard index != NSNotFound else { return }
            DispatchQueue.main.async { [weak view] in
                guard view?.document === document else { return }
                coordinator.onPageChange(index)
            }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPageChange = onPageChange
        coordinator.isUpdating = true
        defer { coordinator.isUpdating = false }
        if view.document !== document { view.document = document }
        if let page = document.page(at: index), view.currentPage !== page {
            view.go(to: page)
            view.autoScales = true
        }
        if coordinator.fitID != fitID {
            coordinator.fitID = fitID
            view.autoScales = true
        }
    }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
        coordinator.observer = nil
        view.document = nil
    }
}

private struct CoursePhonePreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> CoursePhonePreviewView { CoursePhonePreviewView() }
    func updateNSView(_ view: CoursePhonePreviewView, context: Context) {
        if view.preview.session !== session { view.preview.session = session }
        if let connection = view.preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
    static func dismantleNSView(_ view: CoursePhonePreviewView, coordinator: ()) { view.preview.session = nil }
}

private final class CoursePhonePreviewView: NSView {
    let preview = AVCaptureVideoPreviewLayer()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        preview.videoGravity = .resizeAspect
        layer?.addSublayer(preview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
    }
}

private final class CoursePresentationWindowReference: ObservableObject { weak var window: NSWindow? }

private struct CoursePresentationWindowReader: NSViewRepresentable {
    let reference: CoursePresentationWindowReference
    func makeNSView(context: Context) -> Reader {
        let reader = Reader()
        reader.reference = reference
        return reader
    }
    func updateNSView(_ view: Reader, context: Context) { view.reference = reference }
    final class Reader: NSView {
        weak var reference: CoursePresentationWindowReference?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reference?.window = window
        }
    }
}
