import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A mixer that answered the search.
struct FoundMixer: Hashable {
    let model: MixerModel
    let name: String
    let address: String
    var title: String { "\(name)  (\(address))" }
}

/// Looks for mixers the way Allen & Heath's own apps do: it asks everyone on
/// the network ("SQ Find" or "CQ Find", UDP 51320) and each mixer of that kind
/// answers with its name. Asking changes nothing on a mixer, and doesn't use up
/// one of its app connections. Everything here runs on the main thread.
final class MixerFinder {
    static let port: UInt16 = 51320
    /// Packets get lost on Wi-Fi, so it asks three times.
    static let asks: [TimeInterval] = [0, 0.7, 1.4], patience: TimeInterval = 2.5

    private(set) var found: [FoundMixer] = []
    private(set) var searching = false
    private(set) var problem: AppError?
    var onChange: () -> Void = {}

    private let port: UInt16, targets: () -> [UInt32]
    private var sockets: [(model: MixerModel, fd: Int32, source: DispatchSourceRead)] = []
    private var heard: Set<FoundMixer> = []
    private var sent = false, sendError: Int32 = 0

    /// The tests ask a pretend mixer instead.
    init(port: UInt16 = MixerFinder.port, targets: @escaping () -> [UInt32] = MixerFinder.broadcasts) {
        self.port = port; self.targets = targets
    }
    deinit { for s in sockets { s.source.cancel() } }

    func search() {
        guard !searching else { return }
        searching = true; problem = nil; heard = []; sent = false; sendError = 0
        for m in MixerModel.allCases { listen(m) }
        for t in Self.asks { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.ask() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in self?.finish() }
        onChange()
    }

    /// One socket for each kind, so an answer says which kind of mixer it is.
    private func listen(_ m: MixerModel) {
        let fd = Net.socket(stream: false)
        guard fd >= 0 else { sendError = errno; return }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        Net.dontBlock(fd)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.read(fd, m) }
        source.setCancelHandler { close(fd) }
        source.resume()
        sockets.append((m, fd, source))
    }

    private func ask() {
        guard searching else { return }
        for to in targets() {
            var a = Net.address(to, port)
            for s in sockets {
                let question = Array("\(s.model.name) Find".utf8)
                let n = withUnsafePointer(to: &a) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s.fd, question, question.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                if n == question.count { sent = true } else { sendError = errno }
            }
        }
    }

    private func read(_ fd: Int32, _ m: MixerModel) {
        var b = [UInt8](repeating: 0, count: 512)
        for _ in 0..<50 {                               // no flood can hold up the faders
            var from = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &b, b.count, 0, $0, &size) }
            }
            guard n > 0 else { return }
            guard from.sin_port == port.bigEndian, let name = Self.name(b.prefix(n)) else { continue }
            let new = FoundMixer(model: m, name: name, address: Self.text(UInt32(bigEndian: from.sin_addr.s_addr)))
            guard heard.insert(new).inserted else { continue }
            found = Self.sorted(found.filter { $0.model != m || $0.address != new.address } + [new])
            onChange()
        }
    }

    private func finish() {
        for s in sockets { s.source.cancel() }
        sockets = []
        searching = false
        found = Self.sorted(Array(heard))               // drops any that have gone
        if !sent {
            problem = AppError(.searchFailed, sendError == 0 ? "This \(Platform.computer) isn't on a network that can be searched" : String(cString: strerror(sendError)))
        }
        onChange()
    }

    static func sorted(_ m: [FoundMixer]) -> [FoundMixer] {
        m.sorted { ($0.name.lowercased(), $0.address) < ($1.name.lowercased(), $1.address) }
    }

    /// The answer is the mixer's name, ending in a zero.
    static func name<B: Sequence>(_ b: B) -> String? where B.Element == UInt8 {
        let s = String(decoding: b.prefix { $0 != 0 }, as: UTF8.self)
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        return String(s.prefix(40)).nonEmpty
    }

    static func text(_ a: UInt32) -> String { [24, 16, 8, 0].map { String(a >> UInt32($0) & 0xFF) }.joined(separator: ".") }

    /// The "everyone" address of each network this Mac is on.
    static func broadcasts() -> [UInt32] { Set(networks().compactMap { broadcast($0.address, mask: $0.mask) }).sorted() }

    /// Why a mixer at this address can't be reached from here, if it's on none of
    /// this computer's networks. A router might still reach it, so this is only
    /// said once connecting has failed.
    static func offNetwork(_ host: String, on nets: [(address: UInt32, mask: UInt32)] = networks()) -> String? {
        guard let a = Net.number(host), a >> 24 != 127, !nets.contains(where: { a & $0.mask == $0.address & $0.mask }) else { return nil }
        var ranges: [String] = []                       // by cable and Wi-Fi, it's often the same one
        for n in nets { let r = "\(text(n.address & n.mask)) to \(text(n.address | ~n.mask))"; if !ranges.contains(r) { ranges.append(r) } }
        return ranges.isEmpty ? "this \(Platform.computer) isn't on a network" : "this \(Platform.computer) is on \(ranges.joined(separator: " and "))"
    }

    /// The address and mask of each network this computer is on, by cable or Wi-Fi.
    static func networks() -> [(address: UInt32, mask: UInt32)] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var all: [(address: UInt32, mask: UInt32)] = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap({ $0?.pointee }) {
            let flags = Int(i.ifa_flags)
            guard flags & Int(IFF_UP) != 0, flags & Int(IFF_BROADCAST) != 0, flags & Int(IFF_LOOPBACK) == 0,
                  let a = i.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET), let m = i.ifa_netmask else { continue }
            func number(_ p: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            }
            let net = (address: number(a), mask: number(m))
            if broadcast(net.address, mask: net.mask) != nil, !all.contains(where: { $0 == net }) { all.append(net) }
        }
        return all
    }
    static func broadcast(_ a: UInt32, mask: UInt32) -> UInt32? { mask == 0 || mask >= 0xFFFF_FFFE ? nil : a | ~mask }
}
