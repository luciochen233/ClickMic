import Foundation

/// macOS 对辅助功能（AX / TCC Accessibility）权限的命名和授权流程随版本变化：
/// - macOS 26 及更早：辅助功能，勾选开关或把 App 拖入列表；
/// - macOS 27.0–27.2：设备控制和数据访问，仍是列表授权；
/// - macOS 27.3 及以后：系统与 App 保护覆盖，需要点 +、选择最近请求的 App、
///   覆盖系统保护、确认警告并完成认证。
enum AccessibilityPermissionEra: Equatable, CaseIterable {
    case accessibility
    case deviceControlAndDataAccess
    case systemAndAppProtectionOverride

    static func resolve(operatingSystemVersion version: OperatingSystemVersion) -> Self {
        if version.majorVersion >= 28 {
            return .systemAndAppProtectionOverride
        }
        if version.majorVersion == 27 {
            return version.minorVersion >= 3
                ? .systemAndAppProtectionOverride
                : .deviceControlAndDataAccess
        }
        return .accessibility
    }

    static func current(processInfo: ProcessInfo = .processInfo) -> Self {
        resolve(operatingSystemVersion: processInfo.operatingSystemVersion)
    }

    /// The text key of the name this macOS version gives the permission.
    var nameKey: String {
        switch self {
        case .accessibility: "permission.accessibility.name.accessibility"
        case .deviceControlAndDataAccess: "permission.accessibility.name.device_control"
        case .systemAndAppProtectionOverride: "permission.accessibility.name.protection_override"
        }
    }

    /// People know the permission as “Accessibility”, so newer systems show both names.
    var isRenamed: Bool { self != .accessibility }

    var usesProtectionOverrideGuide: Bool {
        self == .systemAndAppProtectionOverride
    }
}
