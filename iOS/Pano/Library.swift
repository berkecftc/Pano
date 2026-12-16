import PanoCore
import SwiftUI

/// iOS uygulamasının durumu: liste, arama, eylemler ve eşitleme.
@Observable
final class Library {
    struct Notice: Equatable {
        var text: String
        var symbol: String
        var canUndo = false
        var id = UUID()
    }

    static let isDemo = CommandLine.arguments.contains("--demo")

    @ObservationIgnored let store: Store
    @ObservationIgnored private let sync: SyncService
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var undo: [ItemSnapshot] = []
    @ObservationIgnored private let thumbs = NSCache<NSString, UIImage>()
    @ObservationIgnored private var knownChanges = 0
    @ObservationIgnored private var limit = 120

    private(set) var items: [ClipItem] = []
    private(set) var boards: [Board] = []
    private(set) var status = SyncService.Status.off
    var boardID: String? { didSet { if boardID != oldValue { limit = 120; reload() } } }
    var filter = Filter() { didSet { if filter != oldValue { limit = 120; reload() } } }
    var notice: Notice?

    var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: "retentionDays"); prune() } }
    var syncHistory: Bool { didSet { defaults.set(syncHistory, forKey: "syncHistory"); restartSync(reset: true) } }
    private(set) var syncFolder: Data? { didSet { defaults.set(syncFolder, forKey: "syncFolder") } }
    var isSyncing: Bool { syncFolder != nil }

    init() throws {
        let dir = Self.isDemo ? FileManager.default.temporaryDirectory.appending(path: "PanoDemo-\(UUID().uuidString)") : URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appending(path: "pano.sqlite").path
        store = try Store(path: path)
        sync = SyncService(databasePath: path)
        defaults.register(defaults: ["retentionDays": 30, "syncHistory": true])
        retentionDays = defaults.integer(forKey: "retentionDays")
        syncHistory = defaults.bool(forKey: "syncHistory")
        syncFolder = Self.isDemo ? nil : defaults.data(forKey: "syncFolder")
        sync.onStatus = { [weak self] s in DispatchQueue.main.async { if self?.status != s { self?.status = s } } }
        sync.onChange = { [weak self] in
            DispatchQueue.main.async {
                self?.thumbs.removeAllObjects()
                self?.reload()
            }
        }
        if Self.isDemo { Demo.seed(self) }
        prune()
        restartSync(reset: false)
    }

    @discardableResult
    func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch {
            NSLog("Pano: \(error)")
            notice = Notice(text: "İşlem tamamlanamadı", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    func reload() {
        if store.changeCount != knownChanges {
            knownChanges = store.changeCount
            sync.syncSoon()
        }
        attempt {
            boards = try store.boards()
            if let b = boardID, !boards.contains(where: { $0.id == b }) { boardID = nil; return }
            items = try store.items(board: boardID, filter: filter, limit: limit)
        }
    }

    func loadMoreIfNeeded(_ item: ClipItem) {
        guard item.id == items.last?.id, items.count == limit else { return }
        limit += 120
        reload()
    }

    func thumbnail(_ item: ClipItem) -> UIImage? {
        if let i = thumbs.object(forKey: item.id as NSString) { return i }
        guard let data = try? store.thumbnail(item.id), let image = UIImage(data: data) else { return nil }
        thumbs.setObject(image, forKey: item.id as NSString)
        return image
    }

    func fullText(_ item: ClipItem) -> String { item.kind == .image ? item.ocr ?? "" : attempt { try store.fullText(item.id) } ?? item.text }

    func image(_ item: ClipItem) -> UIImage? {
        (attempt { try store.representations(item.id) } ?? []).lazy.compactMap { UIImage(data: $0.data) }.first ?? thumbnail(item)
    }

    // MARK: Eylemler

    func copy(_ item: ClipItem, plain: Bool = false) {
        if plain {
            PasteboardIO.write([], plainText: fullText(item))
        } else {
            guard let reps = attempt({ try store.representations(item.id) }) else { return }
            PasteboardIO.write(reps)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        notice = Notice(text: "Kopyalandı", symbol: "doc.on.doc.fill")
    }

    /// iOS, başka uygulamadan kopyalananı okurken kullanıcıya sorar; reddedilirse liste boş gelir.
    func add(from providers: [NSItemProvider]) {
        Task {
            let reps = await PasteboardIO.representations(from: providers)
            save(reps)
        }
    }

    func add(text: String) { save([Representation(index: 0, type: Classifier.utf8, data: Data(text.utf8))]) }

    private func save(_ reps: [Representation]) {
        guard let c = Classifier.classify(reps) else {
            notice = Notice(text: "Kaydedilecek bir şey yok", symbol: "doc")
            return
        }
        var item = c.item
        item.appName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        attempt {
            let saved = try store.add(item, c.representations, thumbnail: c.image.flatMap { Classifier.thumbnail($0) })
            if let boardID { try store.pin(saved.id, to: boardID) }
        }
        reload()
        notice = Notice(text: "Pano’ya eklendi", symbol: "checkmark")
    }

    func delete(_ item: ClipItem) {
        guard let snaps = attempt({ try store.delete([item.id]) }) else { return }
        undo = snaps
        reload()
        notice = Notice(text: "Silindi", symbol: "trash", canUndo: true)
    }

    func undoDelete() {
        attempt { try store.restore(undo) }
        undo = []
        notice = nil
        reload()
    }

    func rename(_ item: ClipItem, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        attempt { try store.update(item.id) { $0.title = t.isEmpty ? nil : t } }
        reload()
    }

    func edit(_ item: ClipItem, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        attempt {
            try store.update(item.id, representations: [Representation(index: 0, type: Classifier.utf8, data: Data(text.utf8))]) {
                $0.kind = Classifier.textKind(text)
                $0.text = text
                $0.hash = Classifier.hash("text", Data(text.utf8))
                $0.linkTitle = nil
            }
        }
        reload()
    }

    func pin(_ item: ClipItem, to board: Board) {
        let added = attempt { try store.pin(item.id, to: board.id) } ?? false
        notice = Notice(text: added ? "“\(board.name)” panosuna eklendi" : "Zaten “\(board.name)” panosunda", symbol: "pin.fill")
        reload()
    }

    func addBoard(name: String, color: Int) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let b = attempt({ try store.addBoard(name: t, color: color) }) else { return }
        reload()
        boardID = b.id
    }

    func update(_ board: Board) { attempt { try store.updateBoard(board) }; reload() }
    func delete(_ board: Board) { attempt { try store.deleteBoard(board.id) }; reload() }

    func clearHistory() {
        attempt { try store.clearHistory() }
        undo = []
        reload()
    }

    private func prune() {
        if retentionDays > 0 { attempt { try store.prune(olderThan: Date().addingTimeInterval(-Double(retentionDays) * 86400)) } }
        reload()
    }

    // MARK: Eşitleme

    func becameActive() {
        prune()
        sync.syncSoon()
    }

    /// Kullanıcı iCloud Drive'ın kendisini seçerse Mac'in kullandığı "Pano" alt klasörüne geç.
    func useFolder(_ picked: URL) {
        let mark = attempt {
            try SyncService.access(picked) {
                var folder = picked
                let ours = picked.lastPathComponent == "Pano" || ((try? FileManager.default.contentsOfDirectory(atPath: picked.path)) ?? []).contains { $0.hasSuffix(".pano") }
                if !ours {
                    folder = picked.appending(path: "Pano")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                }
                return try SyncService.bookmark(folder)
            }
        }
        guard let mark else { return }
        syncFolder = mark
        restartSync(reset: true)
    }

    func stopSync() {
        syncFolder = nil
        restartSync(reset: true)
    }

    func join(_ folder: URL) {
        let joined = attempt { () -> String? in
            try SyncService.access(folder) {
                guard let info = SyncEngine.sharedBoard(in: folder) else { return nil }
                try store.join(board: info.id, name: info.name, color: info.color, folder: try SyncService.bookmark(folder))
                return info.name
            }
        }
        guard let joined else { return }
        if let name = joined {
            notice = Notice(text: "“\(name)” panosuna katıldın", symbol: "person.2.fill")
            reload()
            restartSync(reset: false)
        } else {
            notice = Notice(text: "Bu klasörde paylaşılan pano yok", symbol: "exclamationmark.triangle")
        }
    }

    private func restartSync(reset: Bool) {
        if reset { attempt { try store.resetSync() } }
        let home = syncFolder.flatMap(SyncService.resolve)
        if syncFolder != nil, home == nil {
            sync.stop()
            status = .failed("Klasör bulunamadı. Yeniden seç.")
        } else if home != nil || boards.contains(where: \.isShared) {
            sync.configure(home: home, history: syncHistory)
        } else {
            sync.stop()
            status = .off
        }
    }
}
