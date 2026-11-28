import Foundation

public enum AppTests {
    public static func run(testRunner: (String, () throws -> Void) -> Void) {
        testRunner("AppConfig returns valid non-empty application name") {
            assert(!AppConfig.appName.isEmpty, "App name should not be empty")
        }

        testRunner("AppConfig returns valid bundle identifier") {
            assert(!AppConfig.bundleIdentifier.isEmpty, "Bundle identifier should not be empty")
            assert(AppConfig.bundleIdentifier.contains("."), "Bundle identifier should be reverse-DNS style")
        }

        testRunner("AppConfig provides version string") {
            assert(!AppConfig.version.isEmpty, "Version should not be empty")
        }

        testRunner("AppConfig provides build number") {
            assert(!AppConfig.buildNumber.isEmpty, "Build number should not be empty")
        }

        testRunner("AppConfig provides valid repository URL") {
            assert(AppConfig.repositoryURL.scheme == "https", "Repository URL should use https")
            assert(AppConfig.repositoryURL.absoluteString.contains("github.com/"), "Repository URL should point to GitHub")
        }

        testRunner("StatusBarController initializes menu correctly") {
            let controller = StatusBarController()
            assert(controller.currentMenu.items.count >= 3, "Menu should have items")
            assert(controller.currentMenu.items.contains { $0.title.contains("Quit") }, "Menu should contain quit item")
            assert(controller.currentMenu.items.contains { $0.title.contains("Check Mail") }, "Menu should contain Check Mail item")
        }

        testRunner("MailMessageDetail strips HTML tags to plain text correctly") {
            let rawHtml = "<html><STYLE>body { color: red; }</STYLE><SCRIPT>alert(1)</SCRIPT><body><h1>Hello World</h1><p>This is a <b>test</b> email.<br/>Next line.</p></body></html>"
            let plainText = MailMessageDetail.stripHTML(rawHtml)
            assert(plainText.contains("Hello World"), "Should contain header text")
            assert(plainText.contains("This is a test email."), "Should contain body text")
            assert(!plainText.contains("<p>") && !plainText.contains("<b>"), "Should have stripped tags")
            assert(!plainText.contains("color: red") && !plainText.contains("alert(1)"), "Should have stripped uppercase style/script blocks")
        }

        testRunner("MailMessageSummary formats relative dates properly") {
            let summary = MailMessageSummary(
                id: "123",
                from: MailParticipant(address: "test@example.com", name: "Sender"),
                to: nil,
                subject: "Test Subject",
                intro: "Preview text",
                seen: false,
                createdAt: "2026-11-28T15:58:54+00:00",
                size: 1024
            )
            assert(!summary.formattedDate.isEmpty, "Formatted date should not be empty")
        }

        testRunner("MailService stores multiple accounts with plaintext passwords") {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mailtm_test_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = MailService(stateDirectory: tempDir)
            let acc1 = MailAccount(id: "id1", address: "first@example.com", password: "plain_password_1")
            let acc2 = MailAccount(id: "id2", address: "second@example.com", password: "plain_password_2")

            service.addOrUpdateAccount(acc1, makeActive: true)
            service.addOrUpdateAccount(acc2, makeActive: true)

            assert(service.allAccounts.count == 2, "Should track both accounts")
            assert(service.accountAddress == "second@example.com", "Second account should be active")
            assert(service.accountPassword == "plain_password_2", "Plaintext password should be retrievable")

            assert(service.selectAccount(address: "first@example.com"), "Should switch back to first account")
            assert(service.accountPassword == "plain_password_1", "First account plaintext password should match")

            // Verify persistence across new MailService instance
            let reloaded = MailService(stateDirectory: tempDir)
            assert(reloaded.allAccounts.count == 2, "Reloaded service should have 2 accounts")
            assert(reloaded.accountAddress == "first@example.com", "Active account should persist")
            assert(reloaded.accountPassword == "plain_password_1", "Plaintext password should persist")

            assert(reloaded.removeAccount(address: "first@example.com"), "Should remove first account")
            assert(reloaded.allAccounts.count == 1, "Should have 1 account remaining")
            assert(reloaded.accountAddress == "second@example.com", "Should fall back to remaining account")
        }

        testRunner("MailService restricts state directory and credential file permissions") {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mailtm_perm_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = MailService(stateDirectory: tempDir)
            service.addOrUpdateAccount(MailAccount(id: "id1", address: "perm@example.com", password: "secret", token: "tok"), makeActive: true)

            let dirAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.path)
            let dirPerm = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
            assert(dirPerm == 0o700, "State directory should have 0700 permissions, got \(String(describing: dirPerm))")

            for fileName in ["accounts.json", "account"] {
                let fileAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.appendingPathComponent(fileName).path)
                let filePerm = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
                assert(filePerm == 0o600, "\(fileName) should have 0600 permissions, got \(String(describing: filePerm))")
            }
        }

        testRunner("MailService handles concurrent account reads and writes safely") {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mailtm_conc_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = MailService(stateDirectory: tempDir)
            for i in 0..<5 {
                service.addOrUpdateAccount(MailAccount(id: "\(i)", address: "u\(i)@example.com", password: "p\(i)"), makeActive: i == 0)
            }

            DispatchQueue.concurrentPerform(iterations: 40) { idx in
                let addr = "u\(idx % 5)@example.com"
                _ = service.selectAccount(address: addr)
                _ = service.allAccounts
                _ = service.activeAccount
                service.addOrUpdateAccount(MailAccount(id: "\(idx % 5)", address: addr, password: "p\(idx)"), makeActive: false)
            }
            assert(service.allAccounts.count == 5, "All 5 accounts should remain intact after concurrent updates")
        }

        testRunner("MailService.createNewAccount delivers failure completion on main thread") {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mailtm_net_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = MailService(stateDirectory: tempDir, baseURL: URL(string: "http://127.0.0.1:1")!)
            var completed = false
            var onMainThread = false
            service.createNewAccount { _ in
                onMainThread = Thread.isMainThread
                completed = true
            }
            let deadline = Date(timeIntervalSinceNow: 5.0)
            while !completed && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            assert(completed, "createNewAccount should complete on unreachable local port")
            assert(onMainThread, "createNewAccount failure completion must run on main thread")
        }
    }
}
