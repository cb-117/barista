import Carbon
import BaristaCore
import Foundation

@MainActor
final class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private let key: UInt32
    private let identifier: UInt32
    /// `key` is a virtual key code (kVK_ANSI_C toggles, kVK_ANSI_B opens the panel); `identifier` tells
    /// the hot keys apart, since every handler on the application target sees every hot-key press.
    init(key: Int = kVK_ANSI_C, identifier: UInt32 = 1, action: @escaping () -> Void) {
        self.key = UInt32(key)
        self.identifier = identifier
        self.action = action
    }

    func register(choice: String) throws {
        unregister()
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            guard pressed.id == hotKey.identifier else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { throw CoffeeError.message("Couldn’t install the keyboard shortcut.") }
        let modifiers: UInt32
        switch choice {
        case "controlOption": modifiers = UInt32(controlKey | optionKey)
        case "controlShiftCommand": modifiers = UInt32(controlKey | shiftKey | cmdKey)
        default: modifiers = UInt32(controlKey | optionKey | cmdKey)
        }
        let hotKeyID = EventHotKeyID(signature: 0x43414645, id: identifier)
        let status = RegisterEventHotKey(key, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr else {
            unregister()
            throw CoffeeError.message("That shortcut is in use. Choose another shortcut in Settings.")
        }
    }
    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}
