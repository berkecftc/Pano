import AppKit
import PanoCore

/// `Pano --demo` için örnek geçmiş. Gerçek panoya dokunmaz.
enum DemoData {
    static func seed(_ model: AppModel) {
        func add(_ reps: [Representation], _ app: String, _ minutes: Double) -> ClipItem? {
            guard let c = Classifier.classify(reps) else { return nil }
            var item = c.item
            item.appID = app
            item.appName = AppIcons.name(app)
            item.created = Date().addingTimeInterval(-minutes * 60)
            return model.attempt { try model.store.add(item, c.representations, thumbnail: c.image.flatMap { Classifier.thumbnail($0) }) }
        }
        func text(_ s: String) -> [Representation] { [Representation(index: 0, type: Classifier.utf8, data: Data(s.utf8))] }

        _ = add(text("Toplantı notları\n\n1. Yeni sürüm perşembe günü çıkıyor\n2. Ayşe tasarım dosyalarını paylaşacak\n3. Test listesi güncellenecek"), "com.apple.Notes", 0.2)
        let link = add(text("https://developer.apple.com/documentation/appkit/nspasteboard"), "com.apple.Safari", 4)
        if let image = add([Representation(index: 0, type: Classifier.png, data: picture())], "com.apple.Preview", 12),
           !CommandLine.arguments.contains("--selftest") {
            model.attempt { try model.store.update(image.id) { $0.ocr = "Fatura No 4821" } }
        }
        let color = add(text("#0F766E"), "com.apple.DigitalColorMeter", 35)
        _ = add([Representation(index: 0, type: Classifier.fileURL, data: URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist").dataRepresentation)], "com.apple.finder", 60)
        let mail = add(text("Merhaba,\n\nMesajın için teşekkürler. Konuyu inceleyip yarın öğlene kadar dönüş yapacağım.\n\nİyi çalışmalar"), "com.apple.mail", 180)
        _ = add(text("func greet(_ name: String) -> String {\n    \"Merhaba, \\(name)!\"\n}"), "com.apple.dt.Xcode", 1500)
        _ = add(text("https://tr.wikipedia.org/wiki/Pano"), "com.apple.Safari", 2900)
        for (name, c, item) in [("Faydalı bağlantılar", 5, link), ("E-posta şablonları", 3, mail), ("Marka renkleri", 1, color)] {
            if let b = model.attempt({ try model.store.addBoard(name: name, color: c) }), let item { model.attempt { try model.store.pin(item.id, to: b.id) } }
        }
        model.reload(select: .first)
    }

    private static func picture() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(colors: [.systemIndigo, .systemPink, .systemOrange])!.draw(in: NSRect(x: 0, y: 0, width: 1200, height: 800), angle: 60)
        ("Fatura No 4821" as NSString).draw(at: NSPoint(x: 240, y: 350), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 96), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
}
