import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate // weak, so keep it alive for the whole run
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
