import Foundation
import Network

final class LocalHookServer {
    let port: UInt16
    private let engine: AgentStateEngine
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.agentglow.http", qos: .userInitiated)

    init(engine: AgentStateEngine, port: UInt16 = 4789) {
        self.engine = engine
        self.port = port
    }

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort = NWEndpoint.Port(rawValue: port)!
            let listener = try NWListener(using: params, on: nwPort)
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("[AgentGlow] HTTP server failed to start: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveLoop(connection: connection, buffer: Data())
    }

    /// Accumulates TCP chunks until full HTTP headers + Content-Length body arrive
    private func receiveLoop(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data = data {
                accumulated.append(data)
            }

            if accumulated.count > 131_072 {
                connection.cancel()
                return
            }

            if self.isHttpRequestComplete(accumulated) || isComplete || error != nil {
                if let raw = String(data: accumulated, encoding: .utf8), !raw.isEmpty {
                    let response = self.route(rawRequest: raw)
                    connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                } else {
                    connection.cancel()
                }
                return
            }

            self.receiveLoop(connection: connection, buffer: accumulated)
        }
    }

    private func isHttpRequestComplete(_ data: Data) -> Bool {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let sepRange = data.range(of: separator) else { return false }

        let headerData = data.subdata(in: 0..<sepRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return true }

        var contentLength = 0
        for line in headerStr.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                contentLength = Int(val) ?? 0
                break
            }
        }

        let bodyReceived = data.count - sepRange.upperBound
        return bodyReceived >= contentLength
    }

    private func route(rawRequest: String) -> String {
        let parts = rawRequest.components(separatedBy: "\r\n\r\n")
        let headerLines = parts.first?.components(separatedBy: "\r\n") ?? []
        let body = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n") : ""

        guard let requestLine = headerLines.first else {
            return httpJson(400, #"{"ok":false,"error":"Bad request"}"#)
        }
        let tokens = requestLine.split(separator: " ")
        guard tokens.count >= 2 else {
            return httpJson(400, #"{"ok":false,"error":"Malformed request"}"#)
        }
        let method = String(tokens[0])
        let fullPath = String(tokens[1])
        let comps = URLComponents(string: "http://127.0.0.1:\(port)\(fullPath)")
        let path = comps?.path ?? fullPath

        if method == "GET" && path == "/status" {
            let st = engine.effectiveState.rawValue
            return httpJson(200, "{\"ok\":true,\"effectiveState\":\"\(st)\"}")
        }

        if path == "/reset" {
            engine.clearAll()
            return httpJson(200, #"{"ok":true,"effectiveState":"idle"}"#)
        }

        if method == "GET" && path.hasPrefix("/state/") {
            let rawState = String(path.dropFirst("/state/".count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            guard let st = AgentLightState(rawValue: rawState) else {
                return httpJson(400, #"{"ok":false,"error":"Invalid state"}"#)
            }
            let query = comps?.queryItems ?? []
            let agent = query.first(where: { $0.name == "agent" })?.value ?? "http"
            let session = query.first(where: { $0.name == "session" })?.value ?? "default"
            let detail = query.first(where: { $0.name == "detail" })?.value ?? ""
            engine.report(agent: agent, state: st, sessionId: session, detail: detail)
            return httpJson(200, "{\"ok\":true,\"state\":\"\(st.rawValue)\"}")
        }

        if method == "POST" && path == "/hook" {
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawState = obj["state"] as? String,
               let st = AgentLightState(rawValue: rawState.lowercased()) {
                let agent = (obj["agent"] as? String) ?? "agent"
                let session = (obj["session"] as? String) ?? "default"
                let detail = (obj["detail"] as? String) ?? ""
                engine.report(agent: agent, state: st, sessionId: session, detail: detail)
                return httpJson(200, "{\"ok\":true,\"state\":\"\(st.rawValue)\"}")
            }
            return httpJson(400, #"{"ok":false,"error":"Invalid JSON or state"}"#)
        }

        return httpJson(404, #"{"ok":false,"error":"Not found"}"#)
    }

    private func httpJson(_ code: Int, _ json: String) -> String {
        let status = code == 200 ? "OK" : (code == 400 ? "Bad Request" : "Not Found")
        let byteLen = json.utf8.count
        return "HTTP/1.1 \(code) \(status)\r\nContent-Type: application/json; charset=utf-8\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: \(byteLen)\r\nConnection: close\r\n\r\n\(json)"
    }
}
