import AVFoundation
import AVKit
import BackgroundTasks
import CoreLocation
import SwiftUI
import UIKit

/// 1.7.19：8 种保活方式设置里单选切换，默认零点一画中画隐藏。
/// 切换只换保活手段，不碰灵动岛活动本身，岛不因切换消失。
enum KeepAliveMode: String, CaseIterable, Identifiable {
    case pipHidden
    case silentLoop
    case continuousLocation
    case tinyVolume
    case continuedProcessing
    case scheduledWake
    case downloadChain
    case significantLocation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pipHidden: return "零点一画中画隐藏"
        case .silentLoop: return "全零静音循环"
        case .continuousLocation: return "持续定位保活"
        case .tinyVolume: return "小音量抖动音频"
        case .continuedProcessing: return "系统持续处理任务"
        case .scheduledWake: return "定时唤醒兜底"
        case .downloadChain: return "后台慢速下载链"
        case .significantLocation: return "显著位置变化复活"
        }
    }

    var detail: String {
        switch self {
        case .pipHidden:
            return "开一个零点一大小的视频通话画中画，三十帧更新，几乎看不见。参考开源高刷悬浮窗的做法。缺点：个别情况系统可能收掉小窗，岛跟着停。"
        case .silentLoop:
            return "循环播放一秒全零静音，完全听不见。缺点：系统可能判定没在真播声音，过一会儿挂起，岛数字冻住。"
        case .continuousLocation:
            return "持续低精度定位让系统别挂起，不记录不上传。缺点：费电，要始终定位权限，状态栏有定位箭头。"
        case .tinyVolume:
            return "循环播放零点零一音量的微弱声音，系统认它在播。缺点：安静环境可能听见一点，费电。"
        case .continuedProcessing:
            return "用新系统持续处理任务，系统岛显示进度保活。缺点：占一个岛位，可能和瓦数岛抢位置，要一直报进度。"
        case .scheduledWake:
            return "系统约十五分钟唤醒一次三十秒，掉后台后拉回来。缺点：不是连续保活，岛数字会断续更新。"
        case .downloadChain:
            return "后台一段段慢速下载，下载完系统唤醒再下下一段。缺点：费流量，上滑杀掉就取消，系统可能延迟。"
        case .significantLocation:
            return "移动约五百米时系统唤醒被杀的程序。缺点：坐着不动不触发，只作复活兜底，要始终定位。"
        }
    }
}

/// 保活管理器：同一时间只跑选中的一种，切换先停旧的再开新的。
/// 灵动岛活动由 ChargeActivityController 独立管理，这里绝不结束岛。
@MainActor
final class BackgroundKeepAlive: NSObject {
    let sourceView = UIView()
    private let contentView = UIView()
    private let contentViewController = AVPictureInPictureVideoCallViewController()
    private var controller: AVPictureInPictureController?
    private var proxy: Proxy?
    private var wantsRunning = false
    private(set) var mode: KeepAliveMode = .pipHidden
    private var retryCount = 0
    private var frameTask: Task<Void, Never>?
    private var lastStartRequest = Date.distantPast
    private var frameToggle = false

    private var audioPlayer: AVAudioPlayer?
    private var locationManager: CLLocationManager?
    private var downloadSession: URLSession?
    private var downloadDelegate: DownloadDelegate?
    private var registeredTasks = false

    /// 当前保活手段是否真在跑（画中画看窗口，其余看开关状态）。
    var isPlaying: Bool {
        guard wantsRunning else { return false }
        switch mode {
        case .pipHidden:
            return controller?.isPictureInPictureActive ?? false
        case .silentLoop, .tinyVolume:
            return audioPlayer?.isPlaying ?? false
        case .continuousLocation, .significantLocation:
            return locationManager != nil
        case .continuedProcessing, .scheduledWake, .downloadChain:
            return true
        }
    }

    override init() {
        super.init()
        sourceView.isUserInteractionEnabled = false
        sourceView.backgroundColor = UIColor.white.withAlphaComponent(0.01)
        contentView.isUserInteractionEnabled = false
        contentView.backgroundColor = UIColor.white.withAlphaComponent(0.01)
        contentView.frame = CGRect(x: 0, y: 0, width: 0.1, height: 0.1)
        contentViewController.view = contentView
        contentViewController.preferredContentSize = CGSize(width: 0.1, height: 0.1)
    }

    @discardableResult
    func start(mode newMode: KeepAliveMode) -> Bool {
        if wantsRunning, mode != newMode {
            // 切换保活：只停旧手段，不停岛、不暂停读数。
            stopCurrent(deactivateSession: false)
        }
        mode = newMode
        wantsRunning = true
        switch mode {
        case .pipHidden: return startPiP()
        case .silentLoop: return startAudio(tinyVolume: false)
        case .tinyVolume: return startAudio(tinyVolume: true)
        case .continuousLocation: return startLocation(significantOnly: false)
        case .significantLocation: return startLocation(significantOnly: true)
        case .continuedProcessing: return startContinuedProcessing()
        case .scheduledWake: return startScheduledWake()
        case .downloadChain: return startDownloadChain()
        }
    }

    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        stopCurrent(deactivateSession: deactivateSession)
    }

    private func stopCurrent(deactivateSession: Bool) {
        retryCount = 0
        frameTask?.cancel()
        frameTask = nil
        controller?.stopPictureInPicture()
        audioPlayer?.stop()
        audioPlayer = nil
        locationManager?.stopUpdatingLocation()
        locationManager?.stopMonitoringSignificantLocationChanges()
        locationManager = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    // MARK: - 零点一画中画隐藏

    private func startPiP() -> Bool {
        startFrameLoop()
        if isPlaying { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return false }
        guard sourceView.window != nil else {
            scheduleRetry()
            return false
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .videoChat,
                                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            do {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
            } catch {
                scheduleRetry()
                return false
            }
        }
        guard let controller = makeController() else { return false }
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        if controller.isPictureInPicturePossible {
            guard Date.now.timeIntervalSince(lastStartRequest) > 3 else { return isPlaying }
            lastStartRequest = .now
            controller.startPictureInPicture()
            retryCount = 0
        } else {
            scheduleRetry()
        }
        return isPlaying
    }

    private func makeController() -> AVPictureInPictureController? {
        if let controller { return controller }
        let proxy = Proxy(owner: self)
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: contentViewController)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = proxy
        self.controller = controller
        self.proxy = proxy
        return controller
    }

    /// 约三十帧交替内容颜色，保证真实变化帧，系统才认它在活动。
    private func startFrameLoop() {
        guard frameTask == nil else { return }
        frameTask = Task { @MainActor [weak self] in
            while let self, wantsRunning, mode == .pipHidden, !Task.isCancelled {
                frameToggle.toggle()
                contentView.backgroundColor = (frameToggle ? UIColor.white : UIColor.black)
                    .withAlphaComponent(0.01)
                sourceView.backgroundColor = contentView.backgroundColor
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func scheduleRetry() {
        guard wantsRunning, mode == .pipHidden, retryCount < 6 else { return }
        retryCount += 1
        let delay = [0.5, 1.0, 2.0, 4.0, 4.0, 4.0][retryCount - 1]
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, wantsRunning, mode == .pipHidden, !isPlaying else { return }
            startPiP()
        }
    }

    fileprivate func didFail() {
        controller = nil
        proxy = nil
        if wantsRunning, mode == .pipHidden { scheduleRetry() }
    }

    fileprivate func didStop() {
        if wantsRunning, mode == .pipHidden { scheduleRetry() }
    }

    // MARK: - 静音 / 小音量音频

    private func startAudio(tinyVolume: Bool) -> Bool {
        if audioPlayer?.isPlaying == true { return true }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.makeToneData(tinyVolume: tinyVolume))
            player.numberOfLoops = -1
            player.volume = tinyVolume ? 0.01 : 0
            player.prepareToPlay()
            audioPlayer = player
            return player.play()
        } catch {
            return false
        }
    }

    /// 一秒波形文件数据：全零静音，或微弱正弦波。
    private static func makeToneData(tinyVolume: Bool) -> Data {
        let sampleRate = 44100
        let frames = sampleRate
        var data = Data()
        func appendLE32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func appendLE16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        let byteCount = frames * 2
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE32(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        appendLE32(16)
        appendLE16(1)
        appendLE16(1)
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(sampleRate * 2))
        appendLE16(2)
        appendLE16(16)
        data.append(contentsOf: Array("data".utf8))
        appendLE32(UInt32(byteCount))
        for i in 0..<frames {
            let sample: Int16 = tinyVolume
                ? Int16(6000 * sin(2 * Double.pi * 440 * Double(i) / Double(sampleRate)))
                : 0
            appendLE16(UInt16(bitPattern: sample))
        }
        return data
    }

    // MARK: - 定位

    private func startLocation(significantOnly: Bool) -> Bool {
        if locationManager != nil { return true }
        let manager = CLLocationManager()
        manager.delegate = self
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = kCLDistanceFilterNone
        locationManager = manager
        manager.requestAlwaysAuthorization()
        if significantOnly {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.startUpdatingLocation()
        }
        return true
    }

    // MARK: - 系统后台任务

    private static let continuedID = "org.zhaohe.MiniWatts.continued"
    private static let refreshID = "org.zhaohe.MiniWatts.refresh"
    private static let processingID = "org.zhaohe.MiniWatts.processing"

    private func registerTasksIfNeeded() {
        guard !registeredTasks else { return }
        registeredTasks = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID,
                                        using: nil) { [weak self] task in
            self?.handleWakeTask(task)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingID,
                                        using: nil) { [weak self] task in
            self?.handleWakeTask(task)
        }
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.continuedID,
                                            using: nil) { [weak self] task in
                self?.handleContinuedTask(task)
            }
        }
    }

    private func startContinuedProcessing() -> Bool {
        registerTasksIfNeeded()
        guard #available(iOS 26.0, *) else { return false }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.continuedID,
            title: "瓦数保活",
            subtitle: "灵动岛持续更新")
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            return false
        }
    }

    private func handleContinuedTask(_ task: BGTask) {
        guard #available(iOS 26.0, *),
              let continued = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        continued.progress.totalUnitCount = 100
        continued.expirationHandler = { continued.setTaskCompleted(success: false) }
        Task { @MainActor [weak self] in
            var done: Int64 = 0
            while let self, wantsRunning, mode == .continuedProcessing, done < 100 {
                done += 1
                continued.progress.completedUnitCount = done
                try? await Task.sleep(for: .seconds(30))
            }
            continued.setTaskCompleted(success: true)
        }
    }

    private func startScheduledWake() -> Bool {
        registerTasksIfNeeded()
        let refresh = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        let processing = BGProcessingTaskRequest(identifier: Self.processingID)
        processing.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        processing.requiresNetworkConnectivity = false
        processing.requiresExternalPower = false
        var ok = false
        do { try BGTaskScheduler.shared.submit(refresh); ok = true } catch {}
        do { try BGTaskScheduler.shared.submit(processing); ok = true } catch {}
        return ok
    }

    private func handleWakeTask(_ task: BGTask) {
        // 被系统唤醒后重新排下一次，并给岛一次更新机会。
        if wantsRunning, mode == .scheduledWake {
            _ = startScheduledWake()
        }
        task.expirationHandler = { task.setTaskCompleted(success: false) }
        task.setTaskCompleted(success: true)
    }

    // MARK: - 后台下载链

    private func startDownloadChain() -> Bool {
        if downloadSession != nil { return true }
        let config = URLSessionConfiguration.background(
            withIdentifier: "org.zhaohe.MiniWatts.download")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        let delegate = DownloadDelegate(owner: self)
        let session = URLSession(configuration: config, delegate: delegate,
                                 delegateQueue: nil)
        downloadDelegate = delegate
        downloadSession = session
        enqueueDownload(on: session)
        return true
    }

    fileprivate func enqueueDownload(on session: URLSession) {
        guard wantsRunning, mode == .downloadChain,
              let url = URL(string: "https://www.apple.com/robots.txt") else { return }
        session.downloadTask(with: url).resume()
    }

    fileprivate func downloadFinished() {
        guard let downloadSession else { return }
        // 一段下完立刻排下一段，形成链；间隔拉开省流量。
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, wantsRunning, mode == .downloadChain else { return }
            enqueueDownload(on: downloadSession)
        }
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
        private weak var owner: BackgroundKeepAlive?
        init(owner: BackgroundKeepAlive) { self.owner = owner }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            Task { @MainActor [weak owner] in owner?.downloadFinished() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: (any Error)?) {
            if error != nil {
                Task { @MainActor [weak owner] in owner?.downloadFinished() }
            }
        }
    }

    private final class Proxy: NSObject, AVPictureInPictureControllerDelegate {
        private weak var owner: BackgroundKeepAlive?
        init(owner: BackgroundKeepAlive) { self.owner = owner }

        nonisolated func pictureInPictureControllerDidStartPictureInPicture(
            _ controller: AVPictureInPictureController) {}

        nonisolated func pictureInPictureControllerDidStopPictureInPicture(
            _ controller: AVPictureInPictureController) {
            MainActor.assumeIsolated { owner?.didStop() }
        }

        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            failedToStartPictureInPictureWithError error: any Error) {
            MainActor.assumeIsolated { owner?.didFail() }
        }

        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
            completionHandler: @escaping (Bool) -> Void) {
            completionHandler(true)
        }
    }
}

extension BackgroundKeepAlive: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {}
    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didFailWithError error: any Error) {}
}

/// 把源视图挂进层级（零点一大小、近透明、不可点）。
struct HiddenPiPStage: UIViewRepresentable {
    let keepAlive: BackgroundKeepAlive
    func makeUIView(context: Context) -> UIView { keepAlive.sourceView }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
