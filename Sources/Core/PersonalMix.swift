import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// MARK: - Pure-Swift SHA-256 (RFC 6234) & constant-time helpers

enum SHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func digest(_ input: [UInt8]) -> [UInt8] {
        var msg = input
        let bitLen = UInt64(msg.count) &* 8
        msg.append(0x80)
        while msg.count % 64 != 56 { msg.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            msg.append(UInt8((bitLen >> UInt64(shift)) & 0xFF))
        }

        var h0: UInt32 = 0x6a09e667, h1: UInt32 = 0xbb67ae85, h2: UInt32 = 0x3c6ef372, h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f, h5: UInt32 = 0x9b05688c, h6: UInt32 = 0x1f83d9ab, h7: UInt32 = 0x5be0cd19

        @inline(__always) func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: msg.count, by: 64) {
            for i in 0..<16 {
                let j = chunkStart + i * 4
                w[i] = (UInt32(msg[j]) << 24) | (UInt32(msg[j + 1]) << 16) | (UInt32(msg[j + 2]) << 8) | UInt32(msg[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ S1 &+ ch &+ k[i] &+ w[i]
                let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = S0 &+ maj
                h = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h0 = h0 &+ a; h1 = h1 &+ b; h2 = h2 &+ c; h3 = h3 &+ d
            h4 = h4 &+ e; h5 = h5 &+ f; h6 = h6 &+ g; h7 = h7 &+ h
        }
        var out = [UInt8]()
        out.reserveCapacity(32)
        for v in [h0, h1, h2, h3, h4, h5, h6, h7] {
            out.append(UInt8((v >> 24) & 0xFF))
            out.append(UInt8((v >> 16) & 0xFF))
            out.append(UInt8((v >> 8) & 0xFF))
            out.append(UInt8(v & 0xFF))
        }
        return out
    }

    static func hex(_ input: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        let d = digest(input)
        var out = [UInt8]()
        out.reserveCapacity(64)
        for byte in d {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func timingSafeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        let maxLen = max(a.count, b.count)
        var diff: UInt8 = a.count == b.count ? 0 : 1
        for i in 0..<maxLen {
            let x: UInt8 = i < a.count ? a[i] : 0
            let y: UInt8 = i < b.count ? b[i] : 0
            diff |= x ^ y
        }
        return diff == 0
    }

    static func randomHex(_ byteCount: Int) -> String {
        var rng = SystemRandomNumberGenerator()
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(byteCount * 2)
        for _ in 0..<byteCount {
            let byte = UInt8.random(in: 0...255, using: &rng)
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func hashPin(_ pin: String, salt: String) -> String {
        hex(Array("\(salt):\(pin)".utf8))
    }
}

// MARK: - Persistent configuration

struct MixGroup: Codable, Equatable {
    var id: String
    var name: String
    var colour: Int
    var channels: [String]

    static func defaults() -> [MixGroup] {
        [
            MixGroup(id: "me", name: "Me", colour: 1, channels: []),
            MixGroup(id: "vocals", name: "Vocals", colour: 6, channels: []),
            MixGroup(id: "drums", name: "Drums", colour: 3, channels: []),
            MixGroup(id: "band", name: "Band", colour: 2, channels: []),
        ]
    }
}

struct PersonalMixConfig: Codable, Equatable {
    struct AuxConfig: Codable, Equatable {
        var enabled: Bool = true
        var customName: String? = nil
        var pinSalt: String? = nil
        var pinHash: String? = nil
        var groups: [MixGroup] = MixGroup.defaults()

        var hasPin: Bool {
            guard let s = pinSalt, !s.isEmpty, let h = pinHash, !h.isEmpty else { return false }
            return true
        }
    }

    static let defaultPort: UInt16 = 28080
    static let validChannelModes: [String] = ["auto", "first32", "first64", "all"]

    var enabled: Bool = PersonalMixConfig.defaultEnabled
    var port: UInt16 = PersonalMixConfig.defaultPort
    var maxLevelDB: Double = 0.0
    var allowMaster: Bool = true
    var allowPan: Bool = true
    var allowMute: Bool = true
    var channelMode: String = "auto"
    var includeSubgroups: Bool = true
    var includeFXReturns: Bool = true
    var engineerPinSalt: String? = nil
    var engineerPinHash: String? = nil
    var auxes: [String: AuxConfig] = [:]

    static var defaultEnabled: Bool {
        #if os(Linux)
        return true
        #else
        return false
        #endif
    }

    var hasEngineerPin: Bool {
        guard let s = engineerPinSalt, !s.isEmpty, let h = engineerPinHash, !h.isEmpty else { return false }
        return true
    }

    func auxConfig(_ index: Int) -> AuxConfig {
        auxes[String(index)] ?? AuxConfig()
    }

    mutating func setAuxConfig(_ index: Int, _ cfg: AuxConfig) {
        auxes[String(index)] = cfg
    }

    var clamped: PersonalMixConfig {
        var c = self
        if c.port < 18000 || c.port > 39999 { c.port = Self.defaultPort }
        c.maxLevelDB = min(max(c.maxLevelDB, -12.0), 10.0)
        if !Self.validChannelModes.contains(c.channelMode) { c.channelMode = "auto" }
        return c
    }

    static func load(from url: URL) throws -> PersonalMixConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return PersonalMixConfig() }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(PersonalMixConfig.self, from: data).clamped
    }
}

// MARK: - PersonalMix Controller & HTTP Router

/// SQ4U-style personal monitor mix controller for Violet Audio dMix 128.
/// Runs all state reads/writes on the main thread; shares the single existing
/// `DMixLink` and `DMixMetersLink` so any number of phones stay light on the mixer.
final class PersonalMix {
    struct ProblemPayload: Encodable {
        let code, summary, hint, details: String
        init(_ e: AppError) {
            code = e.code.rawValue
            summary = e.code.summary
            hint = e.code.hint
            details = ErrorReporter.details(e)
        }
    }

    struct AuxSummary: Encodable {
        let index: Int
        let number: Int
        let label: String
        let mixerName: String
        let customName: String
        let colour: Int
        let stereo: Bool
        let pairNumber: Int?
        let enabled: Bool
        let hasPin: Bool
    }

    struct ListResponse: Encodable {
        let enabled: Bool
        let online: Bool
        let isDMix: Bool
        let version: String
        let built: String
        let maxLevelDB: Double
        let allowMaster: Bool
        let allowPan: Bool
        let allowMute: Bool
        let auxes: [AuxSummary]
        let noAnswer: ProblemPayload
        let pinError: ProblemPayload
        let errorList: String
    }

    struct ChannelState: Encodable {
        let id: String
        let kind: String          // "in", "sub", "fxr"
        let number: Int
        let name: String
        let defaultName: String
        let named: Bool
        let colour: Int
        let norm: Double
        let db: Double
        let muted: Bool
        let pan: Double
        let meter: Double
    }

    struct MasterState: Encodable {
        let norm: Double
        let db: Double
        let muted: Bool
        let meter: Double
    }

    struct AuxStateResponse: Encodable {
        let aux: AuxSummary
        let online: Bool
        let isDMix: Bool
        let maxLevelDB: Double
        let capNorm: Double
        let allowMaster: Bool
        let allowPan: Bool
        let allowMute: Bool
        let master: MasterState
        let groups: [MixGroup]
        let channels: [ChannelState]
        let version: String
        let built: String
    }

    struct EngineerState: Encodable {
        let enabled: Bool
        let port: UInt16
        let isDMix: Bool
        let online: Bool
        let lanURLs: [String]
        let primaryURL: String
        let activePhones: Int
        let maxLevelDB: Double
        let allowMaster: Bool
        let allowPan: Bool
        let allowMute: Bool
        let channelMode: String
        let includeSubgroups: Bool
        let includeFXReturns: Bool
        let hasEngineerPin: Bool
        let auxes: [AuxSummary]
    }

    struct AuthRequest: Decodable {
        var aux: Int? = nil
        var pin: String? = nil
    }

    struct ActionRequest: Decodable {
        struct LevelItem: Decodable { var channel: String; var norm: Double }
        var aux: Int
        var action: String
        var channel: String? = nil
        var norm: Double? = nil
        var muted: Bool? = nil
        var pan: Double? = nil
        var groupId: String? = nil
        var levels: [LevelItem]? = nil
        var groups: [MixGroup]? = nil
    }

    static let phoneIdleTimeout: TimeInterval = 45.0
    static let maxRateAttempts = 5
    static let rateWindow: TimeInterval = 30.0
    static let lockoutDuration: TimeInterval = 15.0
    static let maxGroups = 6

    private weak var bridge: Bridge?
    private let configURL: URL
    private(set) var config: PersonalMixConfig
    var onConfigChange: () -> Void = {}
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    // Live dMix caches (main thread only)
    private(set) var labels: [String: Layout.Label] = [:]
    private(set) var auxLinkedLR: [Int] = Array(repeating: 0, count: 32)
    private(set) var auxMasters: [Int: Double] = [:]
    private(set) var auxMutes: [Int: Bool] = [:]
    private(set) var sendLevels: [Int: [String: Double]] = [:]
    private(set) var sendMutes: [Int: [String: Bool]] = [:]
    private(set) var sendPans: [Int: [String: Double]] = [:]
    private(set) var inputRightHalves: Set<Int> = []
    private var lastMeters: MixerMeters?
    private(set) var mixerConnected = false

    // Active phones & auth (guarded by `authLock` so HTTP server queue can check safely)
    private let authLock = NSLock()
    private var auxTokens: [String: Int] = [:]       // token -> auxIndex
    private var engineerTokens: Set<String> = []
    private var failedAttempts: [String: (count: Int, first: TimeInterval, lockedUntil: TimeInterval)] = [:]
    private var engineerPinCache: (salt: String?, hash: String?) = (nil, nil)
    private var activePhones: [String: (aux: Int, seen: TimeInterval)] = [:]
    private var lastSyncedAuxes: Set<Int> = []

    /// True when serving Personal Mix to phones on a dMix 128.
    var isActive: Bool {
        guard config.enabled, let b = bridge else { return false }
        return b.mixer == .dmix && !b.mixerPaused
    }

    var subscribedAuxes: Set<Int> {
        Set(activePhones.values.map(\.aux))
    }

    var activePhoneCount: Int {
        activePhones.count
    }

    var hasEngineerPin: Bool {
        authLock.lock(); defer { authLock.unlock() }
        guard let s = engineerPinCache.salt, !s.isEmpty, let h = engineerPinCache.hash, !h.isEmpty else { return false }
        return true
    }

    var capNorm: Double {
        DMixFader.normalized(db: config.maxLevelDB)
    }

    init(_ bridge: Bridge, configURL: URL? = nil) {
        self.bridge = bridge
        let url = configURL ?? Platform.data.appendingPathComponent("personal-mix.json")
        self.configURL = url
        do {
            self.config = try PersonalMixConfig.load(from: url)
        } catch {
            SafeFile.setAside(url)
            self.config = PersonalMixConfig()
            bridge.report(AppError(wrapping: error, as: .personalMixUnreadable))
        }
        syncEngineerPinCache()
    }

    private func syncEngineerPinCache() {
        authLock.lock()
        engineerPinCache = (config.engineerPinSalt, config.engineerPinHash)
        authLock.unlock()
    }

    private func saveConfig() {
        let copy = config.clamped
        config = copy
        syncEngineerPinCache()
        guard let data = try? JSONEncoder().encode(copy) else {
            bridge?.report(AppError(.personalMixNotSaved, "couldn't encode configuration"))
            return
        }
        let url = configURL
        SafeFile.later({ try SafeFile.write(data, to: url) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.bridge?.clear(.personalMixNotSaved)
                self.bridge?.clear(.personalMixUnreadable)
            case .failure(let e):
                self.bridge?.report(AppError(.personalMixNotSaved, "\(url.path): \(e.localizedDescription)"))
            }
        }
        onConfigChange()
        syncDMix()
    }

    func syncDMix() {
        guard let b = bridge else { return }
        b.dmix.personalMixEnabled = isActive
        let wanted = isActive ? subscribedAuxes : []
        if wanted != lastSyncedAuxes {
            lastSyncedAuxes = wanted
            b.dmix.activeAuxes = wanted
        }
        b.syncDMixMeters()
    }

    // MARK: - Hard server-side safety math (pure, unit-tested)

    /// Clamps a requested normalized level (`0.0...1.0`) against `maxDB` and `currentDB`.
    /// - Always allows turning down (even if console was hotter than `maxDB`).
    /// - If console is already hotter than `maxDB`, never allows pushing even higher,
    ///   and avoids unexpectedly dropping the channel on a small upward nudge.
    /// - Otherwise caps at `maxDB`.
    static func cappedDB(requestedNorm: Double, currentDB: Double, maxDB: Double) -> Double {
        let clampedNorm = min(max(requestedNorm, 0.0), 1.0)
        if clampedNorm <= 0.0 { return Levels.minusInfinity }
        let reqDB = DMixFader.db(normalized: clampedNorm)
        if reqDB <= maxDB { return reqDB }
        if currentDB > maxDB { return min(reqDB, currentDB) }
        return maxDB
    }

    /// Only inputs, subgroups, and FX returns are allowed as Personal Mix sources.
    /// Never LR, auxes, FX sends, matrices, or VCAs.
    func allowedSourceChannel(_ id: String) -> Channel? {
        guard let b = bridge, let c = b.mixer == .dmix ? MixerModel.dmix.channel(id) : nil else { return nil }
        switch c {
        case .input(let n) where (1...128).contains(n):
            return inputRightHalves.contains(n) ? nil : c
        case .group(let n) where (1...12).contains(n):
            return config.includeSubgroups ? c : nil
        case .fxReturn(let n) where (1...12).contains(n):
            return config.includeFXReturns ? c : nil
        default:
            return nil
        }
    }

    func isStereoAux(_ idx: Int) -> Bool {
        (0..<32).contains(idx) && auxLinkedLR[idx] == 1
    }

    func isValidAuxIndex(_ idx: Int) -> Bool {
        guard (0..<32).contains(idx) else { return false }
        if auxLinkedLR[idx] == 2 { return false }
        return config.auxConfig(idx).enabled
    }

    // MARK: - Live dMix updates (main thread)

    func mixerConnectedChanged(_ up: Bool) {
        mixerConnected = up
        if !up {
            lastMeters = nil
            auxLinkedLR = Array(repeating: 0, count: 32)
            inputRightHalves = []
        } else {
            lastSyncedAuxes = []
            syncDMix()
        }
    }

    func labelHeard(_ id: String, _ label: Layout.Label) {
        labels[id] = label
    }

    func inputPairsHeard(_ rightHalves: Set<Int>) {
        inputRightHalves = rightHalves
    }

    func auxLinkHeard(_ idx: Int, _ mode: Int) {
        guard (0..<32).contains(idx) else { return }
        auxLinkedLR[idx] = mode
    }

    func auxMasterHeard(_ idx: Int, _ db: Double) {
        guard (0..<32).contains(idx) else { return }
        auxMasters[idx] = db
    }

    func auxMuteHeard(_ idx: Int, _ muted: Bool) {
        guard (0..<32).contains(idx) else { return }
        auxMutes[idx] = muted
    }

    func auxSendLevelHeard(_ ch: Channel, _ idx: Int, _ db: Double) {
        guard (0..<32).contains(idx) else { return }
        sendLevels[idx, default: [:]][ch.id] = db
    }

    func auxSendMuteHeard(_ ch: Channel, _ idx: Int, _ muted: Bool) {
        guard (0..<32).contains(idx) else { return }
        sendMutes[idx, default: [:]][ch.id] = muted
    }

    func auxSendPanHeard(_ ch: Channel, _ idx: Int, _ pan: Double) {
        guard (0..<32).contains(idx) else { return }
        sendPans[idx, default: [:]][ch.id] = min(max(pan, 0.0), 1.0)
    }

    func metersHeard(_ m: MixerMeters) {
        lastMeters = m
    }

    func tick() {
        guard !activePhones.isEmpty else { return }
        let t = now()
        let before = activePhones.count
        activePhones = activePhones.filter { t - $0.value.seen < Self.phoneIdleTimeout }
        if activePhones.count != before {
            let wanted = isActive ? subscribedAuxes : []
            if wanted != lastSyncedAuxes {
                lastSyncedAuxes = wanted
                bridge?.dmix.activeAuxes = wanted
            }
        }
    }

    private func touchPhone(clientId: String, aux: Int) {
        activePhones[clientId] = (aux, now())
        if isActive {
            let wanted = subscribedAuxes
            if wanted != lastSyncedAuxes {
                lastSyncedAuxes = wanted
                bridge?.dmix.activeAuxes = wanted
            }
        }
    }

    // MARK: - Engineer settings API (Pi SettingsPage & Mac PersonalMixWindow)

    func setEnabled(_ on: Bool) {
        guard config.enabled != on else { return }
        config.enabled = on
        saveConfig()
    }

    func setPort(_ port: UInt16) {
        let clamped = (18000...39999).contains(port) ? port : PersonalMixConfig.defaultPort
        guard config.port != clamped else { return }
        config.port = clamped
        saveConfig()
    }

    func setMaxLevelDB(_ db: Double) {
        config.maxLevelDB = min(max(db, -12.0), 10.0)
        saveConfig()
    }

    func setOption(_ key: String, _ on: Bool) {
        switch key {
        case "allowMaster": config.allowMaster = on
        case "allowPan": config.allowPan = on
        case "allowMute": config.allowMute = on
        case "includeSubgroups": config.includeSubgroups = on
        case "includeFXReturns": config.includeFXReturns = on
        default: return
        }
        saveConfig()
    }

    func setChannelMode(_ mode: String) {
        guard PersonalMixConfig.validChannelModes.contains(mode) else { return }
        config.channelMode = mode
        saveConfig()
    }

    /// Pass `nil` or empty string to clear the Engineer PIN.
    func setEngineerPin(_ pin: String?) {
        let cleaned = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            config.engineerPinSalt = nil
            config.engineerPinHash = nil
        } else {
            let salt = SHA256.randomHex(16)
            config.engineerPinSalt = salt
            config.engineerPinHash = SHA256.hashPin(cleaned, salt: salt)
        }
        authLock.lock()
        engineerTokens.removeAll()
        failedAttempts["admin"] = nil
        authLock.unlock()
        saveConfig()
    }

    func setAuxEnabled(_ index: Int, _ on: Bool) {
        guard (0..<32).contains(index) else { return }
        var ac = config.auxConfig(index)
        ac.enabled = on
        config.setAuxConfig(index, ac)
        saveConfig()
    }

    func setAuxCustomName(_ index: Int, _ name: String) {
        guard (0..<32).contains(index) else { return }
        var ac = config.auxConfig(index)
        let trimmed = name.clean(40)
        ac.customName = trimmed.isEmpty ? nil : trimmed
        config.setAuxConfig(index, ac)
        saveConfig()
    }

    /// Pass `nil` or empty string to clear this Aux's PIN.
    func setAuxPin(_ index: Int, _ pin: String?) {
        guard (0..<32).contains(index) else { return }
        var ac = config.auxConfig(index)
        let cleaned = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            ac.pinSalt = nil
            ac.pinHash = nil
        } else {
            let salt = SHA256.randomHex(16)
            ac.pinSalt = salt
            ac.pinHash = SHA256.hashPin(cleaned, salt: salt)
        }
        config.setAuxConfig(index, ac)
        authLock.lock()
        auxTokens = auxTokens.filter { $0.value != index }
        failedAttempts["aux:\(index)"] = nil
        authLock.unlock()
        saveConfig()
    }

    func auxSummaries(includeDisabled: Bool) -> [AuxSummary] {
        var out: [AuxSummary] = []
        for idx in 0..<32 {
            if auxLinkedLR[idx] == 2 { continue }
            let ac = config.auxConfig(idx)
            if !includeDisabled && !ac.enabled { continue }
            let id = Channel.aux(idx + 1).id
            let mixerName = labels[id]?.name.nonEmpty ?? ""
            let custom = ac.customName ?? ""
            let stereo = isStereoAux(idx)
            let pairNumber: Int? = stereo && idx + 1 < 32 ? idx + 2 : nil
            let base = custom.nonEmpty ?? mixerName.nonEmpty ?? (stereo ? "Aux \(idx + 1)–\(idx + 2)" : "Aux \(idx + 1)")
            let colour = labels[id]?.colour ?? 0
            out.append(AuxSummary(index: idx, number: idx + 1, label: base, mixerName: mixerName,
                                  customName: custom, colour: colour, stereo: stereo, pairNumber: pairNumber,
                                  enabled: ac.enabled, hasPin: ac.hasPin))
        }
        return out
    }

    func engineerState(serverPort: UInt16? = nil) -> EngineerState {
        let port = serverPort ?? config.port
        let ips = Self.lanIPs()
        var urls: [String] = []
        for ip in ips {
            urls.append(port == 80 ? "http://\(ip)/mix" : "http://\(ip):\(port)/mix")
        }
        #if os(Linux)
        let local = Platform.address(port: port) + "/mix"
        if !urls.contains(local) { urls.append(local) }
        #endif
        let primary = urls.first ?? (port == 80 ? "http://mixingsurface.local/mix" : "http://127.0.0.1:\(port)/mix")
        return EngineerState(
            enabled: config.enabled, port: port,
            isDMix: bridge?.mixer == .dmix, online: mixerConnected && bridge?.mixer == .dmix,
            lanURLs: urls, primaryURL: primary, activePhones: activePhoneCount,
            maxLevelDB: config.maxLevelDB, allowMaster: config.allowMaster, allowPan: config.allowPan,
            allowMute: config.allowMute, channelMode: config.channelMode,
            includeSubgroups: config.includeSubgroups, includeFXReturns: config.includeFXReturns,
            hasEngineerPin: config.hasEngineerPin, auxes: auxSummaries(includeDisabled: true)
        )
    }

    // MARK: - Auth & rate limiting

    private func isRateLimited(_ scope: String) -> Bool {
        let t = now()
        authLock.lock(); defer { authLock.unlock() }
        guard let rec = failedAttempts[scope] else { return false }
        return t < rec.lockedUntil
    }

    private func recordAuthResult(_ scope: String, ok: Bool) {
        let t = now()
        authLock.lock(); defer { authLock.unlock() }
        if ok {
            failedAttempts[scope] = nil
            return
        }
        if let rec = failedAttempts[scope], t - rec.first < Self.rateWindow {
            let next = rec.count + 1
            let lock = next >= Self.maxRateAttempts ? t + Self.lockoutDuration : 0
            failedAttempts[scope] = (next, rec.first, lock)
        } else {
            failedAttempts[scope] = (1, t, 0)
        }
    }

    func verifyPin(_ pin: String, salt: String?, hash: String?) -> Bool {
        guard let salt, !salt.isEmpty, let hash, !hash.isEmpty else { return true }
        let candidate = SHA256.hashPin(pin, salt: salt)
        return SHA256.timingSafeEqual(Array(candidate.utf8), Array(hash.utf8))
    }

    private func checkAuxToken(_ req: WebServer.Request, aux: Int) -> Bool {
        let ac = config.auxConfig(aux)
        guard ac.hasPin else { return true }
        guard let tok = req.headers["x-mix-token"], !tok.isEmpty else { return false }
        authLock.lock(); defer { authLock.unlock() }
        return auxTokens[tok] == aux
    }

    func checkEngineerAuth(_ req: WebServer.Request) -> Bool {
        authLock.lock()
        let salt = engineerPinCache.salt
        let hash = engineerPinCache.hash
        let hasPin = !(salt ?? "").isEmpty && !(hash ?? "").isEmpty
        if !hasPin { authLock.unlock(); return true }
        if let tok = req.headers["x-admin-token"], engineerTokens.contains(tok) {
            authLock.unlock()
            return true
        }
        if let cookie = req.headers["cookie"] {
            for part in cookie.split(separator: ";") {
                let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
                if kv.count == 2, kv[0] == "ms_admin", engineerTokens.contains(String(kv[1])) {
                    authLock.unlock()
                    return true
                }
            }
        }
        authLock.unlock()
        return false
    }

    func handleEngineerAuth(_ req: WebServer.Request, reply: @escaping (WebServer.Response) -> Void) {
        let host = req.headers["host"] ?? ""
        guard req.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
            return reply(.init(415, "JSON only"))
        }
        if let o = req.headers["origin"], o.lowercased() != "http://" + host.lowercased() {
            return reply(.init(403, "Not from that page"))
        }
        guard let body = try? JSONDecoder().decode(AuthRequest.self, from: Data(req.body)) else {
            return reply(.init(400, "Bad request"))
        }
        if isRateLimited("admin") {
            let payload = Self.errorJSON(AppError(.pinRequired, "too many attempts; wait 15 seconds"))
            return reply(.init(json: payload, status: 429))
        }
        DispatchQueue.main.async {
            guard self.config.hasEngineerPin else {
                let tok = SHA256.randomHex(24)
                self.authLock.lock(); self.engineerTokens.insert(tok); self.authLock.unlock()
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "token": tok])) ?? Data()
                return reply(.init(json: data, extraHeaders: [("Set-Cookie", "ms_admin=\(tok); Path=/; HttpOnly; SameSite=Strict")]))
            }
            let pin = (body.pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = self.verifyPin(pin, salt: self.config.engineerPinSalt, hash: self.config.engineerPinHash)
            self.recordAuthResult("admin", ok: ok)
            if !ok {
                return reply(.init(json: Self.errorJSON(AppError(.pinRequired, "wrong engineer PIN")), status: 401))
            }
            let tok = SHA256.randomHex(24)
            self.authLock.lock(); self.engineerTokens.insert(tok); self.authLock.unlock()
            let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "token": tok])) ?? Data()
            reply(.init(json: data, extraHeaders: [("Set-Cookie", "ms_admin=\(tok); Path=/; HttpOnly; SameSite=Strict")]))
        }
    }

    // MARK: - HTTP router for `/mix*`

    func handle(_ req: WebServer.Request, reply: @escaping (WebServer.Response) -> Void) -> Bool {
        guard req.path == "/mix" || req.path.hasPrefix("/mix/") else { return false }
        let host = req.headers["host"] ?? ""

        switch (req.method, req.path) {
        case ("GET", "/mix"):
            reply(.init(file: PersonalMixPage.html, "text/html; charset=utf-8"))
        case ("GET", "/mix/"):
            reply(.init(file: PersonalMixPage.html, "text/html; charset=utf-8"))
        case ("GET", "/mix/app.css"):
            reply(.init(file: PersonalMixPage.css, "text/css; charset=utf-8"))
        case ("GET", "/mix/app.js"):
            reply(.init(file: PersonalMixPage.js, "text/javascript; charset=utf-8"))
        case ("GET", "/mix/awake.mp4"):
            reply(WebServer.Response.rangeResponse(bytes: PersonalMixPage.awakeMP4, type: "video/mp4", rangeHeader: req.headers["range"]))
        case ("GET", "/mix/list"):
            DispatchQueue.main.async {
                let res = ListResponse(
                    enabled: self.config.enabled,
                    online: self.mixerConnected && self.bridge?.mixer == .dmix,
                    isDMix: self.bridge?.mixer == .dmix,
                    version: AppVersion.version, built: AppVersion.built,
                    maxLevelDB: self.config.maxLevelDB,
                    allowMaster: self.config.allowMaster, allowPan: self.config.allowPan, allowMute: self.config.allowMute,
                    auxes: self.auxSummaries(includeDisabled: false),
                    noAnswer: ProblemPayload(AppError(.pageNoAnswer)),
                    pinError: ProblemPayload(AppError(.pinRequired)),
                    errorList: ErrorReporter.listPage
                )
                let d = (try? JSONEncoder().encode(res)) ?? Data()
                reply(.init(json: d))
            }
        case ("POST", "/mix/auth"):
            guard req.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
                reply(.init(415, "JSON only")); return true
            }
            if let o = req.headers["origin"], o.lowercased() != "http://" + host.lowercased() {
                reply(.init(403, "Not from that page")); return true
            }
            guard let body = try? JSONDecoder().decode(AuthRequest.self, from: Data(req.body)), let aux = body.aux else {
                reply(.init(400, "Bad request")); return true
            }
            let scope = "aux:\(aux)"
            if isRateLimited(scope) {
                reply(.init(json: Self.errorJSON(AppError(.pinRequired, "too many attempts; wait 15 seconds")), status: 429)); return true
            }
            DispatchQueue.main.async {
                guard self.config.enabled, self.isValidAuxIndex(aux) else {
                    return reply(.init(json: Self.errorJSON(AppError(.changeRefused, "this mix isn't available")), status: 404))
                }
                let ac = self.config.auxConfig(aux)
                let pin = (body.pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let ok = self.verifyPin(pin, salt: ac.pinSalt, hash: ac.pinHash)
                self.recordAuthResult(scope, ok: ok)
                if !ok {
                    return reply(.init(json: Self.errorJSON(AppError(.pinRequired, "wrong PIN for Aux \(aux + 1)")), status: 401))
                }
                let tok = SHA256.randomHex(24)
                self.authLock.lock(); self.auxTokens[tok] = aux; self.authLock.unlock()
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "token": tok])) ?? Data()
                reply(.init(json: data))
            }
        case ("GET", "/mix/state"):
            guard let auxStr = WebServer.queryParam("aux", in: req.query), let aux = Int(auxStr) else {
                reply(.init(400, "Missing aux")); return true
            }
            let clientId = req.headers["x-client-id"]?.clean(40) ?? "aux:\(aux)"
            DispatchQueue.main.async {
                guard self.config.enabled, self.isValidAuxIndex(aux) else {
                    return reply(.init(json: Self.errorJSON(AppError(.changeRefused, "this mix isn't available")), status: 404))
                }
                guard self.checkAuxToken(req, aux: aux) else {
                    return reply(.init(json: Self.errorJSON(AppError(.pinRequired, "enter PIN for Aux \(aux + 1)")), status: 401))
                }
                self.touchPhone(clientId: clientId, aux: aux)
                let st = self.buildAuxState(aux)
                let data = (try? JSONEncoder().encode(st)) ?? Data()
                reply(.init(json: data))
            }
        case ("POST", "/mix/action"):
            guard req.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
                reply(.init(415, "JSON only")); return true
            }
            if let o = req.headers["origin"], o.lowercased() != "http://" + host.lowercased() {
                reply(.init(403, "Not from that page")); return true
            }
            guard let act = try? JSONDecoder().decode(ActionRequest.self, from: Data(req.body)) else {
                reply(.init(400, "Bad action")); return true
            }
            let clientId = req.headers["x-client-id"]?.clean(40) ?? "aux:\(act.aux)"
            DispatchQueue.main.async {
                guard self.config.enabled, self.isValidAuxIndex(act.aux) else {
                    return reply(.init(json: Self.errorJSON(AppError(.changeRefused, "this mix isn't available")), status: 404))
                }
                guard self.checkAuxToken(req, aux: act.aux) else {
                    return reply(.init(json: Self.errorJSON(AppError(.pinRequired, "enter PIN for Aux \(act.aux + 1)")), status: 401))
                }
                self.touchPhone(clientId: clientId, aux: act.aux)
                if let err = self.applyAction(act) {
                    let status = err.code == .pinRequired ? 401 : 400
                    return reply(.init(json: Self.errorJSON(err), status: status))
                }
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": true])) ?? Data()
                reply(.init(json: data))
            }
        default:
            reply(.init(req.method == "GET" ? 404 : 405, req.method == "GET" ? "Not found" : "Not like that"))
        }
        return true
    }

    private func buildAuxState(_ aux: Int) -> AuxStateResponse {
        let ac = config.auxConfig(aux)
        let id = Channel.aux(aux + 1).id
        let mixerName = labels[id]?.name.nonEmpty ?? ""
        let custom = ac.customName ?? ""
        let stereo = isStereoAux(aux)
        let pairNumber: Int? = stereo && aux + 1 < 32 ? aux + 2 : nil
        let label = custom.nonEmpty ?? mixerName.nonEmpty ?? (stereo ? "Aux \(aux + 1)–\(aux + 2)" : "Aux \(aux + 1)")
        let summary = AuxSummary(index: aux, number: aux + 1, label: label, mixerName: mixerName,
                                 customName: custom, colour: labels[id]?.colour ?? 0,
                                 stereo: stereo, pairNumber: pairNumber, enabled: ac.enabled, hasPin: ac.hasPin)

        let masterDB = auxMasters[aux] ?? 0.0
        let master = MasterState(
            norm: DMixFader.normalized(db: masterDB),
            db: masterDB <= -140.0 ? Levels.minusInfinity : masterDB,
            muted: auxMutes[aux] ?? false,
            meter: lastMeters?.dmixMeter(for: .aux(aux + 1)) ?? 0.0
        )

        let inputLimit: Int
        switch config.channelMode {
        case "first32": inputLimit = 32
        case "first64": inputLimit = 64
        case "all": inputLimit = 128
        default:
            let hasNamed = (1...128).contains { !(labels[Channel.input($0).id]?.name ?? "").isEmpty }
            inputLimit = hasNamed ? 128 : 32
        }

        let assigned = Set(ac.groups.flatMap(\.channels))
        var channels: [ChannelState] = []
        let levels = sendLevels[aux] ?? [:]
        let mutes = sendMutes[aux] ?? [:]
        let pans = sendPans[aux] ?? [:]

        func appendChannel(_ c: Channel, kind: String, number: Int, forceVisible: Bool) {
            let cid = c.id
            let lbl = labels[cid]
            let mixerChName = lbl?.name.nonEmpty ?? ""
            let defName = MixerModel.dmix.defaultName(c)
            let isNamed = !mixerChName.isEmpty
            let db = levels[cid] ?? Levels.minusInfinity
            let isHot = db > -140.0
            let inGroup = assigned.contains(cid)
            if !forceVisible && config.channelMode == "auto" && !isNamed && !isHot && !inGroup {
                return
            }
            channels.append(ChannelState(
                id: cid, kind: kind, number: number,
                name: isNamed ? mixerChName : defName,
                defaultName: defName, named: isNamed,
                colour: lbl?.colour ?? 0,
                norm: DMixFader.normalized(db: db),
                db: db <= -140.0 ? Levels.minusInfinity : db,
                muted: mutes[cid] ?? false,
                pan: pans[cid] ?? 0.5,
                meter: lastMeters?.dmixMeter(for: c) ?? 0.0
            ))
        }

        for n in 1...inputLimit where !inputRightHalves.contains(n) {
            appendChannel(.input(n), kind: "in", number: n, forceVisible: config.channelMode != "auto")
        }
        if config.includeSubgroups {
            for n in 1...12 {
                appendChannel(.group(n), kind: "sub", number: n, forceVisible: false)
            }
        }
        if config.includeFXReturns {
            for n in 1...12 {
                appendChannel(.fxReturn(n), kind: "fxr", number: n, forceVisible: false)
            }
        }

        return AuxStateResponse(
            aux: summary,
            online: mixerConnected && bridge?.mixer == .dmix,
            isDMix: bridge?.mixer == .dmix,
            maxLevelDB: config.maxLevelDB,
            capNorm: capNorm,
            allowMaster: config.allowMaster,
            allowPan: config.allowPan,
            allowMute: config.allowMute,
            master: master,
            groups: ac.groups,
            channels: channels,
            version: AppVersion.version, built: AppVersion.built
        )
    }

    func applyAction(_ act: ActionRequest) -> AppError? {
        guard let b = bridge else { return AppError(.changeRefused, "not ready") }
        guard b.mixer == .dmix else { return AppError(.changeRefused, "Personal Mix requires Violet Audio dMix 128") }
        let aux = act.aux

        switch act.action {
        case "sendLevel":
            guard let id = act.channel, let ch = allowedSourceChannel(id), let reqNorm = act.norm else {
                return AppError(.changeRefused, "invalid channel or level")
            }
            let current = sendLevels[aux]?[id] ?? Levels.minusInfinity
            let db = Self.cappedDB(requestedNorm: reqNorm, currentDB: current, maxDB: config.maxLevelDB)
            sendLevels[aux, default: [:]][id] = db
            _ = b.dmix.sendAuxLevel(source: ch, auxIndex: aux, db: db)
            return nil

        case "sendMute":
            guard config.allowMute else { return AppError(.changeRefused, "send mutes are disabled") }
            guard let id = act.channel, let ch = allowedSourceChannel(id), let muted = act.muted else {
                return AppError(.changeRefused, "invalid channel or mute")
            }
            sendMutes[aux, default: [:]][id] = muted
            _ = b.dmix.sendAuxMute(source: ch, auxIndex: aux, muted: muted)
            return nil

        case "sendPan":
            guard config.allowPan else { return AppError(.changeRefused, "send pan is disabled") }
            guard isStereoAux(aux) else { return AppError(.changeRefused, "pan is only available on stereo Aux pairs") }
            guard let id = act.channel, let ch = allowedSourceChannel(id), let pan = act.pan else {
                return AppError(.changeRefused, "invalid channel or pan")
            }
            let clamped = min(max(pan, 0.0), 1.0)
            sendPans[aux, default: [:]][id] = clamped
            _ = b.dmix.sendAuxPan(source: ch, auxIndex: aux, pan: clamped)
            return nil

        case "masterLevel":
            guard config.allowMaster else { return AppError(.changeRefused, "Aux master is disabled") }
            guard let reqNorm = act.norm else { return AppError(.changeRefused, "invalid level") }
            let current = auxMasters[aux] ?? 0.0
            let db = Self.cappedDB(requestedNorm: reqNorm, currentDB: current, maxDB: config.maxLevelDB)
            auxMasters[aux] = db
            _ = b.dmix.sendAuxMaster(auxIndex: aux, db: db)
            return nil

        case "masterMute":
            guard config.allowMaster else { return AppError(.changeRefused, "Aux master is disabled") }
            guard let muted = act.muted else { return AppError(.changeRefused, "invalid mute") }
            auxMutes[aux] = muted
            _ = b.dmix.sendAuxMasterMute(auxIndex: aux, muted: muted)
            return nil

        case "groupLevels":
            guard let items = act.levels, !items.isEmpty else { return AppError(.changeRefused, "no levels provided") }
            for item in items.prefix(128) {
                guard let ch = allowedSourceChannel(item.channel) else { continue }
                let current = sendLevels[aux]?[item.channel] ?? Levels.minusInfinity
                let db = Self.cappedDB(requestedNorm: item.norm, currentDB: current, maxDB: config.maxLevelDB)
                sendLevels[aux, default: [:]][item.channel] = db
                _ = b.dmix.sendAuxLevel(source: ch, auxIndex: aux, db: db)
            }
            return nil

        case "groupMute":
            guard config.allowMute else { return AppError(.changeRefused, "send mutes are disabled") }
            guard let gid = act.groupId, let muted = act.muted else { return AppError(.changeRefused, "invalid group or mute") }
            let groups = config.auxConfig(aux).groups
            guard let g = groups.first(where: { $0.id == gid }) else { return AppError(.changeRefused, "unknown group") }
            for cid in g.channels {
                guard let ch = allowedSourceChannel(cid) else { continue }
                sendMutes[aux, default: [:]][cid] = muted
                _ = b.dmix.sendAuxMute(source: ch, auxIndex: aux, muted: muted)
            }
            return nil

        case "saveGroups":
            guard let rawGroups = act.groups, (1...Self.maxGroups).contains(rawGroups.count) else {
                return AppError(.changeRefused, "keep between 1 and \(Self.maxGroups) groups")
            }
            var seen = Set<String>()
            var cleaned: [MixGroup] = []
            for g in rawGroups {
                let id = g.id.clean(24).isEmpty ? SHA256.randomHex(4) : g.id.clean(24)
                guard seen.insert(id).inserted else { continue }
                let name = g.name.clean(20).isEmpty ? "Group" : g.name.clean(20)
                let col = min(max(g.colour, 0), Layout.colours.count - 1)
                let chans = Array(Set(g.channels.filter { allowedSourceChannel($0) != nil })).sorted()
                cleaned.append(MixGroup(id: id, name: name, colour: col, channels: chans))
            }
            guard !cleaned.isEmpty else { return AppError(.changeRefused, "at least one group is required") }
            var ac = config.auxConfig(aux)
            ac.groups = cleaned
            config.setAuxConfig(aux, ac)
            saveConfig()
            return nil

        default:
            return AppError(.changeRefused, "unknown action")
        }
    }

    private static func errorJSON(_ e: AppError) -> Data {
        struct Wrap: Encodable { let ok = false; let locked: Bool; let error: ProblemPayload }
        return (try? JSONEncoder().encode(Wrap(locked: e.code == .pinRequired, error: ProblemPayload(e)))) ?? Data("{\"ok\":false}".utf8)
    }

    // MARK: - LAN IP helper (numeric IP for QR codes & Android compatibility)

    static func lanIPs() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var preferred: [String] = []
        var others: [String] = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap({ $0?.pointee }) {
            let flags = Int(i.ifa_flags)
            guard flags & Int(IFF_UP) != 0, flags & Int(IFF_LOOPBACK) == 0,
                  let a = i.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let ipNum = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let o1 = (ipNum >> 24) & 0xFF, o2 = (ipNum >> 16) & 0xFF
            if o1 == 127 || o1 == 0 { continue }
            let text = MixerFinder.text(ipNum)
            if o1 == 192 && o2 == 168 || o1 == 10 || (o1 == 172 && (16...31).contains(o2)) {
                if !preferred.contains(text) { preferred.append(text) }
            } else if o1 != 169 || o2 != 254 {
                if !others.contains(text) { others.append(text) }
            } else {
                if !others.contains(text) { others.append(text) }
            }
        }
        return preferred + others
    }
}
