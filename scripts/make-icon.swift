// Uygulama ikonunu çizer: swift make-icon.swift <çıktı.iconset>
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func rgb(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: rgb(0x0B4F5C), ending: rgb(0x17A398))!.draw(in: body, angle: 90)
    body.addClip()

    // Yelpaze gibi açılan üç kart
    let cards: [(CGFloat, Int, Int)] = [(20, 0xFFB703, 0xFFE3A0), (6, 0xFB6F5C, 0xFFD3CB), (-8, 0x12343B, 0xFFFFFF)]
    for (angle, head, paper) in cards {
        cg.saveGState()
        cg.translateBy(x: 560, y: 250)
        cg.rotate(by: angle * .pi / 180)
        cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 36, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        let r = NSRect(x: -190, y: 0, width: 380, height: 480)
        let card = NSBezierPath(roundedRect: r, xRadius: 56, yRadius: 56)
        rgb(paper).setFill()
        card.fill()
        cg.setShadow(offset: .zero, blur: 0)
        card.addClip()
        rgb(head).setFill()
        NSRect(x: -190, y: 360, width: 380, height: 120).fill()
        if angle < 0 {
            rgb(0xC9D6D8).setFill()
            for (y, w) in [(270, 280), (196, 280), (122, 170)] as [(CGFloat, CGFloat)] {
                NSBezierPath(roundedRect: NSRect(x: -140, y: y, width: w, height: 34), xRadius: 17, yRadius: 17).fill()
            }
        }
        cg.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
