import Cocoa
import os

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    private var statusBarController: StatusBarController?
    private var mailWindowController: MailWindowController?

    // MARK: - Double Cmd+Q to Exit
    private var lastQuitRequestTime: TimeInterval = 0
    private let doubleQuitThreshold: TimeInterval = 2.0
    private var quitNoticeWindow: NSPanel?
    private var quitNoticeTimer: Timer?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        let sbController = StatusBarController()
        sbController.onOpenWindow = { [weak self] in
            self?.showWindow()
        }
        sbController.onCheckMail = { [weak self] in
            self?.mailWindowController?.checkMail(showIndicator: true)
        }
        sbController.onQuitRequested = { [weak self] in
            self?.handleQuitRequested(nil)
        }
        sbController.refreshMenu()
        self.statusBarController = sbController

        showWindow()

        Self.logger.info("\(AppConfig.appName, privacy: .public) started successfully.")
    }

    public func showWindow() {
        if mailWindowController == nil {
            mailWindowController = MailWindowController()
        } else {
            mailWindowController?.checkMail(showIndicator: true, createIfMissing: true)
        }
        guard let winController = mailWindowController, let win = winController.window else { return }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // Application Menu
        let appMenuItem = NSMenuItem(title: AppConfig.appName, action: nil, keyEquivalent: "")
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: AppConfig.appName)
        let aboutItem = NSMenuItem(title: "About \(AppConfig.appName)", action: #selector(showAboutPanel), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(NSMenuItem.separator())

        let checkMailItem = NSMenuItem(title: "Check Mail", action: #selector(checkMailFromMenu), keyEquivalent: "r")
        checkMailItem.target = self
        appMenu.addItem(checkMailItem)
        appMenu.addItem(NSMenuItem.separator())

        let hideItem = NSMenuItem(title: "Hide \(AppConfig.appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit \(AppConfig.appName)", action: #selector(handleQuitRequested(_:)), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        // Edit Menu (Standard clipboard & selection support)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // Mail Menu
        let mailMenuItem = NSMenuItem()
        mainMenu.addItem(mailMenuItem)
        let mailMenu = NSMenu(title: "Mailbox")
        let refreshItem = NSMenuItem(title: "Check Mail", action: #selector(checkMailFromMenu), keyEquivalent: "r")
        refreshItem.target = self
        mailMenu.addItem(refreshItem)
        mailMenuItem.submenu = mailMenu

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)

        let windowMenu = NSMenu(title: "Window")
        let openWindowItem = NSMenuItem(title: "Open Window", action: #selector(openWindowFromMenu), keyEquivalent: "o")
        openWindowItem.target = self
        windowMenu.addItem(openWindowItem)
        windowMenu.addItem(NSMenuItem.separator())

        let closeItem = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(closeItem)
        let minimizeItem = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(minimizeItem)
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func showAboutPanel() {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center

        let credits = NSAttributedString(
            string: AppConfig.repositoryURL.absoluteString,
            attributes: [
                .link: AppConfig.repositoryURL,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .paragraphStyle: paragraphStyle
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc private func openWindowFromMenu() {
        showWindow()
    }

    @objc private func checkMailFromMenu() {
        mailWindowController?.checkMail(showIndicator: true)
    }

    @objc public func handleQuitRequested(_ sender: Any?) {
        let now = ProcessInfo.processInfo.systemUptime
        let isKeyboardShortcut: Bool = {
            guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
            return event.modifierFlags.contains(.command) && (event.charactersIgnoringModifiers == "q" || event.characters == "q")
        }()

        if !isKeyboardShortcut || (now - lastQuitRequestTime <= doubleQuitThreshold) {
            quitNoticeTimer?.invalidate()
            if let panel = quitNoticeWindow {
                mailWindowController?.window?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
            statusBarController?.cleanup()
            NSApp.terminate(nil)
            exit(0)
        }

        lastQuitRequestTime = now
        showQuitNotice()
    }

    private func showQuitNotice() {
        quitNoticeTimer?.invalidate()

        let panel: NSPanel
        if let existing = quitNoticeWindow {
            panel = existing
        } else {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 210, height: 38),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.level = .floating
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.ignoresMouseEvents = true

            let container = RoundedHUDView(frame: NSRect(x: 0, y: 0, width: 210, height: 38))
            let label = NSTextField(labelWithString: "Press ⌘Q again to quit")
            label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .white
            label.alignment = .center
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.isSelectable = false
            label.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(label)

            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])

            newPanel.contentView = container
            self.quitNoticeWindow = newPanel
            panel = newPanel
        }

        // Center directly inside the application window if visible, otherwise center on screen
        let centerRect: NSRect
        if let appWin = mailWindowController?.window, appWin.isVisible {
            centerRect = appWin.frame
            appWin.addChildWindow(panel, ordered: .above)
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            centerRect = screen.visibleFrame
            panel.orderFrontRegardless()
        } else {
            centerRect = NSRect(x: 0, y: 0, width: 800, height: 600)
            panel.orderFrontRegardless()
        }

        let x = centerRect.midX - panel.frame.width / 2
        let y = centerRect.midY - panel.frame.height / 2
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))

        panel.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1.0
        }

        quitNoticeTimer = Timer.scheduledTimer(withTimeInterval: doubleQuitThreshold, repeats: false) { [weak self, weak panel] _ in
            guard let self = self, let panel = panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0.0
            }, completionHandler: {
                self.mailWindowController?.window?.removeChildWindow(panel)
                panel.orderOut(nil)
                self.lastQuitRequestTime = 0
            })
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.cleanup()
        exit(0)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}

// MARK: - Rounded Pill HUD View
private final class RoundedHUDView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let pillRect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
        NSColor(white: 0.12, alpha: 0.94).setFill()
        path.fill()

        NSColor(white: 1.0, alpha: 0.18).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}
