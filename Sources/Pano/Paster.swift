import AppKit
import ApplicationServices
import PanoCore
import SwiftUI

/// Seçilen öğeleri sistem panosuna yazar ve öndeki uygulamaya yapıştırır.
final class Paster {
    unowned let model: AppModel
    init(model: AppModel) { self.model = model }

    static var canPasteDirectly: Bool { AXIsProcessTrusted() }

    static func requestAccess() { Permission.shared.request() }

    func text(of item: ClipItem) -> String {
        if item.kind == .image { return item.ocr ?? "" }
        return model.attempt { try model.store.fullText(item.id) } ?? item.text
    }

    /// Yazılacak bir şey yoksa (ör. metin içermeyen görsel düz metin olarak istenirse) false.
    @discardableResult
    func write(_ items: [ClipItem], plain: Bool = false) -> Bool {
        let pb = model.monitor.pasteboard
        if items.count == 1, !plain {
            guard let reps = model.attempt({ try model.store.representations(items[0].id) }), !reps.isEmpty else { return false }
            PasteboardIO.write(reps, to: pb)
            return true
        }
        if !plain, items.allSatisfy({ $0.kind == .file || $0.kind == .image }) {
            // Her öğeyi ayrı pano öğesi olarak yaz
            var all: [Representation] = []
            for item in items {
                let base = (all.map(\.index).max() ?? -1) + 1
                all += (model.attempt { try model.store.representations(item.id) } ?? []).map {
                    Representation(index: base + $0.index, type: $0.type, data: $0.data)
                }
            }
            PasteboardIO.write(all, to: pb)
            return !all.isEmpty
        }
        let joined = items.map(text).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !joined.isEmpty else { return false }
        PasteboardIO.write([], to: pb, plainText: joined)
        return true
    }

    func copy(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        if write(items) { Toast.show(items.count == 1 ? "Kopyalandı" : "\(items.count) öğe kopyalandı", symbol: "doc.on.doc.fill") }
    }

    func paste(_ items: [ClipItem], plain: Bool = false) {
        guard !items.isEmpty else { return }
        guard write(items, plain: plain) else { return Toast.show("Bu öğede metin yok", symbol: "textformat") }
        model.preview.close()
        model.bar.hide()
        guard Prefs.shared.directPaste, Self.canPasteDirectly else {
            return Toast.show("Kopyalandı, ⌘V ile yapıştır", symbol: "doc.on.doc.fill")
        }
        Task {
            // Panel kapanınca önceki uygulamanın penceresi klavye odağını geri alsın
            try? await Task.sleep(for: .milliseconds(80))
            Keyboard.whenModifiersReleased { Keyboard.press("v") }
        }
    }
}

/// Ekranın altında kısa süre beliren bilgi.
enum Toast {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(_ text: String, symbol: String) {
        generation += 1
        let mine = generation
        panel?.orderOut(nil)
        let host = NSHostingView(rootView:
            Label(text, systemImage: symbol)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .panelBackground(radius: 20)
                .padding(8)
                .fixedSize())
        let size = host.fittingSize
        let p = FloatingPanel(rect: NSRect(origin: .zero, size: size))
        p.ignoresMouseEvents = true
        p.contentView = host
        let screen = NSScreen.underMouse.frame
        let lift = NSApp.windows.contains { $0.identifier == BarController.identifier && $0.isVisible } ? Prefs.shared.panelHeight + 20 : 90
        p.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + lift))
        p.orderFrontRegardless()
        panel = p
        NSAccessibility.post(element: p, notification: .announcementRequested, userInfo: [.announcement: text])
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if generation == mine { p.orderOut(nil); panel = nil }
        }
    }
}

/// Odağı öndeki uygulamadan almadan üstte duran pencere.
final class FloatingPanel: NSPanel {
    var allowsKey = false

    init(rect: NSRect) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

extension NSScreen {
    static var underMouse: NSScreen {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens[0]
    }
}

extension View {
    @ViewBuilder func panelBackground(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.18)))
        }
    }
}
