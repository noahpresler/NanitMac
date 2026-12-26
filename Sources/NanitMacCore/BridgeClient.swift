import Foundation

public struct BridgeEndpointConfig: Equatable, Sendable {
    public let host: String
    public let port: Int

    public init(host: String = "127.0.0.1", port: Int = 18492) {
        self.host = host
        self.port = port
    }

    public var baseHTTPURL: URL {
        URL(string: "http://\(host):\(port)")!
    }

    public var statusURL: URL {
        baseHTTPURL.appendingPathComponent("local/status")
    }

    public var eventsWebSocketURL: URL {
        URL(string: "ws://\(host):\(port)/local/events")!
    }

    public var refreshURL: URL {
        baseHTTPURL.appendingPathComponent("local/refresh")
    }

    public var webrtcOfferURL: URL {
        baseHTTPURL.appendingPathComponent("local/webrtc/offer")
    }

    public func webrtcSessionURL(sessionID: String) -> URL {
        baseHTTPURL.appendingPathComponent("local/webrtc/\(sessionID)")
    }

    public func snapshotURL(babyUID: String) -> URL {
        baseHTTPURL.appendingPathComponent("local/snapshot/\(babyUID)")
    }
}

/// Async loopback client for nanit-bridge's local HTTP + WebSocket API.
public final class BridgeClient: @unchecked Sendable {
    public let config: BridgeEndpointConfig
    private let session: URLSession
    private var listenTask: Task<Void, Never>?
    private var wsTask: URLSessionWebSocketTask?

    public init(config: BridgeEndpointConfig = BridgeEndpointConfig()) {
        self.config = config
        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.timeoutIntervalForRequest = 10
        urlConfig.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: urlConfig)
    }

    public func fetchStatus() async throws -> BridgeStatusResponse {
        var req = URLRequest(url: config.statusURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try BridgeJSONDecoder.make().decode(BridgeStatusResponse.self, from: data)
    }

    public func triggerRefresh() async {
        var req = URLRequest(url: config.refreshURL)
        req.httpMethod = "POST"
        _ = try? await session.data(for: req)
    }

    public func startListening(
        onEvent: @escaping @Sendable (BridgeEvent) -> Void,
        onOffline: @escaping @Sendable (Int) -> Void
    ) {
        stopListening()
        listenTask = Task { [weak self] in
            guard let self else { return }
            var backoff = 2
            while !Task.isCancelled {
                do {
                    let initial = try await self.fetchStatus()
                    backoff = 2
                    onEvent(.status(initial))
                    try await self.runWebSocketLoop(onEvent: onEvent)
                } catch is CancellationError {
                    break
                } catch {
                    onOffline(backoff)
                    try? await Task.sleep(for: .seconds(backoff))
                    backoff = min(backoff * 2, 15)
                }
            }
        }
    }

    public func stopListening() {
        listenTask?.cancel()
        listenTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
    }

    private func runWebSocketLoop(onEvent: @escaping @Sendable (BridgeEvent) -> Void) async throws {
        let task = session.webSocketTask(with: config.eventsWebSocketURL)
        wsTask = task
        task.resume()
        defer {
            task.cancel(with: .goingAway, reason: nil)
            if wsTask === task { wsTask = nil }
        }
        while !Task.isCancelled {
            let msg = try await task.receive()
            let data: Data?
            switch msg {
            case .string(let text):
                data = text.data(using: .utf8)
            case .data(let raw):
                data = raw
            @unknown default:
                data = nil
            }
            if let data, let event = BridgeJSONDecoder.decodeEvent(from: data) {
                onEvent(event)
            }
        }
    }
}
