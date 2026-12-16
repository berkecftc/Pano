import AppKit
import Carbon.HIToolbox
import PanoCore

/// `Pano --demo --selftest`: arayüzü gerçek klavye olaylarıyla sınar ve sonucu yazdırıp çıkar.
enum SelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        print(ok ? "✓ \(name)" : "✗ \(name)  \(detail())")
    }

    private static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private static func key(_ code: Int, _ chars: String = "", _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                     isARepeat: false, keyCode: UInt16(code))!
            NSApp.postEvent(e, atStart: false)
        }
        await wait(120)
    }

    /// PANO_SHOTS bir klasörse o anki pencerenin görüntüsünü oraya kaydeder.
    private static func shot(_ name: String, _ title: String) async {
        guard let dir = ProcessInfo.processInfo.environment["PANO_SHOTS"],
              let w = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else { return }
        await wait(700)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(dir)/\(name).png"]
        try? p.run()
        p.waitUntilExit()
    }

    static func run(_ model: AppModel) {
        Task {
            await steps(model)
            print(failures == 0 ? "TAMAM" : "\(failures) HATA")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// `Pano --demo --tour <sahne>`: README görüntüleri için senaryolar. `scripts/record-docs.swift` kaydeder.
    static func tour(_ scene: String, _ m: AppModel) {
        Task {
            let bar = m.bar, w = bar.panel
            bar.suspendAutoHide = true
            await wait(1500)
            switch scene {
            case "browse":
                for _ in 0..<3 { await key(kVK_RightArrow, in: w); await wait(450) }
                await key(kVK_LeftArrow, in: w)
                await wait(350)
                await key(kVK_Space, " ", in: w)
                await wait(1500)
                await key(kVK_Escape, in: w)
                await wait(500)
                m.commandHeld = true
                await wait(1300)
                m.commandHeld = false
                await key(kVK_RightArrow, "", [.command], in: w)
                await wait(900)
                await key(kVK_RightArrow, "", [.command], in: w)
                await wait(900)
                m.boardID = nil
                await wait(700)
            case "search":
                for (c, s) in [(kVK_ANSI_F, "f"), (kVK_ANSI_A, "a"), (kVK_ANSI_T, "t"), (kVK_ANSI_U, "u"), (kVK_ANSI_R, "r"), (kVK_ANSI_A, "a")] {
                    await key(c, s, in: w)
                    await wait(90)
                }
                await wait(1500)
                await key(kVK_Escape, in: w)
                await wait(500)
                for (c, s) in [(kVK_ANSI_B, "b"), (kVK_ANSI_A, "a"), (kVK_ANSI_Quote, "ğ")] { await key(c, s, in: w); await wait(120) }
                await wait(700)
                m.apply(.kind(.link))
                await wait(1600)
            case "stack":
                m.stack.start(with: [])
                await wait(900)
                for item in m.items.prefix(4) { m.stack.add([item]); await wait(650) }
                for _ in 0..<3 { await wait(500); if let first = m.stack.items.first { m.stack.remove(first) } }
                await wait(800)
            default: print("Bilinmeyen sahne: \(scene)")
            }
            exit(0)
        }
    }

    private static func steps(_ m: AppModel) async {
        let bar = m.bar, w = bar.panel, pb = m.monitor.pasteboard
        bar.suspendAutoHide = true
        await wait(700)
        let total = m.items.count
        check("Panel açık, odak listede", bar.isVisible && !m.searchFocused)
        check("İlk kart seçili", m.cursor == m.items[0].id)

        await shot("bar", "Pano")
        await key(kVK_RightArrow, in: w)
        check("→ sonraki karta geçer", m.cursor == m.items[1].id)
        await key(kVK_RightArrow, "", [.shift], in: w)
        check("⇧→ seçimi genişletir", m.selection.count == 2)
        await key(kVK_LeftArrow, in: w)
        await key(kVK_LeftArrow, in: w)
        await key(kVK_RightArrow, "", [.command], in: w)
        check("⌘→ panoya geçer", m.boardID == m.boards.first?.id && m.items.count == 1)
        await key(kVK_LeftArrow, "", [.command], in: w)
        check("⌘← geçmişe döner", m.boardID == nil)

        // Arama
        for (c, s) in [(kVK_ANSI_M, "m"), (kVK_ANSI_E, "e"), (kVK_ANSI_S, "s"), (kVK_ANSI_A, "a"), (kVK_ANSI_J, "j")] { await key(c, s, in: w) }
        check("Yazmak aramayı açar, ilk harf kaybolmaz", m.filter.query == "mesaj" && m.searchFocused, "sorgu=\(m.filter.query)")
        check("Arama sonucu, yinelenmeden", m.items.count == 1 && m.items[0].text.contains("Mesaj"), "\(m.items.count)")
        await key(kVK_Escape, in: w)
        check("Esc aramayı temizler, panel açık kalır", m.filter.isEmpty && bar.isVisible && m.items.count == total)
        m.filter.kind = .link
        check("Tür filtresi", m.items.allSatisfy { $0.kind == .link } && m.items.count == 2, "\(m.items.count)")
        m.clearFilter()
        m.filter.query = "bağ"
        bar.setSearchText("bağ")
        bar.focusSearch()
        await shot("search", "Pano")
        check("Filtre önerisi", m.suggestions.contains(.kind(.link)))
        m.clearFilter()
        bar.focusList()

        // Yapıştırma
        await key(kVK_ANSI_2, "2", [.command], in: w)
        check("⌘2 ikinci öğeyi yazar ve paneli kapatır", pb.string(forType: .string)?.hasPrefix("https://developer") == true && !bar.isVisible)
        bar.show()
        await wait(400)
        check("Yeniden açılınca odak listede", !m.searchFocused)
        await key(kVK_Return, "\r", in: w)
        check("↩ seçili öğeyi yazar", pb.string(forType: .string)?.hasPrefix("Toplantı") == true)
        check("Kendi yazdığını yakalamaz", m.items.count == total)
        bar.show()
        await wait(400)
        m.selection = [m.items[1].id, m.items[0].id]
        m.paster.paste(m.selectedItems)
        check("Çoklu yapıştırma seçim sırasında", pb.string(forType: .string)?.hasPrefix("https://developer") == true && pb.string(forType: .string)?.contains("\nToplantı") == true)
        bar.show()
        await wait(400)

        // Önizleme, düzenleme, ad
        await key(kVK_Space, " ", in: w)
        check("Boşluk önizler", m.preview.isVisible)
        await shot("preview", "Önizleme")
        await key(kVK_RightArrow, in: w)
        check("Önizleme seçimi izler", m.preview.item?.id == m.items[1].id)
        await key(kVK_Escape, in: w)
        check("Esc önce önizlemeyi kapatır", !m.preview.isVisible && bar.isVisible)
        m.moveTo(m.items[0].id)
        m.preview.edit(m.items[0])
        await wait(400)
        m.preview.textView?.insertText("Ek: ", replacementRange: NSRange(location: 0, length: 0))
        await shot("edit", "Düzenle")
        m.preview.save()
        check("Düzenleme kaydedilir", m.items[0].text.hasPrefix("Ek: Toplantı") && !m.preview.isVisible, m.items[0].text)
        m.rename(m.items[0].id, "Haftalık")
        check("Yeniden adlandırma", m.items[0].title == "Haftalık")

        // Silme
        let first = m.items[0].id
        await key(kVK_Delete, "\u{7F}", in: w)
        check("⌫ siler", m.items.count == total - 1)
        await key(kVK_ANSI_Z, "z", [.command], in: w)
        check("⌘Z geri getirir", m.items.count == total && m.items[0].id == first)

        // Yakalama
        func copy(_ s: String, concealed: Bool = false) async {
            pb.clearContents()
            pb.setString(s, forType: .string)
            if concealed { pb.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
            await wait(700)
        }
        await copy("yeni kopya")
        check("Yeni kopya yakalanır", m.items.count == total + 1 && m.items[0].text == "yeni kopya")
        await copy("gizli parola", concealed: true)
        check("Gizli içerik yakalanmaz", m.items.count == total + 1)
        m.pause(nil)
        await copy("duraklatılmışken")
        check("Duraklatınca yakalanmaz", m.items.count == total + 1)
        m.resume()

        // Görseldeki metin
        if let image = m.items.first(where: { $0.kind == .image }), let data = m.preview.imageData(image) {
            pb.clearContents()
            pb.setData(data, forType: .png)
            // Tanıma modeli ilk kullanımda yarım dakikaya kadar yüklenebilir
            for _ in 0..<280 where m.items[0].ocr == nil { await wait(250) }
            m.filter.query = "4821"
            check("Görseldeki metin aranır", m.items.contains { $0.kind == .image }, "ocr=\(m.items.first?.ocr ?? "yok")")
            m.clearFilter()
        }

        // Yığın
        m.stack.start(with: [])
        await copy("bir")
        await copy("iki")
        check("Yığın kopyaları sırayla toplar", m.stack.items.map(\.text) == ["bir", "iki"], "\(m.stack.items.map(\.text))")
        check("Panoda yığının ilk öğesi durur", pb.string(forType: .string) == "bir")
        await shot("stack", "Yapıştırma Yığını")
        m.stack.remove(m.stack.items[0])
        check("Öğe çıkınca sıradaki yüklenir", pb.string(forType: .string) == "iki")
        m.stack.undo()
        check("Yığında geri al", m.stack.items.count == 2 && pb.string(forType: .string) == "bir")
        m.stack.pasteAll()
        check("Tümünü yapıştır", pb.string(forType: .string) == "bir\niki" && !m.stack.isActive)

        // Pano oluşturma
        bar.show()
        await wait(400)
        let n = m.boards.count
        await key(kVK_ANSI_N, "N", [.command, .shift], in: w)
        check("⇧⌘N pano ekler ve ad ister", m.boards.count == n + 1 && m.renamingBoard != nil)
        for (c, s) in [(kVK_ANSI_I, "i"), (kVK_ANSI_S, "s")] { await key(c, s, in: w) }
        await key(kVK_Return, "\r", in: w)
        check("Pano adı yazılır", m.boards.last?.name == "is" || m.boards.last?.name.hasSuffix("is") == true, m.boards.last?.name ?? "-")
        await key(kVK_Escape, in: w)
        check("Esc paneli kapatır", !bar.isVisible)

        if ProcessInfo.processInfo.environment["PANO_SHOTS"] != nil {
            Prefs.shared.panelHeight = 200
            bar.show()
            await shot("compact", "Pano")
            Prefs.shared.panelHeight = 320
            bar.hide()
            for tab in SettingsWindow.Tab.allCases {
                SettingsWindow.show(m, tab: tab)
                await shot("settings-\(tab.rawValue)", "Pano Ayarları")
            }
            Permission.shared.request()
            await shot("permission", "Pano İzin")
        }
    }
}
