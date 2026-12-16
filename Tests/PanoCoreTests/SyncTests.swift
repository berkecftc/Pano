import Foundation
import SQLite3
import Testing
@testable import PanoCore

/// Ortak klasörü paylaşan iki cihaz.
final class Pair {
    let folder = FileManager.default.temporaryDirectory.appending(path: "pano-test-\(UUID().uuidString)")
    let a = try! Store(path: ":memory:"), b = try! Store(path: ":memory:")
    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult func sync(_ s: Store, history: Bool = true) throws -> SyncEngine.Report { try SyncEngine(store: s).run(folder: folder, history: history) }
    func settle() throws { for s in [a, b, a, b] { try sync(s) } }
    var files: [String] { try! FileManager.default.contentsOfDirectory(atPath: folder.path) }
    func texts(_ s: Store, board: String? = nil) throws -> [String] { try s.items(board: board).map(\.text) }
}

@Suite struct SyncTests {
    let p = Pair()

    @Test func itemsTravelAndSettle() throws {
        try add(p.a, "a'dan", at: Date(timeIntervalSinceNow: -20))
        try add(p.b, "b'den", at: Date(timeIntervalSinceNow: -10))
        try p.settle()
        #expect(try p.texts(p.a) == ["b'den", "a'dan"])
        #expect(try p.texts(p.b) == ["b'den", "a'dan"])
        #expect(try p.sync(p.a) == SyncEngine.Report())
        #expect(try p.b.representations(p.b.items()[0].id).first?.data == Data("b'den".utf8))
        #expect(p.files.count == 2)
    }

    @Test func newerEditWins() throws {
        let item = try add(p.a, "x")
        try p.settle()
        try p.a.update(item.id) { $0.title = "eski" }
        try p.b.update(item.id) { $0.title = "ara" }
        try p.b.update(item.id) { $0.title = "yeni" }
        try p.settle()
        #expect(try p.a.items()[0].title == "yeni")
        #expect(try p.b.items()[0].title == "yeni")
        #expect(p.files.count == 1)
    }

    @Test func deletionTravelsAndUndoWins() throws {
        let item = try add(p.a, "sil beni")
        try p.settle()
        let snaps = try p.b.delete([item.id])
        try p.settle()
        #expect(try p.a.items().isEmpty)
        try p.b.restore(snaps)
        try p.settle()
        #expect(try p.texts(p.a) == ["sil beni"])
    }

    @Test func clearingHistoryTravels() throws {
        try add(p.a, "1"); try add(p.a, "2")
        try p.settle()
        try p.a.clearHistory()
        try p.settle()
        #expect(try p.b.items().isEmpty)
        #expect(p.files.allSatisfy { $0.hasSuffix(".sil") })
    }

    @Test func expiryStaysLocal() throws {
        try add(p.a, "eski", at: Date(timeIntervalSince1970: 1000))
        try p.settle()
        try p.a.prune(olderThan: Date(timeIntervalSinceNow: -100))
        try p.settle()
        #expect(try p.a.items().isEmpty)
        #expect(try p.texts(p.b) == ["eski"])
        #expect(p.files.isEmpty)
    }

    @Test func sameCopyOnBothDevicesMerges() throws {
        try add(p.a, "ortak", at: Date(timeIntervalSinceNow: -20))
        try add(p.b, "ortak", at: Date(timeIntervalSinceNow: -10))
        try p.settle()
        #expect(try p.a.items().count == 1)
        #expect(try p.b.items().count == 1)
        #expect(try p.a.items()[0].id == p.b.items()[0].id)
    }

    @Test func boardsTravel() throws {
        let item = try add(p.a, "şablon")
        let board = try p.a.addBoard(name: "İş", color: 3)
        try p.a.pin(item.id, to: board.id)
        try p.settle()
        #expect(try p.b.boards().map(\.name) == ["İş"])
        #expect(try p.texts(p.b, board: board.id) == ["şablon"])
        var b = try p.b.boards()[0]
        b.name = "Ofis"
        try p.b.updateBoard(b)
        try p.settle()
        #expect(try p.a.boards().map(\.name) == ["Ofis"])
        try p.a.deleteBoard(board.id)
        try p.settle()
        #expect(try p.b.boards().isEmpty)
        #expect(try p.texts(p.b) == ["şablon"])
    }

    @Test func historyCanStayPrivate() throws {
        let item = try add(p.a, "yalnız bende")
        let board = try p.a.addBoard(name: "Ortak", color: 1)
        try p.a.pin(item.id, to: board.id)
        try p.sync(p.a, history: false)
        try p.sync(p.b)
        #expect(try p.b.items().isEmpty)
        #expect(try p.texts(p.b, board: board.id) == ["yalnız bende"])
        // b geçmişi gönderse de a almaz ve b'nin dosyasını silmez
        try add(p.b, "b geçmişi")
        try p.sync(p.b)
        try p.sync(p.a, history: false)
        try p.sync(p.a, history: false)
        #expect(try p.texts(p.a) == ["yalnız bende"])
        #expect(p.files.count == 3)
    }

    @Test func itemWaitsForItsBoard() throws {
        let item = try add(p.a, "erken gelen")
        let board = try p.a.addBoard(name: "Geç", color: 1)
        try p.a.pin(item.id, to: board.id)
        try p.sync(p.a)
        let boardFile = p.folder.appending(path: p.files.first { $0.hasPrefix("b-") }!)
        let held = try Data(contentsOf: boardFile)
        try FileManager.default.removeItem(at: boardFile)
        #expect(try p.sync(p.b).pending == 1)
        try p.sync(p.b)
        try held.write(to: boardFile)
        try p.sync(p.b)
        #expect(try p.texts(p.b, board: board.id) == ["erken gelen"])
    }

    @Test func emptyFolderNeverDeletes() throws {
        try add(p.a, "kalıcı")
        try p.sync(p.a)
        for f in p.files { try FileManager.default.removeItem(at: p.folder.appending(path: f)) }
        try p.sync(p.a)
        #expect(try p.texts(p.a) == ["kalıcı"])
    }

    @Test func sharedBoardStaysSeparate() throws {
        let shared = p.folder.appending(path: "ortak")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let mark = Data("yer imi".utf8)
        let secret = try add(p.a, "özel geçmiş", at: Date(timeIntervalSinceNow: -5))
        let item = try add(p.a, "ekip notu")
        let board = try p.a.addBoard(name: "Ekip", color: 2)
        try p.a.pin(item.id, to: board.id)
        try p.a.share(board: board.id, folder: mark)
        try SyncEngine(store: p.a).run(folder: shared, vault: board.id)
        let info = try #require(SyncEngine.sharedBoard(in: shared))
        #expect(info.name == "Ekip")
        try p.b.join(board: info.id, name: info.name, color: info.color, folder: mark)
        try SyncEngine(store: p.b).run(folder: shared, vault: board.id)
        #expect(try p.texts(p.b, board: board.id) == ["ekip notu"])
        #expect(try p.b.items().isEmpty)
        #expect(try p.b.items(filter: Filter(query: secret.text)).isEmpty)
        // b ekler, a görür
        let mine = try add(p.b, "b'nin katkısı")
        try p.b.pin(mine.id, to: board.id)
        try SyncEngine(store: p.b).run(folder: shared, vault: board.id)
        try SyncEngine(store: p.a).run(folder: shared, vault: board.id)
        #expect(try p.a.items(board: board.id).count == 2)
        // b ayrılınca a'nın içeriği durur
        try p.b.deleteBoard(board.id)
        try SyncEngine(store: p.a).run(folder: shared, vault: board.id)
        #expect(try p.a.items(board: board.id).count == 2)
    }

    @Test func hostileFilesAreIgnored() throws {
        let id = UUID().uuidString
        func put(_ name: String, _ r: SyncRecord?) throws {
            try (r.map { try PropertyListEncoder().encode($0) } ?? Data("bozuk".utf8)).write(to: p.folder.appending(path: name))
        }
        func snap(_ kind: ItemKind, _ type: String, id: String) -> SyncRecord {
            SyncRecord(item: .init(ItemSnapshot(item: ClipItem(id: id, kind: kind, text: "/etc/passwd", hash: "h"),
                                               representations: [Representation(index: 0, type: type, data: Data("x".utf8))], thumbnail: nil)))
        }
        try put("i-\(id)-5.pano", nil)
        try put("i-\(UUID().uuidString)-5.pano", snap(.text, Classifier.utf8, id: id))
        let file = UUID().uuidString, type = UUID().uuidString, future = UUID().uuidString
        try put("i-\(file)-5.pano", snap(.file, Classifier.fileURL, id: file))
        try put("i-\(type)-5.pano", snap(.text, "com.evil.type", id: type))
        try put("i-\(future)-\(Int64.max).pano", snap(.text, Classifier.utf8, id: future))
        try put("i-../../x-5.pano".replacingOccurrences(of: "/", with: "_"), nil)
        try put("not.txt", nil)
        try p.sync(p.a)
        #expect(try p.a.items().isEmpty)
    }

    @Test func oldDatabaseUpgrades() throws {
        let path = p.folder.appending(path: "eski.sqlite").path
        var db: OpaquePointer?
        sqlite3_open(path, &db)
        sqlite3_exec(db, """
            CREATE TABLE boards(id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL, pos REAL NOT NULL);
            CREATE TABLE items(id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT, text TEXT NOT NULL, chars INTEGER NOT NULL,
              app_id TEXT, app_name TEXT, created REAL NOT NULL, hash TEXT NOT NULL,
              board TEXT REFERENCES boards(id) ON DELETE CASCADE, pos REAL NOT NULL DEFAULT 0,
              width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0, link_title TEXT, ocr TEXT, search TEXT NOT NULL);
            INSERT INTO boards VALUES('B','Pano',1,1);
            INSERT INTO items(id,kind,text,chars,created,hash,search) VALUES('I','text','eski kayıt',10,100,'h','eski kayit');
            """, nil, nil, nil)
        sqlite3_close(db)
        for _ in 0..<2 {
            let s = try Store(path: path)
            #expect(try s.items().map(\.text) == ["eski kayıt"])
            #expect(try s.items()[0].version == 100_000)
            #expect(try s.boards()[0].isShared == false)
        }
        try add(try Store(path: path), "yeni")
    }
}

@Suite struct SyncServiceTests {
    /// Uygulamadaki düzen: arayüz kendi bağlantısından yazarken servis aynı dosyayı arka planda eşitler.
    @Test func twoAppsThroughOneFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "pano-servis-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let home = dir.appending(path: "Pano")
        let paths = ["a", "b"].map { dir.appending(path: "\($0).sqlite").path }
        let stores = try paths.map { try Store(path: $0) }
        let services = paths.map { SyncService(databasePath: $0) }
        services.forEach { $0.configure(home: home, history: true) }
        for n in 0..<60 { try add(stores[n % 2], "öğe \(n)") }
        func wait(_ ok: () throws -> Bool) async throws -> Bool {
            for _ in 0..<60 {
                services.forEach { $0.syncSoon() }
                try await Task.sleep(for: .milliseconds(250))
                if try ok() { return true }
            }
            return false
        }
        #expect(try await wait { try stores.allSatisfy { try $0.items().count == 60 } })

        // a panosunu paylaşır; b aynı hesabın diğer cihazı olarak kendiliğinden katılır
        let board = try stores[0].addBoard(name: "Ekip", color: 1)
        try stores[0].pin(try stores[0].items()[0].id, to: board.id)
        #expect(try await wait { try stores[1].boards().count == 1 })
        let shared = home.appending(path: SyncEngine.sharedFolderName).appending(path: "Ekip")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try stores[0].share(board: board.id, folder: try SyncService.bookmark(shared))
        #expect(try await wait { try stores[1].boards().first?.isShared == true && stores[1].items(board: board.id).count == 1 })
        #expect(try stores[0].items(board: board.id).count == 1)
        #expect(try stores.allSatisfy { try $0.items().count == 60 })
        services.forEach { $0.stop() }
    }
}
