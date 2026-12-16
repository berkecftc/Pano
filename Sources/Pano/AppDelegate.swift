import AppKit
import PanoCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) static var shared: AppDelegate!
    static let dataFolder = URL.applicationSupportDirectory.appending(path: "Pano")
    private var model: AppModel!
    private var statusItem: NSStatusItem!

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Prefs.isDemo, let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current && !$0.isTerminated }) {
            NSApp.terminate(nil)
            return
        }
        do {
            let dir = Prefs.isDemo
                ? FileManager.default.temporaryDirectory.appending(path: "PanoDemo-\(ProcessInfo.processInfo.processIdentifier)")
                : Self.dataFolder
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let pasteboard = Prefs.isDemo ? NSPasteboard(name: .init("app.pano.demo")) : .general
            let path = dir.appending(path: "pano.sqlite").path
            model = AppModel(store: try Store(path: path), path: path, pasteboard: pasteboard)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Pano açılamadı"
            alert.informativeText = "\(error)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        installMenus()
        if !registerHotKeys() { Toast.show("Kısayol kullanımda, Ayarlar’dan değiştir", symbol: "keyboard") }
        model.prune()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.prune() } }
        model.monitor.start()
        model.sync.start()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(databaseChanged), name: .panoDatabaseChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateIcon), name: .panoStateChanged, object: nil)

        if Prefs.isDemo { DemoData.seed(model) }
        if Prefs.isDemo || !Prefs.shared.didWelcome {
            Prefs.shared.didWelcome = true
            model.bar.show()
        }
        let args = CommandLine.arguments
        if Prefs.isDemo, args.contains("--selftest") { SelfTest.run(model) }
        if Prefs.isDemo, let i = args.firstIndex(of: "--tour"), args.indices.contains(i + 1) { SelfTest.tour(args[i + 1], model) }
    }

    /// Uygulama yeniden açılırsa (Finder, Spotlight) paneli göster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.bar.show()
        return false
    }

    func registerHotKeys() -> Bool {
        let p = Prefs.shared
        let a = HotKeys.shared.register(1, p.openShortcut) { [unowned self] in model.bar.toggle() }
        let b = HotKeys.shared.register(2, p.stackShortcut) { [unowned self] in model.stack.toggleFromShortcut() }
        return a && b
    }

    // MARK: Menüler

    private func installMenus() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Menü çubuğunda görünmez; metin alanlarında ⌘C, ⌘V, ⌘Z çalışsın diye gerekir.
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Düzen")
        edit.addItem(withTitle: "Geri Al", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Yinele", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Kes", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopyala", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Yapıştır", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Tümünü Seç", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Pencereyi Kapat", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func databaseChanged() {
        model.reload()
        model.sync.service.syncSoon()
    }

    @objc private func updateIcon() {
        let paused = model?.paused ?? false
        statusItem.button?.image = NSImage(systemSymbolName: paused ? "pause.rectangle" : "rectangle.on.rectangle.angled",
                                           accessibilityDescription: paused ? "Pano, duraklatıldı" : "Pano")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, to m: NSMenu? = nil, _ action: @escaping () -> Void) {
            let i = ActionItem(title: title, run: action)
            (m ?? menu).addItem(i)
        }
        let p = Prefs.shared
        add("Pano’yu Aç  \(p.openShortcut.display)") { [unowned self] in model.bar.show() }
        add("Yeni Metin Öğesi") { [unowned self] in model.preview.newText() }
        add(model.stack.isActive ? "Yığını Kapat" : "Yapıştırma Yığını  \(p.stackShortcut.display)") { [unowned self] in
            model.stack.isActive ? model.stack.close() : model.stack.start(with: [])
        }
        menu.addItem(.separator())
        if model.paused {
            add("Kaydı Sürdür") { [unowned self] in model.resume() }
        } else {
            let sub = NSMenu()
            for (title, minutes) in [("15 dakika", 15.0), ("1 saat", 60), ("8 saat", 480)] {
                add(title, to: sub) { [unowned self] in model.pause(minutes * 60) }
            }
            add("Ben sürdürene kadar", to: sub) { [unowned self] in model.pause(nil) }
            let i = NSMenuItem(title: "Kaydı Duraklat", action: nil, keyEquivalent: "")
            i.submenu = sub
            menu.addItem(i)
        }
        menu.addItem(.separator())
        add("Ayarlar…") { [unowned self] in SettingsWindow.show(model) }
        add("Pano’dan Çık") { NSApp.terminate(nil) }
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
