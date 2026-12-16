import AppKit
import Testing
@testable import PanoCore

func reps(_ s: String) -> [Representation] { [Representation(index: 0, type: Classifier.utf8, data: Data(s.utf8))] }

@discardableResult
func add(_ store: Store, _ s: String, app: String? = nil, at date: Date = Date()) throws -> ClipItem {
    let c = Classifier.classify(reps(s))!
    var item = c.item
    item.appID = app
    item.appName = app
    item.created = date
    return try store.add(item, c.representations)
}

@Suite struct ClassifierTests {
    @Test(arguments: [
        ("https://example.com/a?b=c", ItemKind.link), ("  https://example.com\n", .link), ("https://a.com ve https://b.com", .text),
        ("#FF8800", .color), ("#f80", .color), ("#FF880080", .color), ("#etiket", .text), ("123456", .text), ("http://", .text),
        ("merhaba dünya", .text), ("file:///etc/hosts", .text),
    ]) func textKinds(_ input: String, _ kind: ItemKind) { #expect(Classifier.textKind(input) == kind) }

    @Test func emptyIsIgnored() {
        #expect(Classifier.classify([]) == nil)
        #expect(Classifier.classify(reps("  \n ")) == nil)
    }

    @Test func multipleFiles() {
        let r = ["/tmp/a b.txt", "/tmp/ş.txt"].enumerated().map {
            Representation(index: $0.offset, type: Classifier.fileURL, data: URL(fileURLWithPath: $0.element).dataRepresentation)
        }
        let c = Classifier.classify(r)!
        #expect(c.item.kind == .file)
        #expect(c.item.filePaths.map { ($0 as NSString).lastPathComponent } == ["a b.txt", "ş.txt"])
        #expect(c.representations.count == 2)
    }

    @Test func tiffBecomesPNG() {
        let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let c = Classifier.classify([Representation(index: 0, type: Classifier.tiff, data: bmp.tiffRepresentation!)])!
        #expect(c.item.kind == .image)
        #expect((c.item.width, c.item.height) == (40, 20))
        #expect(c.representations.map(\.type) == [Classifier.png])
        #expect(Classifier.thumbnail(c.image!) != nil)
    }

    @Test func htmlOnlyGetsPlainText() {
        let c = Classifier.classify([Representation(index: 0, type: Classifier.html, data: Data("<style>x{}</style><p>Bir &amp; iki</p>".utf8))])!
        #expect(c.item.text == "Bir & iki")
        #expect(c.representations.contains { $0.type == Classifier.utf8 })
    }
}

@Suite struct StoreTests {
    let store = try! Store(path: ":memory:")

    @Test func duplicateMovesToTop() throws {
        let first = try add(store, "bir", at: Date(timeIntervalSince1970: 1))
        try add(store, "iki", at: Date(timeIntervalSince1970: 2))
        try store.update(first.id) { $0.title = "Ad" }
        try add(store, "bir", at: Date(timeIntervalSince1970: 3))
        let items = try store.items()
        #expect(items.map(\.text) == ["bir", "iki"])
        #expect(items[0].title == "Ad")
        #expect(try store.representations(items[0].id).count == 1)
    }

    @Test func turkishSearch() throws {
        try add(store, "IŞIK ve İstanbul")
        try add(store, "çay 100% hazır")
        #expect(try store.items(filter: Filter(query: "ışık istanbul")).count == 1)
        #expect(try store.items(filter: Filter(query: "ISIK")).count == 1)
        #expect(try store.items(filter: Filter(query: "cay")).count == 1)
        #expect(try store.items(filter: Filter(query: "100%")).count == 1)
        #expect(try store.items(filter: Filter(query: "%")).count == 1)
        #expect(try store.items(filter: Filter(query: "yok")).isEmpty)
    }

    @Test func filters() throws {
        try add(store, "https://a.com", app: "safari")
        try add(store, "not", app: "notes", at: Date(timeIntervalSinceNow: -10 * 86400))
        #expect(try store.items(filter: Filter(kind: .link)).count == 1)
        #expect(try store.items(filter: Filter(appID: "notes")).map(\.text) == ["not"])
        #expect(try store.items(filter: Filter(date: .today)).map(\.text) == ["https://a.com"])
        #expect(try store.items(filter: Filter(date: .month)).count == 2)
        #expect(try store.items(filter: Filter(kind: .link, appID: "notes")).isEmpty)
    }

    @Test func pinsSurviveHistory() throws {
        let item = try add(store, "şablon", at: Date(timeIntervalSince1970: 1))
        let board = try store.addBoard(name: "İş", color: 0)
        #expect(try store.pin(item.id, to: board.id))
        #expect(try !store.pin(item.id, to: board.id))
        #expect(try store.items(filter: Filter(query: "sablon")).count == 1)
        try store.prune(olderThan: Date())
        #expect(try store.items().isEmpty)
        #expect(try store.items(board: board.id).count == 1)
        try store.clearHistory()
        let pinned = try store.items(board: board.id)[0]
        #expect(try store.representations(pinned.id).first?.data == Data("şablon".utf8))
        try store.deleteBoard(board.id)
        #expect(try store.items(filter: Filter(query: "sablon")).isEmpty)
    }

    @Test func boardReorder() throws {
        let b = try store.addBoard(name: "b", color: 0)
        for s in ["c", "b", "a"] { try store.pin(try add(store, s).id, to: b.id) }
        var items = try store.items(board: b.id)
        #expect(items.map(\.text) == ["a", "b", "c"])
        try store.move(items[2].id, before: items[0].id, in: b.id)
        items = try store.items(board: b.id)
        #expect(items.map(\.text) == ["c", "a", "b"])
    }

    @Test func deleteAndUndo() throws {
        let long = String(repeating: "uzun ", count: 2000)
        let item = try add(store, long)
        #expect(try store.items()[0].text.count == 1500)
        #expect(try store.items()[0].charCount == long.count)
        let snaps = try store.delete([item.id])
        #expect(try store.items().isEmpty)
        try store.restore(snaps)
        #expect(try store.fullText(item.id) == long)
        #expect(try store.items()[0].charCount == long.count)
    }

    @Test func textWithNulSurvives() throws {
        let item = try add(store, "a\0b")
        #expect(try store.fullText(item.id) == "a\0b")
    }
}

@Suite struct PasteboardTests {
    @Test func roundTrip() {
        let pb = NSPasteboard(name: .init("pano.test.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("selam", forType: .string)
        #expect(PasteboardIO.verdict(pb) == .capture)
        let r = PasteboardIO.read(pb)
        PasteboardIO.write(r, to: pb)
        #expect(PasteboardIO.verdict(pb) == .own)
        #expect(pb.string(forType: .string) == "selam")
        pb.clearContents()
        pb.setString("parola", forType: .string)
        pb.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        #expect(PasteboardIO.verdict(pb) == .confidential)
    }
}
