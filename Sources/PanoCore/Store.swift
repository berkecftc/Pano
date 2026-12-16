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
    }

    deinit { sqlite3_close(db) }

    // MARK: Öğeler

    /// Yeni kopyayı ekler. Aynı içerik geçmişte varsa yenisini eklemek yerine onu en üste taşır.
    @discardableResult
    public func add(_ item: ClipItem, _ reps: [Representation], thumbnail: Data? = nil) throws -> ClipItem {
        try transaction {
            var item = item
            if item.boardID == nil,
               let old = try select("WHERE hash = ? AND board IS NULL", [.text(item.hash)]).first {
                item.id = old.id
                item.title = old.title
                item.linkTitle = old.linkTitle
                item.ocr = old.ocr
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
        try run("INSERT INTO items VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
            .text(item.id), .text(item.kind.rawValue), .opt(item.title), .text(item.text), .int(item.text.count),
            .opt(item.appID), .opt(item.appName), .real(item.created.timeIntervalSince1970), .text(item.hash),
            .opt(item.boardID), .real(item.position), .int(item.width), .int(item.height),
            .opt(item.linkTitle), .opt(item.ocr), .text(Self.searchText(item)),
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

    private func select(_ tail: String, _ args: [SQL]) throws -> [ClipItem] {
        try query("""
            SELECT id, kind, title, substr(text, 1, \(Self.previewLength)), chars, app_id, app_name, created, hash, board, pos,
                   width, height, link_title, ocr FROM items \(tail)
            """, args) { s in
            var item = ClipItem(
                id: Self.string(s, 0) ?? "", kind: ItemKind(rawValue: Self.string(s, 1) ?? "") ?? .text,
                title: Self.string(s, 2), text: Self.string(s, 3) ?? "", appID: Self.string(s, 5), appName: Self.string(s, 6),
                created: Date(timeIntervalSince1970: sqlite3_column_double(s, 7)), hash: Self.string(s, 8) ?? "",
                boardID: Self.string(s, 9), position: sqlite3_column_double(s, 10),
                width: Int(sqlite3_column_int64(s, 11)), height: Int(sqlite3_column_int64(s, 12)),
                linkTitle: Self.string(s, 13), ocr: Self.string(s, 14))
            item.charCount = Int(sqlite3_column_int64(s, 4))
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
                try write(item, s.representations, s.thumbnail)
            }
        }
    }

    /// `representations` verilmezse yalnızca ad, bağlantı başlığı ve OCR metni kaydedilir; verilirse tüm öğe yenilenir.
    public func update(_ id: String, representations: [Representation]? = nil, thumbnail: Data? = nil, _ change: (inout ClipItem) -> Void) throws {
        try transaction {
            guard var snap = try snapshot(id) else { return }
            change(&snap.item)
            if representations == nil, thumbnail == nil {
                // Yalnızca üst veri değişti; büyük içerikleri yeniden yazma
                let i = snap.item
                try run("UPDATE items SET title = ?, link_title = ?, ocr = ?, search = ? WHERE id = ?",
                        [.opt(i.title), .opt(i.linkTitle), .opt(i.ocr), .text(Self.searchText(i)), .text(id)])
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
        try run("DELETE FROM items WHERE board IS NULL")
        try run("VACUUM")
        try run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: Panolar

    public func boards() throws -> [Board] {
        try query("SELECT id, name, color, pos FROM boards ORDER BY pos", []) {
            Board(id: Self.string($0, 0) ?? "", name: Self.string($0, 1) ?? "",
                  color: Int(sqlite3_column_int64($0, 2)), position: sqlite3_column_double($0, 3))
        }
    }

    @discardableResult
    public func addBoard(name: String, color: Int) throws -> Board {
        let board = Board(id: UUID().uuidString, name: name, color: color, position: (try boards().last?.position ?? 0) + 1)
        try run("INSERT INTO boards VALUES(?,?,?,?)", [.text(board.id), .text(name), .int(color), .real(board.position)])
        return board
    }

    public func updateBoard(_ b: Board) throws {
        try run("UPDATE boards SET name = ?, color = ?, pos = ? WHERE id = ?", [.text(b.name), .int(b.color), .real(b.position), .text(b.id)])
    }

    public func deleteBoard(_ id: String) throws { try run("DELETE FROM boards WHERE id = ?", [.text(id)]) }

    /// Öğenin bir kopyasını panoya koyar; geçmiş temizlense de kopya kalır.
    @discardableResult
    public func pin(_ id: String, to board: String) throws -> Bool {
        guard var snap = try snapshot(id) else { return false }
        let existing = try items(board: board, limit: .max)
        if existing.contains(where: { $0.hash == snap.item.hash }) { return false }
        snap.item.id = UUID().uuidString
        snap.item.boardID = board
        snap.item.position = (existing.first?.position ?? 0) - 1
        try transaction { try write(snap.item, snap.representations, snap.thumbnail) }
        return true
    }

    /// Pano içinde `id` öğesini `target` öğesinin önüne taşır.
    public func move(_ id: String, before target: String, in board: String) throws {
        var ids = try items(board: board, limit: .max).map(\.id)
        guard id != target, let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        guard let to = ids.firstIndex(of: target) else { return }
        ids.insert(id, at: to)
        try transaction {
            for (n, i) in ids.enumerated() { try run("UPDATE items SET pos = ? WHERE id = ?", [.real(Double(n)), .text(i)]) }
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
