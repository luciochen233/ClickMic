import SwiftUI

enum PermissionVisualState {
    case granted
    case pending
    case notNeeded

    func title(using localization: LocalizationStore) -> String {
        switch self {
        case .granted: return localization.text("permission.status.enabled")
        case .pending: return localization.text("permission.status.pending")
        case .notNeeded: return localization.text("permission.status.not_needed")
        }
    }

    var tint: Color {
        switch self {
        case .granted: return .green
        case .pending: return .orange
        case .notNeeded: return .secondary
        }
    }
}

/// Splits the macOS permissions into those that still have to be granted and the rest.
/// Only a permission that this Mac's way of using ClickMic needs can be missing.
struct SettingsPermissionOverview: Equatable {
    let bluetooth: PermissionVisualState
    let inputMonitoring: PermissionVisualState
    let accessibility: PermissionVisualState
    let automation: PermissionVisualState

    var missing: [SettingsPermissionKind] {
        SettingsPermissionKind.allCases.filter { state(of: $0) == .pending }
    }

    var others: [SettingsPermissionKind] {
        SettingsPermissionKind.allCases.filter { state(of: $0) != .pending }
    }

    var isReady: Bool { missing.isEmpty }

    /// These two can look granted in System Settings and still belong to an older copy of the app.
    var mayNeedToBeGrantedAgain: Bool {
        inputMonitoring == .pending || accessibility == .pending
    }

    func state(of permission: SettingsPermissionKind) -> PermissionVisualState {
        switch permission {
        case .bluetooth: return bluetooth
        case .inputMonitoring: return inputMonitoring
        case .accessibility: return accessibility
        case .automation: return automation
        }
    }
}

extension SettingsPermissionKind {
    var symbol: String {
        switch self {
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .inputMonitoring: return "keyboard"
        case .accessibility: return "accessibility"
        case .automation: return "gearshape.2"
        }
    }

    var titleKey: String {
        switch self {
        case .bluetooth: return "permission.bluetooth.title"
        case .inputMonitoring: return "permission.input_monitoring.title"
        case .accessibility: return "permission.accessibility.title"
        case .automation: return "permission.automation.title"
        }
    }

    var detailKey: String {
        switch self {
        case .bluetooth: return "permission.bluetooth.description"
        case .inputMonitoring: return "permission.input_monitoring.description"
        case .accessibility: return "permission.accessibility.description"
        case .automation: return "permission.automation.description"
        }
    }
}
