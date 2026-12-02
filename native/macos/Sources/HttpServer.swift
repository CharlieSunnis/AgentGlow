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
            // Strictly bind to 127.0.0.1 loopback only: avoids macOS firewall prompt & LAN exposure
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

            let listener = try NWListener(using: params)
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("[AgentGlow] HTTP server failed to start on 127.0.0.1:\(port): \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)

        // Safety deadline so half-open connections never leak sockets
        queue.asyncAfter(deadline: .now() + 5.0) {
            if connection.state != .cancelled {
                connection.cancel()
            }
        }

        receiveLoop(connection: connection, buffer: Data())
    }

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

            if let parsed = self.parseCompleteHttpRequest(accumulated) {
                let response = self.route(headerString: parsed.headers, bodyData: parsed.body)
                connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }

            self.receiveLoop(connection: connection, buffer: accumulated)
        }
    }

    /// Byte-accurate HTTP header + Content-Length body parser (safe for multi-byte UTF-8 payloads)
    private func parseCompleteHttpRequest(_ data: Data) -> (headers: String, body: Data)? {
        let crlfSep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfSep = Data([0x0A, 0x0A])

        let sepRange: Range<Data.Index>
        if let r = data.range(of: crlfSep) {
            sepRange = r
        } else if let r = data.range(of: lfSep) {
            sepRange = r
        } else {
            return nil
        }

        let headerData = data.subdata(in: 0..<sepRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }

        var contentLength = 0
        for rawLine in headerStr.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.lowercased().hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                contentLength = max(0, Int(val) ?? 0)
                break
            }
        }

        let availableBody = data.count - sepRange.upperBound
        guard availableBody >= contentLength else { return nil }

        let bodyEnd = sepRange.upperBound + contentLength
        let bodyData = contentLength > 0 ? data.subdata(in: sepRange.upperBound..<bodyEnd) : Data()
        return (headerStr, bodyData)
    }

    private func route(headerString: String, bodyData: Data) -> String {
        guard let firstLine = headerString.split(whereSeparator: \.isNewline).first else {
            return httpJson(400, #"{"ok":false,"error":"Bad request"}"#)
        }
        let tokens = firstLine.split(separator: " ")
        guard tokens.count >= 2 else {
            return httpJson(400, #"{"ok":false,"error":"Malformed request"}"#)
        }
        let method = String(tokens[0]).uppercased()
        let fullPath = String(tokens[1])
        let comps = URLComponents(string: "http://127.0.0.1:\(port)\(fullPath)")
        let path = comps?.path ?? fullPath

        if method == "GET" && path == "/status" {
            let st = engine.currentStateRawThreadSafe()
            return httpJson(200, "{\"ok\":true,\"effectiveState\":\"\(st)\"}")
        }

        if path == "/reset" {
            engine.clearAll()
            return httpJson(200, #"{"ok":true,"effectiveState":"idle"}"#)
        }

        if (method == "GET" || method == "POST") && path.hasPrefix("/state/") {
            let rawState = String(path.dropFirst("/state/".count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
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
            if !bodyData.isEmpty,
               let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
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
