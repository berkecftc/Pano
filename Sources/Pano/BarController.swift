import AppKit
import Carbon.HIToolbox
import PanoCore
import SwiftUI

/// Ekranın altındaki ana panel ve klavye kısayolları.
final class BarController: NSObject, NSWindowDelegate {
    static let identifier = NSUserInterfaceItemIdentifier("pano.bar")
    static let heights: ClosedRange<Double> = 190...520
    private static let inset: CGFloat = 8

    unowned let model: AppModel
    let panel = FloatingPanel(rect: NSRect(x: 0, y: 0, width: 800, height: 320))
    weak var searchField: NSTextField?
    var suspendAutoHide = false
    private(set) var isVisible = false
    private var eventMonitor: Any?

    init(model: AppModel) {
        self.model = model
        super.init()
        panel.identifier = Self.identifier
        panel.allowsKey = true
        panel.title = "Pano"
        panel.delegate = self
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel]) { [weak self] e in
            guard let self, e.window === panel else { return e }
            switch e.type {
            case .keyDown: return handleKey(e)
            case .scrollWheel: return horizontal(e)
            default:
                model.commandHeld = e.modifierFlags.contains(.command)
                return e
            }
        }
    }

    // MARK: Göster / gizle

    func toggle() { isVisible ? hide() : show() }

    func show() {
        guard !isVisible else { return panel.makeKeyAndOrderFront(nil) }
        // init içinde kurulamaz: görünümler model.bar'a erişir ve o sırada bar henüz oluşmamıştır.
        if panel.contentView as? NSHostingView<BarView> == nil { panel.contentView = NSHostingView(rootView: BarView(model: model)) }
        isVisible = true
        Permission.shared.refresh()
        model.boardID = nil
        model.clearFilter()
        model.reload(select: .first)
        let target = frame(on: .underMouse)
        panel.setFrame(target.offsetBy(dx: 0, dy: -24), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        focusList()
        // İlk açılışta AppKit odağı kendiliğinden arama alanına verir
        DispatchQueue.main.async { [self] in focusList() }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { c in
            c.duration = reduce ? 0 : 0.16
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        model.commandHeld = false
        model.renamingItem = nil
        model.renamingBoard = nil
        model.preview.closeUnlessEditing()
        panel.orderOut(nil)
    }

    private func frame(on screen: NSScreen) -> NSRect {
        let f = screen.frame
        let height = min(max(Prefs.shared.panelHeight, Self.heights.lowerBound), min(Self.heights.upperBound, f.height * 0.7))
        return NSRect(x: f.minX + Self.inset, y: f.minY + Self.inset, width: f.width - Self.inset * 2, height: height)
    }

    func resizeToMouse() {
        let height = min(max(NSEvent.mouseLocation.y - panel.frame.minY, Self.heights.lowerBound), Self.heights.upperBound)
        Prefs.shared.panelHeight = height
        var f = panel.frame
        f.size.height = height
        panel.setFrame(f, display: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [self] in
            guard isVisible, !suspendAutoHide, !panel.isKeyWindow, !model.preview.isKey else { return }
            hide()
        }
    }

    // MARK: Odak

    func focusList() {
        panel.makeFirstResponder(nil)
        model.searchFocused = false
    }

    func focusSearch() {
        guard let searchField else { return }
        panel.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectedRange = NSRange(location: searchField.stringValue.utf16.count, length: 0)
    }

    func setSearchText(_ s: String) {
        guard searchField?.stringValue != s else { return }
        searchField?.stringValue = s
    }

    /// Dikey fare tekerleğini yatay kaydırmaya çevirir.
    private func horizontal(_ e: NSEvent) -> NSEvent {
        guard abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX), let cg = e.cgEvent?.copy() else { return e }
        let pairs: [(CGEventField, CGEventField)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2),
            (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2),
        ]
        for (y, x) in pairs {
            cg.setIntegerValueField(x, value: cg.getIntegerValueField(y))
            cg.setIntegerValueField(y, value: 0)
        }
        let fixed = e.cgEvent?.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) ?? 0
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixed)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        return NSEvent(cgEvent: cg) ?? e
    }

    // MARK: Klavye

    private static let digits: [Int: Int] = [
        kVK_ANSI_1: 0, kVK_ANSI_2: 1, kVK_ANSI_3: 2, kVK_ANSI_4: 3, kVK_ANSI_5: 4, kVK_ANSI_6: 5, kVK_ANSI_7: 6, kVK_ANSI_8: 7, kVK_ANSI_9: 8,
    ]

    /// Olay işlendiyse nil döner.
    func handleKey(_ e: NSEvent) -> NSEvent? {
        let code = Int(e.keyCode)
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let cmd = flags.contains(.command), shift = flags.contains(.shift)

        if model.renamingItem != nil || model.renamingBoard != nil {
            if code == kVK_Escape {
                model.renamingItem = nil
                model.renamingBoard = nil
                focusList()
                return nil
            }
            return e
        }
        // Giriş yöntemi bir harfi henüz tamamlamadıysa araya girme
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return e }

        if cmd, let n = Self.digits[code], flags.isSubset(of: [.command, .shift]) {
            if model.items.indices.contains(n) { model.paster.paste([model.items[n]], plain: shift) }
            return nil
        }
        let typing = model.searchFocused
        switch code {
        case kVK_Escape:
            if model.preview.isVisible { model.preview.close() } else if !model.filter.isEmpty { model.clearFilter(); focusList() } else { hide() }
            return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            model.paster.paste(model.selectedItems, plain: shift)
            return nil
        case kVK_Tab:
            typing ? focusList() : focusSearch()
            return nil
        case kVK_DownArrow where typing && !cmd:
            focusList()
            return nil
        case kVK_LeftArrow, kVK_RightArrow:
            let delta = code == kVK_RightArrow ? 1 : -1
            if typing {
                let editor = searchField?.currentEditor()
                let atEnd = editor.map { $0.selectedRange.location >= ($0.string as NSString).length } ?? true
                guard flags.isEmpty, delta == 1, atEnd else { return e }
                focusList()
                if !model.filter.query.isEmpty { return nil }
            }
            if cmd { model.cycleBoard(delta) } else { model.step(delta, extend: shift) }
            return nil
        case kVK_UpArrow where cmd: model.moveTo(model.items.first?.id); return nil
        case kVK_DownArrow where cmd: model.moveTo(model.items.last?.id); return nil
        case kVK_Space where !typing && flags.isEmpty:
            if let i = model.cursorItem { model.preview.toggle(i) }
            return nil
        case kVK_Delete, kVK_ForwardDelete:
            if typing { return e }
            model.delete(model.selectedItems)
            return nil
        default: break
        }

        if cmd {
            let item = model.cursorItem
            switch (e.charactersIgnoringModifiers ?? "").lowercased() {
            case "f": focusSearch()
            case "n" where shift: model.newBoard()
            case "n": model.preview.newText()
            case "e": if let item { model.preview.edit(item) }
            case "r": model.renamingItem = item?.id
            case "o": if let item { model.open(item) }
            case "t": model.paused ? model.resume() : model.pause(nil)
            case ",": hide(); SettingsWindow.show(model)
            case "c" where !typing: model.paster.copy(model.selectedItems)
            case "a" where !typing: model.selectAll()
            case "z" where !typing: model.undo()
            default: return e
            }
            return nil
        }
        // Yazmaya başlamak aramayı açar; olay arama alanına geçer.
        if !typing, flags.isDisjoint(with: [.control]), let c = e.characters?.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(c), c.value < 0xF700 {
            focusSearch()
        }
        return e
    }
}
