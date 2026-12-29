// SPDX-License-Identifier: GPL-2.0-only
import Carbon.HIToolbox

/// A global key through Carbon, which needs no permission.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init?(_ key: Key, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { hotKey.action() }
                return noErr
            },
            1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // Exclusive, so that a key somebody else holds is an error and not a double action.
        let status = RegisterEventHotKey(
            UInt32(key.code), UInt32(key.modifiers), EventHotKeyID(signature: OSType(0x4C4F_4F4B), id: 1),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr else {
            // The handler holds a pointer to this object, which is about to be gone.
            if let handler { RemoveEventHandler(handler) }
            return nil
        }
    }

    /// Lets the key go. Every handler hears every key, so an old one must not stay.
    func release() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }
}
