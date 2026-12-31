import Foundation
import IOKit.hid

/// The keys that are held down, from the values that a keyboard reports.
struct HeldKeys {
    private(set) var keys: Set<KeyboardUsage> = []

    /// True if the set is another one now. Below 0x04 are the codes for too many keys at once.
    mutating func take(usagePage: UInt32, usage: UInt32, isDown: Bool) -> Bool {
        guard usagePage == 0x07, (0x04 ... 0xE7).contains(usage) else { return false }
        let key = KeyboardUsage.key(UInt64(usage))
        return isDown ? keys.insert(key).inserted : keys.remove(key) != nil
    }

    mutating func clear() -> Bool {
        defer { keys = [] }
        return !keys.isEmpty
    }
}

/// Reads one keyboard beside the system, without taking it. What is pressed is not kept or logged.
final class KeyboardPressWatcher: KeyboardPressSource {
    var onChange: ((Set<KeyboardUsage>) -> Void)?

    private var manager: IOHIDManager?
    private var identity: KeyboardIdentity?
    private var held = HeldKeys()

    deinit { close() }

    func watch(_ identity: KeyboardIdentity?) {
        let allowed = identity != nil && HIDRemoteMonitor.isInputMonitoringGranted
        if allowed, manager != nil, identity == self.identity { return }
        close()
        if held.clear() { onChange?(held.keys) }
        self.identity = identity
        if allowed, let identity { open(identity) }
    }

    private func open(_ identity: KeyboardIdentity) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: identity.vendorID,
            kIOHIDProductIDKey: identity.productID,
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ] as CFDictionary)
        IOHIDManagerSetInputValueMatching(manager, [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad] as CFDictionary)
        // Not retained: `close` takes both callbacks away before the object goes.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            Unmanaged<KeyboardPressWatcher>.fromOpaque(context).takeUnretainedValue().take(value)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, _ in
            guard let context else { return }
            Unmanaged<KeyboardPressWatcher>.fromOpaque(context).takeUnretainedValue().lostDevice()
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = manager
        if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) != kIOReturnSuccess { close() }
    }

    private func close() {
        guard let manager else { return }
        self.manager = nil
        IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func take(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        if held.take(
            usagePage: IOHIDElementGetUsagePage(element), usage: IOHIDElementGetUsage(element),
            isDown: IOHIDValueGetIntegerValue(value) != 0
        ) { onChange?(held.keys) }
    }

    /// The keyboard went away with keys down.
    private func lostDevice() {
        if held.clear() { onChange?(held.keys) }
    }
}
