import Foundation

/// Download speed from the system network interface byte counters.
/// Muse改：新增网速监测，只算下载，不算上传（用户要求）。
final class NetworkSpeedMonitor {
    private var lastBytes: UInt64?
    private var lastDate: Date?

    /// Bytes per second since the previous sample, nil until two samples exist.
    func sample(now: Date) -> Double? {
        guard let total = Self.receivedBytes() else { return nil }
        guard let lastBytes, let lastDate else {
            self.lastBytes = total
            self.lastDate = now
            return nil
        }
        let elapsed = now.timeIntervalSince(lastDate)
        // Muse修：间隔太短时不要重置基准，否则永远算不出速度。
        guard elapsed >= 0.5 else { return nil }
        self.lastBytes = total
        self.lastDate = now
        guard total >= lastBytes else { return nil }
        return Double(total - lastBytes) / elapsed
    }

    /// Sum of received bytes across Wi-Fi (en0) and cellular (pdp_ip0).
    private static func receivedBytes() -> UInt64? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        var total: UInt64 = 0
        var found = false
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" || name == "en1" || name == "bridge100" || name.hasPrefix("pdp_ip"),
               let data = current.pointee.ifa_data {
                let counters = data.assumingMemoryBound(to: if_data.self).pointee
                total += UInt64(counters.ifi_ibytes)
                found = true
            }
            cursor = current.pointee.ifa_next
        }
        return found ? total : nil
    }
}
