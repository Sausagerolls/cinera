import Foundation
import Darwin

public struct DiscoveredServer: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let address: String
}

/// Finds Jellyfin servers on the local network using Jellyfin's discovery
/// protocol (UDP broadcast "who is JellyfinServer?" to port 7359), plus a
/// quick probe of common local names.
///
/// iOS note: sending broadcasts needs Apple's multicast networking
/// entitlement (com.apple.developer.networking.multicast). Without it the
/// broadcast silently finds nothing and only the name probe runs.
public enum ServerDiscovery {
    public static func discover(timeout: TimeInterval = 2.5) async -> [DiscoveredServer] {
        async let udp = Task.detached { broadcast(timeout: timeout) }.value
        async let names = probeCommonNames()
        var seen = Set<String>()
        return (await udp + names).filter { seen.insert($0.id).inserted }
    }

    private static func broadcast(timeout: TimeInterval) -> [DiscoveredServer] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(7359).bigEndian
        addr.sin_addr.s_addr = INADDR_BROADCAST
        let message = Array("who is JellyfinServer?".utf8)
        let sent = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent > 0 else { return [] }

        struct Reply: Decodable { let Address: String?; let Id: String?; let Name: String? }
        var out: [DiscoveredServer] = []
        let deadline = Date().addingTimeInterval(timeout)
        var buf = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            let n = recv(fd, &buf, buf.count, 0)
            guard n > 0 else { continue }
            if let r = try? JSONDecoder().decode(Reply.self, from: Data(buf[0..<n])),
               let a = r.Address, let id = r.Id {
                out.append(DiscoveredServer(id: id, name: r.Name ?? a, address: a))
            }
        }
        return out
    }

    private static func probeCommonNames() async -> [DiscoveredServer] {
        let candidates = ["http://jellyfin.local:8096", "http://jellyfin:8096", "http://localhost:8096"]
        return await withTaskGroup(of: DiscoveredServer?.self) { group in
            for c in candidates {
                group.addTask {
                    guard let url = URL(string: c) else { return nil }
                    var req = URLRequest(url: url.appendingPathComponent("System/Info/Public"))
                    req.timeoutInterval = 2
                    guard let (data, resp) = try? await URLSession.shared.data(for: req),
                          (resp as? HTTPURLResponse)?.statusCode == 200,
                          let info = try? JellyfinCoding.decoder.decode(PublicSystemInfo.self, from: data),
                          let id = info.id else { return nil }
                    return DiscoveredServer(id: id, name: info.serverName ?? url.host ?? c, address: c)
                }
            }
            var out: [DiscoveredServer] = []
            for await r in group { if let r { out.append(r) } }
            return out
        }
    }
}
