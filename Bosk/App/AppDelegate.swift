import AppKit
import BoskCore
import UserNotifications
import WebKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var windowControllers: [BrowserWindowController] = []
    /// The data store of all private windows: cookies and site data in memory only.
    /// Made for the first private window; nil when the last one closes, so its data is gone.
    private var privateStore: WKWebsiteDataStore?
    private var normalWindowControllers: [BrowserWindowController] { windowControllers.filter { !$0.store.isPrivate } }

    static func main() {
        // AppKit catches an exception in the run loop and continues. Inside a Swift task that
        // leaves the task runtime in a bad state, and Bosk crashed 14 s later in a timer with
        // no useful stack (0.15.5). Stop at the exception, so the report shows it.
        UserDefaults.standard.register(defaults: ["NSApplicationCrashOnExceptions": true])
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before the session: a click on a notification can be what started Bosk.
        UNUserNotificationCenter.current().delegate = NotificationClickHandler.shared
        // Before the session, so a web app that started Bosk connects as soon as possible.
        WebAppHost.shared.start()
        NSApp.mainMenu = MainMenu.make()
        BookmarkStore.shared.load()
        // Before the session, so the saved rule list is on the tabs as soon as possible.
        ContentBlocker.ads.start()
        ContentBlocker.cookies.start()
        Preferences.applyAppearance()
        Updater.start()
        // Private windows are not saved: they do not come back after a quit.
        SessionStore.shared.snapshotProvider = { [weak self] in
            Session(windows: self?.normalWindowControllers.map(\.windowState) ?? [],
                    pinned: PinnedStore.shared.entries)
        }
        restoreSession()
        ExtensionManager.shared.windowsProvider = { [weak self] in self?.normalWindowControllers ?? [] }
        // Runs when the first window frame is committed. Extensions load after it,
        // so they never slow the launch.
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                #if DEBUG
                ProcessReport.recordLaunchTime()
                #endif
                Task { await ExtensionManager.shared.loadInstalledExtensions() }
            }
        }
        TabSleepManager.shared.storesProvider = { [weak self] in self?.windowControllers.map(\.store) ?? [] }
        TabSleepManager.shared.start()
        Task.detached(priority: .background) { ReaderMode.deleteOldArticles() }
        // WKWebView does nothing with the side buttons of a mouse (4 and 5). Safari and Chrome
        // make them Back and Forward in their own code, so Bosk does too.
        NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            let button = event.buttonNumber
            let window = event.window
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let controller = window?.windowController as? BrowserWindowController else { return false }
                switch button {
                case 3: controller.browserBack(nil)
                case 4: controller.browserForward(nil)
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
        #if DEBUG
        if let controller = windowControllers.first {
            PerfHarness.runIfRequested(controller)
            PerfHarness.installExtensionIfRequested(controller)
            PerfHarness.installWebStoreExtensionsIfRequested(controller)
            PerfHarness.openPopupIfRequested(controller)
        }
        ProcessReport.start { [weak self] in self?.windowControllers.map(\.store) ?? [] }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        SessionStore.shared.saveNow()
        ExtensionManager.shared.saveRegistry()
    }

    /// Reopens the saved windows. Their tabs sleep until selected.
    private func restoreSession() {
        let session = SessionStore.shared.load()
        PinnedStore.shared.restore(session?.pinned ?? [])
        guard let session, !session.windows.isEmpty else {
            openWindow()
            return
        }
        for state in session.windows {
            let controller = BrowserWindowController(restoring: state)
            windowControllers.append(controller)
            ExtensionManager.shared.controller.didOpenWindow(controller)
            controller.showWindow(nil)
            if controller.store.selectedTab == nil { controller.showCommandBar(target: .newTab) }
        }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openWindow() }
        return true
    }

    /// A tab that a web app's page opened (a link in a new tab, a pop-up such as a sign-in page).
    /// It goes to the front normal window, and Bosk comes to the front.
    func openInBrowser(_ tab: Tab, select: Bool) {
        let controller = normalWindowControllers.last ?? openWindow(showCommandBar: false)
        controller.store.insert(tab, after: nil, select: select)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Links from other apps open in a new tab in the front normal window, never in a private window.
    func application(_ application: NSApplication, open urls: [URL]) {
        let front = NSApp.mainWindow?.windowController as? BrowserWindowController
        let controller = front.flatMap { $0.store.isPrivate ? nil : $0 }
            ?? normalWindowControllers.last ?? openWindow(showCommandBar: false)
        for url in urls { controller.store.newTab(url: url) }
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// - Parameter isPrivate: A private window: its tabs keep nothing after the last private window closes.
    /// - Parameter activates: false keeps the user in their app (a window that a script opens).
    @discardableResult
    func openWindow(showCommandBar: Bool = true, frame: NSRect? = nil, isPrivate: Bool = false,
                    activates: Bool = true) -> BrowserWindowController {
        if isPrivate, privateStore == nil { privateStore = .nonPersistent() }
        let controller = BrowserWindowController(privateStore: isPrivate ? privateStore : nil)
        if let frame { controller.window?.setFrame(frame, display: false) }
        windowControllers.append(controller)
        if !isPrivate { ExtensionManager.shared.controller.didOpenWindow(controller) }
        controller.showWindow(nil)
        if activates { NSApp.activate() }
        if showCommandBar { controller.showCommandBar(target: .newTab) }
        return controller
    }

    /// Moves a normal tab, with its page, to a new window of the same size.
    /// - Parameter topLeft: The new window's top-left corner (where a tab drag ended);
    ///   nil puts the window down and to the right of the tab's window.
    func moveToNewWindow(_ tab: Tab, topLeft: NSPoint? = nil) {
        guard let store = tab.store, let oldFrame = store.window?.frame else { return }
        var frame = oldFrame
        if let topLeft {
            frame.origin = NSPoint(x: topLeft.x, y: topLeft.y - frame.height)
        } else {
            frame = frame.offsetBy(dx: 24, dy: -24)
        }
        let controller = openWindow(showCommandBar: false, frame: frame, isPrivate: store.isPrivate)
        store.transfer(tab, to: controller.store)
    }

    /// Moves a tab group, with its pages, to a new window down and to the right of `store`'s window.
    func moveGroupToNewWindow(_ id: UUID, from store: TabStore) {
        guard let frame = store.window?.frame else { return }
        let controller = openWindow(showCommandBar: false, frame: frame.offsetBy(dx: 24, dy: -24), isPrivate: store.isPrivate)
        store.transferGroup(id, to: controller.store)
    }

    func windowControllerDidClose(_ controller: BrowserWindowController) {
        // On quit, windows close after the session is saved; keep them in the session.
        guard !isTerminating else { return }
        windowControllers.removeAll { $0 === controller }
        SessionStore.shared.setNeedsSave()
        if controller.store.isPrivate, !windowControllers.contains(where: { $0.store.isPrivate }) { endPrivateSession() }
    }

    /// The last private window closed. Forget all that the private windows kept in memory,
    /// so the next private window starts empty, as in other browsers.
    private func endPrivateSession() {
        privateStore = nil
        ContentBlocker.endPrivateSession()
        PermissionMemory.privateWindows.forgetAll()
        PageZoom.endPrivateSession()
        ReaderMode.privateArticles.removeAll()
        DownloadManager.shared.endPrivateSession()
    }

    private var isTerminating = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Quit pauses running downloads (and stops private ones), so ask first.
        if DownloadManager.shared.hasRunningDownloads {
            let alert = NSAlert()
            alert.messageText = "Quit and pause downloads?"
            alert.informativeText = "Downloads that are not complete will pause. Resume them from the downloads list when you open Bosk again."
            if DownloadManager.shared.items.contains(where: { $0.isPrivate && $0.state == .running }) {
                alert.informativeText += " Downloads from private windows will stop."
            }
            alert.addButton(withTitle: "Quit").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            isTerminating = true
            // WebKit gives the resume data asynchronously.
            DownloadManager.shared.stopAllForQuit { NSApp.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        isTerminating = true
        return .terminateNow
    }

    var allTabs: [Tab] { windowControllers.flatMap(\.store.allTabs) }

    /// The tabs of the windows of the same type (private or normal) as `store`, for Switch to Tab:
    /// a private window does not show normal tabs, and a normal window does not show private tabs.
    func allTabs(like store: TabStore) -> [Tab] {
        windowControllers.filter { $0.store.isPrivate == store.isPrivate }.flatMap(\.store.allTabs)
    }

    /// Selects a tab in whatever window has it, and brings that window to the front.
    func showTab(id: UUID) {
        for controller in windowControllers {
            guard let tab = controller.store.allTabs.first(where: { $0.id == id }) else { continue }
            controller.store.select(tab)
            controller.window?.makeKeyAndOrderFront(nil)
            return
        }
    }

    // MARK: Menu actions when no browser window is in front

    @objc func newWindow(_ sender: Any?) { openWindow() }
    @objc func newPrivateWindow(_ sender: Any?) { openWindow(isPrivate: true) }
    /// Cmd+W in a window that has no tabs (Settings, About) closes that window.
    @objc func closeTab(_ sender: Any?) {
        guard let window = NSApp.keyWindow, window.styleMask.contains(.closable) else { return }
        window.performClose(sender)
    }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.shared.show() }
    @objc func showTabManager(_ sender: Any?) { TabManagerWindowController.shared.show() }

    /// History > Clear History…. Same question as Settings > Privacy.
    @objc func clearHistory(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Clear all history?"
        alert.informativeText = "Command bar suggestions forget every page you visited."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await HistoryStore.shared.clear() }
    }

    /// Settings > About: the version, updates, and the shortcuts.
    @objc func showAbout(_ sender: Any?) { SettingsWindowController.shared.show(pane: .about) }
    @objc func checkForUpdates(_ sender: Any?) { Updater.checkForUpdates() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(checkForUpdates(_:)) || Updater.isConfigured
    }
    @objc func newTab(_ sender: Any?) { openWindow() }
}
