import AppKit
import Combine
import Security

@MainActor
final class AutomationServer: ObservableObject {
    enum Status: Equatable {
        case disabled
        case starting
        case listening(URL)
        case failed(String)
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var port: UInt16
    @Published private(set) var status: Status = .disabled
    @Published private(set) var isManagingToken = false
    @Published private(set) var tokenMessage: String?

    private let defaults: UserDefaults
    private let api: AutomationAPI
    private let credentials: AutomationCredentials
    private var listener: LoopbackHTTPServer?
    private var generation = UUID()
    private var token: String?

    init(store: TaskStore, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        api = AutomationAPI(store: store)
        credentials = AutomationCredentials(service: "\(Bundle.main.bundleIdentifier ?? "ClipTimer").automation")
        isEnabled = defaults.bool(forKey: "automation.enabled")
        let configuredPort = defaults.integer(forKey: "automation.port")
        port = UInt16(exactly: configuredPort).flatMap { $0 == 0 ? nil : $0 } ?? 8095
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: "automation.enabled")
        start()
    }

    func setPort(_ port: UInt16) {
        guard port > 0, self.port != port else { return }
        self.port = port
        defaults.set(Int(port), forKey: "automation.port")
        start()
    }

    func start() {
        stop()
        guard isEnabled else { return }
        status = .starting
        let currentGeneration = generation

        _Concurrency.Task { @MainActor [self] in
            do {
                let savedToken = try await credentials.loadOrCreate()
                guard generation == currentGeneration else { return }
                if token == nil { token = savedToken }

                let server = try LoopbackHTTPServer(port: port)
                listener = server
                server.start(onEvent: { [weak self] event in
                    _Concurrency.Task { @MainActor in
                        self?.updateStatus(event, generation: currentGeneration)
                    }
                }, handle: { [weak self] request in
                    guard let self, self.generation == currentGeneration, let token = self.token else {
                        return .error(.unavailable, code: "unavailable", message: "Automation is unavailable.")
                    }
                    return self.api.handle(request, token: token)
                })
            } catch {
                guard generation == currentGeneration else { return }
                status = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        generation = UUID()
        listener?.stop()
        listener = nil
        token = nil
        status = .disabled
    }

    func copyToken() {
        manageToken { [credentials] in try await credentials.loadOrCreate() } onSuccess: { token in
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(token, forType: .string)
                ? String(localized: "Token copied.") : String(localized: "Could not copy the token.")
        }
    }

    func regenerateToken() {
        manageToken { [credentials] in try await credentials.regenerate() } onSuccess: { [weak self] token in
            if self?.isEnabled == true { self?.token = token }
            return String(localized: "Token regenerated. Update the credentials in your clients.")
        }
    }

    private func manageToken(_ operation: @escaping () async throws -> String,
                             onSuccess: @escaping (String) -> String) {
        guard !isManagingToken else { return }
        isManagingToken = true
        tokenMessage = nil
        _Concurrency.Task { @MainActor in
            defer { isManagingToken = false }
            do {
                tokenMessage = onSuccess(try await operation())
            } catch {
                tokenMessage = error.localizedDescription
            }
        }
    }

    private func updateStatus(_ event: LoopbackHTTPServer.Event, generation currentGeneration: UUID) {
        guard generation == currentGeneration else { return }
        switch event {
        case .listening(let port):
            var url = URLComponents()
            url.scheme = "http"
            url.host = "127.0.0.1"
            url.port = Int(port)
            if let url = url.url { status = .listening(url) }
        case .failed(let reason):
            stop()
            status = .failed(reason)
        }
    }
}

actor AutomationCredentials {
    let service: String

    init(service: String) {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "http-bearer-token"
        ]
    }

    func loadOrCreate() throws -> String {
        if let token = try load() { return token }

        let token = try randomToken()
        let status = add(token)
        if status == errSecDuplicateItem, let existing = try load() { return existing }
        try check(status)
        return token
    }

    func regenerate() throws -> String {
        let token = try randomToken()
        let attributes = [kSecValueData as String: Data(token.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        try check(status == errSecItemNotFound ? add(token) : status)
        return token
    }

    private func load() throws -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw CredentialError(status: errSecDecode)
        }
        return token
    }

    private func add(_ token: String) -> OSStatus {
        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private func randomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        try check(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes))
        return Data(bytes).base64EncodedString()
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw CredentialError(status: status) }
    }

    private struct CredentialError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? String(status)
            return String(localized: "Could not access the automation token: \(reason)")
        }
    }
}
