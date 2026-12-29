import Foundation
import Network

/// Hands a film on to a TV as it comes in, without keeping it: for the many TVs that refuse a media service's own address. The TV may ask for any
/// part of the film. Each of its questions gets one of these.
final class FilmPass: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// The film the TV may fetch from here.
    struct Film {
        let id: String
        let url: URL
        let agent: String
        init(url: URL, agent: String) { id = UUID().uuidString.replacingOccurrences(of: "-", with: ""); self.url = url; self.agent = agent }
    }

    private let c: NWConnection, film: Film, onlyHead: Bool
    private let line = OperationQueue()
    private var session: URLSession?, task: URLSessionDataTask?
    private var waiting = 0, resting = false

    private init(_ c: NWConnection, _ film: Film, onlyHead: Bool) {
        self.c = c; self.film = film; self.onlyHead = onlyHead
        super.init()
        line.maxConcurrentOperationCount = 1
    }

    static func serve(_ c: NWConnection, _ film: Film, range: String?, onlyHead: Bool) {
        let p = FilmPass(c, film, onlyHead: onlyHead)
        var r = URLRequest(url: film.url)
        r.setValue(film.agent, forHTTPHeaderField: "User-Agent"); r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let x = range { r.setValue(x, forHTTPHeaderField: "Range") }
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest = 60
        conf.urlCache = nil
        let s = URLSession(configuration: conf, delegate: p, delegateQueue: p.line) // keeps p until the film or the TV ends it
        let t = s.dataTask(with: r)
        p.session = s; p.task = t
        c.stateUpdateHandler = { [weak t] state in
            switch state { case .failed, .cancelled: t?.cancel(); default: break }
        }
        t.resume()
    }

    static func type(_ u: URL) -> String { ["mkv": "video/x-matroska", "mp4": "video/mp4", "m4v": "video/mp4", "avi": "video/x-msvideo"][u.pathExtension.lowercased()] ?? "video/mpeg" }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let a = response as? HTTPURLResponse, code = a?.statusCode ?? 502
        guard code == 200 || code == 206 else {
            c.send(content: Data("HTTP/1.1 \(code) Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { [c] _ in c.cancel() })
            completionHandler(.cancel); return
        }
        var head = "HTTP/1.1 \(code) \(code == 206 ? "Partial Content" : "OK")\r\nContent-Type: \(Self.type(film.url))\r\n"
        if response.expectedContentLength >= 0 { head += "Content-Length: \(response.expectedContentLength)\r\n" }
        if let r = a?.value(forHTTPHeaderField: "Content-Range") { head += "Content-Range: \(r)\r\n" }
        head += "Accept-Ranges: \(a?.value(forHTTPHeaderField: "Accept-Ranges") ?? (code == 206 ? "bytes" : "none"))\r\ntransferMode.dlna.org: Streaming\r\nConnection: close\r\n\r\n"
        let only = onlyHead
        c.send(content: Data(head.utf8), completion: .contentProcessed { [c] e in if only || e != nil { c.cancel() } })
        completionHandler(only ? .cancel : .allow)
    }

    /// No faster than the TV takes it: four megabytes at most are on their way.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        waiting += data.count
        if waiting > 4_000_000, !resting { resting = true; dataTask.suspend() }
        c.send(content: data, completion: .contentProcessed { [weak self] e in
            guard let self = self else { return }
            if e != nil { self.task?.cancel(); self.c.cancel(); return }
            self.line.addOperation {
                self.waiting -= data.count
                if self.resting, self.waiting < 1_000_000 { self.resting = false; self.task?.resume() }
            }
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = self.c
        if (error as? URLError)?.code == .cancelled { } // it was said already, or the TV has gone
        else if task.response == nil { c.send(content: Data("HTTP/1.1 502 Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in c.cancel() }) }
        else { c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() }) }
        session.finishTasksAndInvalidate()
    }
}
