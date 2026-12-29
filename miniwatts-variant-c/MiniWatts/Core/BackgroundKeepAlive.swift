import AVFoundation
import UIKit

/// Muse改：后台保活，静音音频版。
///
/// 只靠 `audio` 后台模式：循环播放一段全零的音频，`.mixWithOthers`，
/// 不抢别的 App 的声音，没有窗口，不用定位。
///
/// 相比旧版（AVAudioEngine）：
/// - 改用 AVAudioPlayer 无限循环，蓝牙/耳机路由变化时不会像 engine 那样停掉；
/// - 被来电、闹钟打断时先申请一段后台时间并反复重试，
///   不再只在系统给 `.shouldResume` 时才恢复（不恢复进程就被挂起了）。
@MainActor
final class BackgroundKeepAlive {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var wantsRunning = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var retryTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    var isPlaying: Bool { player?.isPlaying ?? false }

    init() {
        observeInterruptions()
    }

    /// 启动静音保活，重复调用安全。返回是否已在播。
    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        startWatchdog()
        if isPlaying { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                let new = try AVAudioPlayer(data: Self.silentWAV(seconds: 10))
                new.numberOfLoops = -1
                player = new
            }
            guard player?.play() == true else {
                player = nil
                KeepAliveLog.add("静音启动失败：play() 返回 false")
                return false
            }
            KeepAliveLog.add("静音保活已启动")
            endBackgroundTask()
            return true
        } catch {
            player = nil
            KeepAliveLog.add("静音启动失败：\(error.localizedDescription)")
            return false
        }
    }

    func stop(deactivateSession: Bool = true) {
        let wasRunning = wantsRunning
        wantsRunning = false
        retryTask?.cancel()
        retryTask = nil
        watchdog?.cancel()
        watchdog = nil
        player?.stop()
        player = nil
        endBackgroundTask()
        if wasRunning && deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    // MARK: - 内部

    /// 每 5 秒查一次播放器。系统可能悄悄暂停播放而不发中断通知，
    /// 这里不依赖传感器 tick 单独拉起。
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, wantsRunning else { return }
                if !isPlaying {
                    KeepAliveLog.add("看门狗发现静音停了，重启")
                    player = nil
                    start()
                }
            }
        }
    }

    /// 8 kHz 单声道 16 位全零 WAV，只在内存里生成。
    private static func silentWAV(seconds: Int) -> Data {
        let sampleRate: UInt32 = 8_000
        let dataSize = sampleRate * 2 * UInt32(seconds)
        var data = Data()
        func text(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + dataSize); text("WAVE")
        text("fmt "); u32(16); u16(1); u16(1)
        u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        text("data"); u32(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private func interrupted() {
        guard wantsRunning else { return }
        KeepAliveLog.add("音频被打断")
        player?.pause()
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "keepalive") { [weak self] in
                MainActor.assumeIsolated {
                    KeepAliveLog.add("打断时间过长，后台时间用完")
                    self?.retryTask?.cancel()
                    self?.endBackgroundTask()
                }
            }
        }
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, wantsRunning else { return }
                if start() { return }
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func observeInterruptions() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                guard let self, wantsRunning else { return }
                if type == .began {
                    interrupted()
                } else if type == .ended {
                    retryTask?.cancel()
                    player = nil
                    start()
                }
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, wantsRunning else { return }
                player = nil
                start()
            }
        })
    }
}
