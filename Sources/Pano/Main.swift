import AppKit
import PanoCore

@main
enum Main {
    private static let delegate = AppDelegate()

    static func main() {
        if CommandLine.arguments.contains("--mcp") { return serveMCP() }
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// Yapay zekâ araçları bu kipi alt süreç olarak başlatır; arayüz açılmaz.
    private static func serveMCP() {
        do {
            let store = try Store(path: AppDelegate.dataFolder.appending(path: "pano.sqlite").path)
            MCPServer(store: store, access: { Prefs.mcpAccess() }, didWrite: {
                DistributedNotificationCenter.default().postNotificationName(.panoDatabaseChanged, object: nil, deliverImmediately: true)
            }).run()
        } catch {
            FileHandle.standardError.write(Data("Pano: \(error)\n".utf8))
            exit(1)
        }
    }
}
