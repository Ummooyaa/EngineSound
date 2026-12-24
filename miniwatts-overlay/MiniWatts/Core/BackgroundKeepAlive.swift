import AVFoundation
import AVKit
import UIKit

/// Muse改：后台保活，微型画中画版。上一版靠循环静音音频保活，用户实测
/// 灵动岛刷新明显比悬浮窗慢（音频保活下系统给的运行时间打折），换成
/// 视频通话型画中画：`ContentSource(activeVideoCallSourceView:contentViewController:)` 的源视图
/// 压到 300×0.1pt、全透明，窗口小到看不见（参考 Yoroin/GlobalRefresh-PiP
/// 的做法），但系统按「正在视频通话」对待，进程不被挂起，PowerMonitor
/// 的 tick 全速跑，灵动岛网速/温度和悬浮窗一样快。
///
/// 文件名仍叫 BackgroundKeepAlive 是为了 overlay 覆盖推送时不用删旧文件；
/// 静音音频代码已全部移除，不会两套一起跑。
///
/// 前提：Info.plist 的 UIBackgroundModes 要有 `voip`（视频通话型 PiP 的
/// 要求）加原有的 `audio`。音频会话仍是 `.playback` + `.mixWithOthers`，
/// 不抢抖音/音乐/蓝牙的声音，我们这边没有任何声音。
@MainActor
final class PiPKeepAlive {
    /// PiP 真正开起来时回调。RootView 用它把可能已暂停的 tick 重新拉起：
    /// 保活若是重试后才成功，`monitor.pause()` 可能已经执行过了。
    var onStarted: (() -> Void)?

    private var controller: AVPictureInPictureController?
    private var proxy: Proxy?
    /// PiP 窗口内容的宿主。窗口尺寸由它的 preferredContentSize 决定，
    /// 压到 300×0.1pt 就是看不见的微型窗。
    private var contentViewController: AVPictureInPictureVideoCallViewController?
    /// 挂在 key window 上的透明源视图（activeVideoCallSourceView）：
    /// 系统拿它当开窗动画的起点和回 App 的落点。必须在视图层级里、
    /// 尺寸非零系统才肯开窗；0.1pt 高、背景全透明，肉眼看不见。
    private let sourceView = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 0.1))

    private var wantsRunning = false
    private var isStarting = false
    private var lastAttempt: Date = .distantPast
    private var consecutiveFailures = 0
    private var retryTask: Task<Void, Never>?

    /// 窗口已开或正在开。RootView 的 tick 自愈靠它判断要不要重新拉起。
    var isRunning: Bool {
        isStarting || (controller?.isPictureInPictureActive ?? false)
    }

    init() {
        sourceView.backgroundColor = .clear
        sourceView.isUserInteractionEnabled = false
        sourceView.isOpaque = false
    }

    /// 提前把源视图挂上 window、建好 controller，并设置「切后台自动开窗」。
    /// 前台就备好是关键：等 .background 才建，源视图还没完成布局，
    /// `isPictureInPicturePossible` 为 false，手动开窗会被系统默默拒绝，
    /// 只剩自动开窗这一条路。重复调用安全。
    func prepare(autoStart: Bool) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        attachViewsIfNeeded()
        let controller = makeController()
        controller?.canStartPictureInPictureAutomaticallyFromInline = autoStart
    }

    /// 启动微型画中画保活。重复调用安全（tick 每秒自愈会调，内部节流）；
    /// 返回窗口是否已开或已成功发出开窗请求。
    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        if isRunning { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return false }
        // 失败重试节流：两次开窗尝试至少隔 5 秒，连续失败 5 次就放弃，
        // 等下次回前台再来，免得和系统或其他 App 的 PiP 来回打架。
        let now = Date.now
        guard now.timeIntervalSince(lastAttempt) >= 5, consecutiveFailures < 5 else {
            return false
        }
        lastAttempt = now
        attachViewsIfNeeded()
        guard let controller = makeController() else {
            scheduleRetry()
            return false
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            consecutiveFailures += 1
            scheduleRetry()
            return false
        }
        // 系统说开不了时硬开只会得到沉默（无窗口、无回调），不如记一次
        // 失败走重试；切后台时还有 canStartAutomaticallyFromInline 兜底。
        guard controller.isPictureInPicturePossible else {
            consecutiveFailures += 1
            scheduleRetry()
            return false
        }
        isStarting = true
        controller.startPictureInPicture()
        // 开窗请求被接受却迟迟不确认时别一直卡在 starting：
        // 6 秒没等到 didStart 就按失败处理，走重试。
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, isStarting, wantsRunning else { return }
            isStarting = false
            consecutiveFailures += 1
            scheduleRetry()
        }
        return true
    }

    /// 停止保活。悬浮表 PiP 还在跑时不要停用音频会话，否则会把悬浮窗
    /// 一起掐掉，调用方传 `deactivateSession: false`。
    /// 不动 canStartAutomaticallyFromInline：回前台停窗后还要靠它在下次
    /// 切后台时自动开窗，开关由 RootView 调 prepare(autoStart:) 管。
    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        isStarting = false
        consecutiveFailures = 0
        retryTask?.cancel()
        retryTask = nil
        controller?.stopPictureInPicture()
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    // MARK: - 内部

    private func makeController() -> AVPictureInPictureController? {
        if let controller { return controller }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return nil }
        let proxy = Proxy(owner: self)
        let contentViewController = AVPictureInPictureVideoCallViewController()
        contentViewController.preferredContentSize = CGSize(width: 300, height: 0.1)
        contentViewController.view.backgroundColor = .clear
        contentViewController.view.isOpaque = false
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: contentViewController)
        let controller = AVPictureInPictureController(contentSource: source)
        self.contentViewController = contentViewController
        controller.delegate = proxy
        self.controller = controller
        self.proxy = proxy
        return controller
    }

    /// 源视图必须在当前 key window 的层级里。窗口可能换（场景重连），
    /// 每次 prepare/start 都核对；PiP 正在开时不搬动，免得把窗口弄没。
    private func attachViewsIfNeeded() {
        guard !(controller?.isPictureInPictureActive ?? false) else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        guard let window else { return }
        if sourceView.superview !== window {
            sourceView.removeFromSuperview()
            sourceView.frame = CGRect(x: 0, y: 0, width: 300, height: 0.1)
            window.addSubview(sourceView)
        }
    }

    /// 失败/被系统关窗后延迟重试。只在仍想保活、且 App 还在后台时重试：
    /// 回前台的关窗是正常流程，不该在前台把窗口又开起来。
    private func scheduleRetry() {
        guard wantsRunning, consecutiveFailures < 5, retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self else { return }
            retryTask = nil
            guard wantsRunning,
                  UIApplication.shared.applicationState == .background else { return }
            start()
        }
    }

    fileprivate func didStart() {
        isStarting = false
        consecutiveFailures = 0
        retryTask?.cancel()
        retryTask = nil
        onStarted?()
    }

    fileprivate func didStop() {
        isStarting = false
        // 后台被系统关窗（比如别的 App 抢了 PiP）就重试；
        // 回前台关窗时 applicationState 不是 .background，不会误触发。
        if wantsRunning, UIApplication.shared.applicationState == .background {
            consecutiveFailures += 1
            scheduleRetry()
        }
    }

    fileprivate func didFail() {
        isStarting = false
        consecutiveFailures += 1
        scheduleRetry()
    }

    /// AVKit 回调不在主 actor 上标注，但实际在主线程到达，
    /// 与 FloatingMeterController 一样用 assumeIsolated 接。
    private final class Proxy: NSObject, AVPictureInPictureControllerDelegate {
        private weak var owner: PiPKeepAlive?

        init(owner: PiPKeepAlive) {
            self.owner = owner
        }

        nonisolated func pictureInPictureControllerDidStartPictureInPicture(
            _ controller: AVPictureInPictureController
        ) {
            MainActor.assumeIsolated { owner?.didStart() }
        }

        nonisolated func pictureInPictureControllerDidStopPictureInPicture(
            _ controller: AVPictureInPictureController
        ) {
            MainActor.assumeIsolated { owner?.didStop() }
        }

        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            failedToStartPictureInPictureWithError error: any Error
        ) {
            MainActor.assumeIsolated { owner?.didFail() }
        }

        /// 点窗口的还原按钮回 App 时没有界面要恢复，直接确认即可。
        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
                completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }
}
