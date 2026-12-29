import Foundation

/// Muse改：保活日志。岛没了的时候靠它分清是进程被挂起、音频被打断，
/// 还是实时活动被结束。只存本机，最多 60 条。
enum KeepAliveLog {
    private static let key = "keepAliveLog"
    private static let limit = 60

    static var entries: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ message: String) {
        var list = entries
        // 同一件事连续发生只记第一次，免得每秒刷屏。
        if let last = list.last, last.hasSuffix("  " + message) { return }
        let time = Date.now.formatted(.dateTime.month(.twoDigits).day(.twoDigits)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        list.append(time + "  " + message)
        UserDefaults.standard.set(Array(list.suffix(limit)), forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
