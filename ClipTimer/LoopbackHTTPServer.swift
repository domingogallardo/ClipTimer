import Foundation
import Network

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    fileprivate static func parse(_ data: Data, port: UInt16) throws -> HTTPRequest? {
        let headerLimit = 8 * 1024
        let bodyLimit = 16 * 1024
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            guard data.count <= headerLimit else { throw HTTPResponse.requestTooLarge }
            return nil
        }
        guard separator.lowerBound <= headerLimit else { throw HTTPResponse.requestTooLarge }

        let headerBytes = data[..<separator.lowerBound]
        guard let header = String(data: headerBytes, encoding: .ascii) else { throw HTTPResponse.invalidRequest }
        let lines = header.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, requestLine[2] == "HTTP/1.1",
              isToken(requestLine[0]), requestLine[1].hasPrefix("/"), !requestLine[1].hasPrefix("//"),
              requestLine[1].utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw HTTPResponse.invalidRequest
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let field = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard field.count == 2, isToken(field[0]),
                  field[1].utf8.allSatisfy({ $0 == 9 || (32...126).contains($0) }) else {
                throw HTTPResponse.invalidRequest
            }
            let name = field[0].lowercased()
            guard headers[name] == nil else { throw HTTPResponse.invalidRequest }
            headers[name] = field[1].trimmingCharacters(in: .whitespaces)
        }

        let host = headers["host"]
        guard host == "127.0.0.1:\(port)" || (port == 80 && host == "127.0.0.1"),
              headers["transfer-encoding"] == nil, headers["expect"] == nil else {
            throw HTTPResponse.invalidRequest
        }

        let lengthField = headers["content-length"] ?? "0"
        guard lengthField.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(lengthField) else {
            throw HTTPResponse.invalidRequest
        }
        guard length <= bodyLimit else { throw HTTPResponse.requestTooLarge }
        let body = data[separator.upperBound...]
        guard body.count <= length else { throw HTTPResponse.invalidRequest }
        guard body.count == length else { return nil }

        return HTTPRequest(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: Data(body))
    }

    private static func isToken(_ token: Substring) -> Bool {
        !token.isEmpty && token.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || "!#$%&'*+-.^`_|~".utf8.contains($0)
        }
    }
}

struct HTTPResponse: Error, Sendable {
    enum Status: String, Sendable {
        case ok = "200 OK"
        case created = "201 Created"
        case badRequest = "400 Bad Request"
        case unauthorized = "401 Unauthorized"
        case notFound = "404 Not Found"
        case methodNotAllowed = "405 Method Not Allowed"
        case conflict = "409 Conflict"
        case tooLarge = "413 Content Too Large"
        case unsupportedMediaType = "415 Unsupported Media Type"
        case internalError = "500 Internal Server Error"
        case unavailable = "503 Service Unavailable"
    }

    private let status: Status
    private let headers: [String: String]
    private let body: Data

    private struct ErrorEnvelope: Encodable {
        let error: Detail

        struct Detail: Encodable {
            let code: String
            let message: String
        }
    }

    static func json<T: Encodable>(_ value: T, status: Status = .ok) -> HTTPResponse {
        guard let body = try? JSONEncoder().encode(value) else {
            return error(.internalError, code: "encoding_failed", message: "Could not encode the response.")
        }
        return HTTPResponse(status: status, headers: [:], body: body)
    }

    static func error(_ status: Status, code: String, message: String, headers: [String: String] = [:]) -> HTTPResponse {
        let value = ErrorEnvelope(error: .init(code: code, message: message))
        let body = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: headers, body: body)
    }

    static let invalidRequest = error(.badRequest, code: "invalid_request", message: "Invalid HTTP request.")
    static let requestTooLarge = error(.tooLarge, code: "request_too_large", message: "HTTP request is too large.")

    fileprivate var bytes: Data {
        var lines = [
            "HTTP/1.1 \(status.rawValue)",
            "Content-Type: application/json",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close"
        ]
        lines += headers.map { "\($0.key): \($0.value)" }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }
}

/// One bounded HTTP request per connection. Network state is confined to the serial queue.
final class LoopbackHTTPServer: @unchecked Sendable {
    enum Event: Sendable {
        case listening(UInt16)
        case failed(String)
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "ClipTimer.Automation.HTTP")
    private var connections: [UUID: Exchange] = [:]

    init(port: UInt16) throws {
        guard let localPort = NWEndpoint.Port(rawValue: port) else { throw POSIXError(.EINVAL) }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: localPort)
        listener = try NWListener(using: parameters)
    }

    func start(onEvent: @escaping @Sendable (Event) -> Void,
               handle: @escaping @MainActor @Sendable (HTTPRequest) -> HTTPResponse) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let port = self.listener.port?.rawValue {
                    onEvent(.listening(port))
                }
            case .waiting(let error), .failed(let error):
                self.stop()
                onEvent(.failed(error.localizedDescription))
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            guard let self, self.connections.count < 32, let port = self.listener.port?.rawValue else {
                connection.cancel()
                return
            }
            let id = UUID()
            let exchange = Exchange(connection: connection, queue: self.queue, port: port) { [weak self] in
                self?.connections.removeValue(forKey: id)
            }
            self.connections[id] = exchange
            exchange.start(handle: handle)
        }

        listener.start(queue: queue)
    }

    func stop() {
        queue.async {
            self.listener.cancel()
            let exchanges = Array(self.connections.values)
            for exchange in exchanges { exchange.close() }
        }
    }

    private final class Exchange: @unchecked Sendable {
        private let connection: NWConnection
        private let queue: DispatchQueue
        private let port: UInt16
        private let onClose: () -> Void
        private var received = Data()
        private var closed = false

        init(connection: NWConnection, queue: DispatchQueue, port: UInt16, onClose: @escaping () -> Void) {
            self.connection = connection
            self.queue = queue
            self.port = port
            self.onClose = onClose
        }

        func start(handle: @escaping @MainActor @Sendable (HTTPRequest) -> HTTPResponse) {
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .seconds(5)) { [weak self] in self?.close() }
            receive(handle: handle)
        }

        private func receive(handle: @escaping @MainActor @Sendable (HTTPRequest) -> HTTPResponse) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
                guard let self, !self.closed else { return }
                if error != nil { self.close(); return }
                if let data { self.received.append(data) }

                do {
                    if let request = try HTTPRequest.parse(self.received, port: self.port) {
                        _Concurrency.Task { @MainActor [weak self] in
                            let response = handle(request)
                            self?.queue.async { [weak self] in self?.send(response) }
                        }
                    } else if complete {
                        self.send(.invalidRequest)
                    } else {
                        self.receive(handle: handle)
                    }
                } catch let response as HTTPResponse {
                    self.send(response)
                } catch {
                    self.send(.invalidRequest)
                }
            }
        }

        private func send(_ response: HTTPResponse) {
            guard !closed else { return }
            connection.send(content: response.bytes, completion: .contentProcessed { [weak self] _ in
                self?.close()
            })
        }

        func close() {
            guard !closed else { return }
            closed = true
            connection.cancel()
            onClose()
        }
    }
}
