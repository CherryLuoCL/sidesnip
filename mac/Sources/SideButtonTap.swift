import CoreGraphics
import Foundation

/// Watches the extra mouse buttons system-wide and swallows the trigger button.
/// Runs on its own thread, so a busy UI can never delay the mouse.
final class SideButtonTap {
    /// Button numbers as macOS reports them: 0 left, 1 right, 2 middle, 3 and up are extra buttons.
    var trigger: Int {
        get { lock.withLock { _trigger } }
        set { lock.withLock { _trigger = newValue } }
    }
    var running: Bool { lock.withLock { port != nil } }

    /// Both are called on the main queue.
    var onTrigger: () -> Void = {}
    var onSeen: (Int) -> Void = { _ in }

    private let lock = NSLock()
    private var _trigger: Int
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var installed = ContinuousClock.now
    private var swallowed: Int?          // button whose "up" must be swallowed too

    init(trigger: Int) { _trigger = trigger }

    /// Whether the side button is switched on. It is off at first, as it needs a permission that the shortcut does without.
    /// Whoever used it before there was a switch keeps it.
    static func wanted(granted: Bool, _ d: UserDefaults = .standard) -> Bool {
        d.object(forKey: "sideButton") as? Bool ?? (granted || d.bool(forKey: "sideButtonUsed"))
    }

    /// Needs the Accessibility permission; returns false without it.
    func start() -> Bool {
        if running { return true }
        let mask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue) | CGEventMask(1 << CGEventType.otherMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, me in
            Unmanaged<SideButtonTap>.fromOpaque(me!).takeUnretainedValue().handle(type, event)
                ? nil : Unmanaged.passUnretained(event)
        }
        // At the hardware level and first in line: scroll tools and input methods also filter the side buttons
        // there, and what they swallow never gets as far as the session level.
        guard let p = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { port = p; swallowed = nil; installed = .now }
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [self] in
            lock.withLock { loop = CFRunLoopGetCurrent() }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, p, 0), .commonModes)
            CGEvent.tapEnable(tap: p, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "SideButtonTap"
        t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
        return true
    }

    func stop() {
        let (p, l) = lock.withLock { () -> (CFMachPort?, CFRunLoop?) in
            defer { port = nil; loop = nil; swallowed = nil }
            return (port, loop)
        }
        if let p { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }
        if let l { CFRunLoopStop(l) }
    }

    /// Called regularly. The system can switch a tap off without telling anyone, and a program started later
    /// goes in front of this one, so the tap is also installed afresh every minute (never while the button is held).
    func keepAlive(renewAfter limit: Duration = .seconds(60)) {
        let (current, renew) = lock.withLock { (port, swallowed == nil && ContinuousClock.now - installed >= limit) }
        guard let p = current else { return }
        if renew { stop(); _ = start(); return }
        if !CGEvent.tapIsEnabled(tap: p) { CGEvent.tapEnable(tap: p, enable: true); Log.write("事件监听被系统停用，已重新启用") }
    }

    /// Returns true when the event must not reach other programs. Only posts a notice, never does work here.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let p = lock.withLock({ port }) { CGEvent.tapEnable(tap: p, enable: true) }
            return false
        case .otherMouseDown:
            let n = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let mine = lock.withLock { () -> Bool in
                if n == _trigger { swallowed = n; return true }
                return false
            }
            DispatchQueue.main.async { [self] in
                onSeen(n)
                if mine { onTrigger() }
            }
            return mine
        case .otherMouseUp:
            let n = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            return lock.withLock {
                if swallowed == n { swallowed = nil; return true }
                return false
            }
        default:
            return false
        }
    }
}
