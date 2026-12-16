import AppKit
import SwiftUI

/// Uygulama simgeleri ve kart başlığında kullanılan, simgeden çıkarılan renk.
enum AppIcons {
    private static var icons: [String: NSImage] = [:]
    private static var colors: [String: Color] = [:]
    static let neutral = Color(red: 0.36, green: 0.40, blue: 0.48)

    static func url(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    static func name(_ id: String) -> String {
        url(id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }

    static func icon(_ id: String?) -> NSImage? {
        guard let id else { return nil }
        if let i = icons[id] { return i }
        guard let path = url(id)?.path else { return nil }
        let i = NSWorkspace.shared.icon(forFile: path)
        icons[id] = i
        return i
    }

    static func color(_ id: String?) -> Color {
        guard let id else { return neutral }
        if let c = colors[id] { return c }
        let c = icon(id).flatMap(dominant) ?? neutral
        colors[id] = c
        return c
    }

    /// Doygunluğa göre ağırlıklı en baskın ton. Beyaz yazı okunabilsin diye koyulaştırılır.
    private static func dominant(_ image: NSImage) -> Color? {
        let n = 32
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        var buckets = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 18)
        for y in 0..<n {
            for x in 0..<n {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.6 else { continue }
                let s = c.saturationComponent, v = c.brightnessComponent
                guard s > 0.25, v > 0.2 else { continue }
                let w = s * v
                let i = min(17, Int(c.hueComponent * 18))
                buckets[i].w += w
                buckets[i].r += c.redComponent * w
                buckets[i].g += c.greenComponent * w
                buckets[i].b += c.blueComponent * w
            }
        }
        guard let top = buckets.max(by: { $0.w < $1.w }), top.w > 12 else { return nil }
        var (r, g, b) = (top.r / top.w, top.g / top.w, top.b / top.w)
        // Sarı koyulaşınca zeytin yeşiline döner; kehribara kaydır
        let mixed = NSColor(deviceRed: r, green: g, blue: b, alpha: 1)
        if (0.09...0.19).contains(mixed.hueComponent) {
            let amber = NSColor(deviceHue: 0.095, saturation: 0.95, brightness: 0.95, alpha: 1)
            (r, g, b) = (amber.redComponent, amber.greenComponent, amber.blueComponent)
        }
        func luminance() -> Double {
            func l(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b)
        }
        // 4,5:1 karşıtlık
        while luminance() > 0.183 { r *= 0.96; g *= 0.96; b *= 0.96 }
        return Color(red: r, green: g, blue: b)
    }
}

enum BoardColors {
    static let all: [(name: String, color: Color)] = [
        ("Kırmızı", .red), ("Turuncu", .orange), ("Sarı", .yellow), ("Yeşil", .green),
        ("Turkuaz", .teal), ("Mavi", .blue), ("Mor", .purple), ("Pembe", .pink), ("Gri", .gray),
    ]
    static func color(_ i: Int) -> Color { all[((i % all.count) + all.count) % all.count].color }

    /// Menülerde SwiftUI şekilleri çizilmediği için hazır görsel.
    static func dot(_ i: Int) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(color(i)).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}
