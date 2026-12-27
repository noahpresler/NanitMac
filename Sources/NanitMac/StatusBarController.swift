import AppKit
import Carbon
import Combine
import NanitMacCore
import SwiftUI

/// Quiet moon menu bar icon, popover, and global ⌥⌘N shortcut.
@MainActor
public final class StatusBarController: NSObject, NSPopoverDelegate {
    private let model: MonitorAppModel
    private let updater: AppUpdater
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var cancellables: Set<AnyCancellable> = []
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    public init(model: MonitorAppModel, updater: AppUpdater) {
        self.model = model
        self.updater = updater
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.popover = NSPopover()

        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let hosting = NSHostingController(
            rootView: MenuBarPopoverView(model: model, updater: updater) { [weak self] in
                self?.popover.performClose(nil)
            }
        )
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting

        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            updateStatusIcon(napActive: false)
        }

        model.$state
            .map { $0.baby?.effectiveNapActive ?? false }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] active in
                self?.updateStatusIcon(napActive: active)
            }
            .store(in: &cancellables)

        registerGlobalHotKey()
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    private func updateStatusIcon(napActive: Bool) {
        guard let button = statusItem.button else { return }
        let symbolName = napActive ? "moon.fill" : "moon"
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Miara nap monitor")
        img?.isTemplate = true
        button.image = img
    }

    public func showPopover() {
        guard let button = statusItem.button else { return }
        if !popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        } else {
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        updater.clearErrorIfNeeded()
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard statusItem.button != nil else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    /// Registers ⌥⌘N globally via Carbon so manual live peek works without Accessibility prompts.
    private func registerGlobalHotKey() {
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = OSType(0x4E4D4143) // 'NMAC'
        hotKeyID.id = 1

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let controller = Unmanaged<StatusBarController>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                controller.model.toggleManualWatch()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        // kVK_ANSI_N = 0x2D
        RegisterEventHotKey(
            UInt32(kVK_ANSI_N),
            UInt32(optionKey | cmdKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var model: MonitorAppModel
    @ObservedObject var updater: AppUpdater
    let closePopover: () -> Void

    @State private var editingBridge = false
    @State private var draftURL = ""
    @State private var draftToken = ""

    private var babyName: String {
        model.state.baby?.name ?? "Baby"
    }

    private var isNapActive: Bool {
        model.state.baby?.effectiveNapActive ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isNapActive ? "\(babyName) is asleep" : "\(babyName) is awake")
                    .font(MiaraFonts.serif(17))
                    .foregroundStyle(MiaraPalette.charcoalInk)
                    .lineLimit(1)

                Text(
                    isNapActive
                        ? MonitorFormatters.statusSubtitle(for: model.state.baby)
                        : "Opens automatically on the next nap"
                )
                .font(MiaraFonts.sans(11.5))
                .foregroundStyle(MiaraPalette.charcoalInkMuted)
            }

            Rectangle()
                .fill(MiaraPalette.charcoalHairline)
                .frame(height: 0.5)

            if !updater.phase.isInstalling {
                VStack(spacing: 4) {
                    popoverButton(
                        title: model.state.shouldShowMonitor ? "Dismiss monitor" : "Watch live",
                        shortcut: "⌥⌘N"
                    ) {
                        model.toggleManualWatch()
                        closePopover()
                    }

                    popoverButton(
                        title: model.state.isPinned ? "Snap back to notch" : "Pin moveable window",
                        shortcut: nil
                    ) {
                        if model.state.shouldShowMonitor {
                            model.togglePinned()
                        } else {
                            model.watchLivePinned()
                        }
                        closePopover()
                    }

                    popoverButton(
                        title: model.useFahrenheit ? "Use Celsius (°C)" : "Use Fahrenheit (°F)",
                        shortcut: nil
                    ) {
                        model.useFahrenheit.toggle()
                    }

                    popoverButton(
                        title: "Auto-unmute on crying",
                        shortcut: model.state.autoUnmuteEnabled ? "On" : "Off",
                        shortcutAccent: model.state.autoUnmuteEnabled
                    ) {
                        model.toggleAutoUnmute()
                    }

                    popoverButton(
                        title: editingBridge ? "Hide bridge settings" : "Bridge settings",
                        shortcut: nil
                    ) {
                        if !editingBridge {
                            draftURL = model.endpoint.baseURLString
                            draftToken = model.endpoint.token ?? ""
                        }
                        editingBridge.toggle()
                    }

                    if !updater.phase.showsExpandedCard {
                        updateCheckRow
                    }
                }

                if editingBridge {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("http://100.x.x.x:18492", text: $draftURL)
                            .textFieldStyle(.roundedBorder)
                            .font(MiaraFonts.sans(11.5))
                        SecureField("Bridge token (optional)", text: $draftToken)
                            .textFieldStyle(.roundedBorder)
                            .font(MiaraFonts.sans(11.5))
                        HStack {
                            Spacer()
                            Button("Save") {
                                model.updateEndpoint(baseURLString: draftURL, token: draftToken)
                                editingBridge = false
                            }
                            .buttonStyle(MiaraPrimaryButtonStyle())
                        }
                    }
                    .padding(.top, 2)
                }
            }

            if updater.phase.showsExpandedCard {
                updateStatusCard
            }

            Rectangle()
                .fill(MiaraPalette.charcoalHairline)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.state.bridgeConnected ? MiaraPalette.careDark : MiaraPalette.dangerDark)
                            .frame(width: 6, height: 6)
                        Text(
                            model.state.bridgeConnected
                                ? "Bridge connected · v\(updater.currentVersion)"
                                : "Bridge unreachable · v\(updater.currentVersion)"
                        )
                        .font(MiaraFonts.sans(11.5))
                        .monospacedDigit()
                        .foregroundStyle(MiaraPalette.charcoalInkMuted)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Quit") {
                        NSApp.terminate(nil)
                    }
                    .buttonStyle(.plain)
                    .font(MiaraFonts.sans(11.5, weight: .medium))
                    .foregroundStyle(MiaraPalette.charcoalInkMuted)
                    .opacity(updater.phase.isInstalling ? 0.38 : 1.0)
                    .disabled(updater.phase.isInstalling)
                }

                if !model.state.bridgeConnected, let reason = model.state.lastBridgeError, !reason.isEmpty {
                    Text(reason)
                        .font(MiaraFonts.sans(10.5))
                        .foregroundStyle(MiaraPalette.dangerDark)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(width: 248)
        .background(MiaraPalette.charcoalGreen)
        .onChange(of: updater.phase.showsExpandedCard) { _, expanded in
            if expanded {
                editingBridge = false
            }
        }
    }

    @ViewBuilder
    private var updateCheckRow: some View {
        let trailingStatus: String? = {
            switch updater.phase {
            case .checking(let manual) where manual:
                return "Checking…"
            case .upToDate:
                return "Up to date"
            default:
                return nil
            }
        }()

        Button {
            updater.checkForUpdates(manual: true)
        } label: {
            HStack {
                Text("Check for updates")
                    .font(MiaraFonts.sans(12.5))
                    .foregroundStyle(MiaraPalette.charcoalInk)
                Spacer()
                if let trailingStatus {
                    Text(trailingStatus)
                        .font(MiaraFonts.sans(11, weight: .medium))
                        .foregroundStyle(MiaraPalette.paleOlive)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopoverRowButtonStyle())
        .disabled(trailingStatus == "Checking…")
    }

    @ViewBuilder
    private var updateStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch updater.phase {
            case .downloading(let version, let progress):
                HStack {
                    Text("Downloading update…")
                        .font(MiaraFonts.sans(12, weight: .semibold))
                        .foregroundStyle(MiaraPalette.charcoalInk)
                    Spacer()
                    Text("v\(version)")
                        .font(MiaraFonts.sans(11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(MiaraPalette.paleOlive)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(MiaraPalette.charcoalMuted)
                        Capsule()
                            .fill(MiaraPalette.paleOlive)
                            .frame(width: max(6, geo.size.width * max(0.05, min(1.0, progress))))
                    }
                }
                .frame(height: 3)

            case .readyToInstall(let manifest, _, _):
                HStack {
                    Text("Update ready")
                        .font(MiaraFonts.sans(12, weight: .semibold))
                        .foregroundStyle(MiaraPalette.charcoalInk)
                    Spacer()
                    Text("v\(manifest.version)")
                        .font(MiaraFonts.sans(11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(MiaraPalette.paleOlive)
                }
                Text(isNapActive ? "Installs automatically after this nap." : "Installs automatically when idle.")
                    .font(MiaraFonts.sans(11))
                    .foregroundStyle(MiaraPalette.charcoalInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    updater.installAndRelaunch()
                } label: {
                    Text("Install & relaunch")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiaraMutedButtonStyle())

            case .installing(let version):
                Text("Installing v\(version)…")
                    .font(MiaraFonts.sans(12, weight: .semibold))
                    .foregroundStyle(MiaraPalette.charcoalInk)
                Text("Reopening automatically in a moment.")
                    .font(MiaraFonts.sans(11))
                    .foregroundStyle(MiaraPalette.charcoalInkMuted)

            case .failed(let message, let isVerification):
                Text(isVerification ? "Update verification failed" : "Update check failed")
                    .font(MiaraFonts.sans(12, weight: .semibold))
                    .foregroundStyle(MiaraPalette.charcoalInk)
                Text(message)
                    .font(MiaraFonts.sans(11))
                    .foregroundStyle(MiaraPalette.dangerDark)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    updater.checkForUpdates(manual: true)
                } label: {
                    Text("Try again")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiaraMutedButtonStyle())

            case .readOnlyAvailable(let manifest):
                HStack {
                    Text("Update available")
                        .font(MiaraFonts.sans(12, weight: .semibold))
                        .foregroundStyle(MiaraPalette.charcoalInk)
                    Spacer()
                    Text("v\(manifest.version)")
                        .font(MiaraFonts.sans(11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(MiaraPalette.paleOlive)
                }
                Text("Move to Applications for updates.")
                    .font(MiaraFonts.sans(11))
                    .foregroundStyle(MiaraPalette.charcoalInkMuted)
                Button {
                    updater.openDownloadPage(for: manifest)
                    closePopover()
                } label: {
                    Text("Download v\(manifest.version)")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiaraMutedButtonStyle())

            default:
                EmptyView()
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .background(MiaraPalette.charcoalSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(MiaraPalette.charcoalHairline, lineWidth: 0.5)
        )
    }

    private func popoverButton(
        title: String,
        shortcut: String?,
        shortcutAccent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(MiaraFonts.sans(12.5))
                    .foregroundStyle(MiaraPalette.charcoalInk)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(MiaraFonts.sans(11, weight: shortcutAccent ? .medium : .regular))
                        .foregroundStyle(shortcutAccent ? MiaraPalette.paleOlive : MiaraPalette.charcoalInkMuted)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopoverRowButtonStyle())
    }
}

private struct PopoverRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? MiaraPalette.charcoalMuted : Color.clear)
            )
    }
}
