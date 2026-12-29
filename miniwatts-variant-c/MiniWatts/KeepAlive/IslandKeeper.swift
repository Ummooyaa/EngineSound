import UIKit

/// Muse改：灵动岛的总管，跟进程同寿命。
///
/// 以前保活、实时活动控制器都是 RootView 的 @State，tick 回调在视图的
/// `.task` 里装。快捷指令在后台冷启动 App 时没有界面，这些全都不存在。
/// 现在挪到这里，由 `MiniWattsApp.init` 装好。
final class IslandKeeper {
    static let shared = IslandKeeper()

    let widgets = WidgetPublisher()
    private let liveActivity = ChargeActivityController()
    private let keepAlive = BackgroundKeepAlive()
    private let location = LocationKeepAlive()
    private var monitor: PowerMonitor?
    private var floatingMeter: FloatingMeterController?
    private var lastTick: Date?

    private init() {}

    func attach(monitor: PowerMonitor, floatingMeter: FloatingMeterController) {
        self.monitor = monitor
        self.floatingMeter = floatingMeter
        monitor.onTick = { [weak self] snapshot in
            self?.tick(snapshot)
        }
    }

    /// 要不要保活。
    var wantsKeepAlive: Bool {
        guard let monitor else { return false }
        return monitor.keepsAliveInBackground && monitor.showsLiveActivityWhileCharging
    }

    /// 按当前设置开或关静音。悬浮表开着时它自己就能保活，不叠静音。
    func applyKeepAlive() {
        let floating = floatingMeter?.isRunning ?? false
        if wantsKeepAlive, monitor?.usesLocationKeepAlive == true {
            location.start()
        } else {
            location.stop()
        }
        if !wantsKeepAlive {
            keepAlive.stop(deactivateSession: !floating)
        } else if !floating {
            keepAlive.start()
        }
    }

    func enterForeground() {
        lastTick = nil
        applyKeepAlive()
        // 系统给实时活动的寿命有限（约 8 小时），趁在前台换个新的。
        liveActivity.renewIfOld()
    }

    /// 快捷指令入口：后台拉起静音，并重新建岛。
    func revive() async {
        KeepAliveLog.add("快捷指令唤醒")
        guard let monitor else { return }
        applyKeepAlive()
        // 先同步建好岛再返回，返回以后系统随时可能挂起进程。
        let snapshot = await monitor.readNow()
        sync(snapshot, canStart: true, force: true)
        lastTick = nil
        monitor.start()
    }

    private func tick(_ snapshot: PowerSnapshot) {
        guard let monitor, let floatingMeter else { return }
        if let lastTick, wantsKeepAlive {
            let gap = snapshot.date.timeIntervalSince(lastTick)
            if gap > 8 { KeepAliveLog.add("进程曾被挂起约 \(Int(gap)) 秒") }
        }
        lastTick = snapshot.date

        floatingMeter.render(snapshot: snapshot,
                             thermalState: monitor.thermal.state,
                             temperatureUnit: monitor.temperatureUnit)
        sync(snapshot,
             canStart: UIApplication.shared.applicationState == .active,
             force: false)
        widgets.publish(ChargeReading(snapshot), lastSession: monitor.sessions.first)

        // 自愈：前后台都查（悬浮表关闭时会停掉音频会话）。
        if wantsKeepAlive, !floatingMeter.isRunning, !keepAlive.isPlaying {
            keepAlive.start()
        }
    }

    private func sync(_ snapshot: PowerSnapshot, canStart: Bool, force: Bool) {
        guard let monitor else { return }
        liveActivity.sync(snapshot,
                          selectedMetric: monitor.liveActivityMetric,
                          leftMetric: monitor.liveActivityLeftMetric,
                          leftAutoSwitch: monitor.liveActivityLeftAutoSwitch,
                          rightMetrics: monitor.liveActivityRotateMetrics,
                          always: monitor.showsLiveActivityAlways,
                          temperatureUnit: monitor.temperatureUnit,
                          enabled: monitor.showsLiveActivityWhileCharging,
                          canStart: canStart,
                          force: force)
    }
}
