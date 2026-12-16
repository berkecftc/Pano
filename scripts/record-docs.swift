// README görüntülerini kaydeder. Yalnızca verilen sürecin pencerelerini alır, masaüstünü değil.
// ffmpeg gerekir. Kullanım: record-docs <Pano ikilisi> <sahne> <çıktı.gif> <genişlik> <x> <y> <w> <h>   (ekran noktası, sol üst)
import AppKit
import ScreenCaptureKit

let a = CommandLine.arguments
let (binary, scene, out) = (a[1], a[2], a[3])
let width = Int(a[4])!
let crop = CGRect(x: Double(a[5])!, y: Double(a[6])!, width: Double(a[7])!, height: Double(a[8])!)
let fps = 12.0

func capture(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async -> CGImage? {
    await withCheckedContinuation { done in
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in done.resume(returning: image) }
    }
}

let app = Process()
app.executableURL = URL(fileURLWithPath: binary)
app.arguments = ["--demo", "--tour", scene]
try app.run()
try await Task.sleep(for: .milliseconds(1300))

let height = Int(Double(width) * crop.height / crop.width)
var frames: [(CGImage, Double)] = []
var last = Date()
while app.isRunning {
    let start = Date()
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let windows = content.windows.filter { $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer != 25 }
    if let display = content.displays.first, !windows.isEmpty {
        let c = SCStreamConfiguration()
        c.sourceRect = crop
        c.width = width
        c.height = height
        c.backgroundColor = .clear
        c.showsCursor = false
        if let image = await capture(SCContentFilter(display: display, including: windows), c) {
            let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let colors = [CGColor(srgbRed: 0.04, green: 0.31, blue: 0.36, alpha: 1), CGColor(srgbRed: 0.09, green: 0.64, blue: 0.6, alpha: 1)] as CFArray
            g.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors, locations: nil)!, start: .zero, end: CGPoint(x: width, y: height), options: [])
            g.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            if !frames.isEmpty { frames[frames.count - 1].1 = start.timeIntervalSince(last) }
            frames.append((g.makeImage()!, 1 / fps))
            last = start
        }
    }
    let rest = 1 / fps - Date().timeIntervalSince(start)
    if rest > 0 { try await Task.sleep(for: .seconds(rest)) }
}

// Kareleri ffmpeg ile ortak paletli GIF'e çevir
let dir = FileManager.default.temporaryDirectory.appending(path: "pano-kareler-\(app.processIdentifier)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var list = ""
for (n, frame) in frames.enumerated() {
    let name = String(format: "%04d.png", n)
    try NSBitmapImageRep(cgImage: frame.0).representation(using: .png, properties: [:])!.write(to: dir.appending(path: name))
    list += "file '\(name)'\nduration \(frame.1)\n"
}
try list.write(to: dir.appending(path: "liste.txt"), atomically: true, encoding: .utf8)
let ffmpeg = Process()
ffmpeg.executableURL = URL(fileURLWithPath: "/usr/bin/env")
ffmpeg.arguments = ["ffmpeg", "-v", "error", "-y", "-f", "concat", "-i", dir.appending(path: "liste.txt").path, "-vf",
                    "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle", "-loop", "0", out]
try ffmpeg.run()
ffmpeg.waitUntilExit()
try FileManager.default.removeItem(at: dir)
print("\(frames.count) kare, \(out)")
