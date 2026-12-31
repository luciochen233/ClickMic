import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// One HID service of a keyboard. One keyboard can have several.
struct KeyboardService {
    let registryID: UInt64
    let identity: KeyboardIdentity
    /// Never written to the log.
    let name: String
    let isBluetooth: Bool
    /// The closures keep the service and its client alive.
    let readMappings: () -> [HIDUsageMapping]
    let setMappings: ([HIDUsageMapping]) -> Bool

    /// The keyboards of this Mac, without the remote and without those that programs make.
    static func system() -> [KeyboardService] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services.compactMap { service in
            func property(_ key: String) -> Any? { IOHIDServiceClientCopyProperty(service, key as CFString) }
            func number(_ key: String) -> Int? { (property(key) as? NSNumber)?.intValue }
            guard IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0
            else { return nil }
            let name = property(kIOHIDProductKey) as? String ?? ""
            let transport = property(kIOHIDTransportKey) as? String
            let vendorID = number(kIOHIDVendorIDKey), productID = number(kIOHIDProductIDKey)
            guard isRealKeyboard(
                vendorID: vendorID, productID: productID, name: name,
                transport: transport, locationID: number(kIOHIDLocationIDKey)
            ), let vendorID, let productID,
                let registryID = (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
            else { return nil }
            return KeyboardService(
                registryID: registryID,
                identity: KeyboardIdentity(vendorID: vendorID, productID: productID),
                name: name,
                isBluetooth: transport?.hasPrefix("Bluetooth") == true,
                readMappings: {
                    // The client has to live as long as its service is used.
                    withExtendedLifetime(client) {
                        (property("UserKeyMapping") as? [[String: NSNumber]] ?? [])
                            .compactMap(HIDUsageMapping.init(property:))
                    }
                },
                setMappings: { mappings in
                    withExtendedLifetime(client) {
                        IOHIDServiceClientSetProperty(
                            service, "UserKeyMapping" as CFString, mappings.map(\.property) as CFArray
                        )
                    }
                }
            )
        }
    }

    /// The remote has buttons of its own. A keyboard that a program makes, like the one of Karabiner,
    /// says that it is virtual, or has no way it is connected by and no place.
    static func isRealKeyboard(
        vendorID: Int?, productID: Int?, name: String, transport: String?, locationID: Int?
    ) -> Bool {
        guard let vendorID, let productID, !(vendorID == 0x2717 && productID == 0x32B8) else { return false }
        if name.localizedCaseInsensitiveContains("virtual") || transport?.lowercased() == "virtual" { return false }
        return !((transport ?? "").isEmpty && (locationID ?? 0) == 0)
    }
}

final class SystemKeyboards: KeyboardDeviceSource {
    var onChange: (() -> Void)?

    private let services: () -> [KeyboardService]
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var looks: [DispatchWorkItem] = []

    init(services: @escaping () -> [KeyboardService] = KeyboardService.system) {
        self.services = services
    }

    deinit { stop() }

    func connectedKeyboards() -> [ConnectedKeyboard] {
        Dictionary(grouping: services(), by: \.identity).map { identity, services in
            let names = services.sorted { $0.registryID < $1.registryID }
                .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            return ConnectedKeyboard(
                identity: identity,
                name: names.first { !$0.isEmpty } ?? "",
                isBluetooth: services.contains(where: \.isBluetooth)
            )
        }
        .sorted {
            ($0.name.lowercased(), $0.identity.vendorID, $0.identity.productID)
                < ($1.name.lowercased(), $1.identity.vendorID, $1.identity.productID)
        }
    }

    /// Hears of services that come and go. This needs no permission.
    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let callback: IOServiceMatchingCallback = { context, iterator in
            SystemKeyboards.drain(iterator)
            guard let context else { return }
            Unmanaged<SystemKeyboards>.fromOpaque(context).takeUnretainedValue().lookSoon()
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(
                port, type, IOServiceMatching("IOHIDEventService"), callback,
                Unmanaged.passUnretained(self).toOpaque(), &iterator
            ) == KERN_SUCCESS else { continue }
            // Reading what is there now arms the notification.
            Self.drain(iterator)
            iterators.append(iterator)
        }
    }

    func stop() {
        looks.forEach { $0.cancel() }
        looks = []
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        // Takes its source off the run loop too.
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 { IOObjectRelease(object) }
    }

    /// Services come in bursts and are not always ready at once: looks shortly after the last one, and once more.
    private func lookSoon() {
        looks.forEach { $0.cancel() }
        looks = [0.3, 2].map { delay in
            let look = DispatchWorkItem { [weak self] in self?.onChange?() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: look)
            return look
        }
    }
}
