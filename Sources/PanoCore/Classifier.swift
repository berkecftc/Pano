import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Ham pano verisini anlamlı bir öğeye çevirir.
public enum Classifier {
    public static let utf8 = "public.utf8-plain-text"
    public static let rtf = "public.rtf"
    public static let rtfd = "com.apple.flat-rtfd"
    public static let html = "public.html"
    public static let png = "public.png"
    public static let tiff = "public.tiff"
    public static let fileURL = "public.file-url"
    public static let url = "public.url"
    public static let color = "com.apple.cocoa.pasteboard.color"
    public static let pdf = "com.adobe.pdf"
    static let imageTypes = [png, "public.jpeg", "public.heic", "com.compuserve.gif", tiff, pdf]

    /// Geçmişe alınan türler. Uygulamaya özel türler okunmaz; bazıları okununca kaynağı yavaşlatır.
    public static let supported: Set<String> = Set(imageTypes + [utf8, rtf, rtfd, html, fileURL, url, "public.url-name", color])

    public static func classify(_ input: [Representation]) -> (item: ClipItem, representations: [Representation], image: Data?)? {
        var reps = input
        func first(_ type: String) -> Data? { reps.first { $0.type == type }?.data }

        // Dosyalar
        let paths = reps.filter { $0.type == fileURL }
            .compactMap { URL(dataRepresentation: $0.data, relativeTo: nil)?.standardizedFileURL.path }
        if !paths.isEmpty {
            let text = paths.joined(separator: "\n")
            return (ClipItem(kind: .file, text: text, hash: hash("file", Data(text.utf8))), reps.filter { $0.type == fileURL || $0.type == utf8 }, nil)
        }

        // Birden çok metin öğesi varsa satır satır birleştir
        var text = reps.filter { $0.type == utf8 }.map { String(decoding: $0.data, as: UTF8.self) }.joined(separator: "\n")
        if text.isEmpty, first(html) != nil || first(rtf) != nil || first(rtfd) != nil {
            text = richText(reps)?.string ?? ""
            if !text.isEmpty, !text.allSatisfy({ $0.isWhitespace || $0 == "\u{FFFC}" }) {
                reps.append(Representation(index: 0, type: utf8, data: Data(text.utf8)))
            } else {
                text = ""
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = first(url).map { String(decoding: $0, as: UTF8.self) }

        // Görsel: metin yoksa ya da metin yalnızca görselin adresiyse
        if let type = imageTypes.first(where: { first($0) != nil }), var data = first(type),
           trimmed.isEmpty || trimmed == urlString {
            if type == tiff, let converted = png(from: data) {
                data = converted
                reps.append(Representation(index: 0, type: png, data: converted))
            }
            reps.removeAll { $0.type == tiff }
            let size = pixelSize(data)
            let item = ClipItem(kind: .image, text: "", hash: hash("image", data), width: size.0, height: size.1)
            return (item, reps, data)
        }

        // Renk
        if let data = first(color), trimmed.isEmpty, let hex = hexColor(archived: data) {
            reps.append(Representation(index: 0, type: utf8, data: Data(hex.utf8)))
            return (ClipItem(kind: .color, text: hex, hash: hash("color", Data(hex.utf8))), reps, nil)
        }
        if trimmed.isEmpty, let urlString, !urlString.isEmpty {
            text = urlString
            reps.append(Representation(index: 0, type: utf8, data: Data(urlString.utf8)))
        } else if trimmed.isEmpty {
            return nil
        }

        let kind = textKind(text)
        // Metinle gelen önizleme görsellerini (Word, Excel) saklamaya gerek yok
        reps.removeAll { imageTypes.contains($0.type) }
        return (ClipItem(kind: kind, text: text, hash: hash("text", Data(text.utf8))), reps, nil)
    }

    public static func textKind(_ text: String) -> ItemKind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if parseHex(t) != nil { return .color }
        if isLink(t) { return .link }
        return .text
    }

    public static func isLink(_ t: String) -> Bool {
        guard t.count < 4096, !t.contains(where: \.isWhitespace), let u = URL(string: t), let scheme = u.scheme?.lowercased() else { return false }
        if scheme == "mailto" { return t.contains("@") }
        return ["http", "https", "ftp"].contains(scheme) && !(u.host ?? "").isEmpty
    }

    /// `#RGB`, `#RRGGBB` ve `#RRGGBBAA` biçimlerini çözer. Diyezsiz sayılar renk sayılmaz.
    public static func parseHex(_ t: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard t.hasPrefix("#") else { return nil }
        var s = String(t.dropFirst())
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, s.allSatisfy(\.isHexDigit), let v = UInt64(s, radix: 16) else { return nil }
        let full = s.count == 6 ? (v << 8 | 0xFF) : v
        func c(_ shift: UInt64) -> Double { Double((full >> shift) & 0xFF) / 255 }
        return (c(24), c(16), c(8), c(0))
    }

    private static func hexColor(archived data: Data) -> String? {
        #if os(macOS)
        guard let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data), let c = color.usingColorSpace(.sRGB) else { return nil }
        func v(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v(c.redComponent), v(c.greenComponent), v(c.blueComponent))
        #else
        return nil
        #endif
    }

    public static func richText(_ reps: [Representation]) -> NSAttributedString? {
        func first(_ type: String) -> Data? { reps.first { $0.type == type }?.data }
        if let d = first(rtfd), let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil) { return a }
        if let d = first(rtf), let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { return a }
        if let d = first(html) {
            // NSAttributedString'in HTML okuyucusu uzak kaynakları indirebildiği için etiketleri kendimiz temizliyoruz.
            return NSAttributedString(string: stripHTML(String(decoding: d, as: UTF8.self)))
        }
        return nil
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        for (pattern, with) in [("(?is)<(script|style|head)[^>]*>.*?</\\1>", ""), ("(?is)<!--.*?-->", ""),
                                ("(?i)<br\\s*/?>|</(p|div|li|tr|h[1-6])>", "\n"), ("<[^>]+>", "")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        for (e, c) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: e, with: c)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func pixelSize(_ data: Data) -> (Int, Int) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return (0, 0) }
        return (p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    public static func thumbnail(_ data: Data, maxSize: Int = 640) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        if let src = CGImageSourceCreateWithData(data as CFData, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
            return encode(cg)
        }
        return nil
    }

    static func png(from data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return encode(cg)
    }

    private static func encode(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    public static func hash(_ prefix: String, _ data: Data) -> String {
        var h = SHA256()
        h.update(data: Data(prefix.utf8))
        h.update(data: data)
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
