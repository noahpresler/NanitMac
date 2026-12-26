import AppKit
import NanitMacCore

@MainActor
final class NanitMacAppDelegate: NSObject, NSApplicationDelegate {
    private var model: MonitorAppModel?
    private var panelController: NotchPanelController?
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MiaraFonts.registerBundledFonts()

        let port = Int(ProcessInfo.processInfo.environment["NANIT_LOCAL_PORT"] ?? "") ?? 18492
        let endpoint = BridgeEndpointConfig(host: "127.0.0.1", port: port)
        let model = MonitorAppModel(endpoint: endpoint)
        self.model = model
        self.panelController = NotchPanelController(model: model)
        self.statusBarController = StatusBarController(model: model)

        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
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
