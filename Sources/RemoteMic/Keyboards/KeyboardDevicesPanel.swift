import SwiftUI

/// On the Connection page: the added keyboards, and the way to add one.
struct KeyboardDevicesPanel: View {
    @ObservedObject var keyboards: KeyboardController
    @ObservedObject var settings: AppSettings
    /// Opens the Buttons page, which shows the selected keyboard.
    let onOpen: () -> Void

    @EnvironmentObject private var localization: LocalizationStore
    @State private var isChoosing = false
    @State private var isAddHovered = false
    @State private var pendingRemoval: KeyboardProfile?

    var body: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 12) {
                addRow
                ForEach(settings.keyboards.keyboards) { keyboard in
                    Divider()
                    row(keyboard)
                }
            }
        }
        .confirmationDialog(
            LocalizedMessage("keyboards.remove.title", arguments: [pendingRemoval?.name ?? ""]).text(using: localization),
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button(localization.text("keyboards.remove.action"), role: .destructive) {
                if let pendingRemoval { keyboards.remove(pendingRemoval.id) }
                pendingRemoval = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) { pendingRemoval = nil }
        } message: {
            Text(localization.text("keyboards.remove.detail"))
        }
    }

    /// Looks like “Add a Remote”.
    private var addRow: some View {
        Button { isChoosing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("keyboards.add.title"))
                        .font(.system(size: 13, weight: .medium))
                    Text(localization.text("keyboards.add.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isAddHovered ? Color.primary.opacity(0.045) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-6)
        .onHover { isAddHovered = $0 }
        .accessibilityIdentifier("connection-add-keyboard")
        .accessibilityLabel(Text(localization.text("keyboards.add.title")))
        .accessibilityHint(Text(localization.text("keyboards.add.detail")))
        .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
            KeyboardChoiceList(keyboards: keyboards) { keyboard in
                isChoosing = false
                keyboards.add(keyboard)
                onOpen()
            }
            .environmentObject(localization)
        }
    }

    private func row(_ keyboard: KeyboardProfile) -> some View {
        let isConnected = keyboards.isConnected(keyboard)
        let description = HStack(spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(keyboard.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Circle()
                        .fill(isConnected ? RemoteDeviceCardStatus.connected.color : Color.secondary)
                        .frame(width: 6, height: 6)
                    Text(localization.text("remote.card.status.\(isConnected ? "connected" : "disconnected")"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        let buttons = HStack(spacing: 8) {
            Button(localization.text("keyboards.row.open")) {
                keyboards.select(keyboard.id)
                onOpen()
            }
            Button(localization.text("keyboards.remove.action")) { pendingRemoval = keyboard }
        }
        .compatibilityButtonStyle(.standard)
        .fixedSize()
        // Long names of the buttons go below the keyboard.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                description.fixedSize()
                Spacer(minLength: 8)
                buttons
            }
            VStack(alignment: .leading, spacing: 8) {
                description
                buttons.padding(.leading, 36)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The connected keyboards that were not added. It follows what is plugged in.
struct KeyboardChoiceList: View {
    @ObservedObject var keyboards: KeyboardController
    let onChoose: (ConnectedKeyboard) -> Void

    @EnvironmentObject private var localization: LocalizationStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localization.text("keyboards.add.choose"))
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if keyboards.available.isEmpty {
                Text(localization.text("keyboards.add.none"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 4) {
                    ForEach(keyboards.available) { keyboard in
                        ChoiceButton(isSelected: false) { onChoose(keyboard) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: keyboard.isBluetooth ? "wave.3.right" : "cable.connector")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                    // There is no text for a cable, so only Bluetooth is read out.
                                    .accessibilityLabel(localization.text("permission.bluetooth.title"))
                                    .accessibilityHidden(!keyboard.isBluetooth)
                                Text(keyboard.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}
