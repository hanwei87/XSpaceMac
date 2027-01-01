import AppKit
import Carbon.HIToolbox

final class WindowHotKeys {
    private static let signature: OSType = 0x5853574B // 'XSWK'
    private var handler: EventHandlerRef?
    private var toggleRegistration: EventHotKeyRef?
    private var revealRegistration: EventHotKeyRef?

    var onRelease: (() -> Void)?
    var onRevealClipboard: (() -> Void)?
    var isRegistered: Bool { toggleRegistration != nil }
    var isRevealClipboardRegistered: Bool { revealRegistration != nil }

    func start() {
        guard handler == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil, MemoryLayout.size(ofValue: id), nil, &id)
            guard status == noErr, id.signature == WindowHotKeys.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<WindowHotKeys>.fromOpaque(context).takeUnretainedValue()
            if id.id == 1 {
                DispatchQueue.main.async { [weak manager] in manager?.onRelease?() }
                return noErr
            }
            if id.id == 2 {
                DispatchQueue.main.async { [weak manager] in manager?.onRevealClipboard?() }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)

        _ = register(AppSettings.windowShortcut, id: 1, slot: &toggleRegistration)
        _ = register(AppSettings.revealClipboardShortcut, id: 2, slot: &revealRegistration)
    }

    /// 先登记新组合键，只有系统接受后才替换旧组合键和设置。
    @discardableResult
    func set(_ shortcut: KeyShortcut?) -> Bool {
        if isRegistered, let shortcut, AppSettings.windowShortcut?.conflicts(with: shortcut) == true {
            return true
        }
        guard register(shortcut, id: 1, slot: &toggleRegistration) else { return false }
        AppSettings.windowShortcut = shortcut
        return true
    }

    @discardableResult
    func setRevealClipboard(_ shortcut: KeyShortcut?) -> Bool {
        if isRevealClipboardRegistered, let shortcut, AppSettings.revealClipboardShortcut?.conflicts(with: shortcut) == true {
            return true
        }
        guard register(shortcut, id: 2, slot: &revealRegistration) else { return false }
        AppSettings.revealClipboardShortcut = shortcut
        return true
    }

    private func register(_ shortcut: KeyShortcut?, id keyID: UInt32, slot: inout EventHotKeyRef?) -> Bool {
        var replacement: EventHotKeyRef?
        if let shortcut {
            guard handler != nil else { return false }
            let id = EventHotKeyID(signature: Self.signature, id: keyID)
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, id,
                                             GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &replacement)
            guard status == noErr, replacement != nil else { return false }
        }
        if let existing = slot { UnregisterEventHotKey(existing) }
        slot = replacement
        return true
    }

    deinit {
        if let toggleRegistration { UnregisterEventHotKey(toggleRegistration) }
        if let revealRegistration { UnregisterEventHotKey(revealRegistration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
