import PanoCore
import SwiftUI

@main
struct PanoApp: App {
    @State private var library: Library?
    @State private var failure: String?
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if let library {
                    RootView(library: library)
                } else if let failure {
                    ContentUnavailableView("Pano açılamadı", systemImage: "exclamationmark.triangle", description: Text(failure))
                } else {
                    ProgressView()
                }
            }
            .environment(\.locale, Locale(identifier: "tr_TR"))
            .task {
                guard library == nil else { return }
                do { library = try Library() } catch { failure = "\(error)" }
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active { library?.becameActive() }
        }
    }
}
