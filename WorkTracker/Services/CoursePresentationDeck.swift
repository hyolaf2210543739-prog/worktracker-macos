import AppKit
import PDFKit
import UniformTypeIdentifiers
import Combine

@MainActor
final class CoursePresentationDeck: ObservableObject {
    @Published private(set) var document: PDFDocument?
    @Published private(set) var playbackDocument: PDFDocument?
    @Published private(set) var fileName = ""
    @Published private(set) var plan = CoursePresentationPlan(pageCount: 0)
    @Published var previewPage = 0
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var needsPassword = false
    @Published var password = ""
    @Published var automaticAdvance = false {
        didSet { updateTimer() }
    }
    @Published var advanceInterval: Double = 15 {
        didSet { updateTimer() }
    }
    @Published private(set) var isAutoPaused = false
    private var pendingDocument: PDFDocument?
    private var pendingName = ""
    private var importTask: Task<Void, Never>?
    private var importID = UUID()
    private var advanceTask: Task<Void, Never>?
    private let thumbnails = NSCache<NSNumber, NSImage>()

    var isPresenting: Bool { playbackDocument != nil }
    var selectedCount: Int { plan.selectedPages.count }
    var pageCount: Int { document?.pageCount ?? 0 }

    func choosePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择课件 PDF，再勾选这次要讲的页面"
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.load(url) }
        }
    }

    func load(_ url: URL) {
        guard !isPresenting else { return }
        importTask?.cancel()
        let id = UUID()
        importID = id
        isLoading = true
        errorMessage = nil
        needsPassword = false
        password = ""
        pendingDocument = nil
        importTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // 读入内存，让演示不依赖临时授权的文件句柄；不写回源文件。
                guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil as PDFDocument? }
                return PDFDocument(data: data)
            }.value
            guard let self, !Task.isCancelled, self.importID == id else { return }
            self.isLoading = false
            guard let loaded else {
                self.errorMessage = "无法读取这个 PDF，请确认文件完整且可访问。"
                return
            }
            if loaded.isLocked {
                self.pendingDocument = loaded
                self.pendingName = url.lastPathComponent
                self.needsPassword = true
            } else {
                self.install(loaded, name: url.lastPathComponent)
            }
        }
    }

    func unlockPDF() {
        guard let pendingDocument else { return }
        guard pendingDocument.unlock(withPassword: password) else {
            errorMessage = "密码不正确，请再试一次。"
            return
        }
        install(pendingDocument, name: pendingName)
        cancelUnlock()
    }

    func cancelUnlock() {
        needsPassword = false
        password = ""
        pendingDocument = nil
        pendingName = ""
        errorMessage = nil
    }

    private func install(_ pdf: PDFDocument, name: String) {
        guard pdf.pageCount > 0 else { errorMessage = "这个 PDF 没有可播放的页面。"; return }
        document = pdf
        fileName = name
        plan = CoursePresentationPlan(pageCount: pdf.pageCount)
        previewPage = 0
        thumbnails.removeAllObjects()
        thumbnails.countLimit = 80
        errorMessage = nil
    }

    func togglePage(_ index: Int) { plan.toggle(index) }
    func selectAll() { plan.selectAll() }
    func clearSelection() { plan.clearSelection() }
    func invertSelection() { plan.invertSelection() }

    func thumbnail(at index: Int) -> NSImage? {
        let key = NSNumber(value: index)
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = document?.page(at: index)?.thumbnail(
            of: NSSize(width: 180, height: 135), for: .cropBox) else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }

    func beginPresentation() {
        guard let document, selectedCount > 0 else { return }
        var nextPlan = plan
        guard nextPlan.begin() else { return }
        let deck = PDFDocument()
        for index in nextPlan.playingPages {
            guard let copy = document.page(at: index)?.copy() as? PDFPage else {
                errorMessage = "第 \(index + 1) 页无法加载，请检查 PDF 或取消该页。"
                return
            }
            // 内部链接可能保留指向原文未选页的 destination。演示副本保留注释外观，移除跳转动作。
            for annotation in copy.annotations where annotation.action != nil || annotation.destination != nil {
                guard let isolated = annotation.copy() as? PDFAnnotation else {
                    copy.removeAnnotation(annotation)
                    continue
                }
                isolated.action = nil
                isolated.destination = nil
                copy.removeAnnotation(annotation)
                copy.addAnnotation(isolated)
            }
            deck.insert(copy, at: deck.pageCount)
        }
        // 只包含选中页的独立文档，避免滚轮、触控板或 PDF 内部导航显示未选页面。
        plan = nextPlan
        playbackDocument = deck
        isAutoPaused = false
        updateTimer()
    }

    func endPresentation() {
        if let page = plan.currentPage { previewPage = page }
        advanceTask?.cancel()
        advanceTask = nil
        playbackDocument = nil
        plan.end()
        isAutoPaused = false
    }

    func move(to index: Int) { plan.move(to: index); updateTimer() }
    func next() { plan.next(); updateTimer() }
    func previous() { plan.previous(); updateTimer() }
    func toggleAutoPause() { isAutoPaused.toggle(); updateTimer() }

    private func updateTimer() {
        advanceTask?.cancel()
        advanceTask = nil
        guard isPresenting, automaticAdvance, !isAutoPaused, plan.hasNext else { return }
        let seconds = max(3, min(120, advanceInterval))
        advanceTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.next()
        }
    }

    func stop() {
        importID = UUID()
        importTask?.cancel()
        importTask = nil
        isLoading = false
        endPresentation()
        cancelUnlock()
    }
}
