import AppKit
import Carbon.HIToolbox

/// A key with its modifiers, as the user pressed it.
struct Combo: Equatable {
    var code: Int, mods: NSEvent.ModifierFlags

    static let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    /// Not ⌃⌘A, which WeChat and QQ use for their screenshots.
    static let standard = Combo(code: kVK_ANSI_A, mods: [.control, .shift])

    init(code: Int, mods: NSEvent.ModifierFlags) { self.code = code; self.mods = mods.intersection(Self.all) }
    init(_ e: NSEvent) { self.init(code: Int(e.keyCode), mods: e.modifierFlags) }

    private static let named: [Int: String] = [
        kVK_Space: "空格", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "Esc", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_ANSI_KeypadEnter: "⌤",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13,
                                       kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    /// For example ⌃⇧A, in the order the system's own menus use.
    var text: String {
        let m: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return m.filter { mods.contains($0.0) }.map(\.1).joined() + key
    }

    /// One text for every key.
    var caps: [String] { text.dropLast(key.count).map(String.init) + [key] }

    /// The same key for a menu to show; empty when menus have no sign for it.
    var menuKey: String {
        let special: [Int: Int] = [kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
                                   kVK_Home: NSHomeFunctionKey, kVK_End: NSEndFunctionKey, kVK_PageUp: NSPageUpFunctionKey, kVK_PageDown: NSPageDownFunctionKey,
                                   kVK_Space: 32, kVK_Return: 13, kVK_Tab: 9, kVK_Delete: 8]
        let code = special[code] ?? Self.functionKeys.firstIndex(of: code).map { NSF1FunctionKey + $0 }
        if let code { return String(UnicodeScalar(UInt16(code)).map(Character.init) ?? " ") }
        return key.count == 1 ? key.lowercased() : ""
    }

    private var key: String {
        if let n = Self.named[code] { return n }
        if let i = Self.functionKeys.firstIndex(of: code) { return "F\(i + 1)" }
        // What the current keyboard layout has on this key.
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true).flatMap { NSEvent(cgEvent: $0) }
        let s = e?.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        return s.isEmpty ? "键 \(code)" : s
    }

    /// Why this would be a bad choice, or nil. The key is taken away from every other program.
    var problem: String? {
        if !Self.functionKeys.contains(code) {
            if mods.isSubset(of: .shift) { return "要加上 ⌃、⌥ 或 ⌘，不然会影响打字" }
            if mods == .command { return "\(text) 可能是别的软件的常用键，请再加一个 ⌃、⌥ 或 ⇧" }
        }
        if systemUses { return "\(text) 已经被系统占用，请换一个" }
        return nil
    }

    private var systemUses: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyCode] as? Int == code
                && ($0[kHISymbolicHotKeyModifiers] as? Int).map { $0 & Int(cmdKey | shiftKey | optionKey | controlKey) } == Int(carbon)
        }
    }

    var carbon: UInt32 {
        let m: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return UInt32(m.filter { mods.contains($0.0) }.reduce(0) { $0 | $1.1 })
    }

    /// Nothing saved yet: the standard one. An empty list: switched off.
    static func load(_ d: UserDefaults = .standard) -> Combo? {
        guard let v = d.array(forKey: "hotkey") as? [Int] else { return standard }
        return v.count == 2 ? Combo(code: v[0], mods: .init(rawValue: UInt(v[1]))) : nil
    }
    static func save(_ c: Combo?, _ d: UserDefaults = .standard) {
        d.set(c.map { [$0.code, Int($0.mods.rawValue)] } ?? [], forKey: "hotkey")
    }
}

/// A system-wide key; it works without any permission, whichever program is in front.
final class HotKey {
    private static var last: UInt32 = 0
    static let signature: OSType = 0x53534E50
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    let id: UInt32
    private let action: () -> Void

    /// Nil when the system refuses the key.
    init?(_ c: Combo, _ action: @escaping () -> Void) {
        self.action = action
        Self.last += 1
        id = Self.last
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            // Every handler hears of every key: leave those of the others alone.
            let k = Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue()
            var i = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &i) == noErr,
                  i.signature == HotKey.signature, i.id == k.id else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { k.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let e = RegisterEventHotKey(UInt32(c.code), c.carbon, EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &key)
        if e != noErr { Log.write("无法注册 \(c.text)：\(e)"); release(); return nil }
    }

    func release() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil; handler = nil
    }
    deinit { release() }
}
