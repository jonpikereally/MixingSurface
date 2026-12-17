import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The few socket calls whose spelling differs between macOS and Linux.
enum Net {
    /// An IPv4 address as a number, or nil if it isn't four numbers with dots.
    static func number(_ s: String) -> UInt32? {
        var a = in_addr()
        return inet_pton(AF_INET, s, &a) == 1 ? UInt32(bigEndian: a.s_addr) : nil
    }

    static func address(_ a: UInt32, _ port: UInt16) -> sockaddr_in {
        var s = sockaddr_in()
        #if canImport(Darwin)
        s.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        s.sin_family = sa_family_t(AF_INET)
        s.sin_port = port.bigEndian
        s.sin_addr.s_addr = a.bigEndian
        return s
    }

    static func socket(stream: Bool) -> Int32 {
        #if canImport(Glibc)
        let kind = Int32((stream ? SOCK_STREAM : SOCK_DGRAM).rawValue)
        return Glibc.socket(AF_INET, kind, 0)
        #elseif canImport(Musl)
        return Musl.socket(AF_INET, stream ? SOCK_STREAM : SOCK_DGRAM, 0)
        #else
        return Darwin.socket(AF_INET, stream ? SOCK_STREAM : SOCK_DGRAM, 0)
        #endif
    }

    /// An address in the shape `bind` and `connect` want it.
    static func with(_ a: sockaddr_in, _ f: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    static func close(_ fd: Int32) {
        #if canImport(Glibc)
        _ = Glibc.close(fd)
        #elseif canImport(Musl)
        _ = Musl.close(fd)
        #else
        _ = Darwin.close(fd)
        #endif
    }

    static func dontBlock(_ fd: Int32) { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }

    static func set(_ fd: Int32, _ level: Int32, _ option: Int32, _ value: Int32) {
        var v = value
        _ = setsockopt(fd, level, option, &v, socklen_t(MemoryLayout<Int32>.size))
    }

    /// One UDP packet, without waiting.
    static func send(_ bytes: [UInt8], from fd: Int32, to: sockaddr_in) {
        var to = to
        _ = withUnsafePointer(to: &to) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, bytes, bytes.count, Int32(MSG_DONTWAIT), $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// As much as fits, without waiting or a SIGPIPE. Less than 0 is an error, in errno.
    static func write(_ bytes: ArraySlice<UInt8>, to fd: Int32) -> Int {
        bytes.withUnsafeBytes {
            #if canImport(Glibc)
            return Glibc.send(fd, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL))
            #elseif canImport(Musl)
            return Musl.send(fd, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL))
            #else
            return Darwin.send(fd, $0.baseAddress, $0.count, 0)         // the socket has SO_NOSIGPIPE
            #endif
        }
    }

    static func why(_ code: Int32) -> String { String(cString: strerror(code)) }
}
