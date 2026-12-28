import Foundation
import Network

/// Small helpers for the home network. iOS only lets apps broadcast with a special permission from
/// Apple, so finding things works by asking each address on the Wi-Fi in turn instead.
nonisolated enum LocalNet {
    /// This iPhone's own Wi-Fi address, or nil.
    static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: String?
        for i in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let i, let address = i.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: i.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            if name == "en0" { return text }
            found = found ?? text
        }
        return found
    }

    /// The other addresses in the same block of 254 (what home routers use).
    static func neighbours(of address: String) -> [String] {
        let parts = address.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let start = parts.prefix(3).joined(separator: ".")
        return (1...254).map { "\(start).\($0)" }.filter { $0 != address }
    }

    /// Splits "192.168.1.5:47800" (or a bare host), nil if it isn't an address.
    static func split(_ address: String, port: UInt16) -> (host: String, port: UInt16)? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        for start in ["http://", "https://"] where text.lowercased().hasPrefix(start) { text.removeFirst(start.count) }
        text = String(text.split(separator: "/").first ?? "")
        let parts = text.split(separator: ":", maxSplits: 1)
        guard let host = parts.first, !host.isEmpty else { return nil }
        guard parts.count == 2 else { return (String(host), port) }
        guard let given = UInt16(parts[1]), given > 0 else { return nil }
        return (String(host), given)
    }

    /// Sends bytes over TCP and reads until the other side closes (or `enough` says so).
    static func exchange(_ host: String, _ port: UInt16, send: Data, limit: Int = 12_000_000, connectWithin: Double = 3, answerWithin: Double = 10,
                         enough: @escaping @Sendable (Data) -> Bool = { _ in false }) async throws -> Data {
        let options = NWProtocolTCP.Options()
        options.connectionTimeout = Int(connectWithin.rounded(.up))
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: options))
        let queue = DispatchQueue(label: "orbit.net")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, any Error>) in
                let done = Shared(false)
                @Sendable func finish(_ result: Result<Data, any Error>) {
                    let first = done.change { was in defer { was = true }; return !was }
                    guard first else { return }
                    connection.cancel()
                    reply.resume(with: result)
                }
                @Sendable func read(_ sofar: Data) {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, ended, error in
                        let all = sofar + (data ?? Data())
                        if all.count > limit { finish(.failure(OrbitError(tr("the answer was too big", "die Antwort war zu groß")))) }
                        else if ended || enough(all) { finish(.success(all)) }
                        else if let error { finish(.failure(error)) }
                        else { read(all) }
                    }
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: send, completion: .contentProcessed { error in if let error { finish(.failure(error)) } })
                        read(Data())
                        queue.asyncAfter(deadline: .now() + answerWithin) { finish(.failure(OrbitError(tr("no answer in time", "keine rechtzeitige Antwort")))) }
                    case .failed(let error): finish(.failure(error))
                    case .cancelled: finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + connectWithin) {
                    if connection.state != .ready { finish(.failure(OrbitError(tr("no answer at \(host)", "keine Antwort von \(host)")))) }
                }
            }
        } onCancel: { connection.cancel() }
    }
}

/// A plain UDP socket: sends to one address at a time and hands over what arrives.
nonisolated final class UDPSocket: @unchecked Sendable {   // the descriptor never changes; the source owns its queue
    private let descriptor: Int32
    private let source: DispatchSourceRead

    init?(port: UInt16 = 0, heard: @escaping @Sendable (_ data: Data, _ from: String) -> Void) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        let bound = withUnsafePointer(to: &address) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { close(fd); return nil }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        descriptor = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "orbit.udp"))
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 2048)
            var from = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &size) }
            }
            guard count > 0 else { return }
            heard(Data(buffer[0..<count]), String(cString: inet_ntoa(from.sin_addr)))
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func send(_ data: Data, to host: String, _ port: UInt16) {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return }
        _ = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    func stop() { source.cancel() }
}
