import AppKit
import PanoCore

/// macOS pano değişikliklerini bildirmediği için sayaç düzenli aralıkla yoklanır.
final class ClipboardMonitor {
    let pasteboard: NSPasteboard
    var onCapture: ((ClipItem, [Representation], Data?) -> Void)?
    /// nil: çalışıyor. `.distantFuture`: elle devam ettirilene kadar duraklatıldı.
    var pausedUntil: Date?
    private var lastCount: Int
    private var timer: Timer?
    private let queue = DispatchQueue(label: "app.pano.classify", qos: .userInitiated)

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        lastCount = pasteboard.changeCount
    }

    /// macOS 15.4'ten beri kullanıcı, uygulamaların panoyu okumasını sınırlayabilir.
    static var isRestricted: Bool {
        guard #available(macOS 15.4, *), !Prefs.isDemo else { return false }
        return [.ask, .alwaysDeny].contains(NSPasteboard.general.accessBehavior)
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
    }

    var isPaused: Bool { (pausedUntil ?? .distantPast) > Date() }

    func start() {
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard pasteboard.changeCount != lastCount else { return }
        lastCount = pasteboard.changeCount
        if isPaused { return }
        switch PasteboardIO.verdict(pasteboard) {
        case .own, .transient: return
        case .confidential where Prefs.shared.ignoreConfidential: return
        default: break
        }
        let app = sourceApp()
        if let id = app.id, Prefs.shared.ignoredApps.contains(id) { return }
        let reps = PasteboardIO.read(pasteboard)
        guard !reps.isEmpty else { return }
        let now = Date()
        queue.async { [weak self] in
            guard let result = Classifier.classify(reps) else { return }
            var item = result.item
            item.appID = app.id
            item.appName = app.name
            item.created = now
            let thumb = result.image.flatMap { Classifier.thumbnail($0) }
            let ready = item
            DispatchQueue.main.async { self?.onCapture?(ready, result.representations, thumb) }
        }
    }

    private func sourceApp() -> (id: String?, name: String?) {
        if let id = pasteboard.string(forType: .init("org.nspasteboard.source")), !id.isEmpty {
            return (id, AppIcons.name(id))
        }
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.bundleIdentifier, app?.localizedName)
    }
}
