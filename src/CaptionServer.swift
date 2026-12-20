import Foundation
import Network

/// 只在本机（127.0.0.1）提供字幕页的极简网页服务，给 OBS 的“浏览器”来源用
final class CaptionServer {
    let port: UInt16
    var handler: ((String, [String: String]) -> (status: Int, type: String, body: Data))?
    private(set) var state = "未启动"
    private var listener: NWListener?

    init(port: UInt16) {
        self.port = port
    }

    var url: String { return "http://127.0.0.1:\(port)/caption" }

    func start() {
        guard listener == nil else { return }
        guard let p = NWEndpoint.Port(rawValue: port) else {
            state = "⚠️ 端口不对：\(port)"
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredInterfaceType = .loopback
        do {
            let l = try NWListener(using: params, on: p)
            l.stateUpdateHandler = { [weak self] st in
                guard let self = self else { return }
                switch st {
                case .ready:
                    self.state = "✅ \(self.url)"
                    writeLog("OBS 字幕页：\(self.url)")
                case .failed(let e):
                    self.state = "⚠️ 无法启动：\(e.localizedDescription)（端口 \(self.port) 可能被占用）"
                    writeLog("⚠️ OBS 字幕页无法启动：\(e.localizedDescription)")
                    self.listener?.cancel()
                    self.listener = nil
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: .main)
            listener = l
            state = "启动中…"
        } catch {
            state = "⚠️ 无法启动：\(error.localizedDescription)"
            writeLog("⚠️ OBS 字幕页无法启动：\(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                c.cancel()
                return
            }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(c, head: String(decoding: buf[buf.startIndex..<r.lowerBound], as: UTF8.self))
            } else if error != nil || isComplete || buf.count > 65536 {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, head: String) {
        let first = head.components(separatedBy: "\r\n").first ?? ""
        let parts = first.split(separator: " ")
        var path = "/"
        var query: [String: String] = [:]
        if parts.count >= 2, let comps = URLComponents(string: String(parts[1])) {
            path = comps.path
            for item in comps.queryItems ?? [] { query[item.name] = item.value ?? "" }
        }
        let r = handler?(path, query) ?? (status: 404, type: "text/plain; charset=utf-8", body: Data("not found".utf8))
        var header = "HTTP/1.1 \(r.status) " + (r.status == 200 ? "OK" : "Not Found") + "\r\n"
        header += "Content-Type: \(r.type)\r\nContent-Length: \(r.body.count)\r\nCache-Control: no-store\r\n"
        header += "Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(r.body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
