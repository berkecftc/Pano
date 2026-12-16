import AppKit
import Carbon.HIToolbox

/// Sistem genelinde çalışan kısayollar.
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            MainActor.assumeIsolated { HotKeys.shared.actions[n]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Kısayol alınamazsa false döner.
    @discardableResult
    func register(_ id: UInt32, _ s: Shortcut, _ action: @escaping () -> Void) -> Bool {
        unregister(id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(s.keyCode, s.modifiers, EventHotKeyID(signature: 0x50414E4F, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = action
        return true
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }
}

enum Keyboard {
    /// Geçerli klavye düzeninde ⌘ basılıyken `character` üreten tuş. Türkçe F gibi düzenlerde V'nin yeri farklıdır.
    static func keyCode(for character: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> CGKeyCode? in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in UInt16(0)..<51 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
                if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length).lowercased() == character { return code }
            }
            return nil
        }
    }

    private(set) static var lastSynthetic = Date.distantPast

    static func press(_ character: String) {
        // Demo, kullanıcının açık uygulamasına tuş göndermemeli
        if Prefs.isDemo { return }
        let fallback = character == "v" ? CGKeyCode(kVK_ANSI_V) : CGKeyCode(kVK_ANSI_C)
        let code = keyCode(for: character) ?? fallback
        lastSynthetic = Date()
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Kullanıcı kısayolun tuşlarını bırakana kadar (en çok 1 sn) bekler; yoksa ⌘V, ⌃⌘V gibi algılanır.
    static func whenModifiersReleased(_ action: @escaping () -> Void) {
        Task {
            for _ in 0..<50 where !NSEvent.modifierFlags.isDisjoint(with: [.control, .option, .shift]) {
                try? await Task.sleep(for: .milliseconds(20))
            }
            action()
        }
    }
}
