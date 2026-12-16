import Foundation

/// Eşitleme klasörüne yazılan tek kayıt: bir öğe ya da bir pano.
struct SyncRecord: Codable {
    struct Item: Codable {
        var id, kind, text, hash: String
        var title, appID, appName, boardID, linkTitle, ocr: String?
        var created: Date
        var position: Double
        var width, height: Int
        var representations: [Representation]
        var thumbnail: Data?

        init(_ s: ItemSnapshot) {
            let i = s.item
            id = i.id; kind = i.kind.rawValue; text = i.text; hash = i.hash
            title = i.title; appID = i.appID; appName = i.appName; boardID = i.boardID; linkTitle = i.linkTitle; ocr = i.ocr
            created = i.created; position = i.position; width = i.width; height = i.height
            representations = s.representations
            thumbnail = s.thumbnail
        }

        var snapshot: ItemSnapshot {
            ItemSnapshot(item: ClipItem(id: id, kind: ItemKind(rawValue: kind) ?? .text, title: title, text: text, appID: appID, appName: appName,
                                        created: created, hash: hash, boardID: boardID, position: position, width: width, height: height,
                                        linkTitle: linkTitle, ocr: ocr),
                         representations: representations, thumbnail: thumbnail)
        }
    }

    struct BoardInfo: Codable {
        var id, name: String
        var color: Int
        var position: Double
    }

    var schema = 1
    var item: Item?
    var board: BoardInfo?

    /// Klasördeki dosyalar başka kişilerden gelebilir; beklenmeyen hiçbir şey veritabanına girmez.
    func isValid(for key: String) -> Bool {
        guard schema == 1 else { return false }
        if let board { return item == nil && key == "b-" + board.id && board.name.count <= 200 && board.position.isFinite }
        guard let item, key == "i-" + item.id, let kind = ItemKind(rawValue: item.kind), kind != .file else { return false }
        return item.position.isFinite && item.created.timeIntervalSince1970.isFinite && item.created < Date().addingTimeInterval(86400)
            && item.hash.count <= 128
            && item.representations.allSatisfy { Classifier.supported.contains($0.type) && $0.type != Classifier.fileURL && (0..<1000).contains($0.index) }
    }
}

/// Bir klasörü yerel depoyla eşitler.
///
/// Her sürüm ayrı ve değişmez bir dosyadır (`i-<kimlik>-<damga>.pano`), silinenler boş bir `.sil` dosyasıdır.
/// Böylece iki cihaz aynı dosyayı asla birlikte değiştirmez; yalnızca adlara bakarak hangi sürümün yeni olduğu anlaşılır.
public struct SyncEngine {
    public struct Report: Equatable, Sendable {
        public var uploaded = 0, downloaded = 0, deleted = 0, pending = 0
        public var changedLocally: Bool { downloaded + deleted > 0 }
    }

    struct Entry {
        var key: String
        var version: Int64
        var isDeletion: Bool
        var url: URL
        var isPlaceholder: Bool

        init?(_ url: URL) {
            var name = url.lastPathComponent
            // iCloud'un henüz indirmediği dosyalar ".ad.icloud" olarak görünebilir
            isPlaceholder = name.hasPrefix(".") && name.hasSuffix(".icloud")
            if isPlaceholder { name = String(name.dropFirst().dropLast(7)) }
            let ext = (name as NSString).pathExtension
            let stem = (name as NSString).deletingPathExtension
            guard ext == "pano" || ext == "sil", stem.count > 39, stem.hasPrefix("i-") || stem.hasPrefix("b-") else { return nil }
            let key = String(stem.prefix(38))
            guard UUID(uuidString: String(key.dropFirst(2))) != nil, stem.dropFirst(38).first == "-",
                  let version = Int64(stem.dropFirst(39)), version >= 0,
                  // Saati çok ileride bir cihazın kaydı diğerlerini sonsuza dek ezmesin
                  version < Store.stamp() + 86_400_000 else { return nil }
            self.key = key
            self.version = version
            self.url = url
            isDeletion = ext == "sil"
        }
    }

    static let maxBytes = 25_000_000
    static let tombstoneLife: Int64 = 90 * 86400 * 1000
    public static let sharedFolderName = "Paylaşılan Panolar"

    let store: Store
    public init(store: Store) { self.store = store }

    static func entries(in folder: URL) throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).compactMap(Entry.init)
    }

    @discardableResult
    public func run(folder: URL, vault: String = Store.home, history: Bool = true) throws -> Report {
        let fm = FileManager.default
        var report = Report()
        let all = try Self.entries(in: folder)
        var remote: [String: Entry] = [:]
        for e in all where e.version > remote[e.key]?.version ?? -1 { remote[e.key] = e }
        var seen = try store.versions(in: "seen", vault: vault)

        let before = try store.localVersions(vault: vault, history: true)
        let buriedVersions = try store.versions(in: "tombstones", vault: vault)

        // 1. Gelenler. Panolar önce, çünkü öğeler onlara bağlı.
        for e in remote.values.sorted(by: { $0.key < $1.key }) {
            guard e.version > max(before[e.key] ?? -1, buriedVersions[e.key] ?? -1), e.version > seen[e.key] ?? -1 else { continue }
            if e.isDeletion {
                if try store.contains(e.key) { report.deleted += 1 }
                try store.applyDeletion(e.key, vault: vault)
            } else {
                guard isDownloaded(e) else {
                    try? fm.startDownloadingUbiquitousItem(at: e.url)
                    report.pending += 1
                    continue
                }
                let size = (try? e.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size <= Self.maxBytes, let data = try? Data(contentsOf: e.url),
                      let record = try? PropertyListDecoder().decode(SyncRecord.self, from: data), record.isValid(for: e.key) else { continue }
                // Geçmiş eşitlemesi kapalıysa yalnızca panolar alınır; ayar açılınca görülenler sıfırlanır
                if history || vault != Store.home || record.board != nil || record.item?.boardID != nil {
                    guard try store.apply(record, version: e.version, vault: vault) else {
                        // Öğenin panosu henüz inmemiş; sonraki geçişte yeniden dene
                        report.pending += 1
                        continue
                    }
                    report.downloaded += 1
                }
            }
            try store.markSeen(e.key, e.version, vault: vault)
            seen[e.key] = e.version
        }

        // 2. Gidenler
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let local = try store.localVersions(vault: vault, history: history)
        for (key, version) in local.sorted(by: { $0.key < $1.key }) {
            let known = max(remote[key]?.version ?? -1, seen[key] ?? -1)
            if version <= known {
                // Aynı sürüm zaten orada ya da başka bir cihazda süresi dolduğu için kaldırılmış
                if seen[key] == nil { try store.markSeen(key, version, vault: vault) }
                continue
            }
            guard let record = try store.record(key) else { continue }
            let data = try encoder.encode(record)
            if data.count <= Self.maxBytes {
                let url = folder.appending(path: "\(key)-\(version).pano")
                try data.write(to: url, options: .atomic)
                remote[key] = Entry(url)
                report.uploaded += 1
            }
            try store.markSeen(key, version, vault: vault)
        }
        for (key, version) in try store.versions(in: "tombstones", vault: vault) {
            if let r = remote[key], r.version < version, !r.isDeletion {
                let url = folder.appending(path: "\(key)-\(version).sil")
                try Data().write(to: url)
                remote[key] = Entry(url)
            }
            try store.markSeen(key, version, vault: vault)
            try store.forgetTombstone(key, vault: vault)
        }

        // 3. Temizlik: eski sürümler, süresi dolan geçmiş ve eski silme işaretleri
        let now = Store.stamp()
        for e in all where e.version < remote[e.key]?.version ?? -1 { try? fm.removeItem(at: e.url) }
        for (key, e) in remote {
            if e.isDeletion {
                if now - e.version > Self.tombstoneLife { try? fm.removeItem(at: e.url) }
            } else if vault == Store.home, history, key.hasPrefix("i-"), try store.versions(in: "seen", vault: vault)[key] == e.version, try !store.contains(key) {
                try? fm.removeItem(at: e.url)
            }
        }
        return report
    }

    private func isDownloaded(_ e: Entry) -> Bool {
        if e.isPlaceholder { return false }
        let status = (try? e.url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        return status == nil || status != .notDownloaded
    }

    /// Klasördeki paylaşılan panonun kimliği ve adı; Pano klasörü değilse nil.
    public static func sharedBoard(in folder: URL) -> (id: String, name: String, color: Int)? {
        guard let e = try? entries(in: folder).filter({ $0.key.hasPrefix("b-") && !$0.isDeletion }).max(by: { $0.version < $1.version }) else { return nil }
        if e.isPlaceholder { try? FileManager.default.startDownloadingUbiquitousItem(at: e.url) }
        guard let data = try? Data(contentsOf: e.url), data.count < 100_000,
              let r = try? PropertyListDecoder().decode(SyncRecord.self, from: data), r.isValid(for: e.key), let b = r.board else { return nil }
        return (b.id, b.name, b.color)
    }
}

/// Tüm kasaları arka planda, kendi veritabanı bağlantısıyla eşitler.
public final class SyncService: @unchecked Sendable {
    public enum Status: Equatable, Sendable { case off, syncing, done(Date, pending: Int), failed(String) }

    private let queue = DispatchQueue(label: "app.pano.sync", qos: .utility)
    private let path: String
    private var store: Store?
    private var timer: DispatchSourceTimer?
    private var queued = false
    // Yalnızca `queue` üzerinde değişir
    private var home: URL?
    private var history = true
    public var onStatus: (@Sendable (Status) -> Void)?
    public var onChange: (@Sendable () -> Void)?

    public init(databasePath: String) { path = databasePath }

    /// `home` nil ise yalnızca paylaşılan panolar eşitlenir.
    public func configure(home: URL?, history: Bool) {
        queue.async { [self] in
            self.home = home
            self.history = history
            if timer == nil {
                // Klasördeki değişiklikler için yalnızca dosya adları okunur
                let t = DispatchSource.makeTimerSource(queue: queue)
                t.schedule(deadline: .now() + 15, repeating: 15, leeway: .seconds(5))
                t.setEventHandler { [weak self] in self?.pass() }
                t.resume()
                timer = t
            }
        }
        syncSoon()
    }

    public func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            home = nil
        }
    }

    /// Art arda gelen değişiklikleri tek geçişte toplar.
    public func syncSoon() {
        queue.async { [self] in
            guard timer != nil, !queued else { return }
            queued = true
            queue.asyncAfter(deadline: .now() + 1) { [self] in
                queued = false
                if timer != nil { pass() }
            }
        }
    }

    private func pass() {
        do {
            let store = try self.store ?? Store(path: path)
            self.store = store
            let engine = SyncEngine(store: store)
            var pending = 0, changed = false, ran = false
            if let home {
                onStatus?(.syncing)
                try Self.access(home) {
                    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                    let r = try engine.run(folder: home, history: history)
                    pending += r.pending
                    changed = changed || r.changedLocally
                    changed = try joinOwn(store, home) || changed
                }
                ran = true
            }
            for board in try store.boards() {
                guard let mark = board.folder else { continue }
                ran = true
                guard let folder = Self.resolve(mark) else { continue }
                let r = try Self.access(folder) { try engine.run(folder: folder, vault: board.id) }
                pending += r.pending
                changed = changed || r.changedLocally
            }
            if changed { onChange?() }
            onStatus?(ran ? .done(Date(), pending: pending) : .off)
        } catch {
            onStatus?(.failed((error as? StoreError)?.description ?? error.localizedDescription))
        }
    }

    /// Kullanıcının başka bir cihazında paylaştığı panolara kendiliğinden katılır.
    private func joinOwn(_ store: Store, _ home: URL) throws -> Bool {
        let parent = home.appending(path: SyncEngine.sharedFolderName)
        var joined = false
        for folder in (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [] where folder.hasDirectoryPath {
            guard let info = SyncEngine.sharedBoard(in: folder), try !store.hasLeft(board: info.id),
                  try !store.boards().contains(where: { $0.id == info.id && $0.isShared }) else { continue }
            try store.join(board: info.id, name: info.name, color: info.color, folder: try Self.bookmark(folder))
            joined = true
        }
        return joined
    }

    public static func bookmark(_ url: URL) throws -> Data { try url.bookmarkData() }

    public static func resolve(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    public static func access<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if os(iOS)
        // iOS, klasördeki yeni dosyaları ancak eşgüdümlü okumada tazeler
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { _ in }
        #endif
        return try body()
    }
}
