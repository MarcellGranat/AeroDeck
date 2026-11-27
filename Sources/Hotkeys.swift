import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key + modifiers, stored as text like "ctrl+opt+t".
struct KeyCombo: Hashable {
    var keyCode: UInt16
    var mods: UInt   // NSEvent.ModifierFlags raw value (cmd/opt/ctrl/shift only)

    static let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.mods = modifiers.intersection(Self.relevant).rawValue
    }

    init?(string: String) {
        let parts = string.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, !keyName.isEmpty, let code = Self.codes[keyName] else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for p in parts.dropLast() {
            switch p {
            case "ctrl", "control", "⌃": flags.insert(.control)
            case "opt", "option", "alt", "⌥": flags.insert(.option)
            case "cmd", "command", "⌘": flags.insert(.command)
            case "shift", "⇧": flags.insert(.shift)
            default: return nil
            }
        }
        self.init(keyCode: code, modifiers: flags)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mods) }

    var stringValue: String {
        var p: [String] = []
        if flags.contains(.control) { p.append("ctrl") }
        if flags.contains(.option) { p.append("opt") }
        if flags.contains(.shift) { p.append("shift") }
        if flags.contains(.command) { p.append("cmd") }
        p.append(Self.names[keyCode] ?? "?")
        return p.joined(separator: "+")
    }

    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        let name = Self.names[keyCode] ?? "?"
        s += Self.symbols[name] ?? name.uppercased()
        return s
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43,
        "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
        "delete": 51, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
    static let names: [UInt16: String] = Dictionary(uniqueKeysWithValues: codes.map { ($1, $0) })
    static let symbols: [String: String] = [
        "return": "↩", "space": "Space", "tab": "⇥", "delete": "⌫", "escape": "⎋",
        "left": "←", "right": "→", "up": "↑", "down": "↓",
        "f1": "F1", "f2": "F2", "f3": "F3", "f4": "F4", "f5": "F5", "f6": "F6",
        "f7": "F7", "f8": "F8", "f9": "F9", "f10": "F10", "f11": "F11", "f12": "F12",
    ]

    static func display(_ string: String) -> String? { KeyCombo(string: string)?.display }
}

/// System-wide hotkeys via Carbon's RegisterEventHotKey (no Accessibility permission needed).
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if status == noErr {
                let id = hk.id
                Task { @MainActor in HotKeyCenter.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Returns false when the combo is already taken by another app.
    @discardableResult
    func register(_ combo: KeyCombo, _ action: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.carbonModifiers,
                                         EventHotKeyID(signature: OSType(0x4144_4B48), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref)
        actions[id] = action
        return true
    }

    func unregisterAll() {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        actions.removeAll()
    }

    private func fire(_ id: UInt32) { actions[id]?() }
}

/// Click, then press a shortcut. Esc cancels, ⌫ clears.
struct HotkeyField: View {
    @Binding var value: String
    var placeholder = "Record Shortcut"
    @State private var recording = false
    @State private var monitor: Any?

    init(value: Binding<String>, placeholder: String = "Record Shortcut") {
        _value = value
        self.placeholder = placeholder
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Text(recording ? "Press keys…" : (KeyCombo.display(value) ?? placeholder))
                    .font(.system(.body, design: recording ? .default : .rounded))
                    .foregroundStyle(recording ? Color.accentColor : (value.isEmpty ? Color.secondary : Color.primary))
                    .frame(minWidth: 104)
            }
            .help("Click, then press a key combination with ⌃, ⌥ or ⌘")
            if !value.isEmpty && !recording {
                Button { value = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Clear shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        HotKeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(KeyCombo.relevant)
            if event.keyCode == 53 && mods.isEmpty { stop(); return nil }          // esc
            if event.keyCode == 51 && mods.isEmpty { value = ""; stop(); return nil } // delete
            let needsMod = !(KeyCombo.names[event.keyCode]?.hasPrefix("f") ?? false) || event.keyCode == 3
            if KeyCombo.names[event.keyCode] == nil
                || (needsMod && (mods.isEmpty || mods == .shift)) {
                NSSound.beep()
                return nil
            }
            value = KeyCombo(keyCode: event.keyCode, modifiers: mods).stringValue
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording {
            recording = false
            AppModel.shared.registerHotkeys()
        }
    }
}
