import AppKit
import Carbon.HIToolbox
import PanoCore

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var key: String

    static let open = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | cmdKey), key: "V")
    static let stack = Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | cmdKey), key: "C")

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    /// En az bir ⌘, ⌃ ya da ⌥ yoksa nil; aksi halde sıradan yazı yazmayı engellerdi.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        guard !f.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        let names: [Int: String] = [kVK_Space: "Boşluk", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                                    kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Delete: "⌫"]
        keyCode = UInt32(event.keyCode)
        modifiers = UInt32(m)
        key = names[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }
}

enum Retention: Int, CaseIterable {
    case day = 1, week = 7, month = 30, year = 365, forever = 0
    var label: String {
        switch self {
        case .day: "1 gün"
        case .week: "1 hafta"
        case .month: "1 ay"
        case .year: "1 yıl"
        case .forever: "Sınırsız"
        }
    }
}

@Observable
final class Prefs {
    static let shared = Prefs()
    /// `--demo`: gerçek pano ve gerçek geçmişe dokunmadan örnek verilerle çalışır.
    static let isDemo = CommandLine.arguments.contains("--demo")
    @ObservationIgnored private let d = Prefs.isDemo ? UserDefaults(suiteName: "app.pano.demo")! : .standard

    static let defaultIgnored = ["com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
                                 "com.bitwarden.desktop", "com.dashlane.dashlanephonefinal", "com.lastpass.LastPass", "org.keepassxc.keepassxc"]

    var retention: Retention { didSet { d.set(retention.rawValue, forKey: "retention") } }
    var directPaste: Bool { didSet { d.set(directPaste, forKey: "directPaste") } }
    var ignoreConfidential: Bool { didSet { d.set(ignoreConfidential, forKey: "ignoreConfidential") } }
    var linkPreviews: Bool { didSet { d.set(linkPreviews, forKey: "linkPreviews") } }
    var recognizeText: Bool { didSet { d.set(recognizeText, forKey: "recognizeText") } }
    var ignoredApps: [String] { didSet { d.set(ignoredApps, forKey: "ignoredApps") } }
    var panelHeight: Double { didSet { d.set(panelHeight, forKey: "panelHeight") } }
    var openShortcut: Shortcut { didSet { save(openShortcut, "openShortcut") } }
    var stackShortcut: Shortcut { didSet { save(stackShortcut, "stackShortcut") } }
    var syncEnabled: Bool { didSet { d.set(syncEnabled, forKey: "syncEnabled") } }
    var syncHistory: Bool { didSet { d.set(syncHistory, forKey: "syncHistory") } }
    var mcpEnabled: Bool { didSet { d.set(mcpEnabled, forKey: "mcpEnabled") } }
    var mcpHistory: Bool { didSet { d.set(mcpHistory, forKey: "mcpHistory") } }
    var mcpWrite: Bool { didSet { d.set(mcpWrite, forKey: "mcpWrite") } }
    var didWelcome: Bool { didSet { d.set(didWelcome, forKey: "didWelcome") } }

    private init() {
        let d = self.d
        d.register(defaults: ["retention": 30, "directPaste": true, "ignoreConfidential": true, "linkPreviews": false,
                              "recognizeText": true, "ignoredApps": Prefs.defaultIgnored, "panelHeight": 320.0, "syncHistory": true])
        func shortcut(_ key: String) -> Shortcut? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } }
        retention = Retention(rawValue: d.integer(forKey: "retention")) ?? .month
        directPaste = d.bool(forKey: "directPaste")
        ignoreConfidential = d.bool(forKey: "ignoreConfidential")
        linkPreviews = d.bool(forKey: "linkPreviews")
        recognizeText = d.bool(forKey: "recognizeText")
        ignoredApps = d.stringArray(forKey: "ignoredApps") ?? []
        panelHeight = d.double(forKey: "panelHeight")
        openShortcut = shortcut("openShortcut") ?? .open
        stackShortcut = shortcut("stackShortcut") ?? .stack
        syncEnabled = d.bool(forKey: "syncEnabled")
        syncHistory = d.bool(forKey: "syncHistory")
        mcpEnabled = d.bool(forKey: "mcpEnabled")
        mcpHistory = d.bool(forKey: "mcpHistory")
        mcpWrite = d.bool(forKey: "mcpWrite")
        didWelcome = d.bool(forKey: "didWelcome")
    }

    /// MCP süreci uygulamadan ayrı çalışır; ayarın o anki halini her seferinde diskten okur.
    static func mcpAccess() -> MCPServer.Access {
        let d = UserDefaults.standard
        return .init(enabled: d.bool(forKey: "mcpEnabled"), history: d.bool(forKey: "mcpHistory"), write: d.bool(forKey: "mcpWrite"))
    }

    private func save(_ s: Shortcut, _ key: String) { d.set(try? JSONEncoder().encode(s), forKey: key) }
}
