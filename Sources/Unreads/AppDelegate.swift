import AppKit
import UnreadsCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let maxItems = 10
    private let showCountKey = "showUnreadCount"
    private let hideWhenEmptyKey = "hideWhenEmpty"
    private let inbox = URL(string: "https://github.com/notifications")!

    private let client = GitHubClient()
    private let menu = NSMenu()
    private var statusItem: NSStatusItem!

    private var fetched: [NotificationThread] = []
    private var fetchedAt: Date?
    private var icons: [String: StatusIcon] = [:]
    /// Threads read here, by the version that was read, so a slow response can't bring them back.
    private var dismissed: [String: String] = [:]
    private var errorText: String?
    /// Set for problems the user has to fix, not for being offline.
    private var needsAttention = false
    /// Set when the app is opened again while hidden, until the menu has been used.
    private var isRevealed = false
    private var isRefreshing = false
    private var isMenuOpen = false
    private var isOptionsOpen = false
    private var isScreenAsleep = false
    private var images: [String: NSImage] = [:]
    private let dateParser = ISO8601DateFormatter()

    private var unread: [NotificationThread] {
        fetched.filter { thread in dismissed[thread.id].map { thread.updatedAt > $0 } ?? true }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [showCountKey: true, hideWhenEmptyKey: true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        menu.delegate = self
        statusItem.menu = menu
        updateButton()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(screenSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(
            self, selector: #selector(screenWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)

        Task {
            while true {
                if !isScreenAsleep { await refresh() }
                // The tolerance lets macOS batch this wakeup with others.
                try? await Task.sleep(for: .seconds(await client.pollInterval), tolerance: .seconds(15))
            }
        }
    }

    /// Opening the app again brings a hidden icon back, so the menu stays reachable.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        isRevealed = true
        updateButton()
        return false
    }

    // MARK: Data

    private func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let startedAt = Date()
        do {
            if let threads = try await client.unread(force: force) {
                fetched = threads
                let ids = Set(threads.map(\.id))
                dismissed = dismissed.filter { ids.contains($0.key) }
            }
            fetchedAt = startedAt
            errorText = nil
            needsAttention = false
        } catch {
            needsAttention = !(error is URLError)
            errorText = error.localizedDescription
        }
        changed()

        // Only the visible rows need a status icon.
        var loaded: [String: StatusIcon] = [:]
        for thread in unread.prefix(maxItems) {
            loaded[thread.id] = await client.icon(for: thread)
        }
        icons = loaded
        changed()
    }

    private func markRead(_ threads: [NotificationThread], request: @escaping () async throws -> Void) {
        for thread in threads { dismissed[thread.id] = thread.updatedAt }
        changed()
        Task {
            do {
                try await request()
            } catch {
                for thread in threads { dismissed[thread.id] = nil }
                errorText = error.localizedDescription
                changed()
                return
            }
            await refresh() // fills in icons for rows that moved up
        }
    }

    // MARK: Menu

    // These are called for both the main menu and Options.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu { rebuildMenu() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { isOptionsOpen = true; return }
        isMenuOpen = true
        // Just checked: don't ask again on every open.
        if errorText == nil, let fetchedAt, Date().timeIntervalSince(fetchedAt) < 15 { return }
        Task { await refresh(force: true) }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { isOptionsOpen = false; return }
        isMenuOpen = false
        // Wait a turn so the chosen item's action runs before the icon can hide.
        Task {
            isRevealed = false
            updateButton()
        }
    }

    private func changed() {
        updateButton()
        // Rows must not move under the pointer, so an open list waits for the next open.
        // Rebuilding would also close Options while it's open or about to open.
        if isMenuOpen, !isOptionsOpen, menu.highlightedItem?.submenu == nil,
           !menu.items.contains(where: { $0.representedObject != nil }) { rebuildMenu() }
    }

    private func updateButton() {
        let count = unread.count
        let canHide = UserDefaults.standard.bool(forKey: hideWhenEmptyKey)
        let isVisible = count > 0 || !canHide || needsAttention || isRevealed || isMenuOpen
        // Runs on every poll, so only touch what changed to avoid redraws.
        if statusItem.isVisible != isVisible { statusItem.isVisible = isVisible }
        guard let button = statusItem.button else { return }
        let icon = image("inbox" + (count > 0 ? "-unread" : ""), .plain)
        if button.image !== icon { button.image = icon }
        let title = count > 0 && UserDefaults.standard.bool(forKey: showCountKey) ? " \(count)" : ""
        if button.title != title { button.title = title }
        button.toolTip = errorText ?? "\(count) unread GitHub notifications"
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        add("Open GitHub Notifications", #selector(openInbox), key: "o", icon: "inbox")
        menu.addItem(.separator())

        if let errorText { menu.addItem(withTitle: errorText, action: nil, keyEquivalent: "") }

        let threads = unread
        for thread in threads.prefix(maxItems) {
            menu.addItem(row(thread, detail: thread.subtitle, action: #selector(openThread), modifiers: []))
            // Shown in place of the row above while Option is held.
            let alternate = row(thread, detail: "Mark as Read", action: #selector(readThread), modifiers: .option)
            alternate.isAlternate = true
            menu.addItem(alternate)
        }
        if threads.count > maxItems {
            add("… \(threads.count - maxItems) more", #selector(openInbox))
        } else if threads.isEmpty, errorText == nil {
            let title = fetchedAt == nil ? "Loading…" : "No Unread Notifications"
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        }

        menu.addItem(.separator())
        if !threads.isEmpty { add("Mark All as Read", #selector(readAll), key: "i") }
        add("Refresh", #selector(refreshNow), key: "r")
        menu.addItem(.separator())
        let options = NSMenu()
        options.delegate = self
        add("Show Unread Count", #selector(toggleCount), to: options).state =
            UserDefaults.standard.bool(forKey: showCountKey) ? .on : .off
        add("Hide When Empty", #selector(toggleHide), to: options).state =
            UserDefaults.standard.bool(forKey: hideWhenEmptyKey) ? .on : .off
        add("Launch at Login", #selector(toggleLogin), to: options).state =
            SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "").submenu = options
        menu.addItem(withTitle: "Quit Unreads", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    private func add(
        _ title: String, _ action: Selector, key: String = "", icon: String? = nil, to parent: NSMenu? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let icon { item.image = image(icon, .plain) }
        (parent ?? menu).addItem(item)
        return item
    }

    private func row(
        _ thread: NotificationThread, detail: String, action: Selector, modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let full = thread.subject.title
        let title = full.count > 60 ? String(full.prefix(59)) + "…" : full
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.representedObject = thread.id

        let font = NSFont.menuFont(ofSize: 0)
        let text = NSMutableAttributedString(string: title, attributes: [.font: font])
        text.append(NSAttributedString(
            string: "  " + detail, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        item.attributedTitle = text

        let icon = icons[thread.id] ?? thread.basicIcon
        item.image = image(icon.asset, icon.tint)
        var tip = "\(full)\n\(icon.label)"
        if let date = dateParser.date(from: thread.updatedAt) {
            tip += " · Updated \(date.formatted(date: .abbreviated, time: .shortened))"
        }
        item.toolTip = tip
        return item
    }

    private func image(_ name: String, _ tint: StatusIcon.Tint) -> NSImage? {
        let key = "\(name)-\(tint)"
        if let cached = images[key] { return cached }
        let image = loadImage(name, tint)
        images[key] = image
        return image
    }

    private func loadImage(_ name: String, _ tint: StatusIcon.Tint) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg"),
              let source = NSImage(contentsOf: url) else { return nil }
        let size = NSSize(width: 16, height: 16)
        source.size = size
        let color: NSColor
        switch tint {
        case .plain:
            source.isTemplate = true // follows the menu's text color
            return source
        case .green: color = .systemGreen
        case .purple: color = .systemPurple
        case .red: color = .systemRed
        case .blue: color = .systemBlue
        case .gray: color = .systemGray
        }
        return NSImage(size: size, flipped: false) { rect in
            source.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    // MARK: Actions

    private func findThread(_ item: NSMenuItem) -> NotificationThread? {
        fetched.first { $0.id == item.representedObject as? String }
    }

    @objc private func openInbox() { NSWorkspace.shared.open(inbox) }

    @objc private func openThread(_ sender: NSMenuItem) {
        guard let thread = findThread(sender) else { return }
        markRead([thread]) { [client] in
            NSWorkspace.shared.open(await client.webURL(for: thread))
            try await client.markRead(thread.id)
        }
    }

    @objc private func readThread(_ sender: NSMenuItem) {
        guard let thread = findThread(sender) else { return }
        markRead([thread]) { [client] in try await client.markRead(thread.id) }
    }

    @objc private func readAll() {
        guard let fetchedAt else { return }
        markRead(unread) { [client] in try await client.markAllRead(upTo: fetchedAt) }
    }

    @objc private func screenSlept() { isScreenAsleep = true }

    @objc private func screenWoke() {
        isScreenAsleep = false
        Task { await refresh() }
    }

    @objc private func refreshNow() { Task { await refresh(force: true) } }

    @objc private func toggleCount() { toggle(showCountKey) }

    @objc private func toggleHide() { toggle(hideWhenEmptyKey) }

    private func toggle(_ key: String) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: key), forKey: key)
        updateButton()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            errorText = error.localizedDescription
            changed()
        }
    }
}
