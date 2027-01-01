import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A web server that's just big enough for the settings page and Personal Mix:
/// short GET and POST requests, one for each connection. It has its own queue,
/// so nothing that arrives over the network can hold up the faders, and it
/// limits how many connections there are, how much they send and how long they take.
final class WebServer {
    struct Request {
        var method = "", path = "", query = "", headers: [String: String] = [:], body: [UInt8] = []
    }
    struct Response {
        var status = 200, type = "text/plain; charset=utf-8", body: [UInt8] = [], disposition: String? = nil
        var extraHeaders: [(String, String)] = []
        init(_ status: Int, _ words: String) { self.status = status; body = Array(words.utf8) }
        init(file: String, _ type: String) { self.type = type; body = Array(file.utf8) }
        init(bytes: [UInt8], type: String, status: Int = 200, extraHeaders: [(String, String)] = []) {
            self.status = status; self.type = type; self.body = bytes; self.extraHeaders = extraHeaders
        }
        init(json: Data, status: Int = 200, attachment: String? = nil, extraHeaders: [(String, String)] = []) {
            self.status = status
            type = "application/json"
            body = [UInt8](json)
            disposition = attachment.map(Self.attachmentHeader)
            self.extraHeaders = extraHeaders
        }

        /// Serves binary media with HTTP Range/206 support (needed by iOS/Android
        /// video wake-lock loops over plain HTTP).
        static func rangeResponse(bytes: [UInt8], type: String, rangeHeader: String?) -> Response {
            let total = bytes.count
            guard total > 0 else { return Response(bytes: [], type: type, extraHeaders: [("Accept-Ranges", "bytes")]) }
            guard let raw = rangeHeader?.trimmingCharacters(in: .whitespaces),
                  raw.lowercased().hasPrefix("bytes=") else {
                return Response(bytes: bytes, type: type, extraHeaders: [("Accept-Ranges", "bytes")])
            }
            let spec = String(raw.dropFirst(6)).split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
            let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else {
                return Response(bytes: [], type: "text/plain; charset=utf-8", status: 416,
                                extraHeaders: [("Content-Range", "bytes */\(total)"), ("Accept-Ranges", "bytes")])
            }
            let start: Int
            let end: Int
            if parts[0].isEmpty {
                guard let suffix = Int(parts[1]), suffix > 0 else {
                    return Response(bytes: [], type: "text/plain; charset=utf-8", status: 416,
                                    extraHeaders: [("Content-Range", "bytes */\(total)"), ("Accept-Ranges", "bytes")])
                }
                start = max(0, total - suffix)
                end = total - 1
            } else {
                guard let s = Int(parts[0]), s >= 0, s < total else {
                    return Response(bytes: [], type: "text/plain; charset=utf-8", status: 416,
                                    extraHeaders: [("Content-Range", "bytes */\(total)"), ("Accept-Ranges", "bytes")])
                }
                start = s
                if parts[1].isEmpty {
                    end = total - 1
                } else {
                    guard let e = Int(parts[1]), e >= s else {
                        return Response(bytes: [], type: "text/plain; charset=utf-8", status: 416,
                                        extraHeaders: [("Content-Range", "bytes */\(total)"), ("Accept-Ranges", "bytes")])
                    }
                    end = min(e, total - 1)
                }
            }
            let slice = Array(bytes[start...end])
            return Response(bytes: slice, type: type, status: 206,
                            extraHeaders: [("Content-Range", "bytes \(start)-\(end)/\(total)"), ("Accept-Ranges", "bytes")])
        }

        /// RFC 5987 Content-Disposition header so mobile browsers download UTF-8 names safely.
        static func attachmentHeader(_ filename: String) -> String {
            let cleaned = String(filename.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            let safe = cleaned.isEmpty ? "configuration.json" : cleaned
            let ascii = String(safe.unicodeScalars.map { s in
                (s.value >= 0x20 && s.value <= 0x7E && s != "\"" && s != "\\") ? Character(s) : "_"
            })
            let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$&+-.^_`|~".utf8)
            let hex = Array("0123456789ABCDEF".utf8)
            var encoded = ""
            for byte in safe.utf8 {
                if allowed.contains(byte) {
                    encoded.append(Character(UnicodeScalar(byte)))
                } else {
                    encoded.append("%")
                    encoded.append(Character(UnicodeScalar(hex[Int(byte >> 4)])))
                    encoded.append(Character(UnicodeScalar(hex[Int(byte & 0x0F)])))
                }
            }
            return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
        }
    }

    static let mostClients = 48, mostHead = 8192, mostBody = 65536
    static var patience: TimeInterval = 10

    /// Called on the server's own queue. Answer once, from any thread.
    var answer: (Request, @escaping (Response) -> Void) -> Void = { $1(Response(404, "Not found")) }

    private let queue = DispatchQueue(label: "web", qos: .utility)
    private var listening: DispatchSourceRead?
    private var clients: [ObjectIdentifier: Client] = [:]
    deinit { listening?.cancel() }

    /// `address` 0 is every network this computer is on. Throws why it can't.
    func start(address: UInt32 = 0, port: UInt16) throws {
        stop()
        let fd = Net.socket(stream: true)
        guard fd >= 0 else { throw failure(errno) }
        Net.set(fd, SOL_SOCKET, SO_REUSEADDR, 1)            // so a restart doesn't have to wait
        Net.dontBlock(fd)
        var a = Net.address(address, port)
        let bound = withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 16) == 0 else { let e = errno; Net.close(fd); throw failure(e) }
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        s.setEventHandler { [weak self] in self?.welcome(fd) }
        s.setCancelHandler { Net.close(fd) }
        listening = s
        s.resume()
    }
    func stop() {
        listening?.cancel(); listening = nil
        queue.sync { for c in clients.values { c.close() }; clients = [:] }
    }
    /// Work that the faders shouldn't wait for, such as writing out an answer.
    func later(_ work: @escaping () -> Void) { queue.async(execute: work) }
    private func failure(_ code: Int32) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }

    /// Extracts one URL query parameter (percent-decoded) from `Request.query`.
    static func queryParam(_ name: String, in query: String) -> String? {
        guard !query.isEmpty else { return nil }
        for part in query.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, String(kv[0]) == name else { continue }
            return String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        }
        return nil
    }

    private func welcome(_ fd: Int32) {
        for _ in 0..<16 {
            let c = accept(fd, nil, nil)
            guard c >= 0 else { return }
            guard clients.count < Self.mostClients else { Net.close(c); continue }
            let client = Client(c, queue)
            let id = ObjectIdentifier(client)
            client.onRequest = { [weak self] r, reply in self?.answer(r, reply) }
            client.onClose = { [weak self] in self?.clients[id] = nil }
            clients[id] = client
            client.start()
        }
    }

    /// What's been read so far: not enough yet, a whole request, or a refusal.
    enum Reading { case more, request(Request), refused(Response) }

    static func read(_ b: [UInt8]) -> Reading {
        let end: [UInt8] = [13, 10, 13, 10]
        guard let blank = b.count < 4 ? nil : (0...(b.count - 4)).first(where: { b[$0] == 13 && Array(b[$0..<($0 + 4)]) == end }) else {
            return b.count > mostHead ? .refused(Response(431, "Too long")) : .more
        }
        guard blank <= mostHead else { return .refused(Response(431, "Too long")) }
        let lines = String(decoding: b[..<blank], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/") else { return .refused(Response(400, "Bad request")) }
        var r = Request()
        r.method = first[0]
        if let q = first[1].firstIndex(of: "?") {
            r.path = String(first[1][..<q])
            r.query = String(first[1][first[1].index(after: q)...])
        } else {
            r.path = first[1]
        }
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { return .refused(Response(400, "Bad request")) }
            let name = l[..<colon].lowercased()
            guard r.headers[name] == nil || !["host", "content-length", "origin", "content-type"].contains(name) else { return .refused(Response(400, "Bad request")) }
            r.headers[name] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard r.headers["transfer-encoding"] == nil else { return .refused(Response(411, "Say how long it is")) }
        var length = 0
        if let said = r.headers["content-length"] {
            guard !said.isEmpty, said.allSatisfy({ ("0"..."9").contains($0) }), let n = Int(said) else { return .refused(Response(400, "Bad request")) }
            length = n
        }
        guard length <= mostBody else { return .refused(Response(413, "Too much")) }
        let from = blank + 4
        guard b.count - from >= length else { return .more }
        r.body = Array(b[from..<(from + length)])
        return .request(r)
    }

    /// Nothing may come from, or go to, anywhere but this server.
    static let headers = """
        Connection: close\r
        Cache-Control: no-store\r
        Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; media-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r
        X-Content-Type-Options: nosniff\r
        X-Frame-Options: DENY\r
        Referrer-Policy: no-referrer\r
        Permissions-Policy: camera=(), microphone=(), geolocation=()\r\n
        """
    static func bytes(_ r: Response) -> [UInt8] {
        let words = [200: "OK", 206: "Partial Content", 302: "Found", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
                     405: "Method Not Allowed", 411: "Length Required", 413: "Content Too Large", 415: "Unsupported Media Type",
                     416: "Range Not Satisfiable", 429: "Too Many Requests", 431: "Request Header Fields Too Large"]
        var extra = r.disposition.map { "Content-Disposition: \($0)\r\n" } ?? ""
        for (k, v) in r.extraHeaders { extra += "\(k): \(v)\r\n" }
        return Array("HTTP/1.1 \(r.status) \(words[r.status] ?? "Error")\r\nContent-Type: \(r.type)\r\nContent-Length: \(r.body.count)\r\n\(extra)\(headers)\r\n".utf8) + r.body
    }

    /// One connection: reads a request, writes the answer, closes. All on the server's queue.
    private final class Client {
        var onRequest: (Request, @escaping (Response) -> Void) -> Void = { _, _ in }, onClose: () -> Void = {}
        private let fd: Int32, queue: DispatchQueue
        private var reading: DispatchSourceRead?, writing: DispatchSourceWrite?, giveUp: DispatchWorkItem?
        private var input: [UInt8] = [], output: [UInt8] = [], sent = 0
        private var asked = false, over = false

        init(_ fd: Int32, _ queue: DispatchQueue) { self.fd = fd; self.queue = queue }

        func start() {
            Net.dontBlock(fd)
            #if canImport(Darwin)
            Net.set(fd, SOL_SOCKET, SO_NOSIGPIPE, 1)
            #endif
            let mine = fd, s = DispatchSource.makeReadSource(fileDescriptor: mine, queue: queue)
            s.setEventHandler { [weak self] in self?.read() }
            s.setCancelHandler { Net.close(mine) }
            reading = s
            s.resume()
            let w = DispatchWorkItem { [weak self] in self?.close() }
            giveUp = w
            queue.asyncAfter(deadline: .now() + WebServer.patience, execute: w)
        }

        private func read() {
            guard !over else { return }
            var b = [UInt8](repeating: 0, count: 16384)
            let n = recv(fd, &b, b.count, 0)
            if n < 0, errno == EAGAIN || errno == EINTR { return }
            guard n > 0 else { return close() }
            guard !asked else { return }                    // one request each; the rest is ignored
            input += b[..<n]
            switch WebServer.read(input) {
            case .more: break
            case .refused(let r): asked = true; send(r)
            case .request(let r):
                asked = true; input = []
                onRequest(r) { [weak self] answer in
                    guard let self else { return }
                    self.queue.async { self.send(answer) }
                }
            }
        }

        private func send(_ r: Response) {
            guard !over, output.isEmpty else { return }
            output = WebServer.bytes(r)
            flush()
        }

        private func flush() {
            while sent < output.count {
                let n = Net.write(output[sent...], to: fd)
                if n > 0 { sent += n }
                else if errno == EAGAIN { return whenWritable() }
                else if errno != EINTR { return close() }
            }
            close()
        }

        /// Its own copy of the socket, because a source must let go before its socket is closed.
        private func whenWritable() {
            guard writing == nil else { return }
            let copy = dup(fd)
            guard copy >= 0 else { return close() }
            let s = DispatchSource.makeWriteSource(fileDescriptor: copy, queue: queue)
            s.setEventHandler { [weak self] in
                guard let self, !self.over else { return }
                self.writing?.cancel(); self.writing = nil
                self.flush()
            }
            s.setCancelHandler { Net.close(copy) }
            writing = s
            s.resume()
        }

        func close() {
            guard !over else { return }
            over = true
            giveUp?.cancel(); giveUp = nil
            writing?.cancel(); writing = nil
            _ = shutdown(fd, Int32(SHUT_RDWR))
            reading?.cancel(); reading = nil                // closes it
            onClose()
        }
    }
}
