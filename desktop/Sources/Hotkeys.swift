import AppKit
import Carbon.HIToolbox

final class Hotkeys {
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var pressed: [UInt32: TimeInterval] = [:]
    var action: ((Int, Bool) -> Void)?
    private static let signature: OSType = 0x4C5A4B59 // LZKY
    static let keyCodes: [Int: UInt32] = [6: 97, 7: 98, 8: 100, 9: 101, 10: 109, 11: 103, 12: 111]
    init() {
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let event = event, let data = data else { return OSStatus(eventNotHandledErr) }
            let selfRef = Unmanaged<Hotkeys>.fromOpaque(data).takeUnretainedValue()
            var hot = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hot)
            guard result == noErr, hot.signature == Hotkeys.signature else { return OSStatus(eventNotHandledErr) }
            selfRef.handle(hot.id, kind: GetEventKind(event))
            return noErr
        }, 2, &events, pointer, &handler)
    }
    func register(_ shortcuts: [Shortcut]) -> [Int] {
        refs.forEach { UnregisterEventHotKey($0) }; refs = []; pressed = [:]
        var failed: [Int] = []
        for shortcut in shortcuts {
            guard let code = Self.keyCodes[shortcut.key] else { failed.append(shortcut.key); continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(code, UInt32(controlKey | optionKey),
                EventHotKeyID(signature: Self.signature, id: UInt32(shortcut.id)),
                GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref { refs.append(ref) } else { failed.append(shortcut.key) }
        }
        return failed
    }
    private func handle(_ id: UInt32, kind: UInt32) {
        if kind == UInt32(kEventHotKeyPressed) {
            if pressed[id] == nil { pressed[id] = ProcessInfo.processInfo.systemUptime }
        } else if let start = pressed.removeValue(forKey: id) {
            let long = Gesture.isLong(ProcessInfo.processInfo.systemUptime - start)
            action?(Int(id), long)
        }
    }
    deinit {
        refs.forEach { UnregisterEventHotKey($0) }
        if let handler = handler { RemoveEventHandler(handler) }
    }
}
