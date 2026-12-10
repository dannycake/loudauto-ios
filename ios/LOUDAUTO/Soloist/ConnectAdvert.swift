// Announces Soloist's Spotify Connect ZeroConf endpoint through the system's Bonjour.
// Soloist runs its own mDNS over raw multicast sockets, which iOS only allows with a
// restricted entitlement; the system's Bonjour (mDNSResponder) needs just NSBonjourServices
// and the local-network permission. The announcement is the one Soloist makes itself on Linux
// and macOS: `_spotify-connect._tcp` with CPath, VERSION and Stack; pairing then runs over
// plain unicast HTTP to Soloist's own ZeroConf server.
//
// The registration lives on its own queue, never the main one: once a suspension breaks the
// connection to mDNSResponder, libdnssd's handler sleeps on whatever queue it runs on (on the
// main queue that froze the app until the watchdog killed it, 0x8BADF00D). An error from the
// daemon tears the registration down and makes it again; the app withdraws it while in the
// background (`pause`) and makes it again when active (`resume`).
import Foundation
import dnssd

final class ConnectAdvert: @unchecked Sendable {
    struct Endpoint: Equatable {
        let port: UInt16
        let path: String
        let deviceID: String
    }

    private let queue = DispatchQueue(label: "to.skunk.loudauto.connect-advert")
    // All below only on `queue`.
    private var ref: DNSServiceRef?
    private var wanted: Endpoint?
    private var paused = false
    var report: (@Sendable (String) -> Void)?

    /// Reads Soloist's ZeroConf port, path and device id from its log; nil until it has logged them.
    static func endpoint(log: URL) -> Endpoint? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        var port: UInt16?, path: String?, id: String?
        for line in text.split(separator: "\n").reversed() {
            if port == nil, let r = line.range(of: "Started ZeroConf service on port ") {
                let rest = line[r.upperBound...].split(separator: " ")
                if rest.count >= 3, let p = UInt16(rest[0]) {
                    port = p
                    path = String(rest[2]).replacingOccurrences(of: "\u{1b}[0m", with: "")
                }
            }
            if id == nil, let r = line.range(of: "device_id=") {
                id = String(line[r.upperBound...].prefix(36))
            }
            if port != nil, id != nil { break }
        }
        guard let port, let path, let id else { return nil }
        return Endpoint(port: port, path: path, deviceID: id)
    }

    func start(_ endpoint: Endpoint) {
        queue.async {
            self.wanted = endpoint
            self.register()
        }
    }

    func pause() {
        queue.async {
            self.paused = true
            self.unregister()
            self.report?("Bonjour: withdrawn while in the background")
        }
    }

    func resume() {
        queue.async {
            self.paused = false
            self.register()
        }
    }

    private func register() {
        unregister()
        guard let wanted, !paused else { return }
        var txt = Data()
        for pair in ["CPath=\(wanted.path)", "VERSION=1.0", "Stack=SP"] {
            let bytes = Array(pair.utf8)
            txt.append(UInt8(bytes.count))
            txt.append(contentsOf: bytes)
        }
        // The instance name Soloist uses: its device id, cut to 31 characters.
        let name = String(wanted.deviceID.prefix(31))
        var newRef: DNSServiceRef?
        let context = Unmanaged.passUnretained(self).toOpaque()
        let err = txt.withUnsafeBytes { raw in
            DNSServiceRegister(&newRef, 0, 0, name, "_spotify-connect._tcp", nil, nil,
                               wanted.port.bigEndian, UInt16(raw.count), raw.baseAddress,
                               ConnectAdvert.reply, context)
        }
        guard err == kDNSServiceErr_NoError, let newRef else {
            report?("Bonjour register failed: \(err); retrying in 5 s")
            retry(after: 5)
            return
        }
        DNSServiceSetDispatchQueue(newRef, queue)
        ref = newRef
        report?("Bonjour: announcing \(name) on port \(wanted.port)")
    }

    private func unregister() {
        if let ref { DNSServiceRefDeallocate(ref) }
        ref = nil
    }

    private func retry(after seconds: Double) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.ref == nil, !self.paused else { return }
            self.register()
        }
    }

    /// The daemon's answer, on `queue`. Any error (the daemon went away, the name clashed for
    /// good) means this registration is dead: drop it and make a new one.
    private static let reply: DNSServiceRegisterReply = { _, _, error, _, _, _, context in
        guard let context else { return }
        let me = Unmanaged<ConnectAdvert>.fromOpaque(context).takeUnretainedValue()
        if error != kDNSServiceErr_NoError {
            me.unregister()
            me.report?("Bonjour error \(error); registering again in 2 s")
            me.retry(after: 2)
        }
    }
}
