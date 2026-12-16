import Foundation
import SQLite3

public struct StoreError: Error, CustomStringConvertible {
    public let description: String
}

enum SQL {
    case text(String), real(Double), int(Int), blob(Data), null
    static func opt(_ s: String?) -> SQL { s.map { .text($0) } ?? .null }
}

/// SQLite üzerinde pano geçmişi. Tek iş parçacığından (ana) kullanılır.
public final class Store {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let previewLength = 1500
    private static let searchLimit = 200_000

    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw StoreError(description: "Veritabanı açılamadı: \(path)") }
        if path != ":memory:" { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }
        for sql in [
            "PRAGMA journal_mode=WAL", "PRAGMA foreign_keys=ON", "PRAGMA secure_delete=ON",
            """
            CREATE TABLE IF NOT EXISTS boards(
              id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL, pos REAL NOT NULL)
            """,
            """
            CREATE TABLE IF NOT EXISTS items(
              id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT, text TEXT NOT NULL, chars INTEGER NOT NULL,
              app_id TEXT, app_name TEXT, created REAL NOT NULL, hash TEXT NOT NULL,
              board TEXT REFERENCES boards(id) ON DELETE CASCADE, pos REAL NOT NULL DEFAULT 0,
              width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0,
              link_title TEXT, ocr TEXT, search TEXT NOT NULL)
            """,
            """
            CREATE TABLE IF NOT EXISTS payloads(
              item TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE, idx INTEGER NOT NULL, type TEXT NOT NULL, data BLOB NOT NULL)
            """,
            "CREATE TABLE IF NOT EXISTS thumbs(item TEXT PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE, data BLOB NOT NULL)",
            "CREATE INDEX IF NOT EXISTS items_created ON items(board, created DESC)",
            "CREATE INDEX IF NOT EXISTS items_hash ON items(hash)",
            "CREATE INDEX IF NOT EXISTS payloads_item ON payloads(item)",
        ] { try run(sql) }
        sqlite3_busy_timeout(db, 5000)
        try migrate()
    }

    /// Sürüm 1: eşitleme için damgalar, silinenler ve görülenler.
    private func migrate() throws {
        let version = try query("PRAGMA user_version", []) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
        guard version < 1 else { return }
        try transaction {
            // Başka bir bağlantı (ör. MCP süreci) aynı anda yükseltmiş olabilir
            guard try query("PRAGMA user_version", [], { Int(sqlite3_column_int64($0, 0)) }).first == 0 else { return }
            try run("ALTER TABLE items ADD COLUMN version INTEGER NOT NULL DEFAULT 0")
            try run("UPDATE items SET version = CAST(created * 1000 AS INTEGER)")
            try run("ALTER TABLE boards ADD COLUMN version INTEGER NOT NULL DEFAULT 0")
            try run("UPDATE boards SET version = 1")
            try run("ALTER TABLE boards ADD COLUMN folder BLOB")
            try run("CREATE TABLE tombstones(vault TEXT NOT NULL, key TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY(vault, key))")
            try run("CREATE TABLE seen(vault TEXT NOT NULL, key TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY(vault, key))")
            try run("PRAGMA user_version = 1")
        }
    }

    /// Cihaz saatleri kaysa bile bir öğenin yeni hali her zaman eskisinden büyük damga alır.
    static func stamp(after old: Int64 = 0) -> Int64 { max(Int64(Date().timeIntervalSince1970 * 1000), old + 1) }

    /// Bu bağlantının yaptığı toplam değişiklik; eşitlemeyi tetiklemek için.
    public var changeCount: Int { Int(sqlite3_total_changes64(db)) }

    deinit { sqlite3_close(db) }

    // MARK: Öğeler

    /// Yeni kopyayı ekler. Aynı içerik geçmişte varsa yenisini eklemek yerine onu en üste taşır.
    @discardableResult
    public func add(_ item: ClipItem, _ reps: [Representation], thumbnail: Data? = nil) throws -> ClipItem {
        try transaction {
            var item = item
            item.version = Self.stamp()
            if item.boardID == nil,
               let old = try select("WHERE hash = ? AND board IS NULL", [.text(item.hash)]).first {
                item.id = old.id
                item.title = old.title
                item.linkTitle = old.linkTitle
                item.ocr = old.ocr
                item.version = Self.stamp(after: old.version)
                let oldThumb = try self.thumbnail(old.id)
                try run("DELETE FROM items WHERE id = ?", [.text(old.id)])
                try write(item, reps, thumbnail ?? oldThumb)
            } else {
                try write(item, reps, thumbnail)
            }
            return item
        }
    }

    private func write(_ item: ClipItem, _ reps: [Representation], _ thumb: Data?) throws {
        try run("INSERT INTO items VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
            .text(item.id), .text(item.kind.rawValue), .opt(item.title), .text(item.text), .int(item.text.count),
            .opt(item.appID), .opt(item.appName), .real(item.created.timeIntervalSince1970), .text(item.hash),
            .opt(item.boardID), .real(item.position), .int(item.width), .int(item.height),
            .opt(item.linkTitle), .opt(item.ocr), .text(Self.searchText(item)), .int(Int(item.version)),
        ])
        for r in reps {
            try run("INSERT INTO payloads VALUES(?,?,?,?)", [.text(item.id), .int(r.index), .text(r.type), .blob(r.data)])
        }
        if let thumb { try setThumbnail(item.id, thumb) }
    }

    private static func searchText(_ i: ClipItem) -> String {
        [i.title, i.linkTitle, i.appName, i.kind.label, String(i.text.prefix(searchLimit)), i.ocr]
            .compactMap { $0 }.joined(separator: "\n").searchFolded
    }

    /// `board` nil ise geçmişi döndürür. Geçmişte arama yapılırken sabitlenenler de taranır.
    public func items(board: String? = nil, filter: Filter = Filter(), limit: Int = 200) throws -> [ClipItem] {
        var conditions: [String] = []
        var args: [SQL] = []
        if let board {
            conditions.append("board = ?")
            args.append(.text(board))
        } else if filter.isEmpty {
            conditions.append("board IS NULL")
        }
        for word in filter.query.searchFolded.split(whereSeparator: \.isWhitespace) {
            conditions.append("instr(search, ?) > 0")
            args.append(.text(String(word)))
        }
        if filter.pinnedOnly { conditions.append("board IS NOT NULL") }
        if let k = filter.kind { conditions.append("kind = ?"); args.append(.text(k.rawValue)) }
        if let a = filter.appID { conditions.append("app_id = ?"); args.append(.text(a)) }
        if let d = filter.date {
            let (from, to) = d.bounds()
            conditions.append("created >= ? AND created < ?")
            args += [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)]
        }
        var tail = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        if board != nil {
            tail += " ORDER BY pos ASC"
        } else if filter.isEmpty {
            tail += " ORDER BY created DESC"
        } else {
            // Aynı içerik hem geçmişte hem bir panoda olabilir; bir kez göster.
            tail += " GROUP BY hash ORDER BY created DESC"
        }
        return try select(tail + " LIMIT ?", args + [.int(limit)])
    }

    func select(_ tail: String, _ args: [SQL]) throws -> [ClipItem] {
        try query("""
            SELECT id, kind, title, substr(text, 1, \(Self.previewLength)), chars, app_id, app_name, created, hash, board, pos,
                   width, height, link_title, ocr, version FROM items \(tail)
            """, args) { s in
            var item = ClipItem(
                id: Self.string(s, 0) ?? "", kind: ItemKind(rawValue: Self.string(s, 1) ?? "") ?? .text,
                title: Self.string(s, 2), text: Self.string(s, 3) ?? "", appID: Self.string(s, 5), appName: Self.string(s, 6),
                created: Date(timeIntervalSince1970: sqlite3_column_double(s, 7)), hash: Self.string(s, 8) ?? "",
                boardID: Self.string(s, 9), position: sqlite3_column_double(s, 10),
                width: Int(sqlite3_column_int64(s, 11)), height: Int(sqlite3_column_int64(s, 12)),
                linkTitle: Self.string(s, 13), ocr: Self.string(s, 14))
            item.charCount = Int(sqlite3_column_int64(s, 4))
            item.version = sqlite3_column_int64(s, 15)
            return item
        }
    }

    public func item(_ id: String) throws -> ClipItem? { try select("WHERE id = ?", [.text(id)]).first }

    public func fullText(_ id: String) throws -> String {
        try query("SELECT text FROM items WHERE id = ?", [.text(id)]) { Self.string($0, 0) ?? "" }.first ?? ""
    }

    public func representations(_ id: String) throws -> [Representation] {
        try query("SELECT idx, type, data FROM payloads WHERE item = ? ORDER BY idx, rowid", [.text(id)]) {
            Representation(index: Int(sqlite3_column_int64($0, 0)), type: Self.string($0, 1) ?? "", data: Self.data($0, 2))
        }
    }

    public func thumbnail(_ id: String) throws -> Data? {
        try query("SELECT data FROM thumbs WHERE item = ?", [.text(id)]) { Self.data($0, 0) }.first
    }

    public func setThumbnail(_ id: String, _ data: Data) throws {
        try run("INSERT OR REPLACE INTO thumbs VALUES(?,?)", [.text(id), .blob(data)])
    }

    /// Öğeleri siler ve geri almak için içeriklerini döndürür.
    @discardableResult
    public func delete(_ ids: [String]) throws -> [ItemSnapshot] {
        try transaction {
            try ids.compactMap { id in
                guard let snap = try snapshot(id) else { return nil }
                try run("DELETE FROM items WHERE id = ?", [.text(id)])
                try bury("i-" + id, vault: try vault(ofBoard: snap.item.boardID), after: snap.item.version)
                return snap
            }
        }
    }

    public func snapshot(_ id: String) throws -> ItemSnapshot? {
        guard var item = try item(id) else { return nil }
        item.text = try fullText(id)
        return ItemSnapshot(item: item, representations: try representations(id), thumbnail: try thumbnail(id))
    }

    public func restore(_ snaps: [ItemSnapshot]) throws {
        try transaction {
            for s in snaps where try item(s.item.id) == nil {
                var item = s.item
                if let b = item.boardID, try !boards().contains(where: { $0.id == b }) { item.boardID = nil }
                item.version = Self.stamp(after: item.version + 1)
                try run("DELETE FROM tombstones WHERE key = ?", [.text("i-" + item.id)])
                try write(item, s.representations, s.thumbnail)
            }
        }
    }

    /// `representations` verilmezse yalnızca ad, bağlantı başlığı ve OCR metni kaydedilir; verilirse tüm öğe yenilenir.
    public func update(_ id: String, representations: [Representation]? = nil, thumbnail: Data? = nil, _ change: (inout ClipItem) -> Void) throws {
        try transaction {
            guard var snap = try snapshot(id) else { return }
            change(&snap.item)
            snap.item.version = Self.stamp(after: snap.item.version)
            if representations == nil, thumbnail == nil {
                // Yalnızca üst veri değişti; büyük içerikleri yeniden yazma
                let i = snap.item
                try run("UPDATE items SET title = ?, link_title = ?, ocr = ?, search = ?, version = ? WHERE id = ?",
                        [.opt(i.title), .opt(i.linkTitle), .opt(i.ocr), .text(Self.searchText(i)), .int(Int(i.version)), .text(id)])
                return
            }
            try run("DELETE FROM items WHERE id = ?", [.text(id)])
            try write(snap.item, representations ?? snap.representations, thumbnail ?? snap.thumbnail)
        }
    }

    public func applications() throws -> [(id: String, name: String)] {
        try query("SELECT app_id, app_name, count(*) c FROM items WHERE app_id IS NOT NULL GROUP BY app_id ORDER BY c DESC", []) {
            (Self.string($0, 0) ?? "", Self.string($0, 1) ?? "")
        }
    }

    public func prune(olderThan date: Date) throws {
        try run("DELETE FROM items WHERE board IS NULL AND created < ?", [.real(date.timeIntervalSince1970)])
    }

    /// Geçmişi siler; panolara sabitlenenler kalır.
    public func clearHistory() throws {
        try transaction {
            // Temizlik diğer cihazlara da yansısın
            for (id, version) in try query("SELECT id, version FROM items WHERE board IS NULL", [], { (Self.string($0, 0) ?? "", sqlite3_column_int64($0, 1)) }) {
                try bury("i-" + id, vault: Self.home, after: version)
            }
            try run("DELETE FROM items WHERE board IS NULL")
        }
        try run("VACUUM")
        try run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: Panolar

    public func boards() throws -> [Board] {
        try query("SELECT id, name, color, pos, version, folder FROM boards ORDER BY pos, id", []) {
            Board(id: Self.string($0, 0) ?? "", name: Self.string($0, 1) ?? "",
                  color: Int(sqlite3_column_int64($0, 2)), position: sqlite3_column_double($0, 3), version: sqlite3_column_int64($0, 4),
                  folder: sqlite3_column_type($0, 5) == SQLITE_NULL ? nil : Self.data($0, 5))
        }
    }

    @discardableResult
    public func addBoard(name: String, color: Int) throws -> Board {
        let board = Board(id: UUID().uuidString, name: name, color: color, position: (try boards().last?.position ?? 0) + 1, version: Self.stamp())
        try writeBoard(board)
        return board
    }

    public func updateBoard(_ b: Board) throws {
        guard let old = try boards().first(where: { $0.id == b.id }), old.name != b.name || old.color != b.color || old.position != b.position else { return }
        try run("UPDATE boards SET name = ?, color = ?, pos = ?, version = ? WHERE id = ?",
                [.text(b.name), .int(b.color), .real(b.position), .int(Int(Self.stamp(after: old.version))), .text(b.id)])
    }

    private func writeBoard(_ b: Board) throws {
        try run("INSERT INTO boards(id, name, color, pos, version, folder) VALUES(?,?,?,?,?,?)",
                [.text(b.id), .text(b.name), .int(b.color), .real(b.position), .int(Int(b.version)), b.folder.map { .blob($0) } ?? .null])
    }

    /// Kişisel panoyu tüm cihazlardan siler. Paylaşılan panodan yalnızca bu cihaz ayrılır; diğer kişilerin içeriği kalır.
    public func deleteBoard(_ id: String) throws {
        guard let board = try boards().first(where: { $0.id == id }) else { return }
        try transaction {
            if board.isShared {
                try run("DELETE FROM seen WHERE vault = ?", [.text(id)])
                try run("DELETE FROM tombstones WHERE vault = ?", [.text(id)])
                try run("INSERT OR REPLACE INTO tombstones VALUES(?,?,?)", [.text(Self.left), .text("b-" + id), .int(Int(Self.stamp()))])
            } else {
                try buryBoard(board)
            }
            try run("DELETE FROM boards WHERE id = ?", [.text(id)])
        }
    }

    /// Öğenin bir kopyasını panoya koyar; geçmiş temizlense de kopya kalır.
    @discardableResult
    public func pin(_ id: String, to board: String) throws -> Bool {
        guard var snap = try snapshot(id) else { return false }
        let existing = try items(board: board, limit: .max)
        if existing.contains(where: { $0.hash == snap.item.hash }) { return false }
        snap.item.id = UUID().uuidString
        snap.item.boardID = board
        snap.item.position = (existing.first?.position ?? 0) - 1
        snap.item.version = Self.stamp()
        try transaction { try write(snap.item, snap.representations, snap.thumbnail) }
        return true
    }

    /// Pano içinde `id` öğesini `target` öğesinin önüne taşır.
    public func move(_ id: String, before target: String, in board: String) throws {
        let others = try items(board: board, limit: .max)
        guard id != target, let moving = others.first(where: { $0.id == id }) else { return }
        let rest = others.filter { $0.id != id }
        guard let to = rest.firstIndex(where: { $0.id == target }) else { return }
        // Yalnızca taşınan öğe değişsin diye iki komşunun ortasına yerleştir
        let after = rest[to].position
        let before = to > 0 ? rest[to - 1].position : after - 2
        try run("UPDATE items SET pos = ?, version = ? WHERE id = ?",
                [.real((before + after) / 2), .int(Int(Self.stamp(after: moving.version))), .text(id)])
    }

    // MARK: Eşitleme

    /// Kişisel eşitleme klasörünün adı. Paylaşılan her pano kendi kimliğiyle ayrı bir kasadır.
    public static let home = "home"
    private static let left = "left"
    private static let historyLimit = 1000

    private func vault(ofBoard id: String?) throws -> String {
        guard let id, try boards().contains(where: { $0.id == id && $0.isShared }) else { return Self.home }
        return id
    }

    private func bury(_ key: String, vault: String, after version: Int64) throws {
        try run("INSERT OR REPLACE INTO tombstones VALUES(?,?,?)", [.text(vault), .text(key), .int(Int(Self.stamp(after: version)))])
    }

    private func buryBoard(_ board: Board) throws {
        for item in try items(board: board.id, limit: .max) { try bury("i-" + item.id, vault: Self.home, after: item.version) }
        try bury("b-" + board.id, vault: Self.home, after: board.version)
    }

    /// Kasaya ait yerel kayıtların damgaları. Dosya öğeleri yalnızca bu Mac'teki bir yolu gösterdiği için eşitlenmez.
    func localVersions(vault: String, history: Bool) throws -> [String: Int64] {
        func map(_ s: OpaquePointer) -> (String, Int64) { (Self.string(s, 0) ?? "", sqlite3_column_int64(s, 1)) }
        var rows: [(String, Int64)]
        if vault == Self.home {
            rows = try query("SELECT 'b-' || id, version FROM boards WHERE folder IS NULL", [], map)
            rows += try query("SELECT 'i-' || i.id, i.version FROM items i JOIN boards b ON i.board = b.id WHERE b.folder IS NULL AND i.kind <> 'file'", [], map)
            if history {
                rows += try query("SELECT 'i-' || id, version FROM items WHERE board IS NULL AND kind <> 'file' ORDER BY created DESC LIMIT \(Self.historyLimit)", [], map)
            }
        } else {
            rows = try query("SELECT 'b-' || id, version FROM boards WHERE id = ?", [.text(vault)], map)
            rows += try query("SELECT 'i-' || id, version FROM items WHERE board = ? AND kind <> 'file'", [.text(vault)], map)
        }
        return Dictionary(rows, uniquingKeysWith: max)
    }

    func versions(in table: String, vault: String) throws -> [String: Int64] {
        Dictionary(uniqueKeysWithValues: try query("SELECT key, version FROM \(table) WHERE vault = ?", [.text(vault)]) {
            (Self.string($0, 0) ?? "", sqlite3_column_int64($0, 1))
        })
    }

    func markSeen(_ key: String, _ version: Int64, vault: String) throws {
        try run("INSERT OR REPLACE INTO seen VALUES(?,?,?)", [.text(vault), .text(key), .int(Int(version))])
    }

    func forgetTombstone(_ key: String, vault: String) throws {
        try run("DELETE FROM tombstones WHERE vault = ? AND key = ?", [.text(vault), .text(key)])
    }

    /// Yeni bir klasöre geçerken neyin gönderildiği bilgisini sıfırlar.
    public func resetSync(vault: String = Store.home) throws { try run("DELETE FROM seen WHERE vault = ?", [.text(vault)]) }

    func contains(_ key: String) throws -> Bool {
        let table = key.hasPrefix("b-") ? "boards" : "items"
        return try !query("SELECT 1 FROM \(table) WHERE id = ?", [.text(String(key.dropFirst(2)))], { _ in true }).isEmpty
    }

    func hasLeft(board id: String) throws -> Bool { try versions(in: "tombstones", vault: Self.left)["b-" + id] != nil }

    func record(_ key: String) throws -> SyncRecord? {
        let id = String(key.dropFirst(2))
        if key.hasPrefix("b-") {
            return try boards().first { $0.id == id }.map { SyncRecord(board: .init(id: $0.id, name: $0.name, color: $0.color, position: $0.position)) }
        }
        return try snapshot(id).map { SyncRecord(item: .init($0)) }
    }

    /// Uzaktan gelen kaydı uygular. Aynı içerik geçmişte başka kimlikle varsa yalnızca yenisi kalır.
    /// Öğenin panosu henüz yoksa hiçbir şey yapmaz ve false döner.
    func apply(_ record: SyncRecord, version: Int64, vault: String) throws -> Bool {
        try transaction {
            if let b = record.board {
                if let old = try boards().first(where: { $0.id == b.id }) {
                    // Paylaşılan panonun sırası kişiye özeldir
                    try run("UPDATE boards SET name = ?, color = ?, pos = ?, version = ? WHERE id = ?",
                            [.text(b.name), .int(b.color), .real(vault == Self.home ? b.position : old.position), .int(Int(version)), .text(b.id)])
                } else {
                    try writeBoard(Board(id: b.id, name: b.name, color: b.color, position: b.position, version: version))
                }
            }
            if let remote = record.item {
                var snap = remote.snapshot
                snap.item.version = version
                if vault != Self.home { snap.item.boardID = vault }
                if let b = snap.item.boardID {
                    guard try boards().contains(where: { $0.id == b && ($0.isShared ? b : Self.home) == vault }) else { return false }
                } else if let twin = try select("WHERE hash = ? AND board IS NULL AND id <> ?", [.text(snap.item.hash), .text(snap.item.id)]).first {
                    if (twin.created, twin.id) > (snap.item.created, snap.item.id) {
                        try bury("i-" + snap.item.id, vault: vault, after: version)
                        return true
                    }
                    try run("DELETE FROM items WHERE id = ?", [.text(twin.id)])
                    try bury("i-" + twin.id, vault: vault, after: twin.version)
                }
                if let current = try item(snap.item.id), try self.vault(ofBoard: current.boardID) != vault { return true }
                try run("DELETE FROM items WHERE id = ?", [.text(snap.item.id)])
                try write(snap.item, snap.representations, snap.thumbnail)
            }
            return true
        }
    }

    func applyDeletion(_ key: String, vault: String) throws {
        let id = String(key.dropFirst(2))
        if key.hasPrefix("b-") {
            if vault == Self.home { try run("DELETE FROM boards WHERE id = ? AND folder IS NULL", [.text(id)]) }
        } else if let current = try item(id), try self.vault(ofBoard: current.boardID) == vault {
            try run("DELETE FROM items WHERE id = ?", [.text(id)])
        }
    }

    /// Kişisel panoyu paylaşılan bir klasöre taşır. Diğer cihazlar panoya o klasörden katılır.
    public func share(board id: String, folder: Data) throws {
        guard let board = try boards().first(where: { $0.id == id }), !board.isShared else { return }
        try transaction {
            try buryBoard(board)
            try run("UPDATE boards SET folder = ? WHERE id = ?", [.blob(folder), .text(id)])
        }
    }

    /// Paylaşılan bir panoya katılır; içerik ilk eşitlemede gelir.
    public func join(board id: String, name: String, color: Int, folder: Data) throws {
        try transaction {
            try run("DELETE FROM tombstones WHERE vault = ? AND key = ?", [.text(Self.left), .text("b-" + id)])
            try run("DELETE FROM seen WHERE vault = ?", [.text(id)])
            // Kişisel klasörden gelmiş eski bir kopya varsa yerini paylaşılan alsın
            try run("DELETE FROM boards WHERE id = ?", [.text(id)])
            try writeBoard(Board(id: id, name: name, color: color, position: (try boards().last?.position ?? 0) + 1, version: 0, folder: folder))
        }
    }

    // MARK: SQLite

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func run(_ sql: String, _ args: [SQL] = []) throws { _ = try query(sql, args) { _ in } }

    private func query<T>(_ sql: String, _ args: [SQL], _ map: (OpaquePointer) throws -> T) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw lastError(sql) }
        defer { sqlite3_finalize(stmt) }
        for (n, arg) in args.enumerated() {
            let i = Int32(n + 1)
            switch arg {
            case .text(let s): sqlite3_bind_text(stmt, i, s, Int32(s.utf8.count), Self.transient)
            case .real(let d): sqlite3_bind_double(stmt, i, d)
            case .int(let v): sqlite3_bind_int64(stmt, i, Int64(v))
            case .null: sqlite3_bind_null(stmt, i)
            case .blob(let d):
                _ = d.isEmpty ? sqlite3_bind_zeroblob(stmt, i, 0)
                    : d.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32(d.count), Self.transient) }
            }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: rows.append(try map(stmt))
            case SQLITE_DONE: return rows
            default: throw lastError(sql)
            }
        }
    }

    private func lastError(_ sql: String) -> StoreError {
        StoreError(description: "SQLite: \(String(cString: sqlite3_errmsg(db))) — \(sql.prefix(80))")
    }

    private static func string(_ s: OpaquePointer, _ i: Int32) -> String? {
        guard let p = sqlite3_column_text(s, i) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(s, i))), as: UTF8.self)
    }

    private static func data(_ s: OpaquePointer, _ i: Int32) -> Data {
        guard let p = sqlite3_column_blob(s, i) else { return Data() }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
    }
}
