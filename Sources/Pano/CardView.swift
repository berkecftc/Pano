import PanoCore
import QuickLookThumbnailing
import SwiftUI

extension NSColor {
    /// Koyu temada kart, panel zemininden bir ton açık durur.
    static let cardBackground = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.2, alpha: 1) : .white
    }
}

struct CardView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    let index: Int
    let size: CGSize
    @State private var title = ""
    @State private var dropTarget = false
    @FocusState private var titleFocused: Bool

    private var compact: Bool { size.height < 150 }
    private var selected: Bool { model.selection.contains(item.id) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            header
            CardBody(model: model, item: item, size: size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .cardBackground))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.08)))
        .padding(3)
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.accentColor, lineWidth: selected ? 3 : 0))
        .overlay(alignment: .leading) { if dropTarget { Capsule().fill(Color.accentColor).frame(width: 4).offset(x: -8) } }
        .overlay(alignment: .bottomTrailing) { badge }
        .contentShape(shape)
        .onDrag { drag() }
        .gesture(TapGesture(count: 2).onEnded {
            model.paster.paste([item], plain: NSEvent.modifierFlags.contains(.shift))
        })
        .simultaneousGesture(TapGesture().onEnded { model.click(item) })
        .modifier(Reordering(model: model, item: item, targeted: $dropTarget))
        .contextMenu { menu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title ?? item.kind.label), \(item.appName ?? ""), \(String(item.text.prefix(120)))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.paster.paste([item]) }
        .id(item.id)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if model.renamingItem == item.id {
                    TextField("Ad", text: $title)
                        .textFieldStyle(.plain).focused($titleFocused)
                        .onAppear { title = item.title ?? ""; DispatchQueue.main.async { titleFocused = true } }
                        .onSubmit { model.rename(item.id, title) }
                        .onChange(of: titleFocused) { old, new in if old, !new, model.renamingItem == item.id { model.rename(item.id, title) } }
                        .font(.system(size: 13, weight: .semibold))
                } else {
                    Text(item.title ?? item.kind.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                if !compact { Text(relative(item.created)).font(.system(size: 11)).opacity(0.9) }
            }
            Spacer(minLength: 4)
            if let icon = AppIcons.icon(item.appID) {
                Image(nsImage: icon).resizable().frame(width: compact ? 20 : 32, height: compact ? 20 : 32).help(item.appName ?? "")
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: compact ? 28 : 46)
        .background(AppIcons.color(item.appID))
    }

    @ViewBuilder private var badge: some View {
        if model.commandHeld, index < 9 {
            Text("⌘\(index + 1)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.black.opacity(0.75), in: Capsule()).padding(12)
        }
    }

    private func relative(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "az önce" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }

    private func drag() -> NSItemProvider {
        model.draggingID = item.id
        switch item.kind {
        case .file:
            if let path = item.filePaths.first, let p = NSItemProvider(contentsOf: URL(fileURLWithPath: path)) { return p }
        case .image:
            if let r = model.attempt({ try model.store.representations(item.id) })?.first(where: { NSImage.imageTypes.contains($0.type) }) {
                let p = NSItemProvider()
                p.suggestedName = item.title ?? "Görsel"
                p.registerDataRepresentation(forTypeIdentifier: r.type, visibility: .all) { @Sendable done in done(r.data, nil); return nil }
                return p
            }
        case .link:
            if let u = NSURL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) { return NSItemProvider(object: u) }
        default: break
        }
        return NSItemProvider(object: model.paster.text(of: item) as NSString)
    }

    @ViewBuilder private var menu: some View {
        let targets = model.targets(item)
        Button("Yapıştır") { model.paster.paste(targets) }
        Button("Düz Metin Olarak Yapıştır") { model.paster.paste(targets, plain: true) }
        Button("Kopyala") { model.paster.copy(targets) }
        Divider()
        if targets.count == 1 {
            Button("Önizle") { model.moveTo(item.id); model.preview.show(item) }
            if item.kind != .file { Button("Düzenle") { model.preview.edit(item) } }
            Button("Yeniden Adlandır") { model.renamingItem = item.id }
            if item.kind == .link || item.kind == .file { Button("Aç") { model.open(item) } }
            if item.kind == .file {
                Button("Finder’da Göster") {
                    model.bar.hide()
                    NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) })
                }
            }
            if item.kind == .image, let t = item.ocr {
                Button("Görseldeki Metni Kopyala") {
                    PasteboardIO.write([], to: model.monitor.pasteboard, plainText: t)
                    Toast.show("Metin kopyalandı", symbol: "text.viewfinder")
                }
            }
            Divider()
        }
        Menu("Sabitle") {
            ForEach(model.boards) { b in
                Button { model.pin(targets, to: b.id) } label: {
                    Image(nsImage: BoardColors.dot(b.color))
                    Text(b.name)
                }
            }
            if !model.boards.isEmpty { Divider() }
            Button("Yeni Pano…") { model.newBoard(pinning: targets) }
        }
        Button("Yığına Ekle") { model.stack.start(with: targets) }
        Divider()
        if let id = item.appID { Button("\(item.appName ?? id) Uygulamasını Yoksay") { model.ignoreApp(id) } }
        Button(targets.count == 1 ? "Sil" : "\(targets.count) Öğeyi Sil", role: .destructive) { model.delete(targets) }
    }
}

/// Panoların içinde kartları sürükleyerek sıralama.
private struct Reordering: ViewModifier {
    let model: AppModel
    let item: ClipItem
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        if let board = model.boardID, model.filter.isEmpty {
            content.onDrop(of: [.item, .text, .data], isTargeted: $targeted) { _ in
                defer { model.draggingID = nil }
                guard let id = model.draggingID, !id.hasPrefix("board:") else { return false }
                model.attempt { try model.store.move(id, before: item.id, in: board) }
                model.reload()
                return true
            }
        } else {
            content
        }
    }
}

struct CardBody: View {
    let model: AppModel
    let item: ClipItem
    let size: CGSize

    var body: some View {
        switch item.kind {
        case .text: text
        case .link: link
        case .image: image
        case .file: FileBody(item: item)
        case .color: color
        }
    }

    private var text: some View {
        Text(item.text.trimmingCharacters(in: .newlines))
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 24)
            .overlay(alignment: .bottom) { caption("\(item.charCount.formatted(.number.locale(Locale(identifier: "tr_TR")))) karakter") }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: 11)).foregroundStyle(.secondary).padding(.bottom, 7)
    }

    private var link: some View {
        let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines))
        let host = (url?.host ?? url?.scheme ?? "").replacingOccurrences(of: "www.", with: "")
        return VStack(spacing: 0) {
            ZStack {
                if let t = model.thumbnail(item) {
                    Color.clear.overlay(Image(nsImage: t).resizable().scaledToFill()).clipped()
                } else {
                    Rectangle().fill(AppIcons.color(item.appID).opacity(0.14))
                    Text(host.prefix(1).uppercased()).font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(AppIcons.color(item.appID).opacity(0.85))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.linkTitle ?? host).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private var image: some View {
        ZStack(alignment: .bottom) {
            if let t = model.thumbnail(item) {
                Color.clear.overlay(Image(nsImage: t).resizable().scaledToFill()).clipped()
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(verbatim: "\(item.width) × \(item.height)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule()).padding(.bottom, 8)
        }
    }

    private var color: some View {
        let c = Classifier.parseHex(item.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? (0.5, 0.5, 0.5, 1)
        let light = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.55
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
            .overlay(Text(item.text.uppercased()).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(light ? .black : .white))
    }
}

private struct FileBody: View {
    let item: ClipItem
    @State private var thumb: NSImage?

    var body: some View {
        let paths = item.filePaths
        let first = paths.first ?? ""
        let exists = FileManager.default.fileExists(atPath: first)
        VStack(spacing: 6) {
            Image(nsImage: thumb ?? NSWorkspace.shared.icon(forFile: first))
                .resizable().scaledToFit().frame(maxHeight: .infinity).opacity(exists ? 1 : 0.35)
            Text(paths.count == 1 ? (first as NSString).lastPathComponent : "\(paths.count) dosya")
                .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text(exists ? ((first as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : "Dosya taşınmış veya silinmiş")
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .padding(12)
        .task(id: first) {
            guard exists, paths.count == 1 else { return }
            let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: first), size: CGSize(width: 260, height: 200), scale: 2, representationTypes: .thumbnail)
            thumb = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
        }
    }
}
