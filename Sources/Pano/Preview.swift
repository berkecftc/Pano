import AppKit
import PanoCore
import Quartz
import SwiftUI
import WebKit

/// Panelin üstünde açılan önizleme ve düzenleyici.
@Observable
final class PreviewController: NSObject, NSWindowDelegate {
    enum Mode { case view, edit }
    @ObservationIgnored unowned let model: AppModel
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored weak var textView: NSTextView?
    var item: ClipItem?
    var mode = Mode.view
    /// Düzenlemede değiştirilen görsel.
    var editedImage: Data?

    init(model: AppModel) { self.model = model }

    var isVisible: Bool { panel?.isVisible ?? false }
    var isKey: Bool { panel?.isKeyWindow ?? false }
    var isEditing: Bool { isVisible && mode == .edit }

    func toggle(_ i: ClipItem) { isVisible ? close() : show(i) }

    func show(_ i: ClipItem) {
        item = i
        mode = .view
        present(key: false)
    }

    func edit(_ i: ClipItem) {
        guard i.kind != .file else { return Toast.show("Dosyalar Pano içinde düzenlenemez", symbol: "doc") }
        item = i
        mode = .edit
        editedImage = nil
        present(key: true)
        focusText()
    }

    func newText() {
        item = nil
        mode = .edit
        editedImage = nil
        present(key: true)
        focusText()
    }

    /// Önizleme açıkken seçim değişirse onu izler.
    func follow(_ i: ClipItem?) {
        guard isVisible, mode == .view else { return }
        if let i { item = i } else { close() }
    }

    func close() {
        guard isVisible else { return }
        let wasKey = isKey
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        mode = .view
        if wasKey, model.bar.isVisible { model.bar.panel.makeKeyAndOrderFront(nil) }
    }

    func closeUnlessEditing() { if !isEditing { close() } }

    private func focusText() {
        DispatchQueue.main.async { [self] in if let textView { panel?.makeFirstResponder(textView) } }
    }

    private func present(key: Bool) {
        let screen = model.bar.isVisible ? (model.bar.panel.screen ?? .underMouse) : .underMouse
        let bottom = model.bar.isVisible ? model.bar.panel.frame.maxY + 10 : screen.frame.midY - 230
        let room = screen.visibleFrame.maxY - bottom - 10
        let size = NSSize(width: min(720, screen.frame.width - 40), height: min(480, max(260, room)))
        panel?.orderOut(nil)
        let p = FloatingPanel(rect: NSRect(x: screen.frame.midX - size.width / 2, y: bottom, width: size.width, height: size.height))
        p.allowsKey = key
        p.title = key ? "Düzenle" : "Önizleme"
        p.delegate = self
        p.contentView = NSHostingView(rootView: PreviewView(controller: self))
        panel = p
        if key { p.makeKeyAndOrderFront(nil) } else { p.orderFrontRegardless() }
    }

    /// Düzenleyiciden başka bir uygulamaya geçilirse paneli gizle, düzenleyiciyi kaydedilmemiş içerikle açık bırak.
    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [self] in
            if isEditing, !isKey, !model.bar.panel.isKeyWindow, !model.bar.suspendAutoHide { model.bar.hide() }
        }
    }

    // MARK: Kaydetme

    func save() {
        if item?.kind == .image { return saveImage() }
        guard let textView, let storage = textView.textStorage else { return }
        let text = storage.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Toast.show("Boş öğe kaydedilmez", symbol: "textformat") }
        var reps = [Representation(index: 0, type: Classifier.utf8, data: Data(text.utf8))]
        if RichText.hasFormatting(storage), let rtf = storage.rtf(from: NSRange(location: 0, length: storage.length)) {
            reps.insert(Representation(index: 0, type: Classifier.rtf, data: rtf), at: 0)
        }
        let kind = Classifier.textKind(text)
        let hash = Classifier.hash("text", Data(text.utf8))
        var saved = item?.id
        if let item {
            model.attempt {
                try model.store.update(item.id, representations: reps) {
                    $0.kind = kind
                    $0.hash = hash
                    if $0.text != text { $0.linkTitle = nil }
                    $0.text = text
                }
            }
        } else {
            let new = ClipItem(kind: kind, text: text, appID: Bundle.main.bundleIdentifier, appName: "Pano", hash: hash)
            saved = model.attempt { try model.store.add(new, reps) }?.id
            if let saved, let board = model.boardID { model.pin([new].map { var n = $0; n.id = saved; return n }, to: board) }
        }
        finish(saved)
    }

    private func saveImage() {
        if let item, let data = editedImage {
            let size = Classifier.pixelSize(data)
            model.attempt {
                try model.store.update(item.id, representations: [Representation(index: 0, type: Classifier.png, data: data)],
                                       thumbnail: Classifier.thumbnail(data)) {
                    $0.width = size.0
                    $0.height = size.1
                    $0.hash = Classifier.hash("image", data)
                }
            }
            model.forgetThumbnail(item.id)
        }
        finish(item?.id)
    }

    private func finish(_ id: String?) {
        close()
        model.reload()
        if let id, model.items.contains(where: { $0.id == id }) { model.moveTo(id) }
        Toast.show("Kaydedildi", symbol: "checkmark")
    }

    func imageData(_ i: ClipItem) -> Data? {
        editedImage ?? model.attempt { try model.store.representations(i.id) }?.first { NSImage.imageTypes.contains($0.type) }?.data
    }

    func rotate() {
        guard let item, let data = imageData(item), let src = NSBitmapImageRep(data: data)?.cgImage,
              let ctx = CGContext(data: nil, width: src.height, height: src.width, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.translateBy(x: 0, y: CGFloat(src.width))
        ctx.rotate(by: -.pi / 2)
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: src.width, height: src.height))
        editedImage = ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

struct PreviewView: View {
    @Bindable var controller: PreviewController
    private var model: AppModel { controller.model }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if controller.mode == .edit { editBar } else { viewBar }
            }
            .frame(height: 46).padding(.horizontal, 14)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding([.horizontal, .bottom], 10)
        }
        .panelBackground(radius: 24)
    }

    @ViewBuilder private var viewBar: some View {
        if let item = controller.item {
            Label(item.title ?? item.linkTitle ?? item.kind.label, systemImage: item.kind.symbol).font(.headline).lineLimit(1)
            Text([item.appName, item.created.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "tr_TR")))]
                .compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if item.kind == .link || item.kind == .file { Button("Aç") { model.open(item) } }
            if item.kind != .file { Button("Düzenle") { controller.edit(item) }.help("⌘E") }
            Button("Yapıştır") { model.paster.paste([item]) }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private var editBar: some View {
        Button("Vazgeç") { controller.close() }.keyboardShortcut(.cancelAction)
        Spacer()
        if controller.item?.kind == .image {
            Button { controller.rotate() } label: { Label("Döndür", systemImage: "rotate.right") }
        } else {
            styleButton("bold", "Kalın", "b") { RichText.toggleTrait(.boldFontMask, $0) }
            styleButton("italic", "İtalik", "i") { RichText.toggleTrait(.italicFontMask, $0) }
            styleButton("underline", "Altı çizili", "u") { RichText.toggleLine(.underlineStyle, $0) }
            styleButton("strikethrough", "Üstü çizili", "x") { RichText.toggleLine(.strikethroughStyle, $0) }
        }
        Spacer()
        Button("Kaydet") { controller.save() }.buttonStyle(.borderedProminent).keyboardShortcut("s")
    }

    private func styleButton(_ symbol: String, _ name: String, _ key: KeyEquivalent, _ action: @escaping (NSTextView) -> Void) -> some View {
        Button { if let t = controller.textView { action(t) } } label: { Image(systemName: symbol).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
            .keyboardShortcut(key, modifiers: key == "x" ? [.command, .shift] : .command)
    }

    @ViewBuilder private var content: some View {
        if controller.mode == .edit, controller.item?.kind != .image {
            TextEditorView(controller: controller, item: controller.item, editable: true)
        } else if let item = controller.item {
            switch item.kind {
            case .text: TextEditorView(controller: controller, item: item, editable: false).id(item.id)
            case .link: WebPreview(address: item.text)
            case .image:
                if let data = controller.imageData(item), let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().padding(8)
                }
            case .file: FilePreview(path: item.filePaths.first ?? "")
            case .color: ColorPreview(model: model, item: item)
            }
        }
    }
}

struct ColorPreview: View {
    let model: AppModel
    let item: ClipItem

    var body: some View {
        let c = Classifier.parseHex(item.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? (0, 0, 0, 1)
        let ns = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        func n(_ v: Double, _ scale: Double) -> Int { Int((v * scale).rounded()) }
        let maxV = max(c.r, c.g, c.b), minV = min(c.r, c.g, c.b), l = (maxV + minV) / 2
        let s = maxV == minV ? 0 : (maxV - minV) / (1 - abs(2 * l - 1))
        let formats = [
            item.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "rgb(\(n(c.r, 255)), \(n(c.g, 255)), \(n(c.b, 255)))",
            "hsl(\(n(ns.hueComponent, 360)), \(n(s, 100))%, \(n(l, 100))%)",
        ]
        return HStack(spacing: 0) {
            Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(formats, id: \.self) { f in
                    HStack {
                        Text(f).font(.system(size: 14, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("Kopyala") {
                            PasteboardIO.write([], to: model.monitor.pasteboard, plainText: f)
                            Toast.show("Kopyalandı", symbol: "doc.on.doc.fill")
                        }
                    }
                }
            }
            .padding(20).frame(width: 330)
        }
    }
}

enum RichText {
    static let base = NSFont.systemFont(ofSize: 14)

    static func toggleTrait(_ trait: NSFontTraitMask, _ t: NSTextView) {
        let fm = NSFontManager.shared
        func flip(_ font: NSFont, off: Bool) -> NSFont { off ? fm.convert(font, toNotHaveTrait: trait) : fm.convert(font, toHaveTrait: trait) }
        let range = t.selectedRange()
        guard range.length > 0, let s = t.textStorage else {
            let font = t.typingAttributes[.font] as? NSFont ?? base
            t.typingAttributes[.font] = flip(font, off: fm.traits(of: font).contains(trait))
            return
        }
        let first = s.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? base
        let off = fm.traits(of: first).contains(trait)
        guard t.shouldChangeText(in: range, replacementString: nil) else { return }
        s.enumerateAttribute(.font, in: range) { v, r, _ in s.addAttribute(.font, value: flip(v as? NSFont ?? base, off: off), range: r) }
        t.didChangeText()
    }

    static func toggleLine(_ key: NSAttributedString.Key, _ t: NSTextView) {
        let range = t.selectedRange()
        guard range.length > 0, let s = t.textStorage else {
            let on = (t.typingAttributes[key] as? Int ?? 0) != 0
            t.typingAttributes[key] = on ? nil : NSUnderlineStyle.single.rawValue
            return
        }
        let on = (s.attribute(key, at: range.location, effectiveRange: nil) as? Int ?? 0) != 0
        guard t.shouldChangeText(in: range, replacementString: nil) else { return }
        if on { s.removeAttribute(key, range: range) } else { s.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range) }
        t.didChangeText()
    }

    /// Düz metin olarak açılıp biçim eklenmemiş içerik için RTF üretme.
    static func hasFormatting(_ s: NSAttributedString) -> Bool {
        var found = false
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { a, _, stop in
            if (a[.font] as? NSFont).map({ $0 != base }) ?? false || a[.underlineStyle] != nil || a[.strikethroughStyle] != nil
                || a[.link] != nil || a[.attachment] != nil || a[.backgroundColor] != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}

struct TextEditorView: NSViewRepresentable {
    let controller: PreviewController
    let item: ClipItem?
    let editable: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let t = scroll.documentView as! NSTextView
        t.isEditable = editable
        t.isRichText = true
        t.allowsUndo = true
        t.usesFontPanel = false
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.textContainerInset = NSSize(width: 14, height: 14)
        let plain: [NSAttributedString.Key: Any] = [.font: RichText.base, .foregroundColor: NSColor.textColor]
        t.typingAttributes = plain
        if let item {
            let reps = controller.model.attempt { try controller.model.store.representations(item.id) } ?? []
            let hasRich = reps.contains { $0.type == Classifier.rtf || $0.type == Classifier.rtfd }
            if hasRich, let rich = Classifier.richText(reps) {
                // Zengin metnin kendi renkleri açık zemin varsayar
                scroll.appearance = NSAppearance(named: .aqua)
                t.textStorage?.setAttributedString(rich)
            } else {
                t.textStorage?.setAttributedString(NSAttributedString(string: controller.model.paster.text(of: item), attributes: plain))
            }
        }
        if editable { controller.textView = t }
        return scroll
    }

    func updateNSView(_ v: NSScrollView, context: Context) {}
}

struct WebPreview: NSViewRepresentable {
    let address: String

    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        return WKWebView(frame: .zero, configuration: c)
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        guard context.coordinator.loaded != address else { return }
        context.coordinator.loaded = address
        guard let u = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(u.scheme?.lowercased()) else { return }
        v.load(URLRequest(url: u))
    }

    final class Coordinator { var loaded = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

struct FilePreview: NSViewRepresentable {
    let path: String
    func makeNSView(context: Context) -> QLPreviewView { QLPreviewView(frame: .zero, style: .compact)! }
    func updateNSView(_ v: QLPreviewView, context: Context) {
        let url = NSURL(fileURLWithPath: path)
        if (v.previewItem as? NSURL) != url { v.previewItem = url }
    }
    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}
