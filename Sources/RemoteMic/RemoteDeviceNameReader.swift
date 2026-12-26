enum RemoteDeviceNameRefreshReason: String {
    case startup
    case connection
    case foreground
    case page
    case peripheralEvent = "peripheral_event"
}
