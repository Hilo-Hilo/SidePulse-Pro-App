import Darwin
import Foundation

struct Card: Decodable, Sendable, Equatable {
    let root: String
    let target: String
    let deviceId: String
    let model: String
    let version: String
    let connection: String
    let ledCount: Int?
    var isPro: Bool {
        model == "SidePulse Pro" && connection == "drive" && ledCount == 8
            && URL(fileURLWithPath: root).deletingLastPathComponent().path == "/Volumes"
            && target == root + "/LEDS.LED" && !deviceId.isEmpty
    }
}

struct MonitorState: Decodable, Sendable {
    static func decode(_ response: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: response)
    }

    struct Snapshot: Decodable {
        struct Aggregate: Decodable {
            struct Agent: Decodable {
                let provider: String?
                let ageSeconds: Double?
                var origin: String? = nil
            }
            let mode: String
            let activeCount: Int
            let representative: Agent?
        }

        let aggregate: Aggregate
        struct Row: Decodable, Sendable {
            let mode: String
            let ageSeconds: Double?
        }

        var statuses: [Row]? = nil
        var staleStatuses: [Row]? = nil
    }

    struct Runtime: Decodable {
        struct Battery: Decodable {
            let percent: Double?
            let isCharging: Bool?
            let isCharged: Bool?
            let isPlugged: Bool?
        }

        let battery: Battery?
    }

    let devices: [Card]
    let snapshot: Snapshot
    let outputsEnabled: Bool
    let outputErrors: [String: String]
    let runtime: Runtime?
    var live: Signal {
        Signal(mode: snapshot.aggregate.mode)
    }

    var provider: String? {
        snapshot.aggregate.representative?.provider
    }

    var card: Card? {
        devices.count == 1 && devices[0].isPro ? devices[0] : nil
    }
}

protocol PulseTransport: Sendable {
    func read() throws -> MonitorState
    func write(_ program: String, to card: Card, hold: Int) throws
}

struct SidePulseSocket: PulseTransport {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/state/sidepulse/agent-monitor")
    var address = directory.appendingPathComponent("program-status.sock").path

    func read() throws -> MonitorState {
        let response = try request(["type": "get_state"])
        do { return try MonitorState.decode(response) } catch {
            throw TunerError(
                "The SidePulse service returned an unfamiliar status. Check the installed version.")
        }
    }

    func write(_ program: String, to card: Card, hold: Int) throws {
        guard card.isPro, (0...3600).contains(hold), !program.isEmpty, program.utf8.count <= 512,
            program.split(separator: "\n").count <= 20
        else { throw TunerError("Invalid light program or target.") }
        _ = try request(["type": "write_led", "program": program, "target": card.target, "hold_seconds": hold])
    }

    private func request(_ fields: [String: Any]) throws -> Data {
        var message = fields
        message["v"] = 1
        let payload = try JSONSerialization.data(withJSONObject: message)
        var addr = sockaddr_un()
        let bytes = address.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw TunerError("The SidePulse socket path is too long.")
        }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { destination in
            bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
        }
        let socketFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw TunerError("Could not open the SidePulse socket.") }
        defer { Darwin.close(socketFD) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        var flag: Int32 = 1
        guard
            setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout.size(ofValue: flag)))
                == 0,
            setsockopt(
                socketFD,
                SOL_SOCKET,
                SO_RCVTIMEO,
                &timeout,
                socklen_t(MemoryLayout.size(ofValue: timeout))
            ) == 0,
            setsockopt(
                socketFD,
                SOL_SOCKET,
                SO_SNDTIMEO,
                &timeout,
                socklen_t(MemoryLayout.size(ofValue: timeout))
            ) == 0
        else { throw TunerError("Unable to configure local communication.") }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0
        else { throw TunerError("SidePulse is offline. Start the SidePulse service and refresh.") }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(socketFD, &uid, &gid) == 0, uid == geteuid() else {
            throw TunerError("The SidePulse service belongs to another user.")
        }
        try payload.withUnsafeBytes { data in
            guard let start = data.baseAddress else { throw TunerError("Empty request.") }
            var offset = 0
            while offset < data.count {
                let sent = Darwin.send(socketFD, start.advanced(by: offset), data.count - offset, 0)
                if sent < 0, errno == EINTR {
                    continue
                }
                guard sent > 0 else { throw TunerError("SidePulse did not accept the request.") }
                offset += sent
            }
        }
        _ = Darwin.shutdown(socketFD, SHUT_WR)
        var buffer = [UInt8](repeating: 0, count: 8192)
        var reply = Data()
        while true {
            let n = Darwin.recv(socketFD, &buffer, buffer.count, 0)
            if n < 0, errno == EINTR {
                continue
            }
            guard n >= 0 else { throw TunerError("SidePulse did not respond in time.") }
            if n == 0 {
                break
            }
            guard reply.count + n <= 1_048_576 else { throw TunerError("SidePulse response exceeds 1 MB.") }
            reply.append(contentsOf: buffer.prefix(n))
        }
        struct Ack: Decodable {
            let ok: Bool
            let error: String?
        }
        guard let ack = try? JSONDecoder().decode(Ack.self, from: reply)
        else { throw TunerError("Invalid SidePulse response.") }
        guard ack.ok else { throw TunerError(ack.error ?? "SidePulse rejected this change.") }
        return reply
    }
}
