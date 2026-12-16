import AppKit
import Combine
import PanoCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsWindow {
    private static var window: NSWindow?
    enum Tab: String, CaseIterable { case general, shortcuts, privacy, sync, ai }

    static func show(_ model: AppModel, tab: Tab? = nil) {
        if let tab { SettingsState.shared.tab = tab }
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Pano Ayarları"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@Observable
final class SettingsState {
    static let shared = SettingsState()
    var tab = SettingsWindow.Tab.general
}

struct SettingsView: View {
    let model: AppModel
    @Bindable private var prefs = Prefs.shared
    @Bindable private var state = SettingsState.shared
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var confirmClear = false
    @State private var shortcutError: String?
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $state.tab) {
            general.tabItem { Label("Genel", systemImage: "gearshape") }.tag(SettingsWindow.Tab.general)
            shortcuts.tabItem { Label("Kısayollar", systemImage: "keyboard") }.tag(SettingsWindow.Tab.shortcuts)
            privacy.tabItem { Label("Gizlilik", systemImage: "hand.raised") }.tag(SettingsWindow.Tab.privacy)
            syncing.tabItem { Label("Eşitleme", systemImage: "arrow.triangle.2.circlepath") }.tag(SettingsWindow.Tab.sync)
            ai.tabItem { Label("Yapay Zekâ", systemImage: "sparkles") }.tag(SettingsWindow.Tab.ai)
        }
        .frame(width: 520, height: 540)
        .onReceive(poll) { _ in Permission.shared.refresh() }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Oturum açınca başlat", isOn: $loginItem).onChange(of: loginItem) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                    catch { loginItem = SMAppService.mainApp.status == .enabled }
                }
                Picker("Geçmişi sakla", selection: $prefs.retention) {
                    ForEach(Retention.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .onChange(of: prefs.retention) { model.prune() }
            } footer: { note("Süresi dolan öğeler silinir. Panolara sabitlediklerin kalır.") }
            Section("Yapıştırma") {
                Toggle("Seçileni doğrudan uygulamaya yapıştır", isOn: $prefs.directPaste)
                LabeledContent("Doğrudan yapıştırma izni") {
                    if Permission.shared.granted { Label("Verildi", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { Button("İzin Ver…") { Paster.requestAccess() } }
                }
            }
            Section("İçerik") {
                Toggle("Görsellerdeki metni aranabilir yap", isOn: $prefs.recognizeText)
                Toggle(isOn: $prefs.linkPreviews) {
                    Text("Bağlantı başlığı ve görselini indir")
                    Text("Kopyaladığın her bağlantı açılır. Tek kullanımlık giriş bağlantıları bu yüzden geçersiz kalabilir.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var shortcuts: some View {
        Form {
            Section {
                LabeledContent("Pano’yu aç") { ShortcutRecorder(shortcut: $prefs.openShortcut) { apply() } }
                LabeledContent("Yapıştırma yığını") { ShortcutRecorder(shortcut: $prefs.stackShortcut) { apply() } }
                Button("Varsayılanlara Dön") { prefs.openShortcut = .open; prefs.stackShortcut = .stack; apply() }
            } footer: { if let shortcutError { Text(shortcutError).foregroundStyle(.red) } }
            Section("Panel açıkken") {
                ForEach([("Yapıştır", "↩"), ("Düz metin olarak yapıştır", "⇧↩"), ("İlk dokuz öğeyi yapıştır", "⌘1 – ⌘9"), ("Önizle", "Boşluk"),
                         ("Düzenle", "⌘E"), ("Yeniden adlandır", "⌘R"), ("Yeni metin öğesi", "⌘N"), ("Yeni pano", "⇧⌘N"),
                         ("Panolar arasında geç", "⌘← ⌘→"), ("Ara", "⌘F"), ("Sil / geri al", "⌫  ⌘Z"), ("Kaydı duraklat", "⌘T")], id: \.0) { row in
                    LabeledContent(row.0) { Text(row.1).monospaced() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func apply() {
        shortcutError = AppDelegate.shared.registerHotKeys() ? nil : "Bu kısayol başka bir uygulama tarafından kullanılıyor. Farklı bir birleşim dene."
    }

    private var privacy: some View {
        Form {
            Section {
                Toggle("Gizli olarak işaretlenen içeriği kaydetme", isOn: $prefs.ignoreConfidential)
            } footer: { note("Parola yöneticilerinin çoğu kopyalanan parolaları böyle işaretler. Geçmiş bu Mac’te şifrelenmeden durur; Eşitleme açıksa iCloud Drive’a da yazılır.") }
            Section("Bu uygulamalardan kopyalananları kaydetme") {
                ForEach(prefs.ignoredApps.filter { AppIcons.url($0) != nil }, id: \.self) { id in
                    HStack {
                        if let i = AppIcons.icon(id) { Image(nsImage: i).resizable().frame(width: 20, height: 20) }
                        Text(AppIcons.name(id))
                        Spacer()
                        Button { prefs.ignoredApps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).accessibilityLabel("\(AppIcons.name(id)) uygulamasını listeden çıkar")
                    }
                }
                Button("Uygulama Ekle…", action: addApp)
            }
            Section {
                Button("Geçmişi Temizle…", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Tüm geçmiş silinsin mi?", isPresented: $confirmClear) {
                        Button("Geçmişi Sil", role: .destructive) {
                            model.attempt { try model.store.clearHistory() }
                            model.forgetUndo()
                            model.reload(select: .first)
                        }
                    } message: { Text("Panolara sabitlediklerin kalır. Bu işlem geri alınamaz.") }
            }
        }
        .formStyle(.grouped)
    }

    private var syncing: some View {
        Form {
            Section {
                Toggle("iCloud Drive ile eşitle", isOn: $prefs.syncEnabled).onChange(of: prefs.syncEnabled) { model.sync.settingsChanged() }
                Toggle("Geçmişi de eşitle", isOn: $prefs.syncHistory).disabled(!prefs.syncEnabled)
                    .onChange(of: prefs.syncHistory) { model.sync.settingsChanged() }
                LabeledContent("Durum") { syncStatus }
            } footer: {
                note("Pano, iCloud Drive’da “Pano” adlı bir klasör kullanır. Aynı Apple hesabındaki Mac, iPhone ve iPad’lerin bu klasör üzerinden eşitlenir. Geçmişi kapatırsan yalnızca panoların eşitlenir. Dosya öğeleri eşitlenmez.")
            }
            Section("Paylaşılan panolar") {
                let shared = model.boards.filter(\.isShared)
                if shared.isEmpty { Text("Bir panoya sağ tıklayıp Paylaş’ı seç.").foregroundStyle(.secondary) }
                ForEach(shared) { b in
                    HStack(spacing: 8) {
                        Circle().fill(BoardColors.color(b.color)).frame(width: 9, height: 9)
                        Text(b.name)
                        Spacer()
                        Button("Finder’da Göster") { model.sync.reveal(b) }.controlSize(.small)
                    }
                }
                Button("Paylaşılan Panoya Katıl…") { model.sync.joinSharedBoard() }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var syncStatus: some View {
        switch model.sync.status {
        case .off: Text("Kapalı").foregroundStyle(.secondary)
        case .syncing: ProgressView().controlSize(.small)
        case .done(let date, let pending):
            Text(pending > 0 ? "\(pending) öğe indiriliyor" : "Güncel, \(date.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
        case .failed(let message): Text(message).foregroundStyle(.red).multilineTextAlignment(.trailing)
        }
    }

    private var ai: some View {
        let command = Prefs.isDemo ? "/Applications/Pano.app/Contents/MacOS/Pano" : Bundle.main.executablePath ?? ""
        let config = "{\n  \"mcpServers\": {\n    \"pano\": {\n      \"command\": \"\(command)\",\n      \"args\": [\"--mcp\"]\n    }\n  }\n}"
        return Form {
            Section {
                Toggle("Yapay zekâ araçları Pano’yu okuyabilsin", isOn: $prefs.mcpEnabled)
                Toggle(isOn: $prefs.mcpHistory) {
                    Text("Geçmişi de görsünler")
                    Text("Kapalıyken yalnızca panolara sabitlediklerin görünür.")
                }.disabled(!prefs.mcpEnabled)
                Toggle("Pano’ya metin ekleyebilsinler", isOn: $prefs.mcpWrite).disabled(!prefs.mcpEnabled)
            } footer: {
                note("Bir aracın okuduğu içerik, o aracın sağlayıcısına gidebilir. Erişimi kapattığında bağlantı hemen kesilir.")
            }
            Section {
                Text(config).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                Button("Yapılandırmayı Kopyala") {
                    PasteboardIO.write([], to: model.monitor.pasteboard, plainText: config)
                    Toast.show("Kopyalandı", symbol: "doc.on.doc.fill")
                }
            } header: { Text("Bağlantı") } footer: {
                note("MCP destekleyen bir araçta bu yapılandırmayı MCP sunucuları bölümüne ekle, sonra aracı yeniden başlat.")
            }
        }
        .formStyle(.grouped)
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for id in p.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !prefs.ignoredApps.contains(id) { prefs.ignoredApps.append(id) }
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    let changed: () -> Void
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? shortcut.display : "Tuşlara bas…") { monitor == nil ? start() : stop() }
            .monospaced().onDisappear(perform: stop)
    }

    private func start() {
        // Kayıt sırasında mevcut kısayollar devreye girmesin
        HotKeys.shared.unregister(1)
        HotKeys.shared.unregister(2)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            guard let s = Shortcut(event: e) else { NSSound.beep(); return nil }
            shortcut = s
            stop()
            return nil
        }
    }

    private func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        changed()
    }
}
