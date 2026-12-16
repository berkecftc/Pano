import PanoCore
import UIKit

/// `--demo` ile açılınca örnek veriler; gerçek depoya dokunmaz.
enum Demo {
    static func seed(_ library: Library) {
        func add(_ type: String, _ data: Data, _ minutes: Double) -> ClipItem? {
            guard let c = Classifier.classify([Representation(index: 0, type: type, data: data)]) else { return nil }
            var item = c.item
            item.created = Date().addingTimeInterval(-minutes * 60)
            return library.attempt { try library.store.add(item, c.representations, thumbnail: c.image.flatMap { Classifier.thumbnail($0) }) }
        }
        func text(_ s: String, _ minutes: Double) -> ClipItem? { add(Classifier.utf8, Data(s.utf8), minutes) }
        _ = text("Toplantı notları\n\n1. Yeni sürüm perşembe günü çıkıyor\n2. Ayşe tasarım dosyalarını paylaşacak", 1)
        let link = text("https://developer.apple.com/documentation/uikit/uipasteboard", 4)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).pngData { c in
            let g = CGGradient(colorsSpace: nil, colors: [UIColor.systemIndigo.cgColor, UIColor.systemPink.cgColor, UIColor.systemOrange.cgColor] as CFArray, locations: nil)!
            c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 600, y: 400), options: [])
            ("Fatura No 4821" as NSString).draw(at: CGPoint(x: 110, y: 170), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 50), .foregroundColor: UIColor.white])
        }
        if let i = add(Classifier.png, picture, 12) { library.attempt { try library.store.update(i.id) { $0.ocr = "Fatura No 4821" } } }
        let color = text("#0F766E", 35)
        let mail = text("Merhaba,\n\nMesajın için teşekkürler. Konuyu inceleyip yarın öğlene kadar dönüş yapacağım.", 180)
        _ = text("https://tr.wikipedia.org/wiki/Pano", 2900)
        for (name, c, item) in [("Faydalı bağlantılar", 5, link), ("E-posta şablonları", 3, mail), ("Marka renkleri", 1, color)] {
            if let b = library.attempt({ try library.store.addBoard(name: name, color: c) }), let item { library.attempt { try library.store.pin(item.id, to: b.id) } }
        }
    }
}
