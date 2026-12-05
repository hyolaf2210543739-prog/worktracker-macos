import Foundation

/// 原 PDF 的零基页码。开始播放时冻结选页，任何原生 PDF 翻页也只能访问这份列表。
struct CoursePresentationPlan: Equatable {
    let pageCount: Int
    private(set) var selectedPages: Set<Int> = []
    private(set) var playingPages: [Int] = []
    private(set) var position = 0

    init(pageCount: Int) {
        self.pageCount = max(0, pageCount)
    }

    var orderedSelection: [Int] { selectedPages.sorted() }
    var currentPage: Int? { playingPages.indices.contains(position) ? playingPages[position] : nil }
    var hasPrevious: Bool { !playingPages.isEmpty && position > 0 }
    var hasNext: Bool { position + 1 < playingPages.count }

    mutating func toggle(_ page: Int) {
        guard (0..<pageCount).contains(page) else { return }
        if !selectedPages.insert(page).inserted { selectedPages.remove(page) }
    }

    mutating func selectAll() { selectedPages = Set(0..<pageCount) }
    mutating func clearSelection() { selectedPages.removeAll() }
    mutating func invertSelection() { selectedPages = Set(0..<pageCount).subtracting(selectedPages) }

    @discardableResult
    mutating func begin() -> Bool {
        playingPages = orderedSelection
        position = 0
        return !playingPages.isEmpty
    }

    mutating func move(to position: Int) {
        guard playingPages.indices.contains(position) else { return }
        self.position = position
    }

    mutating func next() { if hasNext { position += 1 } }
    mutating func previous() { if hasPrevious { position -= 1 } }
    mutating func end() { playingPages = []; position = 0 }
}
