import AppKit
import PanoCore

/// iCloud Drive eşitlemesi ve pano paylaşımı için Mac tarafı.
@Observable
final class SyncController {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored let service: SyncService
    private(set) var status = SyncService.Status.off
    @ObservationIgnored private var picker: NSSharingServicePicker?
    @ObservationIgnored private var pickerDelegate: PickerDelegate?

    /// iCloud Drive'ın bu Mac'teki yeri. Kendi klasörümüzü kullandığımız için iCloud yetkisi gerekmez.
    private static let drive = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
    private static let home = drive.appending(path: "Pano")
    private static var isDriveAvailable: Bool { FileManager.default.fileExists(atPath: drive.path) }

    init(path: String) {
        service = SyncService(databasePath: path)
        service.onStatus = { [weak self] s in DispatchQueue.main.async { if self?.status != s { self?.status = s } } }
        service.onChange = { [weak self] in DispatchQueue.main.async { self?.model?.refreshFromOutside() } }
    }

    func start() {
        guard !Prefs.isDemo, let model else { return }
        let enabled = Prefs.shared.syncEnabled
        guard enabled || model.boards.contains(where: \.isShared) else {
            service.stop()
            status = .off
            return
        }
        guard Self.isDriveAvailable else {
            service.stop()
            status = .failed("iCloud Drive kapalı. Sistem Ayarları’ndan aç.")
            return
        }
        service.configure(home: enabled ? Self.home : nil, history: Prefs.shared.syncHistory)
    }

    /// Açma, kapama ve kapsam değişikliğinde neyin gönderildiğini baştan karşılaştır.
    func settingsChanged() {
        model?.attempt { try model?.store.resetSync() }
        start()
    }

    // MARK: Paylaşım

    func share(_ board: Board) {
        guard let model else { return }
        guard !Prefs.isDemo, Self.isDriveAvailable else {
            return Toast.show("Paylaşmak için iCloud Drive’ı aç", symbol: "icloud.slash")
        }
        if let mark = board.folder {
            guard let folder = SyncService.resolve(mark) else { return Toast.show("Paylaşılan klasör bulunamadı", symbol: "exclamationmark.triangle") }
            return present(folder)
        }
        let folder = model.attempt { () -> URL in
            let parent = Self.home.appending(path: SyncEngine.sharedFolderName)
            let folder = Self.free(parent, name: board.name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try model.store.share(board: board.id, folder: try SyncService.bookmark(folder))
            return folder
        }
        guard let folder else { return }
        model.reload()
        start()
        // İçerik klasöre yazıldıktan sonra paylaşım penceresini aç
        Task {
            for _ in 0..<40 where SyncEngine.sharedBoard(in: folder) == nil { try? await Task.sleep(for: .milliseconds(150)) }
            present(folder)
        }
    }

    private static func free(_ parent: URL, name: String) -> URL {
        let base = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let clean = base.isEmpty ? "Pano" : String(base.prefix(80))
        var url = parent.appending(path: clean), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = parent.appending(path: "\(clean) \(n)")
            n += 1
        }
        return url
    }

    private func present(_ folder: URL) {
        guard let bar = model?.bar, bar.isVisible, let view = bar.panel.contentView else {
            return NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
        let p = NSSharingServicePicker(items: [folder])
        let d = PickerDelegate { [weak self] in
            bar.suspendAutoHide = false
            self?.picker = nil
        }
        p.delegate = d
        picker = p
        pickerDelegate = d
        bar.suspendAutoHide = true
        p.show(relativeTo: NSRect(x: view.bounds.midX, y: view.isFlipped ? 25 : view.bounds.maxY - 25, width: 1, height: 1), of: view, preferredEdge: .maxY)
    }

    func reveal(_ board: Board) {
        guard let mark = board.folder, let folder = SyncService.resolve(mark) else { return Toast.show("Paylaşılan klasör bulunamadı", symbol: "exclamationmark.triangle") }
        model?.bar.hide()
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func joinSharedBoard() {
        guard let model, !Prefs.isDemo else { return }
        model.bar.hide()
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.message = "Seninle paylaşılan pano klasörünü seç. Daveti kabul ettikten sonra iCloud Drive’da görünür."
        p.prompt = "Katıl"
        p.canChooseDirectories = true
        p.canChooseFiles = false
        if Self.isDriveAvailable { p.directoryURL = Self.drive }
        guard p.runModal() == .OK, let folder = p.url else { return }
        guard let info = SyncEngine.sharedBoard(in: folder) else {
            let alert = NSAlert()
            alert.messageText = "Bu klasörde paylaşılan pano yok"
            alert.informativeText = "Klasör yeni paylaşıldıysa iCloud’un indirmesini bekleyip yeniden dene."
            alert.runModal()
            return
        }
        if model.boards.contains(where: { $0.id == info.id && $0.isShared }) { return Toast.show("Bu panoya zaten katıldın", symbol: "person.2.fill") }
        model.attempt { try model.store.join(board: info.id, name: info.name, color: info.color, folder: try SyncService.bookmark(folder)) }
        model.reload()
        start()
        Toast.show("“\(info.name)” panosuna katıldın", symbol: "person.2.fill")
    }
}

private final class PickerDelegate: NSObject, NSSharingServicePickerDelegate {
    private let done: () -> Void
    init(done: @escaping () -> Void) { self.done = done }
    func sharingServicePicker(_ p: NSSharingServicePicker, didChoose service: NSSharingService?) { done() }
}
