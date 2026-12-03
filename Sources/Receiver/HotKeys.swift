import Carbon.HIToolbox
import Foundation

/// System-wide keyboard shortcuts via Carbon `RegisterEventHotKey`, which works in any app
/// without Accessibility permission (unlike event taps).
@MainActor
final class HotKeys {
    struct Binding {
        let keyCode: Int
        let modifiers: Int
        let label: String
        let action: () -> Void
    }

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    static let modifiers = controlKey | optionKey
    static let modifierSymbols = "⌃⌥"

    func register(_ bindings: [Binding]) {
        unregister()
        installHandlerIfNeeded()
        for (i, b) in bindings.enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x5243_5652), id: id)  // 'RCVR'
            let status = RegisterEventHotKey(UInt32(b.keyCode), UInt32(b.modifiers), hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = b.action
            } else {
                NSLog("Hotkey \(b.label) unavailable (taken by another app?): \(status)")
            }
        }
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard let userData else { return noErr }
                let hotKeys = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { hotKeys.fire(hotKeyID.id) }
                return noErr
            },
            1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
    }
}
