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

    @ObservedObject var keyboards: KeyboardController
    let addedKeyboards: KeyboardPreferences
    /// A person without a remote does not need the way to connect one next to a keyboard.
    let hidesEmptyState: Bool
    let remotes: [Remote]
    /// Hides the short checks right after a remote connects.
    let settlesTransientStatus: Bool
    let emptyText: String
    let emptyActionTitle: String
    let recoverVoiceTitle: String
    let recoverVoiceHelp: String
    let isRecoverVoiceDisabled: Bool
    let onSelect: (UUID) -> Void
    let onSelectKeyboard: (UUID) -> Void
    let onRecoverVoice: () -> Void
    let onEmptyAction: () -> Void

    /// Only keyboards that are connected now have a row.
    static func rows(_ added: KeyboardPreferences, connected: [ConnectedKeyboard]) -> [KeyboardProfile] {
        added.keyboards.filter { keyboard in connected.contains { $0.identity == keyboard.identity } }
    }

    /// The device that the Buttons page shows is marked. With a single row there is nothing to choose.
    static func isMarked(keyboard id: UUID, selectedKeyboard: UUID?, rowCount: Int) -> Bool {
        rowCount > 1 && id == selectedKeyboard
    }

    static func isMarked(remoteIsSelected: Bool, selectedKeyboard: UUID?, rowCount: Int) -> Bool {
        rowCount > 1 && remoteIsSelected && selectedKeyboard == nil
    }

    static func showsEmptyState(remoteCount: Int, keyboardCount: Int, hidesEmptyState: Bool) -> Bool {
        remoteCount == 0 && (keyboardCount == 0 || !hidesEmptyState)
    }

    /// A click on the only remote shows its connection, unless a keyboard is there to choose from or was chosen.
    static func remoteClickShowsConnection(
        remoteCount: Int, added: KeyboardPreferences, connected: [ConnectedKeyboard]
    ) -> Bool {
        remoteCount == 1 && added.selectedID == nil && rows(added, connected: connected).isEmpty
    }

    private var keyboardRows: [KeyboardProfile] { Self.rows(addedKeyboards, connected: keyboards.connected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(remotes) { remote in
                row(remote)
                    .id(remote.id)
            }
            ForEach(keyboardRows) { keyboard in
                keyboardRow(keyboard)
            }
            if Self.showsEmptyState(
                remoteCount: remotes.count, keyboardCount: keyboardRows.count, hidesEmptyState: hidesEmptyState
            ) {
                if !keyboardRows.isEmpty { Divider() }
                emptyState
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
        // With a single device there is nothing to choose, so nothing is marked as chosen.
        let isMarked = Self.isMarked(
            remoteIsSelected: remote.isSelected, selectedKeyboard: addedKeyboards.selectedID,
            rowCount: remotes.count + keyboardRows.count
        )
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

    private func keyboardRow(_ keyboard: KeyboardProfile) -> some View {
        let isMarked = Self.isMarked(
            keyboard: keyboard.id, selectedKeyboard: addedKeyboards.selectedID,
            rowCount: remotes.count + keyboardRows.count
        )
        return Button { onSelectKeyboard(keyboard.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(keyboard.name)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Circle().fill(RemoteDeviceCardStatus.connected.color).frame(width: 6, height: 6)
                        Text("remote.card.status.connected").foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    // Tells it apart from a remote.
                    Image(systemName: "keyboard").foregroundStyle(.secondary).accessibilityHidden(true)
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
        .help(keyboard.name)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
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
