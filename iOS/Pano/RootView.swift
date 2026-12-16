import PanoCore
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Bindable var library: Library
    @State private var column = NavigationSplitViewColumn.detail
    @State private var boardEditor: BoardDraft?
    @State private var showSettings = false
    @State private var leaving: Board?

    private enum Place: Hashable { case history, board(String) }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            List(selection: Binding<Place?>(
                get: { library.boardID.map { .board($0) } ?? .history },
                set: { place in
                    guard let place else { return }
                    if case .board(let id) = place { library.boardID = id } else { library.boardID = nil }
                    column = .detail
                }
            )) {
                Label("Geçmiş", systemImage: "clock.arrow.circlepath").tag(Place.history)
                Section("Panolar") {
                    ForEach(library.boards) { b in
                        HStack {
                            Circle().fill(BoardColors.color(b.color)).frame(width: 11, height: 11)
                            Text(b.name)
                            Spacer()
                            if b.isShared { Image(systemName: "person.2.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Paylaşılıyor") }
                        }
                        .tag(Place.board(b.id))
                        .contextMenu {
                            Button("Düzenle", systemImage: "pencil") { boardEditor = BoardDraft(board: b) }
                            Button(b.isShared ? "Panodan Ayrıl" : "Sil", systemImage: "trash", role: .destructive) { leaving = b }
                        }
                        .swipeActions { Button(b.isShared ? "Ayrıl" : "Sil", role: .destructive) { leaving = b } }
                    }
                    Button("Yeni Pano", systemImage: "plus") { boardEditor = BoardDraft(board: nil) }
                }
            }
            .navigationTitle("Pano")
            .toolbar { Button("Ayarlar", systemImage: "gearshape") { showSettings = true } }
        } detail: {
            NavigationStack { ClipsView(library: library, showSettings: $showSettings) }
        }
        .sheet(item: $boardEditor) { BoardEditor(library: library, draft: $0) }
        .sheet(isPresented: $showSettings) { SettingsView(library: library) }
        .confirmationDialog(leaving?.isShared == true ? "Bu panodan ayrılınsın mı?" : "Pano ve içindekiler silinsin mi?",
                            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible, presenting: leaving) { b in
            Button(b.isShared ? "Ayrıl" : "Panoyu Sil", role: .destructive) { library.delete(b) }
        } message: { b in
            Text(b.isShared ? "Diğer kişilerdeki içerik durur." : "Eşitleme açıksa diğer cihazlarından da silinir. Bu işlem geri alınamaz.")
        }
        .overlay(alignment: .bottom) { NoticeView(library: library) }
    }
}

private struct NoticeView: View {
    let library: Library

    var body: some View {
        if let n = library.notice {
            HStack(spacing: 14) {
                Label(n.text, systemImage: n.symbol)
                if n.canUndo { Button("Geri Al") { library.undoDelete() }.fontWeight(.semibold) }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.bottom, 76)
            .transition(.opacity)
            .task(id: n.id) {
                AccessibilityNotification.Announcement(n.text).post()
                try? await Task.sleep(for: .seconds(n.canUndo ? 5 : 1.8))
                if library.notice?.id == n.id { library.notice = nil }
            }
        }
    }
}

struct BoardDraft: Identifiable {
    let id = UUID()
    var board: Board?
}

private struct BoardEditor: View {
    let library: Library
    let draft: BoardDraft
    @State private var name = ""
    @State private var color = 5
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Pano adı", text: $name).focused($focused).onSubmit(save)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                    ForEach(BoardColors.all.indices, id: \.self) { i in
                        Button { color = i } label: {
                            Circle().fill(BoardColors.color(i)).frame(width: 34, height: 34)
                                .overlay { if i == color { Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(.white) } }
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(BoardColors.all[i].name)
                        .accessibilityAddTraits(i == color ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(draft.board == nil ? "Yeni Pano" : "Panoyu Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Kaydet", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            name = draft.board?.name ?? ""
            color = draft.board?.color ?? (library.boards.last?.color ?? 4) + 1
            if color >= BoardColors.all.count { color = 0 }
            focused = true
        }
    }

    private func save() {
        if var b = draft.board {
            b.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            b.color = color
            library.update(b)
        } else {
            library.addBoard(name: name, color: color)
        }
        dismiss()
    }
}

struct SettingsView: View {
    @Bindable var library: Library
    @State private var picking: Picking?
    @State private var confirmClear = false
    @Environment(\.dismiss) private var dismiss

    private enum Picking { case sync, join }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if library.isSyncing {
                        LabeledContent("Durum") { status }
                        Toggle("Geçmişi de eşitle", isOn: $library.syncHistory)
                        Button("Klasörü Değiştir") { picking = .sync }
                        Button("Eşitlemeyi Kapat", role: .destructive) { library.stopSync() }
                    } else {
                        Button("iCloud Drive Klasörünü Seç", systemImage: "icloud") { picking = .sync }
                    }
                } header: { Text("Eşitleme") } footer: {
                    Text("Mac’te Ayarlar > Eşitleme’yi aç, sonra burada iCloud Drive’daki “Pano” klasörünü seç. Pano açıkken eşitlenir.")
                }
                Section {
                    Button("Paylaşılan Panoya Katıl", systemImage: "person.2") { picking = .join }
                } footer: { Text("Daveti kabul ettikten sonra iCloud Drive’da görünen klasörü seç.") }
                Section("Geçmiş") {
                    Picker("Geçmişi sakla", selection: $library.retentionDays) {
                        ForEach([(1, "1 gün"), (7, "1 hafta"), (30, "1 ay"), (365, "1 yıl"), (0, "Sınırsız")], id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Button("Geçmişi Temizle", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Tüm geçmiş silinsin mi?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Geçmişi Sil", role: .destructive) { library.clearHistory() }
                        } message: { Text("Eşitleme açıksa diğer cihazlarından da silinir. Panolara sabitlediklerin kalır.") }
                }
            }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Bitti") { dismiss() } }
            .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { DispatchQueue.main.async { picking = nil } } }), allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                if picking == .join { library.join(url) } else { library.useFolder(url) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch library.status {
        case .off: Text("Kapalı")
        case .syncing: ProgressView()
        case .done(let date, let pending): Text(pending > 0 ? "\(pending) öğe indiriliyor" : "Güncel, \(date.formatted(date: .omitted, time: .shortened))")
        case .failed(let message): Text(message).foregroundStyle(.red)
        }
    }
}

enum BoardColors {
    /// Sıra Mac uygulamasıyla aynı olmalı; eşitlenen panolar rengi sırasıyla taşır.
    static let all: [(name: String, color: Color)] = [
        ("Kırmızı", .red), ("Turuncu", .orange), ("Sarı", .yellow), ("Yeşil", .green),
        ("Turkuaz", .teal), ("Mavi", .blue), ("Mor", .purple), ("Pembe", .pink), ("Gri", .gray),
    ]
    static func color(_ i: Int) -> Color { all[((i % all.count) + all.count) % all.count].color }
}
