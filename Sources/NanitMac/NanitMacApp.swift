import AppKit
import NanitMacCore

@MainActor
final class NanitMacAppDelegate: NSObject, NSApplicationDelegate {
    private var model: MonitorAppModel?
    private var updater: AppUpdater?
    private var panelController: NotchPanelController?
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MiaraFonts.registerBundledFonts()
        BridgeSettingsMigrator.migratePlistToUserDefaultsIfNeeded()

        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let info = Bundle.main.infoDictionary ?? [:]

        let urlStr: String
        if let envURL = env["NANIT_BRIDGE_URL"], !envURL.isEmpty {
            urlStr = envURL
        } else if let savedURL = defaults.string(forKey: "NanitBridgeURL"), !savedURL.isEmpty {
            urlStr = savedURL
        } else if let plistURL = info["NanitBridgeURL"] as? String, !plistURL.isEmpty {
            urlStr = plistURL
        } else {
            let port = Int(env["NANIT_LOCAL_PORT"] ?? "") ?? 18492
            urlStr = "http://127.0.0.1:\(port)"
        }

        let fallbackRaw =
            defaults.string(forKey: "NanitBridgeFallbacks")
            ?? (info["NanitBridgeFallbacks"] as? String)
            ?? ""
        let fallbacks = fallbackRaw
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let token: String? =
            env["NANIT_LOCAL_TOKEN"]
            ?? defaults.string(forKey: "NanitBridgeToken")
            ?? (info["NanitBridgeToken"] as? String)

        let endpoint = BridgeEndpointConfig(
            baseURLString: urlStr,
            fallbackURLStrings: fallbacks,
            token: token
        )
        let model = MonitorAppModel(endpoint: endpoint)
        let updater = AppUpdater(model: model)
        self.model = model
        self.updater = updater
        self.panelController = NotchPanelController(model: model)
        self.statusBarController = StatusBarController(model: model, updater: updater)

        model.start()
        updater.start()

        // When opened manually (Applications / Spotlight), immediately show the moon popover
        // so the user sees the app opened and where it lives in the menu bar.
        let launchedInBackground = ProcessInfo.processInfo.arguments.contains("--background")
        if !launchedInBackground {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.statusBarController?.showPopover()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.showPopover()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        updater?.stop()
        model?.stop()
    }
}

@main
struct NanitMacMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = NanitMacAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
