import Foundation
import Network

final class RemoteControl {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "lazykey.remote")
    private var token = ""
    var onRequest: ((String, String) -> [String: String])?
    var onState: ((String) -> Void)?
    static func privateIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        let p = parts.compactMap { UInt8($0) }
        guard parts.count == 4, p.count == 4, p.map({ String($0) }).joined(separator: ".") == ip else { return false }
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }
    func start(address: String, token: String) throws {
        guard Self.privateIPv4(address), token.count >= 24 else {
            throw NSError(domain: "LazyKey", code: 4, userInfo: [NSLocalizedDescriptionKey: "请输入 Mac 的私有局域网 IPv4 地址"])
        }
        stop()
        self.token = token
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: 8769)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            DispatchQueue.main.async {
                guard let self = self, self.listener === listener else { return }
                switch state {
                case .ready: self.onState?("已开启：http://\(address):8769")
                case .failed(let error): self.onState?("启动失败：\(error.localizedDescription)"); self.stop()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else { conn.cancel(); return }
            conn.start(queue: self.queue)
            self.read(conn, data: Data())
            self.queue.asyncAfter(deadline: .now() + 8) { conn.cancel() }
        }
        listener.start(queue: queue)
    }
    func stop() { listener?.cancel(); listener = nil; token = "" }
    private func read(_ conn: NWConnection, data: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] chunk, _, complete, error in
            guard let self = self else { conn.cancel(); return }
            var next = data
            next.append(chunk ?? Data())
            guard next.count <= 65_536 else { self.respond(conn, 413, "too large"); return }
            guard let split = next.range(of: Data([13,10,13,10])),
                  let header = String(data: next[..<split.lowerBound], encoding: .utf8) else {
                if complete || error != nil { conn.cancel() } else { self.read(conn, data: next) }; return
            }
            let lines = header.components(separatedBy: "\r\n")
            let request = lines.first?.split(separator: " ") ?? []
            guard request.count == 3, request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else { self.respond(conn, 400, "bad request"); return }
            var headers: [String: String] = [:]
            for h in lines.dropFirst() {
                guard let i = h.firstIndex(of: ":") else { continue }
                let key = String(h[..<i]).lowercased()
                guard headers[key] == nil else { self.respond(conn, 400, "duplicate header"); return }
                headers[key] = h[h.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
            guard headers["transfer-encoding"] == nil else { self.respond(conn, 400, "unsupported"); return }
            let length = Int(headers["content-length"] ?? "0") ?? -1
            guard length >= 0 && length <= 16_384 else { self.respond(conn, 400, "bad length"); return }
            if next.count - split.upperBound < length {
                if complete || error != nil { conn.cancel() } else { self.read(conn, data: next) }; return
            }
            if request[0] == "GET" && request[1] == "/" { self.respond(conn, 200, Self.page, type: "text/html; charset=utf-8"); return }
            guard request[0] == "POST", request[1] == "/action", headers["content-type"] == "application/json" else {
                self.respond(conn, 404, "not found"); return
            }
            let body = next[split.upperBound..<(split.upperBound + length)]
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(body))) as? [String: String],
                  let action = obj["action"] else { self.respond(conn, 400, "invalid json"); return }
            DispatchQueue.main.async {
                guard self.listener != nil, !self.token.isEmpty, headers["authorization"] == "Bearer " + self.token else {
                    self.respond(conn, 401, "invalid pairing code"); return
                }
                let result = self.onRequest?(action, obj["text"] ?? "") ?? ["status": "不可用"]
                let bytes = (try? JSONSerialization.data(withJSONObject: result)) ?? Data()
                self.respond(conn, 200, String(decoding: bytes, as: UTF8.self), type: "application/json; charset=utf-8")
            }
        }
    }
    private func respond(_ conn: NWConnection, _ status: Int, _ body: String, type: String = "text/plain; charset=utf-8") {
        let bytes = Data(body.utf8)
        var payload = Data("HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'\r\nConnection: close\r\n\r\n".utf8)
        payload.append(bytes)
        conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
    }
    static let page = """
    <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>LazyKey Remote</title>
    <style>body{color:#e6edf8;background:#0b101d;font:16px -apple-system,BlinkMacSystemFont,sans-serif;margin:0;max-width:480px;padding:28px;margin:auto}h1{font-size:30px}small{color:#9cacc3}label{display:block;margin:18px 0 8px}input,textarea,button{box-sizing:border-box;border-radius:14px;padding:14px;color:#e6edf8;background:#192338;border:1px solid #354666;width:100%;font:inherit}textarea{min-height:110px}button{cursor:pointer;margin:8px 0;background:#255ac0;border:0;font-weight:600}.row{display:grid;grid-template-columns:1fr 1fr;gap:10px}.secondary{background:#25324a}pre{white-space:pre-wrap;overflow-wrap:anywhere;color:#c1d5f4}</style>
    <h1>LazyKey <small>REMOTE</small></h1><p>用手机控制 Mac，无需外设。</p>
    <label for="key">配对码</label><input id="key" type="password" autocomplete="off" placeholder="从 Mac 设置复制">
    <label for="prompt">指令（可用手机键盘听写）</label><textarea id="prompt" placeholder="检查项目当前状态"></textarea>
    <button data-act="send">发送规划指令</button><div class="row"><button data-act="voice" class="secondary">Mac 语音开 / 关</button><button data-act="stop" class="secondary">停止任务</button><button data-act="new" class="secondary">新建会话</button><button data-act="status" class="secondary">刷新状态</button></div><pre id="result" aria-live="polite">等待配对</pre>
    <script>const key=document.querySelector('#key'),promptBox=document.querySelector('#prompt'),result=document.querySelector('#result');document.querySelectorAll('[data-act]').forEach(b=>b.onclick=async()=>{try{const r=await fetch('/action',{method:'POST',headers:{'Content-Type':'application/json','Authorization':'Bearer '+key.value.trim()},body:JSON.stringify({action:b.dataset.act,text:promptBox.value})});if(!r.ok)throw Error('配对失败或连接异常 '+r.status);const d=await r.json();result.textContent=d.status+(d.result?'\\n\\n'+d.result:'');}catch(e){result.textContent=String(e.message)}});</script></html>
    """
}
