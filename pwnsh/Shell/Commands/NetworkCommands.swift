import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

enum NetworkCommands {

    static let all: [Command] = [
        ShellCommand(name: "ping", summary: "ICMP echo test (ping [-c count] [-i secs] host)",
                     handler: ping),
        ShellCommand(name: "ssh", summary: "SSH login or one-shot command (ssh [-p port] [user@]host [cmd...])",
                     handler: ssh)
    ]

    private struct EchoHeader {
        var type: UInt8 = 8
        var code: UInt8 = 0
        var checksum: UInt16 = 0
        var identifier: UInt16 = 0
        var sequence: UInt16 = 0
    }

    static func ping(_ ctx: CommandContext) -> CommandResult {
        let args = ctx.operands
        var count = 4
        var interval = 1.0
        var i = 0

        while i < args.count {
            if args[i] == "-c", i + 1 < args.count {
                guard let n = Int(args[i + 1]), n > 0 else {
                    return .error("ping: -c needs a positive count")
                }
                count = n; i += 2
            } else if args[i] == "-i", i + 1 < args.count {
                guard let s = Double(args[i + 1]), s > 0 else {
                    return .error("ping: -i needs a positive number of seconds")
                }
                interval = s; i += 2
            } else {
                break
            }
        }

        guard i < args.count else {
            return .error("ping: usage: ping [-c count] [-i seconds] host")
        }
        let host = args[i]
        guard var destination = ipv4Address(for: host) else {
            return .error("ping: could not resolve \(host)")
        }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return .error("ping: socket failed: \(errnoText())") }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        _ = withUnsafePointer(to: &timeout) {
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0,
                       socklen_t(MemoryLayout<timeval>.size))
        }

        let identifier = UInt16(truncatingIfNeeded: getpid())
        var samples: [Double] = []
        var output = ""

        // send icmp echo packets
        for sequence in 1...count {
            let header = EchoHeader(identifier: identifier,
                                    sequence: UInt16(truncatingIfNeeded: sequence))
            var packet = withUnsafeBytes(of: header) { [UInt8]($0) }
            packet.append(contentsOf: [UInt8](repeating: 0x61, count: 48))

            let sum = internetChecksum(packet)
            packet[2] = UInt8(sum >> 8)
            packet[3] = UInt8(sum & 0xff)

            let sentAt = monotonicNow()
            let sent = withUnsafePointer(to: &destination) { addr -> ssize_t in
                let sockaddrPtr = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr.self)
                return packet.withUnsafeBytes { buffer in
                    sendto(fd, buffer.baseAddress, buffer.count, 0, sockaddrPtr,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if sent < 0 {
                output += "ping: send failed: \(errnoText())\n"
                break
            }

            var replyBuffer = [UInt8](repeating: 0, count: 2048)
            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &from) { addr -> ssize_t in
                let sockaddrPtr = UnsafeMutableRawPointer(addr)
                    .assumingMemoryBound(to: sockaddr.self)
                return replyBuffer.withUnsafeMutableBytes { buffer in
                    recvfrom(fd, buffer.baseAddress, buffer.count, 0,
                             sockaddrPtr, &fromLength)
                }
            }

            if received > MemoryLayout<EchoHeader>.size {
                var reply = EchoHeader()
                memcpy(&reply, replyBuffer, MemoryLayout<EchoHeader>.size)
                if reply.type == 0, reply.identifier == identifier,
                   reply.sequence == UInt16(truncatingIfNeeded: sequence) {
                    let rtt = (monotonicNow() - sentAt) * 1000
                    samples.append(rtt)
                    output += "64 bytes from \(host): icmp_seq=\(sequence) " +
                              "time=\(String(format: "%.1f", rtt)) ms\n"
                } else {
                    output += "unexpected reply for icmp_seq \(sequence)\n"
                }
            } else {
                output += "Request timeout for icmp_seq \(sequence)\n"
            }

            if sequence < count { Thread.sleep(forTimeInterval: interval) }
        }

        output += "--- \(host) ping statistics ---\n"
        output += "\(count) packets transmitted, \(samples.count) received, " +
                  "\(count - samples.count) packet loss\n"
        if let average = samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count),
           let minimum = samples.min(), let maximum = samples.max() {
            output += String(format: "round-trip min/avg/max = %.1f/%.1f/%.1f ms\n",
                             minimum, average, maximum)
        }
        return .ok(output)
    }

    private static func internetChecksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += (UInt32(bytes[i]) << 8) | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while (sum >> 16) != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return UInt16(truncatingIfNeeded: ~sum)
    }

    private static func ipv4Address(for host: String) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var resolved: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &resolved) == 0,
              let first = resolved else { return nil }
        defer { freeaddrinfo(resolved) }

        var address = sockaddr_in()
        let size = min(Int(first.pointee.ai_addrlen), MemoryLayout<sockaddr_in>.size)
        memcpy(&address, first.pointee.ai_addr, size)
        return address
    }

    private static func monotonicNow() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }

    // parse ssh args and hand off to the session
    static func ssh(_ ctx: CommandContext) -> CommandResult {
        let args = ctx.operands
        var port = 22
        var index = 0

        if args.first == "-p" {
            guard args.count >= 2, let parsed = Int(args[1]), (1...65535).contains(parsed) else {
                return .error("ssh: -p needs a port between 1 and 65535")
            }
            port = parsed
            index = 2
        }

        guard index < args.count else {
            return .error("ssh: usage: ssh [-p port] [user@]host [command ...]")
        }

        let target = args[index]
        let command = args.dropFirst(index + 1).joined(separator: " ")
        let pieces = target.split(separator: "@", maxSplits: 1,
                                  omittingEmptySubsequences: false)
        let username: String
        let host: String
        if pieces.count == 2 {
            username = String(pieces[0])
            host = String(pieces[1])
        } else {
            username = ctx.env.get("USER").flatMap({ $0.isEmpty ? nil : $0 }) ?? "root"
            host = target
        }
        guard !host.isEmpty else { return .error("ssh: missing host") }

        let password = ctx.env.get("SSH_PASSWORD") ?? ""
        let request = SSHRequest(host: host, port: port, username: username,
                                 password: password, command: command)
        guard ctx.session.runSSH(request) else {
            return .error("ssh: this terminal cannot open network sessions")
        }
        return .ok()
    }

    private static func errnoText() -> String { String(cString: strerror(errno)) }
}
