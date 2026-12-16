import AppKit
import PanoCore
import SwiftUI

/// Yapıştırma yığını: kopyalananları toplar, her ⌘V'de sıradakini panoya koyar.
@Observable
final class StackController {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var keyMonitor: Any?
    private(set) var items: [ClipItem] = []
    private(set) var isActive = false
    var plain = false { didSet { load() } }
    /// Açıkken son kopyalanan ilk yapıştırılır.
    private(set) var newestFirst = false
    private var removed: (item: ClipItem, index: Int)?
    var canUndo: Bool { removed != nil }

    /// Genel kısayol: etkin değilse öndeki uygulamadaki seçimi kopyalayıp yığını başlatır.
    func toggleFromShortcut() {
        guard let model else { return }
        if model.bar.isVisible { return startFromBar() }
        if isActive { return close() }
        start(with: [])
        if Paster.canPasteDirectly { Keyboard.whenModifiersReleased { Keyboard.press("c") } }
    }

    func startFromBar() {
        guard let model else { return }
        // Yalnızca ilk kart kendiliğinden seçiliyse boş yığınla başla
        let chosen = model.selection.count > 1 ? model.selectedItems : []
        start(with: chosen)
    }

    func start(with new: [ClipItem]) {
        model?.bar.hide()
        if !isActive {
            isActive = true
            items = []
            removed = nil
            // Her ⌘V'den sonra sıradakine geç
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard e.charactersIgnoringModifiers?.lowercased() == "v",
                      e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, !e.isARepeat else { return }
                MainActor.assumeIsolated { self?.pasted() }
            }
            present()
        }
        add(new)
        if !Paster.canPasteDirectly, !Prefs.isDemo { Paster.requestAccess() }
    }

    func add(_ new: [ClipItem]) {
        guard !new.isEmpty else { return }
        if newestFirst { items.insert(contentsOf: new.reversed(), at: 0) } else { items += new }
        load()
    }

    /// Sıradaki öğeyi sistem panosuna yazar.
    private func load() {
        guard isActive, let first = items.first else { return }
        model?.paster.write([first], plain: plain)
    }

    private func pasted() {
        let synthetic = Date().timeIntervalSince(Keyboard.lastSynthetic) < 0.5
        Task {
            // Öndeki uygulama panoyu okumayı bitirsin
            try? await Task.sleep(for: .milliseconds(350))
            guard isActive, !items.isEmpty else { return }
            if synthetic { return load() }
            removed = (items.removeFirst(), 0)
            if items.isEmpty { close() } else { load() }
        }
    }

    func pasteAll() {
        guard let model, !items.isEmpty else { return }
        let all = items
        close()
        model.paster.paste(all, plain: plain)
    }

    func remove(_ item: ClipItem) {
        guard let i = items.firstIndex(of: item) else { return }
        removed = (items.remove(at: i), i)
        load()
    }

    func undo() {
        guard let r = removed else { return }
        items.insert(r.item, at: min(r.index, items.count))
        removed = nil
        load()
    }

    func move(_ from: IndexSet, _ to: Int) {
        items.move(fromOffsets: from, toOffset: to)
        load()
    }

    func reverse() {
        newestFirst.toggle()
        items.reverse()
        load()
    }

    func close() {
        isActive = false
        items = []
        removed = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func present() {
        guard let model else { return }
        let screen = NSScreen.underMouse.visibleFrame
        let size = NSSize(width: 290, height: 360)
        let p = FloatingPanel(rect: NSRect(x: screen.maxX - size.width - 16, y: screen.midY - size.height / 2, width: size.width, height: size.height))
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.title = "Yapıştırma Yığını"
        p.contentView = NSHostingView(rootView: StackView(stack: self, model: model))
        p.orderFrontRegardless()
        panel = p
    }
}

struct StackView: View {
    @Bindable var stack: StackController
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { stack.close() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 16)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Yığını kapat").accessibilityLabel("Yığını kapat")
                Text(stack.items.isEmpty ? "Yığın" : "Yığın (\(stack.items.count))").font(.headline)
                Spacer()
                if stack.canUndo { Button("Geri Al") { stack.undo() }.controlSize(.small) }
                Menu {
                    Button("Tümünü Yapıştır") { stack.pasteAll() }.disabled(stack.items.isEmpty)
                    Button("Sırayı Ters Çevir") { stack.reverse() }
                    Toggle("Düz Metin Olarak Yapıştır", isOn: $stack.plain)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Yığın seçenekleri")
            }
            .padding(.horizontal, 14).frame(height: 44)
            if stack.items.isEmpty {
                VStack(spacing: 6) {
                    Text("Kopyalamaya başla").font(.system(size: 13, weight: .semibold))
                    Text("Kopyaladıkların buraya sırayla eklenir. Her ⌘V sıradakini yapıştırır.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(24).frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(stack.items.enumerated()), id: \.element.id) { n, item in row(n, item) }
                        .onMove { stack.move($0, $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
        .panelBackground(radius: 20)
    }

    private func row(_ n: Int, _ item: ClipItem) -> some View {
        HStack(spacing: 10) {
            Group {
                if let t = model.thumbnail(item) { Image(nsImage: t).resizable().scaledToFill() }
                else { Image(systemName: item.kind.symbol).foregroundStyle(.white).frame(width: 32, height: 32).background(AppIcons.color(item.appID)) }
            }
            .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 7))
            Text(summary(item)).font(.system(size: 12, weight: n == 0 ? .semibold : .regular)).lineLimit(2)
            Spacer(minLength: 0)
            Button { stack.remove(item) } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Yığından çıkar")
        }
        .padding(.vertical, 3)
        .listRowBackground(n == 0 ? Color.accentColor.opacity(0.18) : .clear)
    }

    private func summary(_ i: ClipItem) -> String {
        if let t = i.title ?? i.linkTitle { return t }
        switch i.kind {
        case .image: return "Görsel, \(i.width) × \(i.height)"
        case .file: return i.filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        default: return i.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
