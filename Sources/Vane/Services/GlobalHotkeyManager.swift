import AppKit
import Carbon
import Foundation
import VaneCore

/// Zero-polling, zero-Accessibility Carbon global hotkey manager.
@MainActor
public final class GlobalHotkeyManager {
    public enum Action: UInt32 {
        case toggleMenu = 1
        case openClipboardPrimary = 2
        case openClipboardAlternative = 3
    }

    private static let hotKeySignature: OSType = 0x56414E45 // 'VANE'

    private final class CallbackBox: @unchecked Sendable {
        weak var manager: GlobalHotkeyManager?
        init(manager: GlobalHotkeyManager) {
            self.manager = manager
        }
    }

    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var registeredRefs: [Action: EventHotKeyRef] = [:]
    nonisolated(unsafe) private var retainedBox: Unmanaged<CallbackBox>?
    public var onAction: ((Action) -> Void)?

    public init() {
        installHandler()
    }

    deinit {
        invalidateNonIsolated()
    }

    public func invalidate() {
        invalidateNonIsolated()
    }

    nonisolated private func invalidateNonIsolated() {
        for (_, ref) in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        if let box = retainedBox {
            box.takeUnretainedValue().manager = nil
            box.release()
            retainedBox = nil
        }
    }

    public func apply(_ config: GlobalHotkeysConfig) {
        unregisterAll()
        if let spec = config.toggleMenu {
            register(action: .toggleMenu, spec: spec)
        }
        if let spec = config.openClipboardPrimary {
            register(action: .openClipboardPrimary, spec: spec)
        }
        if let spec = config.openClipboardAlternative {
            register(action: .openClipboardAlternative, spec: spec)
        }
    }

    private func unregisterAll() {
        for (_, ref) in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
    }

    private func register(action: Action, spec: HotkeySpec) {
        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            spec.keyCode,
            spec.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            registeredRefs[action] = ref
        } else {
            NSLog("Vane RegisterEventHotKey failed for action %u (OSStatus %d)", action.rawValue, status)
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let box = Unmanaged.passRetained(CallbackBox(manager: self))
        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalHotkeyManager.hotKeySignature,
                      let action = Action(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let callbackBox = Unmanaged<CallbackBox>.fromOpaque(userData).takeUnretainedValue()
                if Thread.isMainThread {
                    return MainActor.assumeIsolated {
                        guard let manager = callbackBox.manager else {
                            return OSStatus(eventNotHandledErr)
                        }
                        manager.onAction?(action)
                        return noErr
                    }
                }
                DispatchQueue.main.async {
                    callbackBox.manager?.onAction?(action)
                }
                return noErr
            },
            1,
            &eventType,
            box.toOpaque(),
            &handler
        )
        if status == noErr, let handler {
            retainedBox = box
            eventHandlerRef = handler
        } else {
            box.release()
            NSLog("Vane InstallEventHandler failed (OSStatus %d)", status)
        }
    }

    // MARK: - Helpers for UI Shortcut Recorder

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        return mods
    }

    public static func displayString(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, characters: String?) -> String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option) { out += "⌥" }
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        let keyLabel = (characters?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "#\(keyCode)"
        return out + keyLabel
    }
}
