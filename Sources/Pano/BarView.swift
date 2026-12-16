import PanoCore
import SwiftUI

struct BarView: View {
    @Bindable var model: AppModel
    private let prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 0) {
            toolbar.frame(height: 50)
            if model.items.isEmpty { empty } else { cards }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panelBackground(radius: 24)
        .overlay(alignment: .top) { resizeHandle }
        .environment(\.locale, Locale(identifier: "tr_TR"))
    }

    private var resizeHandle: some View {
        Color.clear.frame(height: 7).contentShape(Rectangle())
            .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { _ in model.bar.resizeToMouse() })
            .accessibilityHidden(true)
    }

    // MARK: Araç çubuğu

    private var toolbar: some View {
        HStack(spacing: 10) {
            searchBar
            ForEach(model.suggestions, id: \.self) { s in
                Button { model.apply(s) } label: {
                    Label(s.label, systemImage: "line.3.horizontal.decrease").font(.system(size: 12))
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .help("\(s.label) ile filtrele")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    BoardTab(model: model, board: nil)
                    ForEach(model.boards) { BoardTab(model: model, board: $0) }
                    iconButton("plus", "Yeni pano (⇧⌘N)") { model.newBoard() }
                }
            }
            Spacer(minLength: 0)
            if model.paused {
                Button { model.resume() } label: { Label("Duraklatıldı", systemImage: "pause.fill").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.bordered).tint(.orange).help("Kaydı sürdür (⌘T)")
            }
            if ClipboardMonitor.isRestricted {
                Button { model.bar.hide(); ClipboardMonitor.openPrivacySettings() } label: {
                    Label("Pano erişimine izin ver", systemImage: "exclamationmark.triangle").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered).tint(.orange)
                .help("macOS, Pano’nun kopyalananları okumasını kısıtlıyor")
            }
            if prefs.directPaste, !Permission.shared.granted, !Prefs.isDemo {
                Button { model.bar.hide(); Paster.requestAccess() } label: {
                    Label("Doğrudan yapıştırmayı aç", systemImage: "hand.tap").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help("macOS izni olmadan öğeler yalnızca kopyalanır")
            }
            iconButton("square.stack.3d.up", "Yapıştırma yığını (\(prefs.stackShortcut.display))") { model.stack.startFromBar() }
            Menu {
                Button("Yeni Metin Öğesi") { model.preview.newText() }
                Button("Yeni Pano") { model.newBoard() }
                Button("Paylaşılan Panoya Katıl…") { model.sync.joinSharedBoard() }
                Divider()
                Button(model.paused ? "Kaydı Sürdür" : "Kaydı Duraklat") { model.paused ? model.resume() : model.pause(nil) }
                Button("Ayarlar…") { model.bar.hide(); SettingsWindow.show(model) }
            } label: { Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Diğer")
        }
        .padding(.horizontal, 18)
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            if let k = model.filter.kind { token(k.label, k.symbol) { model.filter.kind = nil } }
            if let a = model.filter.appID { token(model.apps.first { $0.id == a }?.name ?? a, "app") { model.filter.appID = nil } }
            if let d = model.filter.date { token(d.label, "calendar") { model.filter.date = nil } }
            SearchField(model: model)
            if !model.filter.isEmpty {
                Button { model.clearFilter() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Aramayı temizle")
            }
            filterMenu
        }
        .padding(.horizontal, 10)
        .frame(width: model.searchFocused || !model.filter.isEmpty ? 380 : 210, height: 30)
        .background(.primary.opacity(0.07), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: model.searchFocused ? 2 : 0))
        .animation(.easeOut(duration: 0.15), value: model.searchFocused)
    }

    private func token(_ text: String, _ symbol: String, _ remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            Label(text, systemImage: symbol).font(.system(size: 11, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3).background(.primary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain).fixedSize().help("Filtreyi kaldır")
    }

    private var filterMenu: some View {
        Menu {
            Picker("Tür", selection: $model.filter.kind) {
                Text("Tüm türler").tag(ItemKind?.none)
                ForEach(ItemKind.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag(Optional($0)) }
            }
            Picker("Uygulama", selection: $model.filter.appID) {
                Text("Tüm uygulamalar").tag(String?.none)
                ForEach(model.apps, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Tarih", selection: $model.filter.date) {
                Text("Tüm tarihler").tag(DateRange?.none)
                ForEach(DateRange.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
        } label: { Image(systemName: "line.3.horizontal.decrease") }
            .pickerStyle(.menu)
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(.secondary).accessibilityLabel("Filtreler")
    }

    // MARK: Kartlar

    private var cards: some View {
        GeometryReader { geo in
            let height = max(geo.size.height - 22, 80)
            let size = CGSize(width: min(max(height * 0.95, 170), 300), height: height)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            CardView(model: model, item: item, index: index, size: size)
                                .onAppear { model.loadMoreIfNeeded(item) }
                        }
                    }
                    .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 18)
                }
                .onChange(of: model.scrollTick) {
                    guard let id = model.cursor else { return }
                    if id == model.items.first?.id { proxy.scrollTo(id, anchor: .trailing) }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: model.filter.isEmpty ? "doc.on.clipboard" : "magnifyingglass").font(.system(size: 30)).foregroundStyle(.secondary)
            if !model.filter.isEmpty {
                Text("Sonuç yok").font(.headline)
                Button("Aramayı temizle") { model.clearFilter() }
            } else if model.boardID != nil {
                Text("Bu pano boş").font(.headline)
                Text("Bir kartı bu panonun adına sürükle ya da sağ tıklayıp Sabitle’yi seç.").foregroundStyle(.secondary)
            } else {
                Text("Henüz bir şey kopyalamadın").font(.headline)
                Text("Kopyaladığın her şey burada birikir. Bu paneli \(prefs.openShortcut.display) ile açabilirsin.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 20)
    }
}

struct BoardTab: View {
    @Bindable var model: AppModel
    let board: Board?
    @State private var name = ""
    @State private var targeted = false
    @FocusState private var focused: Bool

    var body: some View {
        let active = model.boardID == board?.id
        HStack(spacing: 6) {
            if let board {
                Circle().fill(BoardColors.color(board.color)).frame(width: 9, height: 9)
            } else {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 12))
            }
            if let board, model.renamingBoard == board.id {
                TextField("Pano adı", text: $name)
                    .textFieldStyle(.plain).frame(width: 120).focused($focused)
                    .onAppear { name = board.name; DispatchQueue.main.async { focused = true } }
                    .onSubmit { commit(board) }
                    .onChange(of: focused) { old, new in if old, !new, model.renamingBoard == board.id { commit(board) } }
            } else {
                Text(board?.name ?? "Geçmiş").lineLimit(1)
                if board?.isShared == true {
                    Image(systemName: "person.2.fill").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityLabel("Paylaşılıyor")
                }
            }
        }
        .font(.system(size: 13, weight: active ? .semibold : .regular))
        .padding(.horizontal, 11).frame(height: 28)
        .background(.primary.opacity(targeted ? 0.2 : active ? 0.11 : 0), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { model.boardID = board?.id; model.bar.focusList() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .modifier(BoardDragging(model: model, board: board, targeted: $targeted))
        .contextMenu { if let board { menu(board) } }
    }

    private func commit(_ board: Board) {
        var b = board
        b.name = name
        model.saveBoard(b)
    }

    @ViewBuilder private func menu(_ board: Board) -> some View {
        Button("Yeniden Adlandır") { model.renamingBoard = board.id }
        Menu("Renk") {
            ForEach(BoardColors.all.indices, id: \.self) { i in
                Button { var b = board; b.color = i; model.saveBoard(b) } label: {
                    Image(nsImage: BoardColors.dot(i))
                    Text(BoardColors.all[i].name)
                }
            }
        }
        Divider()
        Button(board.isShared ? "Kişileri Yönet…" : "Paylaş…") { model.sync.share(board) }
        if board.isShared { Button("Finder’da Göster") { model.sync.reveal(board) } }
        Divider()
        Button(board.isShared ? "Panodan Ayrıl…" : "Panoyu Sil…", role: .destructive) { model.deleteBoard(board) }
    }
}

private struct BoardDragging: ViewModifier {
    let model: AppModel
    let board: Board?
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        if let board {
            content
                .onDrag {
                    model.draggingID = "board:" + board.id
                    return NSItemProvider(object: board.name as NSString)
                }
                .onDrop(of: [.item, .text, .data], isTargeted: $targeted) { _ in
                    defer { model.draggingID = nil }
                    guard let id = model.draggingID else { return false }
                    if id.hasPrefix("board:") {
                        model.moveBoard(String(id.dropFirst(6)), before: board.id)
                    } else if let item = model.items.first(where: { $0.id == id }) {
                        model.pin(model.targets(item), to: board.id)
                    }
                    return true
                }
        } else {
            content
        }
    }
}

struct SearchField: NSViewRepresentable {
    let model: AppModel

    final class Field: NSTextField {
        var onFocus: (() -> Void)?
        // Cam zemindeki renk karışımı, yazılan metni yer tutucu kadar soluk gösteriyordu
        override var allowsVibrancy: Bool { false }
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok {
                (currentEditor() as? NSTextView)?.textColor = .labelColor
                onFocus?()
            }
            return ok
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: AppModel
        init(_ model: AppModel) { self.model = model }
        func controlTextDidChange(_ n: Notification) { model.filter.query = (n.object as? NSTextField)?.stringValue ?? "" }
        func controlTextDidEndEditing(_ n: Notification) { model.searchFocused = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.textColor = .labelColor
        f.placeholderString = "Ara"
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Pano geçmişinde ara")
        f.onFocus = { [model] in DispatchQueue.main.async { model.searchFocused = true } }
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        model.bar.searchField = f
        return f
    }

    func updateNSView(_ f: Field, context: Context) {}
}
