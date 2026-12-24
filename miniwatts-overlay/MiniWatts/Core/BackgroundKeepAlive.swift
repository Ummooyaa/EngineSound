import AVFoundation
import Foundation

/// Muse改：后台保活。循环播放一段听不见的静音，让 iOS 以为 App 在放音频，
/// 切后台刷抖音时进程不被挂起，PowerMonitor 的 tick 继续跑，灵动岛网速
/// 才能一直更新。Info.plist 已有 UIBackgroundModes audio（原为悬浮表 PiP 声明）。
///
/// `.mixWithOthers` 是关键：不抢音频焦点，抖音/音乐的声音照常播，
/// 我们这段静音只是混在里面。音量 0.01、样本近乎为零，耳朵听不到。
@MainActor
final class BackgroundKeepAlive {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var configured = false
    private var wantsRunning = false
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    var isRunning: Bool {
        wantsRunning && engine.isRunning && player.isPlaying
    }

    init() {
        // 电话、Siri 等打断结束后恢复播放；媒体服务重置后引擎会失效，也要重拉。
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended,
                  wantsRunning else { return }
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume) {
                start()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            guard let self, wantsRunning else { return }
            configured = false
            start()
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// 启动静音保活。重复调用安全；返回是否真的在播。
    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        if isRunning { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if !configured {
                engine.attach(player)
                let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
                engine.connect(player, to: engine.mainMixerNode, format: format)
                player.volume = 0.01
                configured = true
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            if !player.isPlaying {
                player.scheduleBuffer(Self.silentBuffer(), at: nil, options: .loops)
                player.play()
            }
            return isRunning
        } catch {
            return false
        }
    }

    /// 停止保活。悬浮表 PiP 还在跑时不要停用音频会话，否则会把 PiP 一起掐掉，
    /// 调用方传 `deactivateSession: false`。
    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        player.stop()
        engine.stop()
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    /// 1 秒、44100Hz、单声道，样本填极小值（不是纯零，避免系统把无声
    /// 当成没在播放；0.0001 再乘音量 0.01，完全听不见）。
    private static func silentBuffer() -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
        buffer.frameLength = 44_100
        if let channel = buffer.floatChannelData?[0] {
            for frame in 0..<Int(buffer.frameLength) {
                channel[frame] = 0.0001
            }
        }
        return buffer
    }
}
