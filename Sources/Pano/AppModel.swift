import AppKit
import LinkPresentation
import PanoCore
import SwiftUI
import Vision

@Observable
final class AppModel {
    @ObservationIgnored let store: Store
    @ObservationIgnored let monitor: ClipboardMonitor
    @ObservationIgnored let stack: StackController
    @ObservationIgnored let sync: SyncController
    @ObservationIgnored private var knownChanges = 0
    @ObservationIgnored lazy var paster = Paster(model: self)
    @ObservationIgnored lazy var bar = BarController(model: self)
    @ObservationIgnored lazy var preview = PreviewController(model: self)

    private(set) var items: [ClipItem] = []
    private(set) var boards: [Board] = []
    private(set) var apps: [(id: String, name: String)] = []
    var boardID: String? { didSet { if boardID != oldValue { limit = Self.page; reload(select: .first) } } }
    var filter = Filter() { didSet { if filter != oldValue { limit = Self.page; reload(select: .first) } } }
    /// Seçim sırasını korur; çoklu yapıştırma bu sırayla yapılır.
    var selection: [String] = []
    var cursor: String?
    @ObservationIgnored private var anchor: String?
    var commandHeld = false
    var searchFocused = false
    var renamingItem: String?
    var renamingBoard: String?
    var paused = false
    /// Her değiştiğinde imleçteki kart görünür alana kaydırılır.
    var scrollTick = 0
    @ObservationIgnored var draggingID: String?
    @ObservationIgnored private var undoStack: [[ItemSnapshot]] = []
    @ObservationIgnored private var limit = AppModel.page
    @ObservationIgnored private let thumbs = NSCache<NSString, NSImage>()
    private static let page = 120

    init(store: Store, path: String, pasteboard: NSPasteboard) {
        self.store = store
        monitor = ClipboardMonitor(pasteboard: pasteboard)
        stack = StackController()
        sync = SyncController(path: path)
        stack.model = self
        sync.model = self
        monitor.onCapture = { [weak self] in self?.captured($0, $1, $2) }
        reload(select: .first)
    }

    @discardableResult
    func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch {
            NSLog("Pano: \(error)")
            Toast.show("İşlem tamamlanamadı", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    // MARK: Liste

    enum Select { case first, keep }

    func reload(select: Select = .keep) {
        if store.changeCount != knownChanges {
            knownChanges = store.changeCount
            sync.service.syncSoon()
        }
        attempt {
            boards = try store.boards()
            if let b = boardID, !boards.contains(where: { $0.id == b }) { boardID = nil; return }
            apps = try store.applications()
            items = try store.items(board: boardID, filter: filter, limit: limit)
        }
        let ids = Set(items.map(\.id))
        selection.removeAll { !ids.contains($0) }
        if select == .first || selection.isEmpty { moveTo(items.first?.id) }
    }

    func loadMoreIfNeeded(_ item: ClipItem) {
        guard item.id == items.last?.id, items.count == limit else { return }
        limit += Self.page
        reload()
    }

    var selectedItems: [ClipItem] { selection.compactMap { id in items.first { $0.id == id } } }
    var cursorItem: ClipItem? { items.first { $0.id == cursor } }

    func moveTo(_ id: String?) {
        cursor = id
        anchor = id
        selection = id.map { [$0] } ?? []
        scrollTick += 1
        preview.follow(cursorItem)
    }

    func step(_ delta: Int, extend: Bool = false) {
        guard !items.isEmpty else { return }
        let now = items.firstIndex { $0.id == cursor } ?? 0
        let next = min(max(now + delta, 0), items.count - 1)
        if extend { self.extend(to: items[next].id) } else { moveTo(items[next].id) }
    }

    func extend(to id: String) {
        guard let a = items.firstIndex(where: { $0.id == anchor }), let b = items.firstIndex(where: { $0.id == id }) else { return moveTo(id) }
        let range = items[min(a, b)...max(a, b)].map(\.id)
        selection = a <= b ? range : range.reversed()
        cursor = id
        scrollTick += 1
    }

    func click(_ item: ClipItem) {
        let f = NSEvent.modifierFlags
        bar.focusList()
        if f.contains(.shift) { return extend(to: item.id) }
        if f.contains(.command) {
            if selection.contains(item.id), selection.count > 1 { selection.removeAll { $0 == item.id } } else if !selection.contains(item.id) { selection.append(item.id) }
            cursor = selection.last
            anchor = cursor
            return
        }
        moveTo(item.id)
    }

    func selectAll() { selection = items.map(\.id) }

    /// Sağ tıklanan öğe seçimin parçasıysa tüm seçim, değilse yalnızca o öğe.
    func targets(_ item: ClipItem) -> [ClipItem] { selection.contains(item.id) ? selectedItems : [item] }

    func cycleBoard(_ delta: Int) {
        let all: [String?] = [nil] + boards.map(\.id)
        let i = all.firstIndex(of: boardID) ?? 0
        boardID = all[(i + delta + all.count) % all.count]
    }

    // MARK: Filtre önerileri

    enum Suggestion: Hashable { case kind(ItemKind), app(String, String), date(DateRange)
        var label: String {
            switch self {
            case .kind(let k): k.label
            case .app(_, let n): n
            case .date(let d): d.label
            }
        }
    }

    var suggestions: [Suggestion] {
        guard let last = filter.query.split(separator: " ").last, last.count >= 2 else { return [] }
        let q = String(last).searchFolded
        var out: [Suggestion] = []
        if filter.kind == nil { out += ItemKind.allCases.filter { $0.label.searchFolded.hasPrefix(q) }.map { .kind($0) } }
        if filter.date == nil { out += DateRange.allCases.filter { $0.label.searchFolded.hasPrefix(q) }.map { .date($0) } }
        if filter.appID == nil { out += apps.filter { $0.name.searchFolded.hasPrefix(q) }.map { .app($0.id, $0.name) } }
        return Array(out.prefix(3))
    }

    func apply(_ s: Suggestion) {
        var f = filter
        f.query = f.query.split(separator: " ").dropLast().joined(separator: " ")
        switch s {
        case .kind(let k): f.kind = k
        case .app(let id, _): f.appID = id
        case .date(let d): f.date = d
        }
        filter = f
        bar.setSearchText(f.query)
    }

    func clearFilter() {
        filter = Filter()
        bar.setSearchText("")
    }

    // MARK: Yeni kopyalar

    private func captured(_ item: ClipItem, _ reps: [Representation], _ thumb: Data?) {
        guard let saved = attempt({ try store.add(item, reps, thumbnail: thumb) }) else { return }
        thumbs.removeObject(forKey: saved.id as NSString)
        reload(select: bar.isVisible ? .keep : .first)
        if stack.isActive { stack.add([saved]) }
        if saved.kind == .image, saved.ocr == nil, Prefs.shared.recognizeText, let data = thumbSource(reps) {
            recognizeText(data) { [weak self] text in
                guard let self, !text.isEmpty else { return }
                attempt { try self.store.update(saved.id) { $0.ocr = text } }
                reload()
            }
        }
        if saved.kind == .link, saved.linkTitle == nil, Prefs.shared.linkPreviews { fetchLink(saved) }
    }

    private func thumbSource(_ reps: [Representation]) -> Data? { reps.first { NSImage.imageTypes.contains($0.type) }?.data }

    func recognizeText(_ data: Data, _ done: @escaping (String) -> Void) {
        Task {
            let text = await Task.detached(priority: .utility) { () -> String in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                let supported = (try? request.supportedRecognitionLanguages()) ?? []
                request.recognitionLanguages = ["tr-TR", "en-US"].filter(supported.contains)
                try? VNImageRequestHandler(data: data).perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
            done(text)
        }
    }

    private func fetchLink(_ item: ClipItem) {
        guard let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        let provider = LPMetadataProvider()
        provider.timeout = 10
        provider.startFetchingMetadata(for: url) { @Sendable [weak self] meta, _ in
            guard let meta else { return }
            let title = meta.title
            DispatchQueue.main.async {
                guard let self else { return }
                if let title { self.attempt { try self.store.update(item.id) { $0.linkTitle = title } }; self.reload() }
            }
            _ = meta.imageProvider?.loadDataRepresentation(forTypeIdentifier: "public.image") { @Sendable data, _ in
                guard let data, let thumb = Classifier.thumbnail(data) else { return }
                DispatchQueue.main.async {
                    guard let self, (try? self.store.item(item.id)) != nil else { return }
                    self.attempt {
                        try self.store.setThumbnail(item.id, thumb)
                        // Görsel de eşitlensin diye damgayı yenile
                        try self.store.update(item.id) { _ in }
                    }
                    self.thumbs.removeObject(forKey: item.id as NSString)
                    self.reload()
                }
            }
        }
    }

    func thumbnail(_ item: ClipItem) -> NSImage? {
        if let i = thumbs.object(forKey: item.id as NSString) { return i }
        guard let data = try? store.thumbnail(item.id), let image = NSImage(data: data) else { return nil }
        thumbs.setObject(image, forKey: item.id as NSString)
        return image
    }

    /// Başka bir cihazdan ya da süreçten değişiklik geldiğinde.
    func refreshFromOutside() {
        thumbs.removeAllObjects()
        reload()
    }

    func forgetThumbnail(_ id: String) { thumbs.removeObject(forKey: id as NSString) }

    // MARK: Eylemler

    func delete(_ targets: [ClipItem]) {
        guard !targets.isEmpty else { return }
        let next = items.firstIndex { $0.id == targets.first?.id } ?? 0
        guard let snaps = attempt({ try store.delete(targets.map(\.id)) }) else { return }
        undoStack.append(snaps)
        if undoStack.count > 20 { undoStack.removeFirst() }
        reload()
        if !items.isEmpty { moveTo(items[min(next, items.count - 1)].id) }
    }

    func undo() {
        guard let snaps = undoStack.popLast() else { return NSSound.beep() }
        attempt { try store.restore(snaps) }
        reload()
        moveTo(snaps.first?.item.id)
    }

    func forgetUndo() { undoStack = [] }

    func rename(_ id: String, _ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingItem = nil
        attempt { try store.update(id) { $0.title = t.isEmpty ? nil : t } }
        reload()
        bar.focusList()
    }

    func pin(_ targets: [ClipItem], to board: String) {
        // Yeni sabitlenen en öne geçtiği için sırayı korumak üzere tersten ekle
        let added = attempt { try targets.reversed().filter { try store.pin($0.id, to: board) }.count } ?? 0
        let name = boards.first { $0.id == board }?.name ?? ""
        Toast.show(added > 0 ? "“\(name)” panosuna eklendi" : "Zaten “\(name)” panosunda", symbol: "pin.fill")
        reload()
    }

    func newBoard(pinning targets: [ClipItem] = []) {
        guard let b = attempt({ try store.addBoard(name: "Yeni pano", color: (boards.last?.color ?? 4) + 1) }) else { return }
        reload()
        if !targets.isEmpty { pin(targets, to: b.id) }
        boardID = b.id
        renamingBoard = b.id
    }

    func saveBoard(_ b: Board) {
        var b = b
        b.name = b.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.name.isEmpty { b.name = "Adsız" }
        renamingBoard = nil
        attempt { try store.updateBoard(b) }
        reload()
        bar.focusList()
    }

    func deleteBoard(_ b: Board) {
        let count = attempt { try store.items(board: b.id, limit: .max).count } ?? 0
        if count > 0 || b.isShared {
            let alert = NSAlert()
            alert.messageText = b.isShared ? "“\(b.name)” panosundan ayrılınsın mı?" : "“\(b.name)” silinsin mi?"
            alert.informativeText = b.isShared ? "Pano bu Mac’ten kaldırılır. Diğer kişilerdeki içerik durur, istersen yeniden katılabilirsin."
                : "İçindeki \(count) öğe de silinir. Bu işlem geri alınamaz."
            alert.addButton(withTitle: b.isShared ? "Ayrıl" : "Panoyu Sil").hasDestructiveAction = true
            alert.addButton(withTitle: "Vazgeç")
            bar.suspendAutoHide = true
            alert.window.level = .popUpMenu
            let answer = alert.runModal()
            bar.suspendAutoHide = false
            guard answer == .alertFirstButtonReturn else { return }
        }
        attempt { try store.deleteBoard(b.id) }
        reload()
    }

    func moveBoard(_ id: String, before target: String) {
        guard id != target, let moving = boards.first(where: { $0.id == id }) else { return }
        var list = boards.filter { $0.id != id }
        guard let i = list.firstIndex(where: { $0.id == target }) else { return }
        list.insert(moving, at: i)
        attempt {
            for (n, var b) in list.enumerated() { b.position = Double(n); try store.updateBoard(b) }
        }
        reload()
    }

    func open(_ item: ClipItem) {
        switch item.kind {
        case .link:
            if let u = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(u) }
        case .file:
            item.filePaths.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
        default: return preview.show(item)
        }
        bar.hide()
    }

    func ignoreApp(_ id: String) {
        if !Prefs.shared.ignoredApps.contains(id) { Prefs.shared.ignoredApps.append(id) }
        Toast.show("\(AppIcons.name(id)) artık kaydedilmeyecek", symbol: "hand.raised.fill")
    }

    func pause(_ duration: TimeInterval?) {
        let until = duration.map { Date().addingTimeInterval($0) } ?? .distantFuture
        monitor.pausedUntil = until
        paused = true
        if let duration {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(duration + 0.1))
                if let self, monitor.pausedUntil == until { resume() }
            }
        }
        Toast.show("Kayıt duraklatıldı", symbol: "pause.fill")
        NotificationCenter.default.post(name: .panoStateChanged, object: nil)
    }

    func resume() {
        monitor.pausedUntil = nil
        paused = false
        Toast.show("Kayıt sürüyor", symbol: "play.fill")
        NotificationCenter.default.post(name: .panoStateChanged, object: nil)
    }

    func prune() {
        let days = Prefs.shared.retention.rawValue
        guard days > 0 else { return }
        attempt { try store.prune(olderThan: Date().addingTimeInterval(-Double(days) * 86400)) }
        reload()
    }
}

extension Notification.Name { 
    static let panoStateChanged = Notification.Name("panoStateChanged")
    static let panoDatabaseChanged = Notification.Name("app.pano.mac.databaseChanged")
}
