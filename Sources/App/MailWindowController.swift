import Cocoa
import UserNotifications

// MARK: - Notification Manager
public final class NotificationHelper: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationHelper()

    private var isBundledApp: Bool {
        return Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public override init() {
        super.init()
        guard isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func sendNewEmailNotification(count: Int, latestSubject: String, sender: String) {
        guard isBundledApp else { return }

        let content = UNMutableNotificationContent()
        if count == 1 {
            content.title = "New Email: \(sender)"
            content.body = latestSubject.isEmpty ? "(No Subject)" : latestSubject
        } else {
            content.title = "\(count) New Emails Downloaded"
            content.body = "Latest: \(sender) — \(latestSubject.isEmpty ? "(No Subject)" : latestSubject)"
        }
        content.sound = UNNotificationSound.default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
}

// MARK: - Message Cell View
private final class MessageListCellView: NSTableCellView {
    let senderLabel = NSTextField(labelWithString: "")
    let dateLabel = NSTextField(labelWithString: "")
    let subjectLabel = NSTextField(labelWithString: "")
    let snippetLabel = NSTextField(labelWithString: "")
    let unreadDot = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        unreadDot.wantsLayer = true
        unreadDot.layer?.cornerRadius = 4
        unreadDot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        unreadDot.translatesAutoresizingMaskIntoConstraints = false

        senderLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        senderLabel.lineBreakMode = .byTruncatingTail
        senderLabel.translatesAutoresizingMaskIntoConstraints = false

        dateLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        dateLabel.textColor = .secondaryLabelColor
        dateLabel.alignment = .right
        dateLabel.translatesAutoresizingMaskIntoConstraints = false

        subjectLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        subjectLabel.lineBreakMode = .byTruncatingTail
        subjectLabel.translatesAutoresizingMaskIntoConstraints = false

        snippetLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        snippetLabel.textColor = .secondaryLabelColor
        snippetLabel.lineBreakMode = .byTruncatingTail
        snippetLabel.translatesAutoresizingMaskIntoConstraints = false

        dateLabel.setContentHuggingPriority(.required, for: .horizontal)
        dateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        senderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subjectLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        snippetLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [unreadDot, senderLabel, dateLabel, subjectLabel, snippetLabel] as [NSView] { addSubview(v) }

        NSLayoutConstraint.activate([
            unreadDot.widthAnchor.constraint(equalToConstant: 8),
            unreadDot.heightAnchor.constraint(equalToConstant: 8),
            unreadDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            unreadDot.centerYAnchor.constraint(equalTo: senderLabel.centerYAnchor),

            senderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            senderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            senderLabel.trailingAnchor.constraint(lessThanOrEqualTo: dateLabel.leadingAnchor, constant: -8),

            dateLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            dateLabel.firstBaselineAnchor.constraint(equalTo: senderLabel.firstBaselineAnchor),

            subjectLabel.leadingAnchor.constraint(equalTo: senderLabel.leadingAnchor),
            subjectLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            subjectLabel.topAnchor.constraint(equalTo: senderLabel.bottomAnchor, constant: 2),

            snippetLabel.leadingAnchor.constraint(equalTo: senderLabel.leadingAnchor),
            snippetLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            snippetLabel.topAnchor.constraint(equalTo: subjectLabel.bottomAnchor, constant: 2)
        ])
    }

    func configure(with message: MailMessageSummary) {
        senderLabel.stringValue = message.from.displayName
        dateLabel.stringValue = message.formattedDate
        subjectLabel.stringValue = message.subject.isEmpty ? "(No Subject)" : message.subject
        let intro = (message.intro ?? "").cleanedPlainText.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        snippetLabel.stringValue = intro.trimmingCharacters(in: CharacterSet(charactersIn: ".…")).isEmpty ? "" : intro
        unreadDot.isHidden = message.seen
    }
}

// MARK: - Main Mail Window Controller
public final class MailWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate {
    private var messages: [MailMessageSummary] = []
    private var selectedMessageId: String?
    private var knownMessageIds: Set<String> = []
    private var isFirstLoad = true

    // UI Components
    private var splitView: NSSplitView!
    private var tableView: NSTableView!
    private var emptyInboxLabel: NSTextField!
    private var checkMailButton: NSButton!
    private var copyAddrButton: NSButton!
    private var newAccButton: NSButton!
    private var passwordButton: NSButton!
    private var toastView: NSVisualEffectView?
    private var toastWorkItem: DispatchWorkItem?
    private var checkmarkResetItems: [ObjectIdentifier: (originalImage: NSImage?, workItem: DispatchWorkItem)] = [:]
    private var pollIntervalPopUp: NSPopUpButton!
    private var accountPopUp: NSPopUpButton!
    private var statusLabel: NSTextField!
    private var progressIndicator: NSProgressIndicator!

    // Right preview pane
    private var previewHeaderView: NSView!
    private var previewFromLabel: NSTextField!
    private var previewSubjectLabel: NSTextField!
    private var previewDateLabel: NSTextField!
    private var previewScrollView: NSScrollView!
    private var previewTextView: NSTextView!
    private var emptyStateLabel: NSTextField!

    // Polling Timer
    private var pollTimer: Timer?
    private var pollIntervalSeconds: TimeInterval = 60

    public convenience init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 720, height: 440)
        win.title = "\(AppConfig.appName) — Inbox"
        win.titlebarAppearsTransparent = false
        win.toolbarStyle = .unified

        self.init(window: win)
        win.center()
        setupUI()
        setupPolling()

        _ = NotificationHelper.shared
        checkMail(showIndicator: true, createIfMissing: true)
    }

    private func setupUI() {
        guard let window = self.window else { return }

        let mainContainer = NSView(frame: window.contentView!.bounds)
        mainContainer.autoresizingMask = [.width, .height]
        window.contentView = mainContainer

        // 1. Top Minimalistic Toolbar
        let toolbarContainer = NSView()
        toolbarContainer.wantsLayer = true
        toolbarContainer.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        toolbarContainer.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.addSubview(toolbarContainer)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.addSubview(divider)

        checkMailButton = NSButton(title: "Check Mail", target: self, action: #selector(checkMailClicked))
        checkMailButton.bezelStyle = .rounded
        checkMailButton.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        checkMailButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Check Mail")
        checkMailButton.imagePosition = .imageOnly
        checkMailButton.toolTip = "Check Mail (⌘R)"
        checkMailButton.bezelStyle = .texturedRounded
        checkMailButton.translatesAutoresizingMaskIntoConstraints = false

        newAccButton = NSButton(title: "New Account", target: self, action: #selector(newAccountClicked))
        newAccButton.bezelStyle = .rounded
        newAccButton.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        newAccButton.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "New Account")
        newAccButton.imagePosition = .imageOnly
        newAccButton.toolTip = "New Address"
        newAccButton.bezelStyle = .texturedRounded
        newAccButton.translatesAutoresizingMaskIntoConstraints = false

        copyAddrButton = NSButton(title: "Copy Address", target: self, action: #selector(copyAddressClicked))
        copyAddrButton.bezelStyle = .rounded
        copyAddrButton.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        copyAddrButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy Address")
        copyAddrButton.imagePosition = .imageOnly
        copyAddrButton.toolTip = "Copy Address"
        copyAddrButton.bezelStyle = .texturedRounded
        copyAddrButton.translatesAutoresizingMaskIntoConstraints = false

        passwordButton = NSButton(title: "Copy Password", target: self, action: #selector(copyPasswordClicked))
        passwordButton.bezelStyle = .rounded
        passwordButton.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        passwordButton.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: "Copy Password")
        passwordButton.imagePosition = .imageOnly
        passwordButton.toolTip = "Copy Password"
        passwordButton.bezelStyle = .texturedRounded
        passwordButton.translatesAutoresizingMaskIntoConstraints = false

        let deleteButton = NSButton(title: "Delete", target: self, action: #selector(deleteAccountClicked))
        deleteButton.bezelStyle = .rounded
        deleteButton.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        deleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete Account")
        deleteButton.imagePosition = .imageOnly
        deleteButton.toolTip = "Delete This Address…"
        deleteButton.bezelStyle = .texturedRounded
        deleteButton.translatesAutoresizingMaskIntoConstraints = false

        let pollLabel = NSTextField(labelWithString: "Poll:")
        pollLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        pollLabel.textColor = .secondaryLabelColor
        pollLabel.translatesAutoresizingMaskIntoConstraints = false

        pollIntervalPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
        pollIntervalPopUp.font = NSFont.systemFont(ofSize: 12)
        pollIntervalPopUp.addItems(withTitles: ["Every 15s", "Every 30s", "Every 1 min", "Every 2 min", "Every 5 min", "Manual only"])
        pollIntervalPopUp.selectItem(withTitle: "Every 1 min")
        pollIntervalPopUp.target = self
        pollIntervalPopUp.action = #selector(pollIntervalChanged)
        pollIntervalPopUp.translatesAutoresizingMaskIntoConstraints = false

        progressIndicator = NSProgressIndicator()
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        accountPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
        accountPopUp.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        accountPopUp.target = self
        accountPopUp.action = #selector(accountSelectionChanged)
        accountPopUp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accountPopUp.translatesAutoresizingMaskIntoConstraints = false
        refreshAccountPopUp()

        statusLabel = NSTextField(labelWithString: "Ready")
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        accountPopUp.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
        accountPopUp.toolTip = "Switch address"
        let toolbarLeftStack = NSStackView(views: [accountPopUp, copyAddrButton, passwordButton])
        toolbarLeftStack.orientation = .horizontal
        toolbarLeftStack.alignment = .centerY
        toolbarLeftStack.spacing = 4
        toolbarLeftStack.setCustomSpacing(8, after: accountPopUp)
        toolbarLeftStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.addSubview(toolbarLeftStack)

        pollLabel.isHidden = true
        pollIntervalPopUp.toolTip = "Polling interval"
        pollIntervalPopUp.controlSize = .regular
        let toolbarRightStack = NSStackView(views: [progressIndicator, pollIntervalPopUp, checkMailButton, newAccButton, deleteButton])
        toolbarRightStack.orientation = .horizontal
        toolbarRightStack.alignment = .centerY
        toolbarRightStack.spacing = 4
        toolbarRightStack.setCustomSpacing(10, after: progressIndicator)
        toolbarRightStack.setCustomSpacing(10, after: pollIntervalPopUp)
        toolbarRightStack.setCustomSpacing(10, after: newAccButton)
        toolbarRightStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.addSubview(toolbarRightStack)

        // No focus rings in the toolbar: these are mouse-driven controls.
        for control in [accountPopUp, copyAddrButton, passwordButton, pollIntervalPopUp, checkMailButton, newAccButton, deleteButton] as [NSControl] {
            control.focusRingType = .none
            control.refusesFirstResponder = true
        }

        // 2. 2-Pane Split View
        splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.addSubview(splitView)

        // Left Pane: Mail List (keep translatesAutoresizingMaskIntoConstraints = true for NSSplitView arranged subviews)
        let leftView = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 560))
        leftView.autoresizingMask = [.width, .height]

        let scrollTable = NSScrollView()
        scrollTable.hasVerticalScroller = true
        scrollTable.autohidesScrollers = true
        scrollTable.borderType = .noBorder
        scrollTable.translatesAutoresizingMaskIntoConstraints = false

        tableView = NSTableView()
        tableView.headerView = nil
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.selectionHighlightStyle = .regular
        tableView.rowHeight = 64
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scrollTable.hasHorizontalScroller = false
        tableView.dataSource = self
        tableView.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MailColumn"))
        column.width = 320
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        scrollTable.documentView = tableView
        leftView.addSubview(scrollTable)
        leftView.addSubview(statusLabel)

        emptyInboxLabel = NSTextField(wrappingLabelWithString: "No messages yet.\nNew mail shows up here automatically.")
        emptyInboxLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        emptyInboxLabel.textColor = .tertiaryLabelColor
        emptyInboxLabel.alignment = .center
        emptyInboxLabel.translatesAutoresizingMaskIntoConstraints = false
        leftView.addSubview(emptyInboxLabel)

        NSLayoutConstraint.activate([
            scrollTable.leadingAnchor.constraint(equalTo: leftView.leadingAnchor),
            scrollTable.trailingAnchor.constraint(equalTo: leftView.trailingAnchor),
            scrollTable.topAnchor.constraint(equalTo: leftView.topAnchor),
            scrollTable.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
            statusLabel.leadingAnchor.constraint(equalTo: leftView.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: leftView.trailingAnchor, constant: -12),
            statusLabel.bottomAnchor.constraint(equalTo: leftView.bottomAnchor, constant: -7),

            emptyInboxLabel.centerXAnchor.constraint(equalTo: leftView.centerXAnchor),
            emptyInboxLabel.centerYAnchor.constraint(equalTo: leftView.centerYAnchor),
            emptyInboxLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leftView.leadingAnchor, constant: 20),
            emptyInboxLabel.trailingAnchor.constraint(lessThanOrEqualTo: leftView.trailingAnchor, constant: -20)
        ])

        // Right Pane: Text Preview (keep translatesAutoresizingMaskIntoConstraints = true for NSSplitView arranged subviews)
        let rightView = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 560))
        rightView.autoresizingMask = [.width, .height]

        previewHeaderView = NSView()
        previewHeaderView.wantsLayer = true
        previewHeaderView.translatesAutoresizingMaskIntoConstraints = false
        rightView.addSubview(previewHeaderView)

        previewSubjectLabel = NSTextField(wrappingLabelWithString: "")
        previewSubjectLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        previewSubjectLabel.translatesAutoresizingMaskIntoConstraints = false

        previewFromLabel = NSTextField(labelWithString: "")
        previewFromLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        previewFromLabel.textColor = .secondaryLabelColor
        previewFromLabel.lineBreakMode = .byTruncatingMiddle
        previewFromLabel.translatesAutoresizingMaskIntoConstraints = false

        previewDateLabel = NSTextField(labelWithString: "")
        previewDateLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        previewDateLabel.textColor = .tertiaryLabelColor
        previewDateLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerStack = NSStackView(views: [previewSubjectLabel, previewFromLabel, previewDateLabel])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 4
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        previewHeaderView.addSubview(headerStack)

        let previewDivider = NSBox()
        previewDivider.boxType = .separator
        previewDivider.translatesAutoresizingMaskIntoConstraints = false
        previewHeaderView.addSubview(previewDivider)

        NSLayoutConstraint.activate([
            headerStack.leadingAnchor.constraint(equalTo: previewHeaderView.leadingAnchor, constant: 20),
            headerStack.trailingAnchor.constraint(equalTo: previewHeaderView.trailingAnchor, constant: -20),
            headerStack.topAnchor.constraint(equalTo: previewHeaderView.topAnchor, constant: 16),

            previewSubjectLabel.widthAnchor.constraint(equalTo: headerStack.widthAnchor),
            previewFromLabel.widthAnchor.constraint(equalTo: headerStack.widthAnchor),

            previewDivider.leadingAnchor.constraint(equalTo: previewHeaderView.leadingAnchor),
            previewDivider.trailingAnchor.constraint(equalTo: previewHeaderView.trailingAnchor),
            previewDivider.bottomAnchor.constraint(equalTo: previewHeaderView.bottomAnchor),
            previewDivider.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 14)
        ])

        // Use AppKit's factory method so NSTextView sizing & textContainer tracking work reliably
        previewScrollView = NSTextView.scrollableTextView()
        previewScrollView.hasVerticalScroller = true
        previewScrollView.borderType = .noBorder
        previewScrollView.autohidesScrollers = true
        previewScrollView.translatesAutoresizingMaskIntoConstraints = false

        previewTextView = previewScrollView.documentView as? NSTextView
        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.isRichText = false
        previewTextView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        previewTextView.textColor = .labelColor
        previewTextView.backgroundColor = .textBackgroundColor
        previewTextView.textContainerInset = NSSize(width: 16, height: 16)
        rightView.addSubview(previewScrollView)

        emptyStateLabel = NSTextField(labelWithString: "Select an email from the left pane to view its content")
        emptyStateLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        emptyStateLabel.textColor = .tertiaryLabelColor
        emptyStateLabel.alignment = .center
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        rightView.addSubview(emptyStateLabel)

        NSLayoutConstraint.activate([
            previewHeaderView.leadingAnchor.constraint(equalTo: rightView.leadingAnchor),
            previewHeaderView.trailingAnchor.constraint(equalTo: rightView.trailingAnchor),
            previewHeaderView.topAnchor.constraint(equalTo: rightView.topAnchor),

            previewScrollView.leadingAnchor.constraint(equalTo: rightView.leadingAnchor),
            previewScrollView.trailingAnchor.constraint(equalTo: rightView.trailingAnchor),
            previewScrollView.topAnchor.constraint(equalTo: previewHeaderView.bottomAnchor),
            previewScrollView.bottomAnchor.constraint(equalTo: rightView.bottomAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: rightView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: rightView.centerYAnchor)
        ])

        splitView.addArrangedSubview(leftView)
        splitView.addArrangedSubview(rightView)

        NSLayoutConstraint.activate([
            toolbarContainer.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            toolbarContainer.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            toolbarContainer.topAnchor.constraint(equalTo: mainContainer.topAnchor),
            toolbarContainer.heightAnchor.constraint(equalToConstant: 44),

            toolbarLeftStack.leadingAnchor.constraint(equalTo: toolbarContainer.leadingAnchor, constant: 10),
            toolbarLeftStack.centerYAnchor.constraint(equalTo: toolbarContainer.centerYAnchor),

            toolbarRightStack.trailingAnchor.constraint(equalTo: toolbarContainer.trailingAnchor, constant: -10),
            toolbarRightStack.centerYAnchor.constraint(equalTo: toolbarContainer.centerYAnchor),
            toolbarRightStack.leadingAnchor.constraint(greaterThanOrEqualTo: toolbarLeftStack.trailingAnchor, constant: 12),

            divider.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            divider.topAnchor.constraint(equalTo: toolbarContainer.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            splitView.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            splitView.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor)
        ])

        previewHeaderView.isHidden = true
        previewScrollView.isHidden = true
        emptyStateLabel.isHidden = false
        emptyInboxLabel.isHidden = true

        splitView.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
        mainContainer.layoutSubtreeIfNeeded()
        splitView.adjustSubviews()
        splitView.setPosition(340, ofDividerAt: 0)
        DispatchQueue.main.async { [weak self] in
            self?.splitView.setPosition(340, ofDividerAt: 0)
        }
    }

    // MARK: - Polling Logic
    private func setupPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        if pollIntervalSeconds > 0 {
            pollTimer = Timer.scheduledTimer(withTimeInterval: pollIntervalSeconds, repeats: true) { [weak self] _ in
                self?.checkMail(showIndicator: false)
            }
        }
    }

    @objc private func pollIntervalChanged(_ sender: NSPopUpButton) {
        guard let title = sender.selectedItem?.title else { return }
        switch title {
        case "Every 15s":
            pollIntervalSeconds = 15
        case "Every 30s":
            pollIntervalSeconds = 30
        case "Every 1 min":
            pollIntervalSeconds = 60
        case "Every 2 min":
            pollIntervalSeconds = 120
        case "Every 5 min":
            pollIntervalSeconds = 300
        case "Manual only":
            pollIntervalSeconds = 0
        default:
            pollIntervalSeconds = 60
        }
        setupPolling()
        updateStatus("Polling: \(title)")
    }

    // MARK: - Actions
    private func refreshAccountPopUp() {
        accountPopUp.removeAllItems()
        let all = MailService.shared.allAccounts
        if all.isEmpty {
            accountPopUp.addItem(withTitle: "No address")
            accountPopUp.isEnabled = false
        } else {
            accountPopUp.isEnabled = true
            for acc in all {
                accountPopUp.addItem(withTitle: acc.address)
            }
            if let active = MailService.shared.accountAddress {
                accountPopUp.selectItem(withTitle: active)
            }
        }
    }

    @objc private func accountSelectionChanged(_ sender: NSPopUpButton) {
        guard let selectedAddress = sender.selectedItem?.title else { return }
        guard selectedAddress != MailService.shared.accountAddress else { return }
        if MailService.shared.selectAccount(address: selectedAddress) {
            isFirstLoad = true
            knownMessageIds.removeAll()
            messages.removeAll()
            tableView.reloadData()
            clearPreview()
            updateStatus("Switched to \(selectedAddress)")
            checkMail(showIndicator: true)
        }
    }

    @objc private func checkMailClicked() {
        checkMail(showIndicator: true)
    }

    @objc private func newAccountClicked() {
        guard newAccButton.isEnabled else { return }
        newAccButton.isEnabled = false
        progressIndicator.startAnimation(nil)
        updateStatus("Creating new address...")
        MailService.shared.createNewAccount { [weak self] result in
            guard let self = self else { return }
            self.progressIndicator.stopAnimation(nil)
            self.newAccButton.isEnabled = true
            switch result {
            case .success:
                self.refreshAccountPopUp()
                self.isFirstLoad = true
                self.knownMessageIds.removeAll()
                self.messages.removeAll()
                self.tableView.reloadData()
                self.emptyInboxLabel.isHidden = false
                self.clearPreview()
                self.updateStatus("Account created: \(MailService.shared.accountAddress ?? "")")
                self.showToast("New address added", symbol: "plus.circle.fill")
                self.flashCheckmark(on: self.newAccButton)
                self.checkMail(showIndicator: true)
            case .failure(let err):
                self.refreshAccountPopUp() // address may exist even if login failed
                self.updateStatus("Account creation failed: \(err.localizedDescription)")
                self.showToast("Couldn't add address: \(err.localizedDescription)", symbol: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    @objc private func copyAddressClicked() {
        guard let addr = MailService.shared.accountAddress, !addr.isEmpty else {
            showToast("No address to copy", symbol: "exclamationmark.triangle.fill", isError: true)
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(addr, forType: .string)
        updateStatus("Address copied to clipboard")
        showToast("Address copied", symbol: "doc.on.doc.fill")
        flashCheckmark(on: copyAddrButton)
    }

    @objc private func copyPasswordClicked() {
        guard let password = MailService.shared.activeAccount?.password, !password.isEmpty else {
            showToast("No address selected", symbol: "exclamationmark.triangle.fill", isError: true)
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(password, forType: .string)
        updateStatus("Password copied to clipboard")
        showToast("Password copied", symbol: "key.fill")
        flashCheckmark(on: passwordButton)
    }

    @objc private func deleteAccountClicked() {
        guard let address = MailService.shared.accountAddress else {
            showToast("No address to delete", symbol: "exclamationmark.triangle.fill", isError: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Delete \(address)?"
        alert.informativeText = "The account and its messages are deleted on the mail.tm server. If the server can't be reached, it is only removed from this app."
        alert.alertStyle = .warning
        let del = alert.addButton(withTitle: "Delete")
        del.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        progressIndicator.startAnimation(nil)
        updateStatus("Deleting \(address)...")
        MailService.shared.deleteAccount(address: address) { [weak self] serverError in
            guard let self = self else { return }
            self.progressIndicator.stopAnimation(nil)
            self.refreshAccountPopUp()
            self.isFirstLoad = true
            self.knownMessageIds.removeAll()
            self.messages.removeAll()
            self.tableView.reloadData()
            self.clearPreview()
            if let err = serverError {
                self.updateStatus("Removed \(address) locally (server: \(err.localizedDescription))")
                self.showToast("Address removed locally — server delete failed", symbol: "trash.fill")
            } else {
                self.updateStatus("Deleted \(address)")
                self.showToast("Address deleted", symbol: "trash.fill")
            }
            self.checkMail(showIndicator: true)
        }
    }

    /// `createIfMissing` is for window-open only; after a deliberate delete the app stays at zero addresses.
    public func checkMail(showIndicator: Bool = true, createIfMissing: Bool = false) {
        guard MailService.shared.activeAccount != nil else {
            if createIfMissing {
                newAccountClicked()
                return
            }
            messages.removeAll()
            knownMessageIds.removeAll()
            tableView.reloadData()
            clearPreview()
            emptyInboxLabel.stringValue = "No address.\nClick + to create one."
            emptyInboxLabel.isHidden = false
            updateStatus("No address")
            return
        }
        emptyInboxLabel.stringValue = "No messages yet.\nNew mail shows up here automatically."
        if showIndicator {
            progressIndicator.startAnimation(nil)
        }
        updateStatus("Checking server...")

        let requestedAccount = MailService.shared.accountAddress
        MailService.shared.fetchMessages { [weak self] result in
            guard let self = self else { return }
            // Ignore stale results from an account that is no longer active.
            guard requestedAccount == nil || requestedAccount == MailService.shared.accountAddress else { return }
            if showIndicator {
                self.progressIndicator.stopAnimation(nil)
            }
            self.refreshAccountPopUp()

            switch result {
            case .success(let fetchedMessages):
                let currentKnown = self.knownMessageIds
                var newDownloadedCount = 0
                var newestMessage: MailMessageSummary?

                for msg in fetchedMessages {
                    if !currentKnown.contains(msg.id) {
                        newDownloadedCount += 1
                        if newestMessage == nil {
                            newestMessage = msg
                        }
                    }
                }

                if !self.isFirstLoad && newDownloadedCount > 0, let newest = newestMessage {
                    NotificationHelper.shared.sendNewEmailNotification(
                        count: newDownloadedCount,
                        latestSubject: newest.subject,
                        sender: newest.from.displayName
                    )
                }
                self.isFirstLoad = false

                self.knownMessageIds = Set(fetchedMessages.map { $0.id })
                self.messages = fetchedMessages
                self.tableView.reloadData()
                self.emptyInboxLabel.isHidden = !fetchedMessages.isEmpty

                let countStr = fetchedMessages.count == 1 ? "1 message" : "\(fetchedMessages.count) messages"
                let timeStr = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
                self.updateStatus("Updated at \(timeStr) (\(countStr))")

                if let selectedId = self.selectedMessageId,
                   let index = fetchedMessages.firstIndex(where: { $0.id == selectedId }) {
                    self.tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                } else if self.selectedMessageId != nil {
                    self.clearPreview()
                }

            case .failure(let error):
                self.updateStatus("Error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Feedback
    /// Brief HUD toast centered under the toolbar; replaces any toast already showing.
    private func showToast(_ text: String, symbol: String, isError: Bool = false) {
        guard let content = window?.contentView else { return }
        toastWorkItem?.cancel()
        toastView?.removeFromSuperview()

        let hud = NSVisualEffectView()
        hud.material = .hudWindow
        hud.blendingMode = .withinWindow
        hud.state = .active
        hud.wantsLayer = true
        hud.layer?.cornerRadius = 10
        hud.layer?.masksToBounds = true
        hud.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = isError ? .systemRed : .controlAccentColor
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = 420
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        let row = NSStackView(views: [icon, label])
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        hud.addSubview(row)
        content.addSubview(hud)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: hud.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: hud.trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: hud.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: hud.bottomAnchor, constant: -9),
            hud.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            hud.topAnchor.constraint(equalTo: content.topAnchor, constant: 56)
        ])
        NSAccessibility.post(element: hud, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hud.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; hud.animator().alphaValue = 1 }
        toastView = hud

        let work = DispatchWorkItem { [weak self, weak hud] in
            guard let hud = hud else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; hud.animator().alphaValue = 0 },
                                                 completionHandler: { hud.removeFromSuperview(); if self?.toastView === hud { self?.toastView = nil } })
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isError ? 4.0 : 1.4), execute: work)
    }

    /// Swaps a button's icon for a checkmark for a moment.
    private func flashCheckmark(on button: NSButton) {
        let key = ObjectIdentifier(button)
        let original: NSImage?
        if let existing = checkmarkResetItems[key] {
            existing.workItem.cancel()
            original = existing.originalImage
        } else {
            original = button.image
        }

        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        button.contentTintColor = .systemGreen

        let work = DispatchWorkItem { [weak self, weak button] in
            if let button = button {
                button.image = original
                button.contentTintColor = nil
            }
            self?.checkmarkResetItems.removeValue(forKey: key)
        }
        checkmarkResetItems[key] = (originalImage: original, workItem: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func updateStatus(_ text: String) {
        DispatchQueue.main.async {
            self.statusLabel.stringValue = text
        }
    }

    private func clearPreview() {
        selectedMessageId = nil
        previewHeaderView.isHidden = true
        previewScrollView.isHidden = true
        emptyStateLabel.isHidden = false
        previewSubjectLabel.stringValue = ""
        previewFromLabel.stringValue = ""
        previewDateLabel.stringValue = ""
        previewTextView.string = ""
    }

    private func loadPreview(for messageSummary: MailMessageSummary) {
        selectedMessageId = messageSummary.id
        emptyStateLabel.isHidden = true
        previewHeaderView.isHidden = false
        previewScrollView.isHidden = false

        previewSubjectLabel.stringValue = messageSummary.subject.isEmpty ? "(No Subject)" : messageSummary.subject
        previewFromLabel.stringValue = "From: \(messageSummary.from.displayName) <\(messageSummary.from.address)>"
        previewDateLabel.stringValue = "Date: \(messageSummary.formattedDate)"

        if let snippet = messageSummary.intro, !snippet.isEmpty {
            previewTextView.string = "Loading full message...\n\n\(snippet)"
        } else {
            previewTextView.string = "Loading full message..."
        }

        MailService.shared.fetchMessageDetail(id: messageSummary.id) { [weak self] result in
            guard let self = self, self.selectedMessageId == messageSummary.id else { return }
            switch result {
            case .success(let detail):
                self.previewTextView.string = detail.plainTextContent.cleanedPlainText
            case .failure(let error):
                self.previewTextView.string = "Error loading message body: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate
    public func numberOfRows(in tableView: NSTableView) -> Int {
        return messages.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("MailCell")
        var cellView = tableView.makeView(withIdentifier: identifier, owner: self) as? MessageListCellView
        if cellView == nil {
            cellView = MessageListCellView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
            cellView?.identifier = identifier
        }
        if row < messages.count {
            cellView?.configure(with: messages[row])
        }
        return cellView
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        let selectedRow = tableView.selectedRow
        guard selectedRow >= 0 && selectedRow < messages.count else {
            clearPreview()
            return
        }
        loadPreview(for: messages[selectedRow])
    }

    // MARK: - NSSplitViewDelegate
    public func splitViewDidResizeSubviews(_ notification: Notification) {
        tableView?.sizeLastColumnToFit()
    }

    public func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        return 130
    }

    public func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        return max(130, splitView.bounds.width - 320)
    }
}
