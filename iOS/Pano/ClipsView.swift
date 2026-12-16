import PanoCore
import SwiftUI

struct ClipsView: View {
    @Bindable var library: Library
    @Binding var showSettings: Bool
    @State private var opened: ClipItem?
    @State private var renaming: ClipItem?
    @State private var newName = ""
    @State private var composing = false
    @ScaledMetric(relativeTo: .body) private var cardWidth = 158.0

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 14)], spacing: 14) {
                ForEach(library.items) { item in
                    Button { library.copy(item) } label: { ClipCard(library: library, item: item) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Kopyalamak için çift dokun")
                        .contextMenu { menu(item) }
                        .onAppear { library.loadMoreIfNeeded(item) }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .overlay { if library.items.isEmpty { empty } }
        .navigationTitle(library.boards.first { $0.id == library.boardID }?.name ?? "Geçmiş")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $library.filter.query, prompt: "Ara")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { filterMenu }
            ToolbarItem(placement: .topBarTrailing) { Button("Yeni Metin", systemImage: "square.and.pencil") { composing = true } }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Yapıştır", systemImage: "doc.on.clipboard") { library.add(from: UIPasteboard.general.itemProviders) }
                .font(.headline)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.vertical, 8)
        }
        .sheet(item: $opened) { ClipDetail(library: library, item: $0) }
        .sheet(isPresented: $composing) { TextComposer(title: "Yeni Metin", text: "") { library.add(text: $0) } }
        .alert("Yeniden Adlandır", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField("Ad", text: $newName)
            Button("Vazgeç", role: .cancel) {}
            Button("Kaydet") { library.rename(item, to: newName) }
        }
    }

    @ViewBuilder private func menu(_ item: ClipItem) -> some View {
        Button("Aç", systemImage: "arrow.up.left.and.arrow.down.right") { opened = item }
        Button("Kopyala", systemImage: "doc.on.doc") { library.copy(item) }
        if item.kind == .text { Button("Düz Metin Olarak Kopyala", systemImage: "textformat") { library.copy(item, plain: true) } }
        if item.kind == .image, item.ocr != nil { Button("Görseldeki Metni Kopyala", systemImage: "text.viewfinder") { library.copy(item, plain: true) } }
        Button("Yeniden Adlandır", systemImage: "pencil") { newName = item.title ?? ""; renaming = item }
        if !library.boards.isEmpty {
            Menu("Sabitle", systemImage: "pin") {
                ForEach(library.boards) { b in Button(b.name) { library.pin(item, to: b) } }
            }
        }
        Divider()
        Button("Sil", systemImage: "trash", role: .destructive) { library.delete(item) }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Tür", selection: $library.filter.kind) {
                Text("Tüm türler").tag(ItemKind?.none)
                ForEach(ItemKind.allCases.filter { $0 != .file }, id: \.self) { Label($0.label, systemImage: $0.symbol).tag(Optional($0)) }
            }
            Picker("Tarih", selection: $library.filter.date) {
                Text("Tüm tarihler").tag(DateRange?.none)
                ForEach(DateRange.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
        } label: {
            Label("Filtrele", systemImage: library.filter.kind == nil && library.filter.date == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    @ViewBuilder private var empty: some View {
        if !library.filter.isEmpty {
            ContentUnavailableView("Sonuç yok", systemImage: "magnifyingglass", description: Text("Başka bir sözcük dene ya da filtreyi kaldır."))
        } else if library.boardID != nil {
            ContentUnavailableView("Bu pano boş", systemImage: "pin", description: Text("Geçmişte bir karta basılı tutup Sabitle’yi seç."))
        } else {
            ContentUnavailableView {
                Label("Henüz bir şey yok", systemImage: "doc.on.clipboard")
            } description: {
                Text("Kopyaladığın şeyi Yapıştır düğmesiyle ekle ya da Mac’indeki geçmişi iCloud Drive ile getir.")
            } actions: {
                if !library.isSyncing { Button("Eşitlemeyi Kur") { showSettings = true }.buttonStyle(.borderedProminent) }
            }
        }
    }
}

struct ClipCard: View {
    let library: Library
    let item: ClipItem

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title ?? item.kind.label).font(.subheadline.weight(.semibold))
                    Text(item.created, format: .relative(presentation: .named)).font(.caption)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: item.kind.symbol).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(item.kind.tint)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 190)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(shape)
        .contentShape(shape)
        .contentShape(.contextMenuPreview, shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title ?? item.kind.label), \(item.linkTitle ?? String(item.text.prefix(120)))")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .image:
            if let t = library.thumbnail(item) {
                Color.clear.overlay(Image(uiImage: t).resizable().scaledToFill()).clipped()
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
            }
        case .color:
            let c = Classifier.parseHex(item.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? (0.5, 0.5, 0.5, 1)
            let light = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.55
            Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
                .overlay(Text(item.text.uppercased()).font(.headline.monospaced()).foregroundStyle(light ? .black : .white))
        case .link:
            VStack(alignment: .leading, spacing: 4) {
                if let t = library.thumbnail(item) { Color.clear.overlay(Image(uiImage: t).resizable().scaledToFill()).clipped() } else { Spacer() }
                Text(item.linkTitle ?? host).font(.subheadline.weight(.semibold)).lineLimit(item.linkTitle == nil ? 1 : 2).minimumScaleFactor(0.8).padding(.horizontal, 12)
                Text(item.text).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal, 12)
            }
            .padding(.bottom, 12)
        case .text, .file:
            Text(item.text.trimmingCharacters(in: .newlines)).font(.footnote).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(12)
        }
    }

    private var host: String { URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.replacingOccurrences(of: "www.", with: "") ?? item.text }
}

extension ItemKind {
    /// iOS'ta kaynak uygulamanın simgesi alınamadığı için başlık rengi türden gelir. Beyaz yazıyla okunur tonlar.
    var tint: Color {
        switch self {
        case .text: Color(red: 0.66, green: 0.38, blue: 0.04)
        case .link: Color(red: 0.13, green: 0.40, blue: 0.80)
        case .image: Color(red: 0.72, green: 0.20, blue: 0.36)
        case .file: Color(red: 0.30, green: 0.36, blue: 0.46)
        case .color: Color(red: 0.05, green: 0.46, blue: 0.43)
        }
    }
}

struct ClipDetail: View {
    let library: Library
    let item: ClipItem
    @State private var editing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let text = library.fullText(item)
        NavigationStack {
            Group {
                if item.kind == .image, let image = library.image(item) {
                    Image(uiImage: image).resizable().scaledToFit().padding()
                } else {
                    ScrollView { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(item.title ?? item.linkTitle ?? item.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if item.kind == .image, let image = library.image(item) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview(item.title ?? "Görsel", image: Image(uiImage: image)))
                    } else {
                        ShareLink(item: text)
                        Button("Düzenle", systemImage: "pencil") { editing = true }
                    }
                    Button("Kopyala", systemImage: "doc.on.doc") { library.copy(item); dismiss() }
                }
                if item.kind == .link, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    ToolbarItem(placement: .bottomBar) { Link("Bağlantıyı Aç", destination: url) }
                }
            }
            .sheet(isPresented: $editing) { TextComposer(title: "Düzenle", text: text) { library.edit(item, text: $0); dismiss() } }
        }
    }
}

struct TextComposer: View {
    let title: String
    @State var text: String
    let save: (String) -> Void
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).focused($focused).padding(.horizontal, 12)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") { save(text); dismiss() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
        }
    }
}
