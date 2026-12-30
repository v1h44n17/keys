import Cocoa
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel.shared
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var iconUpdates: AnyCancellable?
    private lazy var dismisser = PopoverDismisser(popover: popover)
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        let host = NSHostingController(rootView: ControlPanel(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        // A transient popover closes itself if macOS is slow to give this app focus, so a click could
        // open and shut it at once. PopoverDismisser provides the same behaviour without that.
        popover.behavior = .applicationDefined

        iconUpdates = model.controller.$isRunning.combineLatest(model.controller.$alert)
            .sink { [weak item] running, alert in
                let symbol = alert != nil ? "bell.fill" : running ? "keyboard.fill" : "keyboard"
                item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "keys")
            }

        installEditMenu()
        restoreBacklightOnSignals()
        HotKeyCenter.shared.onPress = { [weak self] in self?.toggleLight() }
        model.registerHotKey()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.controller.shutDown()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.compactMap(URLCommand.init).forEach(model.perform)
    }

    /// Opening the app again from Finder or Spotlight shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPopover()
        return false
    }

    @objc private func statusItemClicked() {
        let event = NSApplication.shared.currentEvent
        let isSecondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        // The preference swaps the two buttons, so both actions always stay within reach.
        if isSecondary != model.preferences.values.leftClickToggles {
            toggleLight()
        } else if popover.isShown {
            popover.close()
        } else {
            showPopover()
        }
    }

    private func toggleLight() {
        model.controller.toggle()
        // A silent failure would look broken, so show the panel when it has something to explain.
        if !model.controller.isAvailable || model.controller.needsPermission { showPopover() }
    }

    private func showPopover() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        // The popover must be key for its keyboard shortcuts to work.
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        dismisser.begin()
    }

    /// A menu bar app shows no menus, but text fields need these for Cmd+C, Cmd+V and friends.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(NSMenuItem()) // The first slot is always the app menu.
        let item = NSMenuItem()
        item.submenu = edit
        menu.addItem(item)
        NSApplication.shared.mainMenu = menu
    }

    /// `kill` and Ctrl-C bypass applicationWillTerminate, so route them through a normal quit.
    private func restoreBacklightOnSignals() {
        signalSources = [SIGINT, SIGTERM, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
            }
            source.resume()
            return source
        }
    }
}

/// Closes the popover on a click outside it, on Escape, or when the user switches to another app.
@MainActor
private final class PopoverDismisser {
    private static let escape: UInt16 = 53
    /// While the panel opens, macOS can briefly hand focus back to the previous app. That isn't the
    /// user leaving, so within this many seconds the panel asks for focus again instead of closing.
    private static let settleTime = 0.5

    private let popover: NSPopover
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var openedAt: TimeInterval = 0
    private var hasReclaimedFocus = false

    init(popover: NSPopover) {
        self.popover = popover
    }

    func begin() {
        end()
        openedAt = ProcessInfo.processInfo.systemUptime
        hasReclaimedFocus = false
        // Global monitors only see other apps' events, so clicks inside the panel don't count.
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.popover.close()
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == Self.escape, let self, popover.isShown else { return event }
            popover.close()
            return nil
        }
        monitors = [clicks, keys].compactMap { $0 }

        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let isOther = app?.processIdentifier != ProcessInfo.processInfo.processIdentifier
                MainActor.assumeIsolated { if isOther { self?.otherAppActivated() } }
            },
            NotificationCenter.default.addObserver(
                forName: NSPopover.didCloseNotification, object: popover, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            }
        ]
    }

    private func otherAppActivated() {
        if ProcessInfo.processInfo.systemUptime - openedAt > Self.settleTime {
            popover.close()
        } else if !hasReclaimedFocus {
            hasReclaimedFocus = true
            NSApplication.shared.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func end() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
    }
}
