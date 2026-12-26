import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// C版 1.7.18：1x1 近透明视频通话型画中画保活，不用定位。
///
/// 参考全局高刷 C 模式：AVPictureInPictureVideoCallContentSource，
/// 内容视图 1x1、alpha 约 0.01、约 5fps 真实变化（黑白交替），
/// 几乎看不见、不挡屏幕。用户明确不喜欢定位，本版完全不请求
/// 定位权限、不启动定位保活。
///
/// 历史：1.7.12 视频通话型 PiP 300x0.1 无定位实测能开一条缝，
/// 但过会儿自己停、回桌面灵动岛消失。C 版更小更省电，保活
/// 只会更弱，不保证有效，等实测：能撑多久、岛刷不刷新/变灰。
@MainActor
final class BackgroundKeepAlive {
    /// 源视图：挂 RootView 层级（1x1、opacity 0.01、不可点）。
    /// 视频通话型 PiP 需要源视图在屏幕上系统才开窗。
    let sourceView = UIView()
    /// PiP 窗口里显示的内容视图：1x1 近透明，5fps 黑白交替
    /// 保证内容真实变化，系统才认它在活动。
    private let contentView = UIView()
    /// ContentSource 要的是 contentViewController，把 contentView 包一层。
    private let contentViewController = AVPictureInPictureVideoCallViewController()
    private var controller: AVPictureInPictureController?
    private var proxy: Proxy?
    private var wantsRunning = false
    private var retryCount = 0
    private var frameTask: Task<Void, Never>?
    private var lastStartRequest = Date.distantPast
    private var frameToggle = false

    var isPlaying: Bool {
        controller?.isPictureInPictureActive ?? false
    }

    init() {
        sourceView.isUserInteractionEnabled = false
        sourceView.backgroundColor = UIColor.white.withAlphaComponent(0.01)
        contentView.isUserInteractionEnabled = false
        contentView.backgroundColor = UIColor.white.withAlphaComponent(0.01)
        contentView.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        contentViewController.view = contentView
        contentViewController.preferredContentSize = CGSize(width: 1, height: 1)
    }

    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        startFrameLoop()
        if isPlaying { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            return false
        }
        guard sourceView.window != nil else {
            scheduleRetry()
            return false
        }
        // 视频通话型 PiP 配通话音频会话；mixWithOthers 不抢声音。
        // playAndRecord 失败（无麦克风权限等）时退回 playback，
        // 不让保活因为音频会话直接死掉。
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
            // tick 每秒自愈会反复调 start，启动中别重复发请求。
            guard Date.now.timeIntervalSince(lastStartRequest) > 3 else { return isPlaying }
            lastStartRequest = .now
            controller.startPictureInPicture()
            retryCount = 0
        } else {
            scheduleRetry()
        }
        return isPlaying
    }

    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        retryCount = 0
        frameTask?.cancel()
        frameTask = nil
        controller?.stopPictureInPicture()
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    // MARK: - 内部

    private func makeController() -> AVPictureInPictureController? {
        if let controller { return controller }
        let proxy = Proxy(owner: self)
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: contentViewController)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = proxy
        // 1x1：窗口压到最小。系统可能按最小尺寸放大，
        // 但内容近透明，放大也几乎看不见。
        controller.preferredContentSize = CGSize(width: 1, height: 1)
        self.controller = controller
        self.proxy = proxy
        return controller
    }

    /// 约 5fps 交替内容颜色，保证真实变化帧。
    /// PiP 活着时进程不挂起，这个循环就一直跑。
    private func startFrameLoop() {
        guard frameTask == nil else { return }
        frameTask = Task { @MainActor [weak self] in
            while let self, wantsRunning, !Task.isCancelled {
                frameToggle.toggle()
                contentView.backgroundColor = (frameToggle ? UIColor.white : UIColor.black)
                    .withAlphaComponent(0.01)
                sourceView.backgroundColor = contentView.backgroundColor
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func scheduleRetry() {
        guard wantsRunning, retryCount < 6 else { return }
        retryCount += 1
        let delay = [0.5, 1.0, 2.0, 4.0, 4.0, 4.0][retryCount - 1]
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, wantsRunning, !isPlaying else { return }
            start()
        }
    }

    fileprivate func didFail() {
        controller = nil
        proxy = nil
        if wantsRunning { scheduleRetry() }
    }

    fileprivate func didStop() {
        // 被系统收掉就重试；用户手动关小窗也会被拉回来——
        // 这版就是要它一直保活，关保活走设置开关。
        if wantsRunning { scheduleRetry() }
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

/// 把源视图挂进 SwiftUI 层级（1x1、近透明、不可点）。
struct HiddenPiPStage: UIViewRepresentable {
    let keepAlive: BackgroundKeepAlive
    func makeUIView(context: Context) -> UIView { keepAlive.sourceView }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
