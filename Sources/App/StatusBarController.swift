import Cocoa

public final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var menu: NSMenu!

    /// Callback invoked when user selects "Open Window"
    public var onOpenWindow: (() -> Void)?

    /// Callback invoked when user selects "Check Mail"
    public var onCheckMail: (() -> Void)?

    /// Callback invoked when user selects "Quit"
    public var onQuitRequested: (() -> Void)?

    // The app's @ mark (same geometry as Resources/AppIcon.svg), drawn as a template image
    // so macOS tints it for light/dark menu bars.
    private static let badgeIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            // Map the SVG's mark region (x/y 240...780 in 1024-space) onto the 18pt canvas.
            let k = rect.width / 540
            let t = NSAffineTransform()
            t.scale(by: k)
            t.translateX(by: -240, yBy: -240)
            t.concat()
            NSColor.black.setStroke()

            // Inner "a": circle + tail.
            let ring = NSBezierPath(ovalIn: NSRect(x: 500 - 88, y: 500 - 88, width: 176, height: 176))
            ring.lineWidth = 64
            ring.stroke()
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 588, y: 440))
            tail.line(to: NSPoint(x: 588, y: 548))
            tail.curve(to: NSPoint(x: 732, y: 500), controlPoint1: NSPoint(x: 588, y: 612), controlPoint2: NSPoint(x: 732, y: 616))
            tail.lineWidth = 64
            tail.lineCapStyle = .round
            tail.lineJoinStyle = .round
            tail.stroke()

            // Outer arc dissolving into dots: r=220 from 0° counter-clockwise ~307°, a dot every 86 units.
            let count = 14
            for i in 0..<count {
                let angle = -Double(i) * 86 / 220            // radians; negative = upward in flipped space
                let c = NSPoint(x: 500 + 220 * cos(angle), y: 500 + 220 * sin(angle))
                NSColor.black.withAlphaComponent(1 - 0.75 * Double(i) / Double(count - 1)).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 30, y: c.y - 30, width: 60, height: 60)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    public override init() {
        super.init()
        setupStatusItem()
        setupMenu()
    }

    public var currentMenu: NSMenu {
        return menu
    }

    public var currentStatusItem: NSStatusItem? {
        return statusItem
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.toolTip = "\(AppConfig.appName) — Running"
            button.image = Self.badgeIcon
        }
        self.statusItem = item
    }

    public func updateIcon() {
        statusItem?.button?.image = Self.badgeIcon
    }

    public static func renderBadgeIcon(isDark: Bool) -> NSImage {
        return badgeIcon
    }

    public func setupMenu() {
        menu = NSMenu()

        let appItem = NSMenuItem(
            title: "\(AppConfig.appName) v\(AppConfig.version)",
            action: nil,
            keyEquivalent: ""
        )
        appItem.isEnabled = false
        menu.addItem(appItem)

        menu.addItem(NSMenuItem.separator())

        if onOpenWindow != nil {
            let openWindowItem = NSMenuItem(
                title: "Open Inbox",
                action: #selector(openWindowAction),
                keyEquivalent: "o"
            )
            openWindowItem.target = self
            menu.addItem(openWindowItem)
        }

        let checkMailItem = NSMenuItem(
            title: "Check Mail",
            action: #selector(checkMailAction),
            keyEquivalent: "r"
        )
        checkMailItem.target = self
        menu.addItem(checkMailItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "Quit \(AppConfig.appName)",
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    public func refreshMenu() {
        setupMenu()
    }

    public func cleanup() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func openWindowAction() {
        onOpenWindow?()
    }

    @objc private func checkMailAction() {
        onCheckMail?()
    }

    @objc private func quitAction() {
        if let onQuit = onQuitRequested {
            onQuit()
        } else {
            cleanup()
            NSApp.terminate(nil)
            exit(0)
        }
    }
}
