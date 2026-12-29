import AppIntents

/// Muse改：快捷指令「启动灵动岛」。
///
/// `LiveActivityIntent` 让系统在后台拉起 App 进程并允许新建实时活动，
/// `AudioPlaybackIntent` 声明它会开始播放（静音）音频。放进「个人自动化」
/// 里，进程被系统杀掉、岛到期以后可以不打开 App 就恢复。
struct KeepIslandIntent: LiveActivityIntent, AudioPlaybackIntent {
    nonisolated static let title: LocalizedStringResource = "启动灵动岛"
    nonisolated static let description: IntentDescription? = IntentDescription("在后台恢复 MiniWatts 的灵动岛和保活。")
    nonisolated static let openAppWhenRun = false

    nonisolated init() {}

    nonisolated func perform() async throws -> some IntentResult {
        await IslandKeeper.shared.revive()
        return .result()
    }
}
