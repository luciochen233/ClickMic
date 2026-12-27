import SwiftUI

/// The box at the foot of the sidebar: the connected remotes, or the way to connect one.
struct SidebarRemoteBox: View {
    struct Remote: Identifiable {
        let id: UUID
        let name: String
        /// Tells two remotes of the same model apart.
        let systemName: String?
        let help: String
        let status: RemoteDeviceCardStatus
        let statusDetail: String
        let statusDisplayOverride: RemoteDeviceCardStatusDisplay?
        let batteryLevel: Int?
        let powerState: RemotePowerState?
        let showsBattery: Bool
        let isSelected: Bool
        let canRecoverVoice: Bool
    }

    let remotes: [Remote]
    /// Hides the short checks right after a remote connects.
    let settlesTransientStatus: Bool
    let emptyText: String
    let emptyActionTitle: String
    let recoverVoiceTitle: String
    let recoverVoiceHelp: String
    let isRecoverVoiceDisabled: Bool
    let onSelect: (UUID) -> Void
    let onRecoverVoice: () -> Void
    let onEmptyAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if remotes.isEmpty {
                emptyState
            } else {
                ForEach(remotes) { remote in
                    row(remote)
                        .id(remote.id)
                }
            }
        }
        .font(.system(size: 12))
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.18))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sidebar-remote")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(emptyText).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "appletvremote.gen4.fill")
            }
            .foregroundStyle(.secondary)
            Button(action: onEmptyAction) {
                Text(emptyActionTitle)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .compatibilityButtonStyle(.standard)
            .controlSize(.small)
        }
        .padding(5)
    }

    private func row(_ remote: Remote) -> some View {
        // With a single remote there is nothing to choose, so nothing is marked as chosen.
        let isMarked = remote.isSelected && remotes.count > 1
        return VStack(alignment: .leading, spacing: 5) {
            Button { onSelect(remote.id) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(remote.name)
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    if let systemName = remote.systemName {
                        Text(systemName).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    SettledRemoteStatus(
                        observed: remote.status, displayOverride: remote.statusDisplayOverride,
                        settlesTransientStatus: settlesTransientStatus
                    ) { display in
                        // The status and the battery share a line if there is room for both.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                statusLabel(display).fixedSize()
                                Spacer(minLength: 0)
                                battery(remote)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                statusLabel(display).fixedSize(horizontal: false, vertical: true)
                                battery(remote)
                            }
                        }
                    }
                }
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isMarked ? Color.accentColor.opacity(0.14) : .clear)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(remote.help)
            .accessibilityLabel("\(remote.help), \(remote.statusDetail)")
            .accessibilityAddTraits(isMarked ? .isSelected : [])
            if remote.canRecoverVoice {
                Button(recoverVoiceTitle, action: onRecoverVoice)
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .disabled(isRecoverVoiceDisabled)
                    .help(recoverVoiceHelp)
                    .padding(.leading, 5)
                    .padding(.bottom, 4)
            }
        }
    }

    private func statusLabel(_ display: RemoteDeviceCardStatusDisplay) -> some View {
        HStack(spacing: 5) {
            if display.status.isProgressing, !display.isVerifying {
                ProgressView().controlSize(.mini).scaleEffect(0.75).frame(width: 8, height: 12)
            } else {
                Circle()
                    .fill(display.isVerifying ? Color.secondary : display.status.color)
                    .frame(width: 6, height: 6)
            }
            Text(LocalizedStringKey((display.isVerifying ? .connected : display.status).message.key))
                .foregroundStyle(display.status.isFailure ? display.status.color : .secondary)
        }
    }

    @ViewBuilder
    private func battery(_ remote: Remote) -> some View {
        if remote.showsBattery {
            RemoteBatteryLabel(level: remote.batteryLevel, powerState: remote.powerState).fixedSize()
        }
    }
}
