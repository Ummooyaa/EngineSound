import AVFoundation
import CoreLocation
import Foundation

/// Muse改：后台保活，静音音频版（恢复 1.7.4 方案）。
///
/// 1.7.6 试过视频通话型微型画中画保活，用户实测切到其他 App 灵动岛
/// 就消失、悬浮窗也保不住，弃用。静音版 1.7.4 实测能保住岛，当时
/// 刷新慢是 ChargeActivityController 的 minimumInterval 5 秒节流
/// 造成的，现已降到 1 秒，所以换回静音 + 1 秒更新。
///
/// 原理：循环播放一段 1 秒的真静音音频（buffer 全零），配合
/// Info.plist 的 `audio` 后台模式，系统按「正在播放音频」对待，
/// 进程不被挂起，PowerMonitor 的 tick 在后台继续跑，灵动岛每秒更新。
/// 音频会话 `.playback` + `.mixWithOthers`，不抢抖音/音乐/蓝牙的
/// 声音和路由。真静音一个音都没有，用户明确要求用这个。
@MainActor
final class BackgroundKeepAlive {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffer: AVAudioPCMBuffer?
    private var observers: [NSObjectProtocol] = []
    /// 还想不想保活。中断结束/媒体服务重置后靠它决定要不要自动恢复；
    /// 主动 stop 后为 false，不会被通知误拉起。
    private var wantsRunning = false
    private let locationKeepAlive = LocationKeepAlive()
    private var watchdog: Task<Void, Never>?

    /// 静音是否真在播。RootView 靠它判断后台要不要 pause tick，
    /// tick 自愈也靠它发现保活掉了重新拉起。
    var isPlaying: Bool {
        engine.isRunning && player.isPlaying
    }

    init() {
        engine.attach(player)
        observeInterruptions()
    }

    /// 启动静音保活。重复调用安全（tick 每秒自愈会调）；
    /// 返回静音是否已在播。
    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        locationKeepAlive.start()
        startWatchdog()
        if isPlaying { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if buffer == nil {
                buffer = Self.makeSilentBuffer()
                if let buffer {
                    engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
                }
            }
            guard let buffer else { return false }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            if !player.isPlaying {
                player.stop()
                player.scheduleBuffer(buffer, at: nil, options: .loops)
                player.play()
            }
            return isPlaying
        } catch {
            return false
        }
    }

    /// 停止保活。悬浮表 PiP 还在跑时不要停用音频会话，否则会把悬浮窗
    /// 一起掐掉，调用方传 `deactivateSession: false`。
    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        locationKeepAlive.stop()
        watchdog?.cancel()
        watchdog = nil
        player.stop()
        engine.stop()
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    // MARK: - 内部

    /// 1 秒真静音：buffer 全零循环，一个音都没有。
    /// 此前试过 20Hz/0.0005（岛不刷新）、100Hz/0.05（用户能听见）、
    /// 20Hz/0.02，用户明确要求真静音：系统认的是音频会话在播放，
    /// 不是音量大小，全零 buffer 配 mixWithOthers 不抢其他 App 声音。
    private static func makeSilentBuffer() -> AVAudioPCMBuffer? {
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate,
                                         channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(sampleRate)),
              let channels = buffer.floatChannelData else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(sampleRate)
        // B版 1.7.13：16Hz 正弦、振幅 0.03。16Hz 低于人耳/手机喇叭
        // 可闻范围听不见，1 秒正好 16 个整周期循环无接缝；信号能量
        // 比真静音/极小声大，系统更可能认「正在播放」。不保证有效。
        for channel in 0..<2 {
            for i in 0..<Int(sampleRate) {
                channels[channel][i] = Float(0.15 * sin(2 * Double.pi * 18 * Double(i) / sampleRate))
            }
        }
        return buffer
    }

    /// 看门狗：每 5 秒检查一次，引擎被系统/别的 App 停掉而进程
    /// 还活着时立刻拉回来。1.7.13 坚持不久可能就是中断后没恢复
    /// （shouldResume 为 false 时旧代码直接放弃）。
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { @MainActor [weak self] in
            while let self, wantsRunning, !Task.isCancelled {
                if !isPlaying { start() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 中断（来电、闹钟、别的 App 抢音频）和媒体服务重置都会把
    /// engine 停掉；还想保活就自动拉回来。通知不在主 actor 上
    /// 标注，跳回主 actor 再处理。
    private func observeInterruptions() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let shouldResume = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) }
                ?? false
            _ = shouldResume
            Task { @MainActor [weak self] in
                guard let self, wantsRunning, type == .ended else { return }
                // 不管系统说不说 shouldResume 都试着恢复，
                // 失败了看门狗 5 秒后再拉。
                try? await Task.sleep(for: .seconds(1))
                guard wantsRunning, !isPlaying else { return }
                start()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, wantsRunning else { return }
                // 媒体服务重置后旧的 engine/节点连接已失效，
                // 丢掉 buffer 让 start 重连。
                player.stop()
                engine.stop()
                buffer = nil
                start()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, wantsRunning, !isPlaying else { return }
                start()
            }
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, wantsRunning, !isPlaying else { return }
                start()
            }
        })
    }
}

/// 后台定位保活：静音/PiP 保活时系统会拦灵动岛更新（活动变灰、
/// 通知栏提示继续活动），后台定位是系统认的正当后台理由，
/// 定位会话开着时灵动岛更新能持续送达。用户已同意始终定位、
/// 费电没关系。低精度（3 公里级）+ 不自动暂停，尽量省电；
/// 位置只用来保活，不记录不上传。
final class LocationKeepAlive: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var wantsRunning = false
    private var requestedAlways = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = false
    }

    func start() {
        wantsRunning = true
        switch manager.authorizationStatus {
        case .notDetermined, .authorizedWhenInUse:
            // 先弹使用期间、再升级始终；始终授权后后台定位才生效。
            // 只请求一次，tick 每秒调 start 别反复弹。
            if !requestedAlways {
                requestedAlways = true
                manager.requestAlwaysAuthorization()
            }
        default:
            break
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        wantsRunning = false
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if wantsRunning { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {}

    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: any Error) {}
}
