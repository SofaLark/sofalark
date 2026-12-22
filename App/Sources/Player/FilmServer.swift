import Foundation
import Network

struct HttpResponse {
    var status: Int
    var contentType: String
    var body: Data
    static func text(_ status: Int, _ s: String) -> HttpResponse { HttpResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data(s.utf8)) }
}

/// Hands the pieces of the .mkv being watched to Apple's player, and only those (/hls/<random id>/…). It listens on this phone
/// alone; for a TV (AirPlay), which fetches the film itself, a second listener opens on the Wi-Fi.
final class FilmServer {
    static let shared = FilmServer()
    private var own: NWListener?, wifi: NWListener?
    private let queue = DispatchQueue(label: "sofalark.films", attributes: .concurrent)

    /// Calls back on the main queue with the address to use, nil when it can't listen.
    func start(forTV: Bool, ready: @escaping (String?) -> Void) {
        let ip = forTV ? Self.wifiAddress() : nil
        if forTV, ip == nil { start(forTV: false, ready: ready); return }
        let host = ip ?? "127.0.0.1"
        if let l = forTV ? wifi : own, case .ready = l.state, let p = l.port { ready("http://\(host):\(p.rawValue)"); return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if !forTV { params.requiredInterfaceType = .loopback }
        guard let l = try? NWListener(using: params) else { ready(nil); return }
        var answered = false
        l.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready: if !answered { answered = true; ready(l.port.map { "http://\(host):\($0.rawValue)" }) }
                case .failed, .cancelled:
                    if self?.own === l { self?.own = nil }
                    if self?.wifi === l { self?.wifi = nil }
                    if !answered { answered = true; ready(nil) }
                default: break
                }
            }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self = self else { c.cancel(); return }
            c.start(queue: self.queue)
            self.receive(c, Data())
        }
        if forTV { wifi = l } else { own = l }
        l.start(queue: queue)
    }

    /// Nothing is playing: stop listening.
    func stop() { own?.cancel(); wifi?.cancel(); own = nil; wifi = nil }

    static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let i = next {
            defer { next = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), String(cString: i.pointee.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: host) }
        }
        return nil
    }

    private func receive(_ c: NWConnection, _ so: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, end, error in
            var buf = so
            if let d = data { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let first = String(decoding: buf[buf.startIndex..<r.lowerBound], as: UTF8.self).split(separator: " ", maxSplits: 2)
                guard first.count >= 2, first[0] == "GET", first[1].hasPrefix("/hls/") else { Self.send(c, .text(404, "not here")); return }
                MkvHub.shared.handle(String(first[1].prefix { $0 != "?" })) { Self.send(c, $0) }
            } else if error != nil || end || buf.count > 32 * 1024 { c.cancel() } else { self?.receive(c, buf) }
        }
    }

    private static func send(_ c: NWConnection, _ r: HttpResponse) {
        var out = Data("HTTP/1.1 \(r.status) \(r.status == 200 ? "OK" : "Error")\r\nContent-Type: \(r.contentType)\r\nContent-Length: \(r.body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(r.body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
