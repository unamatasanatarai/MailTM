import Foundation
import UserNotifications

// MARK: - Models

public struct MailAccount: Codable {
    public let id: String?
    public let address: String
    public let password: String
    public var token: String?

    public init(id: String? = nil, address: String, password: String, token: String? = nil) {
        self.id = id
        self.address = address
        self.password = password
        self.token = token
    }
}

public struct MailParticipant: Codable, Equatable {
    public let address: String
    public let name: String?

    public init(address: String, name: String? = nil) {
        self.address = address
        self.name = name
    }

    public var displayName: String {
        if let name = name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return address
    }
}

public struct MailMessageSummary: Codable, Equatable, Identifiable {
    public let id: String
    public let from: MailParticipant
    public let to: [MailParticipant]?
    public let subject: String
    public let intro: String?
    public let seen: Bool
    public let createdAt: String
    public let size: Int?

    private static let dateLock = NSLock()
    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let todayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let otherDayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()

    public var formattedDate: String {
        Self.dateLock.lock()
        defer { Self.dateLock.unlock() }
        let date = Self.isoFormatterWithFractional.date(from: createdAt)
            ?? Self.isoFormatterBasic.date(from: createdAt)
        guard let validDate = date else {
            return createdAt
        }
        let formatter = Calendar.current.isDateInToday(validDate)
            ? Self.todayDateFormatter
            : Self.otherDayDateFormatter
        return formatter.string(from: validDate)
    }
}

public struct MailMessageDetail: Codable {
    public let id: String
    public let from: MailParticipant
    public let to: [MailParticipant]?
    public let cc: [MailParticipant]?
    public let bcc: [MailParticipant]?
    public let subject: String
    public let intro: String?
    public let seen: Bool?
    public let createdAt: String
    public let text: String?
    public let html: [String]?
    public let hasAttachments: Bool?
    public let size: Int?

    public var plainTextContent: String {
        if let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        if let htmlFirst = html?.first, !htmlFirst.isEmpty {
            return MailMessageDetail.stripHTML(htmlFirst)
        }
        return intro ?? "[No message content]"
    }

    public static func stripHTML(_ html: String) -> String {
        // Strip simple tags and unescape common entities for clean plain text preview
        var result = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "</p>", with: "\n\n", options: .caseInsensitive)
        result = result.replacingOccurrences(of: "</tr>", with: "\n", options: .caseInsensitive)
        result = result.replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: "", options: [.regularExpression, .caseInsensitive])
        result = result.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "&nbsp;", with: " ")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        result = result.replacingOccurrences(of: "&lt;", with: "<")
        result = result.replacingOccurrences(of: "&gt;", with: ">")
        result = result.replacingOccurrences(of: "&quot;", with: "\"")
        result = result.replacingOccurrences(of: "&#39;", with: "'")

        // Collapse excessive newlines
        let lines = result.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct HydraCollection<T: Codable>: Codable {
    let totalItems: Int?
    let member: [T]

    enum CodingKeys: String, CodingKey {
        case totalItems = "hydra:totalItems"
        case member = "hydra:member"
    }
}

private struct DomainItem: Codable {
    let domain: String
}

// MARK: - MailService

public final class MailService {
    public static let shared = MailService()

    private let baseURL: URL
    private let session = URLSession(configuration: .ephemeral)
    private let stateQueue = DispatchQueue(label: "com.mailtm.MailService.state")

    private var accounts: [MailAccount] = []
    private var currentAccount: MailAccount?
    private let stateDirectoryOverride: URL?

    private var stateDirectory: URL {
        if let override = stateDirectoryOverride {
            return override
        }
        let xdgState = ProcessInfo.processInfo.environment["XDG_STATE_HOME"]
        if let xdgState = xdgState, !xdgState.isEmpty {
            return URL(fileURLWithPath: xdgState).appendingPathComponent("bail")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local")
            .appendingPathComponent("state")
            .appendingPathComponent("bail")
    }

    private var accountFilePath: URL {
        return stateDirectory.appendingPathComponent("account")
    }

    private var accountsListFilePath: URL {
        return stateDirectory.appendingPathComponent("accounts.json")
    }

    public init(stateDirectory: URL? = nil, baseURL: URL = URL(string: "https://api.mail.tm")!) {
        self.stateDirectoryOverride = stateDirectory
        self.baseURL = baseURL
        stateQueue.sync {
            loadAccountsFromDiskLocked()
        }
    }

    public var allAccounts: [MailAccount] {
        return stateQueue.sync { accounts }
    }

    public var activeAccount: MailAccount? {
        return stateQueue.sync { currentAccount }
    }

    public var accountAddress: String? {
        return stateQueue.sync { currentAccount?.address }
    }

    public var accountPassword: String? {
        return stateQueue.sync { currentAccount?.password }
    }

    // MARK: - Account Persistence
    private func parseSingleAccountFile(_ file: URL) -> MailAccount? {
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let addr = json["address"] as? String,
              let pass = json["password"] as? String else {
            return nil
        }
        return MailAccount(
            id: json["id"] as? String,
            address: addr,
            password: pass,
            token: json["token"] as? String
        )
    }

    private func ensureSecureStateDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: stateDirectory.path) {
            try? fm.createDirectory(
                at: stateDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stateDirectory.path)
    }

    private func writeSecureData(_ data: Data, to url: URL) {
        ensureSecureStateDirectory()
        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Best-effort local persistence
        }
    }

    private func loadAccountsFromDiskLocked() {
        var loaded: [MailAccount] = []
        if FileManager.default.fileExists(atPath: accountsListFilePath.path),
           let data = try? Data(contentsOf: accountsListFilePath),
           let decoded = try? JSONDecoder().decode([MailAccount].self, from: data) {
            loaded = decoded
        }

        // Import existing single-account files (`account`, `account2`) if not already tracked
        for legacyName in ["account", "account2"] {
            let legacyURL = stateDirectory.appendingPathComponent(legacyName)
            if let legacyAcc = parseSingleAccountFile(legacyURL),
               !loaded.contains(where: { $0.address == legacyAcc.address }) {
                loaded.append(legacyAcc)
            }
        }

        self.accounts = loaded

        if let active = parseSingleAccountFile(accountFilePath),
           let matching = loaded.first(where: { $0.address == active.address }) {
            self.currentAccount = matching
        } else {
            self.currentAccount = loaded.first
        }

        if !loaded.isEmpty {
            saveAccountsListToDiskLocked()
        }
    }

    private func saveAccountsListToDiskLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(accounts) {
            writeSecureData(data, to: accountsListFilePath)
        }
    }

    private func saveAccountFileToDiskLocked(_ account: MailAccount) {
        var dict: [String: Any] = [
            "address": account.address,
            "password": account.password
        ]
        if let id = account.id { dict["id"] = id }
        if let token = account.token { dict["token"] = token }

        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]) {
            writeSecureData(data, to: accountFilePath)
        }
    }

    private func saveAccountToDiskLocked(_ account: MailAccount) {
        if let idx = accounts.firstIndex(where: { $0.address == account.address }) {
            accounts[idx] = account
        } else {
            accounts.append(account)
        }
        currentAccount = account
        saveAccountsListToDiskLocked()
        saveAccountFileToDiskLocked(account)
    }

    private func updateTokenLocked(_ token: String, forAddress address: String) {
        guard let idx = accounts.firstIndex(where: { $0.address == address }) else { return }
        accounts[idx].token = token
        saveAccountsListToDiskLocked()
        if currentAccount?.address == address {
            currentAccount = accounts[idx]
            saveAccountFileToDiskLocked(accounts[idx])
        }
    }

    private func invalidateTokenLocked(forAddress address: String) {
        if let idx = accounts.firstIndex(where: { $0.address == address }) {
            accounts[idx].token = nil
            saveAccountsListToDiskLocked()
        }
        if currentAccount?.address == address {
            currentAccount?.token = nil
            if let acc = currentAccount {
                saveAccountFileToDiskLocked(acc)
            }
        }
    }

    public func addOrUpdateAccount(_ account: MailAccount, makeActive: Bool = true) {
        stateQueue.sync {
            if makeActive {
                saveAccountToDiskLocked(account)
            } else {
                if let idx = accounts.firstIndex(where: { $0.address == account.address }) {
                    accounts[idx] = account
                } else {
                    accounts.append(account)
                }
                saveAccountsListToDiskLocked()
            }
        }
    }

    @discardableResult
    public func selectAccount(address: String) -> Bool {
        return stateQueue.sync {
            guard let account = accounts.first(where: { $0.address == address }) else {
                return false
            }
            saveAccountToDiskLocked(account)
            return true
        }
    }

    @discardableResult
    public func removeAccount(address: String) -> Bool {
        return stateQueue.sync {
            guard let idx = accounts.firstIndex(where: { $0.address == address }) else {
                return false
            }
            accounts.remove(at: idx)
            if currentAccount?.address == address {
                currentAccount = accounts.first
                if let next = currentAccount {
                    saveAccountToDiskLocked(next)
                } else {
                    try? FileManager.default.removeItem(at: accountFilePath)
                    saveAccountsListToDiskLocked()
                }
            } else {
                saveAccountsListToDiskLocked()
            }
            return true
        }
    }

    /// Deletes the account on the mail.tm server (DELETE /accounts/{id}), then removes it locally.
    /// An account the server no longer knows (expired) is just removed locally.
    /// Always removes the account locally; the completion's error (if any) says why the server delete failed.
    public func deleteAccount(address: String, completion: @escaping (Error?) -> Void) {
        guard let account = stateQueue.sync(execute: { accounts.first(where: { $0.address == address }) }) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let finish: (Result<Void, Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async {
                self?.removeAccount(address: address)
                if case .failure(let err) = result { completion(err) } else { completion(nil) }
            }
        }
        fetchToken(address: account.address, password: account.password) { [weak self] tokenResult in
            guard let self = self else { return }
            switch tokenResult {
            case .failure(let error as NSError) where error.domain == "MailService" && (error.code == 401 || error.code == 404):
                finish(.success(())) // already gone on the server
            case .failure(let error):
                finish(.failure(error))
            case .success(let token):
                var meReq = URLRequest(url: self.baseURL.appendingPathComponent("me"))
                meReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                self.session.dataTask(with: meReq) { data, _, error in
                    guard error == nil, let data = data,
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let id = (json["id"] as? String) ?? account.id else {
                        finish(.failure(error ?? NSError(domain: "MailService", code: 500, userInfo: [NSLocalizedDescriptionKey: "Could not look up account id"])))
                        return
                    }
                    var delReq = URLRequest(url: self.baseURL.appendingPathComponent("accounts/\(id)"))
                    delReq.httpMethod = "DELETE"
                    delReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    self.session.dataTask(with: delReq) { _, response, error in
                        if let error = error { finish(.failure(error)); return }
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 500
                        if (200...299).contains(code) || code == 404 {
                            finish(.success(()))
                        } else {
                            finish(.failure(NSError(domain: "MailService", code: code, userInfo: [NSLocalizedDescriptionKey: "Delete failed (HTTP \(code))"])))
                        }
                    }.resume()
                }.resume()
            }
        }
    }

    // MARK: - Auth & Account Setup
    public func ensureAccountAndToken(completion: @escaping (Result<String, Error>) -> Void) {
        let account = stateQueue.sync { currentAccount }
        if let token = account?.token, !token.isEmpty {
            DispatchQueue.main.async { completion(.success(token)) }
            return
        }

        if let account = account {
            fetchToken(address: account.address, password: account.password) { [weak self] result in
                switch result {
                case .success(let token):
                    self?.stateQueue.sync {
                        self?.updateTokenLocked(token, forAddress: account.address)
                    }
                    DispatchQueue.main.async { completion(.success(token)) }
                case .failure(let error as NSError):
                    // Only provision a new account if the server explicitly rejected the old credentials (401/404)
                    if error.domain == "MailService" && (error.code == 401 || error.code == 404) {
                        DispatchQueue.main.async { completion(.failure(NSError(domain: "MailService", code: error.code, userInfo: [NSLocalizedDescriptionKey: "This address has expired on mail.tm — delete it"]))) }
                    } else {
                        DispatchQueue.main.async { completion(.failure(error)) }
                    }
                }
            }
            return
        }

        DispatchQueue.main.async {
            completion(.failure(NSError(domain: "MailService", code: 0, userInfo: [NSLocalizedDescriptionKey: "No address"])))
        }
    }

    public func createNewAccount(prefix: String? = nil, completion: @escaping (Result<String, Error>) -> Void) {
        fetchDomains { [weak self] domainResult in
            guard let self = self else { return }
            switch domainResult {
            case .failure(let err):
                DispatchQueue.main.async { completion(.failure(err)) }
            case .success(let domains):
                guard let domain = domains.first else {
                    DispatchQueue.main.async {
                        completion(.failure(NSError(domain: "MailService", code: 404, userInfo: [NSLocalizedDescriptionKey: "No Mail.tm domain available"])))
                    }
                    return
                }

                self.registerAccount(domain: domain, prefix: prefix, attemptsLeft: 4, completion: completion)
            }
        }
    }

    /// POST /accounts with a faker username; retries with a fresh name if the address is taken (422).
    private func registerAccount(domain: String, prefix: String?, attemptsLeft: Int, completion: @escaping (Result<String, Error>) -> Void) {
        let address = "\(prefix ?? Faker.username())@\(domain)"
        let password = Faker.password()

        let payload: [String: String] = ["address": address, "password": password]
        var request = URLRequest(url: baseURL.appendingPathComponent("accounts"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 500
            if code == 422 && prefix == nil && attemptsLeft > 1 {
                self.registerAccount(domain: domain, prefix: nil, attemptsLeft: attemptsLeft - 1, completion: completion)
                return
            }
            guard (200...299).contains(code), let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["id"] as? String else {
                let msg: String
                switch code {
                case 429: msg = "Rate limited by mail.tm — try again in a moment"
                case 422: msg = "Address already taken"
                default: msg = "mail.tm refused to create the account (HTTP \(code))"
                }
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "MailService", code: code, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
                return
            }

            // Persist immediately so the account is never lost, even if login fails below.
            let newAccount = MailAccount(id: id, address: address, password: password)
            self.stateQueue.sync {
                self.saveAccountToDiskLocked(newAccount)
            }
            self.fetchTokenWithRetry(address: address, password: password, attemptsLeft: 3) { tokenResult in
                switch tokenResult {
                case .success(let token):
                    self.stateQueue.sync {
                        self.updateTokenLocked(token, forAddress: address)
                    }
                    DispatchQueue.main.async { completion(.success(token)) }
                case .failure(let err):
                    let msg = "Address created, but logging in failed: \(err.localizedDescription)"
                    DispatchQueue.main.async {
                        completion(.failure(NSError(domain: "MailService", code: (err as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                    }
                }
            }
        }.resume()
    }

    private func fetchDomains(completion: @escaping (Result<[String], Error>) -> Void) {
        let request = URLRequest(url: baseURL.appendingPathComponent("domains"))
        session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let data = data,
                  let coll = try? JSONDecoder().decode(HydraCollection<DomainItem>.self, from: data) else {
                completion(.failure(NSError(domain: "MailService", code: 500, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch domains"])))
                return
            }
            completion(.success(coll.member.map { $0.domain }))
        }.resume()
    }

    private func fetchTokenWithRetry(address: String, password: String, attemptsLeft: Int, completion: @escaping (Result<String, Error>) -> Void) {
        fetchToken(address: address, password: password) { [weak self] result in
            if case .failure = result, attemptsLeft > 1 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                    self?.fetchTokenWithRetry(address: address, password: password, attemptsLeft: attemptsLeft - 1, completion: completion)
                }
            } else {
                completion(result)
            }
        }
    }

    private func fetchToken(address: String, password: String, completion: @escaping (Result<String, Error>) -> Void) {
        var request = URLRequest(url: baseURL.appendingPathComponent("token"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["address": address, "password": password]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 500
            if statusCode == 401 || statusCode == 404 {
                completion(.failure(NSError(domain: "MailService", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "Account credentials expired"])))
                return
            }
            guard (200...299).contains(statusCode),
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["token"] as? String else {
                completion(.failure(NSError(domain: "MailService", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "Authentication failed (HTTP \(statusCode))"])))
                return
            }
            completion(.success(token))
        }.resume()
    }

    // MARK: - Authenticated Requests
    private func performAuthenticatedGET(
        path: String,
        accept: String? = nil,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        let targetAddress = stateQueue.sync { currentAccount?.address }
        ensureAccountAndToken { [weak self] tokenResult in
            guard let self = self else { return }
            switch tokenResult {
            case .failure(let err):
                DispatchQueue.main.async { completion(.failure(err)) }
            case .success(let token):
                var request = URLRequest(url: self.baseURL.appendingPathComponent(path))
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                if let accept = accept {
                    request.setValue(accept, forHTTPHeaderField: "Accept")
                }

                self.session.dataTask(with: request) { data, response, error in
                    if let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 401,
                       let targetAddress = targetAddress {
                        self.stateQueue.sync {
                            self.invalidateTokenLocked(forAddress: targetAddress)
                        }
                        self.ensureAccountAndToken { retryResult in
                            switch retryResult {
                            case .failure(let err):
                                DispatchQueue.main.async { completion(.failure(err)) }
                            case .success(let newToken):
                                var retryReq = URLRequest(url: self.baseURL.appendingPathComponent(path))
                                retryReq.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
                                if let accept = accept {
                                    retryReq.setValue(accept, forHTTPHeaderField: "Accept")
                                }
                                self.session.dataTask(with: retryReq) { d, r, e in
                                    self.handleHTTPData(d, r, e, completion: completion)
                                }.resume()
                            }
                        }
                        return
                    }

                    self.handleHTTPData(data, response, error, completion: completion)
                }.resume()
            }
        }
    }

    private func handleHTTPData(
        _ data: Data?,
        _ response: URLResponse?,
        _ error: Error?,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        if let error = error {
            DispatchQueue.main.async { completion(.failure(error)) }
            return
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200...299).contains(code) else {
            let msg = code == 429 ? "Rate limited by mail.tm — try again in a moment" : "Server error (HTTP \(code))"
            DispatchQueue.main.async {
                completion(.failure(NSError(domain: "MailService", code: code, userInfo: [NSLocalizedDescriptionKey: msg])))
            }
            return
        }
        DispatchQueue.main.async { completion(.success(data ?? Data())) }
    }

    // MARK: - Fetch Messages
    public func fetchMessages(completion: @escaping (Result<[MailMessageSummary], Error>) -> Void) {
        performAuthenticatedGET(path: "messages", accept: "application/ld+json") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                if data.isEmpty {
                    completion(.success([]))
                    return
                }
                do {
                    let decoder = JSONDecoder()
                    let members: [MailMessageSummary]
                    if let collection = try? decoder.decode(HydraCollection<MailMessageSummary>.self, from: data) {
                        members = collection.member
                    } else {
                        members = try decoder.decode([MailMessageSummary].self, from: data)
                    }
                    completion(.success(members))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: - Fetch Single Message Detail
    public func fetchMessageDetail(id: String, completion: @escaping (Result<MailMessageDetail, Error>) -> Void) {
        performAuthenticatedGET(path: "messages/\(id)") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                guard !data.isEmpty else {
                    completion(.failure(NSError(domain: "MailService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Empty message body"])))
                    return
                }
                do {
                    let detail = try JSONDecoder().decode(MailMessageDetail.self, from: data)
                    completion(.success(detail))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }
}

extension String {
    /// Removes invisible preheader padding (zero-width chars, U+034F, soft hyphens) and blank-line runs.
    var cleanedPlainText: String {
        let scalars = unicodeScalars.filter { s in
            !(s.properties.generalCategory == .format || s.value == 0x034F || s.value == 0x00AD || s.value == 0x200B)
        }
        var out: [Substring] = []
        var blank = 0
        for line in String(String.UnicodeScalarView(scalars)).split(separator: "\n", omittingEmptySubsequences: false) {
            let isBlank = line.allSatisfy { $0.isWhitespace }
            blank = isBlank ? blank + 1 : 0
            if blank <= 1 { out.append(isBlank ? "" : line) }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension MailMessageSummary {
    private enum Keys: String, CodingKey { case id, from, to, subject, intro, seen, createdAt, size }
    /// Tolerant decoding: a null subject or seen flag must not break the whole inbox.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            from: (try? c.decode(MailParticipant.self, forKey: .from)) ?? MailParticipant(address: "unknown"),
            to: try? c.decodeIfPresent([MailParticipant].self, forKey: .to),
            subject: (try? c.decodeIfPresent(String.self, forKey: .subject)) ?? "",
            intro: try? c.decodeIfPresent(String.self, forKey: .intro),
            seen: (try? c.decodeIfPresent(Bool.self, forKey: .seen)) ?? false,
            createdAt: (try? c.decode(String.self, forKey: .createdAt)) ?? "",
            size: try? c.decodeIfPresent(Int.self, forKey: .size)
        )
    }
}
