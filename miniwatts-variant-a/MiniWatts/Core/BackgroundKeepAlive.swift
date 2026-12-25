import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// A版 1.7.12：看不见的微型画中画保活（VideoCall 小窗 300x0.1pt）。
///
/// 与 1.7.6 失败版的区别（这次认真做对）：
/// 1. 源视图真实挂在 RootView 层级里、居中、alpha=1（只是透明无内容，
///    App 内看不见），系统能找到源帧；不在层级/alpha 太低都会启动失败。
/// 2. 内容尺寸 preferredContentSize = 300x0.1，窗口压成一条看不见的线。
/// 3. 前台 .active 就启动（不等切后台），启动失败/系统说还不能开时
///    0.5/1/2/4 秒重试；canStartPictureInPictureAutomaticallyFromInline
///    打开作兜底，切后台时系统自动开。
/// 4. controller/contentVC/源视图全程强引用不释放，delegate 回调
///    失败后若还想保活且在前台，自动重建重试。
/// 5. Info.plist 后台模式 audio+voip（VideoCall 类 PiP 的正规声明）。
/// 不保证有效，等实测回主页岛刷不刷新、看不看得见小窗。
@MainActor
final class BackgroundKeepAlive {
    /// 源视图：挂在 RootView 背景居中，透明无内容。
    let sourceView = UIView()
    private var contentViewController: AVPictureInPictureVideoCallViewController?
    private var controller: AVPictureInPictureController?
    private var proxy: Proxy?
    private var wantsRunning = false
    private var retryCount = 0

    var isPlaying: Bool {
        controller?.isPictureInPictureActive ?? false
    }

    init() {
        sourceView.backgroundColor = .clear
        sourceView.isUserInteractionEnabled = false
    }

    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        if isPlaying { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            return false
        }
        // 源视图还没进窗口层级时系统开不了，等重试。
        guard sourceView.window != nil else {
            scheduleRetry()
            return false
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            scheduleRetry()
            return false
        }
        let controller = makeController()
        guard let controller else { return false }
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            retryCount = 0
        } else {
            // 还不能开：靠自动启动兜底 + 前台重试。
            scheduleRetry()
        }
        return isPlaying
    }

    func stop(deactivateSession: Bool = true) {
        wantsRunning = false
        retryCount = 0
        controller?.stopPictureInPicture()
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func makeController() -> AVPictureInPictureController? {
        if let controller { return controller }
        let content = AVPictureInPictureVideoCallViewController()
        content.preferredContentSize = CGSize(width: 300, height: 0.1)
        content.view.backgroundColor = .black
        let black = UIView()
        black.backgroundColor = .black
        black.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(black)
        NSLayoutConstraint.activate([
            black.leadingAnchor.constraint(equalTo: content.view.leadingAnchor),
            black.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),
            black.topAnchor.constraint(equalTo: content.view.topAnchor),
            black.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
        ])
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: content)
        let controller = AVPictureInPictureController(contentSource: source)
        let proxy = Proxy(owner: self)
        controller.delegate = proxy
        self.contentViewController = content
        self.controller = controller
        self.proxy = proxy
        return controller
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
        // 启动失败丢掉旧 controller，下次 start 重建。
        controller = nil
        contentViewController = nil
        proxy = nil
        if wantsRunning { scheduleRetry() }
    }

    fileprivate func didStop() {
        if wantsRunning,
           UIApplication.shared.applicationState == .active {
            scheduleRetry()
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

/// 把源视图挂进 SwiftUI 层级（居中、透明、不可点）。
struct HiddenPiPStage: UIViewRepresentable {
    let keepAlive: BackgroundKeepAlive
    func makeUIView(context: Context) -> UIView { keepAlive.sourceView }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
