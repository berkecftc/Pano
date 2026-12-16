import AppKit
import ApplicationServices
import SwiftUI

/// Doğrudan yapıştırma izni: doğru ayar sayfasını açar, adımları gösterir ve izin gelince kendiliğinden kapanır.
@Observable
final class Permission {
    static let shared = Permission()
    private(set) var granted = AXIsProcessTrusted()
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var timer: Timer?

    func refresh() {
        let now = AXIsProcessTrusted()
        if now != granted { granted = now }
    }

    func request() {
        showGuide()
        guard !Prefs.isDemo else { return }
        // Sayfanın adı macOS sürümüne göre değişir (Erişilebilirlik, System & App Protection Override); adres aynıdır.
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let p = Permission.shared
                p.refresh()
                guard p.granted else { return }
                p.close()
                Toast.show("Doğrudan yapıştırma açık", symbol: "checkmark.circle.fill")
            }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func showGuide() {
        panel?.orderOut(nil)
        let host = NSHostingView(rootView: PermissionGuideView())
        let size = host.fittingSize
        let screen = NSScreen.underMouse.visibleFrame
        let p = FloatingPanel(rect: NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16, width: size.width, height: size.height))
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.title = "Pano İzin"
        p.contentView = host
        p.orderFrontRegardless()
        panel = p
    }
}

private struct PermissionGuideView: View {
    private let steps = [
        "Açılan Sistem Ayarları sayfasında listenin altındaki + düğmesine bas.",
        "İstenirse Mac parolanı gir ya da Touch ID kullan.",
        "Uygulamalar klasöründen Pano’yu seçip Aç’a bas.",
        "Pano’nun yanında anahtar varsa açık olduğundan emin ol.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Text("Doğrudan yapıştırmayı aç").font(.headline)
                Spacer()
                Button { Permission.shared.close() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 16)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Kapat")
            }
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1).").fontWeight(.semibold).monospacedDigit()
                    Text(steps[i]).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Pano zaten listedeyse önce − ile çıkar, sonra yeniden ekle. İzin gelince bu pencere kendiliğinden kapanır.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 340)
        .panelBackground(radius: 20)
    }
}
