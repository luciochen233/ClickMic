import Testing
@testable import RemoteMic

@Suite struct KeyboardDevicesTests {
    @Test(arguments: [
        (0x4C, 0x321, "Magic Keyboard", "Bluetooth" as String?, 0x7B13 as Int?, true),
        (0x5AC, 0x24F, "USB Keyboard", "USB", 0x14100000, true),
        (0x5AC, 0x342, "Apple Internal Keyboard / Trackpad", "FIFO", 0, true),
        (0x5AC, 0x24F, "Karabiner DriverKit VirtualHIDKeyboard 1.8.0", nil, 0, false),
        (0x5AC, 0x24F, "Keyboard", nil, 0, false),
        (0x1234, 0x5678, "Keyboard", "Virtual", 1, false),
        (0x2717, 0x32B8, "Remote", "Bluetooth Low Energy", 1, false),
    ])
    func realKeyboardsOnly(vendor: Int, product: Int, name: String, transport: String?, location: Int?, isReal: Bool) {
        #expect(KeyboardService.isRealKeyboard(
            vendorID: vendor, productID: product, name: name, transport: transport, locationID: location
        ) == isReal)
    }

    @Test func aServiceWithoutAVendorOrProductIsLeftOut() {
        #expect(!KeyboardService.isRealKeyboard(vendorID: nil, productID: 1, name: "", transport: "USB", locationID: 1))
        #expect(!KeyboardService.isRealKeyboard(vendorID: 1, productID: nil, name: "", transport: "USB", locationID: 1))
    }

    @Test func oneEntryForEachKeyboardInAStableOrder() {
        let zeta = KeyboardServiceBox(id: 1, identity: KeyboardIdentity(vendorID: 1, productID: 1))
        zeta.name = "Zeta"
        let unnamed = KeyboardServiceBox(id: 2)
        unnamed.name = " "
        let alpha = KeyboardServiceBox(id: 3)
        alpha.name = " alpha \n"
        alpha.isBluetooth = true
        let expected = [
            ConnectedKeyboard(identity: .test, name: "alpha", isBluetooth: true),
            ConnectedKeyboard(identity: zeta.identity, name: "Zeta", isBluetooth: false),
        ]
        for boxes in [[zeta, unnamed, alpha], [alpha, zeta, unnamed]] {
            #expect(SystemKeyboards(services: { boxes.map(\.service) }).connectedKeyboards() == expected)
        }
    }

    @Test func heldKeys() {
        var held = HeldKeys()
        func take(_ usage: UInt32, _ isDown: Bool = true, page: UInt32 = 7) -> Bool {
            held.take(usagePage: page, usage: usage, isDown: isDown)
        }
        let first = take(0x4C), again = take(0x4C), second = take(0xE7)
        #expect(first && !again && second)
        // Rollover codes, what is past the keys and other pages.
        let others = [0, 1, 2, 3, 0xE8, 0xFFFF_FFFF].map { take($0) } + [take(0x04, page: 0x0C)]
        #expect(!others.contains(true))
        #expect(held.keys == [.key(0x4C), .key(0xE7)])
        let released = take(0x4C, false)
        #expect(released && held.keys == [.key(0xE7)])
        let cleared = held.clear(), twice = held.clear()
        #expect(cleared && !twice && held.keys.isEmpty)
    }
}
