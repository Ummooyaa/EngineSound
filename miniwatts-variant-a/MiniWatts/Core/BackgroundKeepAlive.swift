import AVFoundation
import CoreLocation
import AVKit
import CoreMedia
import SwiftUI
import UIKit

/// A版 1.7.14：一条缝画中画保活（采样缓冲 PiP，320x18 黑帧）。
///
/// 1.7.12 用视频通话型 PiP（VideoCall + 300x0.1）：实测能开成一条缝，
/// 但过会儿自己停，按钮重现，回桌面灵动岛也没了。视频通话型 PiP
/// 没有真实通话/视频源，系统不认它能长期保活。
///
/// 这版换回 MiniWatts 原悬浮表同款路径——AVSampleBufferDisplayLayer
/// 采样缓冲 PiP。原悬浮表实测开着时灵动岛能一直刷新，这是本 App
/// 里唯一被实测证明能保活的 PiP 方式。区别只是帧做成 320x18 的
/// 黑色一条缝、每秒喂一帧，窗口压到最小、几乎看不见。
/// 音频会话与原悬浮表一致：.playback + .mixWithOthers，不抢声音。
/// 不保证有效，等实测：回主页岛刷不刷新、一条缝碍不碍眼、多久停。
@MainActor
final class BackgroundKeepAlive {
    /// 源视图：layer 就是采样缓冲显示层，挂 RootView 层级（16x9、
    /// opacity 0.02，与原悬浮表 FloatingMeterStage 同款挂法）。
    let sourceView = StageView()
    private var controller: AVPictureInPictureController?
    private var proxy: Proxy?
    private var wantsRunning = false
    private let locationKeepAlive = LocationKeepAlive()
    private var retryCount = 0
    private var frameTask: Task<Void, Never>?
    private var lastStartRequest = Date.distantPast

    /// 一条缝的帧尺寸。太极端（300x0.1）系统会停，320x18 是
    /// 还能算正常视频比例的下限附近。
    private static let frameSize = CGSize(width: 320, height: 18)

    var isPlaying: Bool {
        controller?.isPictureInPictureActive ?? false
    }

    init() {
        sourceView.displayLayer.videoGravity = .resizeAspect
        sourceView.isUserInteractionEnabled = false
    }

    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        locationKeepAlive.start()
        startFrameLoop()
        if isPlaying { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            return false
        }
        guard sourceView.window != nil else {
            scheduleRetry()
            return false
        }
        // 先喂一帧，isPictureInPicturePossible 才可能为真
        // （原悬浮表同理：没帧系统不开窗）。
        paintFrame()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            scheduleRetry()
            return false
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
        locationKeepAlive.stop()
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
            sampleBufferDisplayLayer: sourceView.displayLayer,
            playbackDelegate: proxy)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = proxy
        controller.requiresLinearPlayback = true
        // 与原悬浮表一致：去掉播放/暂停等控制按钮。
        let selector = NSSelectorFromString("setControlsStyle:")
        if controller.responds(to: selector) {
            controller.setValue(1, forKey: "controlsStyle")
        }
        self.controller = controller
        self.proxy = proxy
        return controller
    }

    /// 每秒喂一帧黑帧。PiP 活着时进程不挂起，这个循环就一直跑；
    /// 帧不断，系统才认它在播放、不会把窗口收掉。
    private func startFrameLoop() {
        guard frameTask == nil else { return }
        frameTask = Task { @MainActor [weak self] in
            while let self, wantsRunning, !Task.isCancelled {
                paintFrame()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func paintFrame() {
        guard let sample = Self.makeBlackSample(size: Self.frameSize) else { return }
        let renderer = sourceView.displayLayer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    private static func makeBlackSample(size: CGSize) -> CMSampleBuffer? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Int(size.width),
            kCVPixelBufferHeightKey: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                                  kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: buffer,
                                                           formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                       imageBuffer: buffer,
                                                       formatDescription: format,
                                                       sampleTiming: &timing,
                                                       sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let entry = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(entry,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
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
        // 被系统收掉就重试（前台后台都试）；用户手动关一条缝
        // 也会被拉回来——这版就是要它一直保活，关保活走设置开关。
        if wantsRunning { scheduleRetry() }
    }

    /// layer 即采样缓冲显示层的源视图。
    final class StageView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var displayLayer: AVSampleBufferDisplayLayer {
            layer as! AVSampleBufferDisplayLayer
        }
    }

    private final class Proxy: NSObject, AVPictureInPictureControllerDelegate,
                               AVPictureInPictureSampleBufferPlaybackDelegate {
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

        // 一条缝是直播不是播放：永远在播、不可暂停、不可拖动。
        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            setPlaying playing: Bool) {}

        nonisolated func pictureInPictureControllerTimeRangeForPlayback(
            _ controller: AVPictureInPictureController) -> CMTimeRange {
            CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
        }

        nonisolated func pictureInPictureControllerIsPlaybackPaused(
            _ controller: AVPictureInPictureController) -> Bool {
            false
        }

        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

        nonisolated func pictureInPictureController(
            _ controller: AVPictureInPictureController,
            skipByInterval skipInterval: CMTime,
            completion completionHandler: @escaping () -> Void) {
            completionHandler()
        }

        nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
            _ controller: AVPictureInPictureController) -> Bool {
            false
        }
    }
}

/// 把源视图挂进 SwiftUI 层级（16x9、近透明、不可点，
/// 与原悬浮表 FloatingMeterStage 同款）。
struct HiddenPiPStage: UIViewRepresentable {
    let keepAlive: BackgroundKeepAlive
    func makeUIView(context: Context) -> UIView { keepAlive.sourceView }
    func updateUIView(_ uiView: UIView, context: Context) {}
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
