import ActivityKit
import Foundation

/// Starts, feeds and ends the charging live activity.
///
/// Driven only by the app's own tick, so it only moves while the app runs. ActivityKit
/// will not start an activity from the background and there is no push channel (see
/// `ChargeActivityAttributes`). That shapes everything here:
/// - an activity is only ever started while the app is in front
/// - every update carries a stale date a little past the next expected update, so once
///   the app is suspended the Lock Screen marks the reading paused instead of passing
///   off an old number as live
/// - it ends when the charger comes out — which, if that happens while the app is
///   suspended, the app only learns on its next tick. The stale date covers the gap,
///   and the End button (`EndChargeActivityIntent`) lets the user close it meanwhile.
final class ChargeActivityController {
    private var activity: Activity<ChargeActivityAttributes>?
    private var adopted = false
    private var carriedAttributes: ChargeActivityAttributes?
    private static let bornKey = "liveActivityBorn"
    private static let renewAfter: TimeInterval = 4 * 3600
    private var lastSent: ChargeActivityContentState?
    private var lastSentAt: Date = .distantPast
    private var lastStartAttempt: Date = .distantPast
    private let networkSpeed = NetworkSpeedMonitor()
    private var lastDownloadSpeed: Double?
    /// Muse改：右侧轮换当前显示列表里第几个读数，以及下次切换时间。
    /// 用状态机而不是墙钟时间片，保证每个读数都真正送出去约 5 秒，
    /// 不会被更新节流吞掉。
    private var rightRotateIndex = 0
    private var nextRightRotateAt: Date = .distantPast
    private var lastRotateMetrics: [LiveActivityMetric] = []
    /// Muse改：瓦数平滑。原始瓦数每秒跳，用户嫌烦；显示瓦数每 5 秒
    /// 用这段时间平均值更新一次，右侧网速/温度仍 1 秒更新。
    private var displayWatts: Double?
    private var wattsSamples: [Double] = []
    private var wattsWindowStart: Date = .distantPast
    private var lastExternalConnected: Bool?

    /// How long past an update its reading still counts as current. Updates go out
    /// every few seconds; this tolerates a couple of missed ones and no more.
    /// Muse改 1.7.14/1.7.15：45 秒拉到 600 秒。实测回桌面岛直接
    /// 没了——进程被挂起超过 stale 时间后活动被系统收掉，后台又
    /// 不能重开活动。拉长过期时间，短暂挂起后岛还在、数字恢复
    /// 更新；代价是真挂起时旧数字多留一会儿。
    // 1.7.19 岛常驻修法：过期时间拉到 2 小时。C 版实测回主页岛没了，
    // 根因之一是挂起超过过期时间后系统收掉活动，后台又不能重开。
    // 拉长后短暂挂起/锁屏岛还在，保活恢复更新即续命。
    private static let staleAfter: TimeInterval = 7200
    /// Minimum spacing between updates.
    /// Muse改：5 秒降到 1 秒，跟 tick 同步，网速/温度每秒跳。
    /// 静音保活下 tick 在后台继续跑，岛刷新跟 tick 同步；
    /// 系统对实时活动更新有自己的预算，太频时会被系统合并，
    /// 那是上限，不是这里再加节流的理由。
    private static let minimumInterval: TimeInterval = 1.5
    /// Muse改：右侧轮换间隔，单独常量保持 5 秒，不跟更新节流一起变快，
    /// 免得读数闪得看不清。
    private static let rotateInterval: TimeInterval = 5
    /// An update goes out at least this often, if only to push the stale date forward.
    private static let maximumInterval: TimeInterval = 20
    /// After a refused start — too many activities, the user switched them off —
    /// wait this long before trying again rather than asking every second.
    private static let retryInterval: TimeInterval = 5

    func sync(_ snapshot: PowerSnapshot,
              selectedMetric: LiveActivityMetric,
              leftMetric: LiveActivityMetric,
              leftAutoSwitch: Bool,
              rightMetrics: [LiveActivityMetric],
              always: Bool,
              temperatureUnit: TemperatureDisplayUnit,
              enabled: Bool,
              canStart: Bool,
              force: Bool) {
        adoptExistingActivities()
        if let speed = networkSpeed.sample(now: snapshot.date) {
            lastDownloadSpeed = speed
        }
        var state = Self.contentState(from: snapshot,
                                      selectedMetric: selectedMetric,
                                      temperatureUnit: temperatureUnit)
        state.downloadBytesPerSecond = lastDownloadSpeed
        // Muse改：瓦数 5 秒平均平滑，插拔电立即重置用当前值。
        if let watts = state.reading.watts {
            let plugChanged = lastExternalConnected != nil
                && lastExternalConnected != snapshot.externalConnected
            if displayWatts == nil || plugChanged {
                displayWatts = watts
                wattsSamples = [watts]
                wattsWindowStart = state.date
            } else {
                wattsSamples.append(watts)
                if state.date.timeIntervalSince(wattsWindowStart) >= 5 {
                    displayWatts = wattsSamples.reduce(0, +) / Double(wattsSamples.count)
                    wattsSamples = [watts]
                    wattsWindowStart = state.date
                }
            }
            state.reading.watts = displayWatts
        } else {
            displayWatts = nil
            wattsSamples = []
        }
        lastExternalConnected = snapshot.externalConnected
        // Muse改：左侧自动切换。开时插电固定瓦数、不插电固定电池温度，
        // 覆盖手动选择。用 externalConnected（插电）而不是 isCharging：
        // 插着电充满/暂停充电时 isCharging 为 false，但用户要的仍是瓦数。
        // 有效 leftMetric 进 state，differs 比较它，插拔电即触发更新。
        state.leftMetric = leftAutoSwitch
            ? (snapshot.externalConnected ? .chargingPower : .batteryTemperature)
            : leftMetric
        // Muse改：右侧只看打勾列表，没有单独的轮换开关：勾多个每
        // 5 秒轮换（rotateInterval，与 1 秒更新节流分开），勾一个
        // 固定显示，一个都不勾兜底下载速度。切换后的 rightMetric
        // 进 state，differs 比较到变化就会在下个 tick 送出。
        if rightMetrics.count >= 2 {
            if rightMetrics != lastRotateMetrics {
                // Muse改：打勾列表变了，从第一个重新轮。
                lastRotateMetrics = rightMetrics
                rightRotateIndex = 0
                nextRightRotateAt = .distantPast
            }
            if state.date >= nextRightRotateAt {
                if nextRightRotateAt != .distantPast {
                    rightRotateIndex = (rightRotateIndex + 1) % rightMetrics.count
                }
                nextRightRotateAt = state.date.addingTimeInterval(Self.rotateInterval)
            }
            state.rightMetric = rightMetrics[rightRotateIndex % rightMetrics.count]
        } else {
            rightRotateIndex = 0
            nextRightRotateAt = .distantPast
            lastRotateMetrics = []
            state.rightMetric = rightMetrics.first ?? .downloadSpeed
        }
        guard enabled else {
            if activity != nil { KeepAliveLog.add("结束灵动岛：设置里关闭了实时活动") }
            end(with: state, dismissal: .immediate)
            return
        }
        // Muse改：always 开时不充电也保持活动；关时维持原规矩，
        // 拔电后留最终状态两分钟再结束。
        guard state.reading.externalConnected || always else {
            if activity != nil { KeepAliveLog.add("结束灵动岛：未插电且没开「不充电也显示」") }
            end(with: state, dismissal: .after(state.date.addingTimeInterval(120)))
            return
        }
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            update(activity, with: state)
        } else if canStart {
            if force { lastStartAttempt = .distantPast }
            start(with: state)
        } else {
            KeepAliveLog.add("灵动岛不存在，后台不能新建（打开 App 或运行快捷指令）")
        }
    }

    /// An activity outlives the app being killed. The first sync after launch picks up
    /// one left behind and ends any others, rather than starting a duplicate.
    private func adoptExistingActivities() {
        // 1.7.19：每次同步都核对。活动被系统收掉（ended/dismissed）
        // 就清掉引用，下个前台 tick 自动重建，不再拿着死活动不放。
        if let activity,
           activity.activityState == .ended || activity.activityState == .dismissed {
            KeepAliveLog.add(activity.activityState == .dismissed
                ? "灵动岛被移除（手动划掉或系统移除）" : "灵动岛已结束")
            self.activity = nil
            lastSent = nil
            lastSentAt = .distantPast
        }
        let existing = Activity<ChargeActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
        if activity == nil {
            activity = existing.first
        }
        if !adopted {
            adopted = true
            for id in existing.dropFirst().map(\.id) {
                Task { await Self.end(id, nil, dismissal: .immediate) }
            }
        }
    }

    private func start(with state: ChargeActivityContentState) {
        guard state.date.timeIntervalSince(lastStartAttempt) >= Self.retryInterval else { return }
        lastStartAttempt = state.date
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            KeepAliveLog.add("新建失败：系统设置里关闭了实时活动")
            return
        }
        do {
            activity = try Activity.request(
                attributes: carriedAttributes
                    ?? ChargeActivityAttributes(startedAt: state.date,
                                                startPercent: state.reading.percent),
                content: content(for: state),
                pushType: nil)
            carriedAttributes = nil
            UserDefaults.standard.set(state.date.timeIntervalSince1970, forKey: Self.bornKey)
            KeepAliveLog.add("灵动岛已创建")
            lastSent = state
            lastSentAt = state.date
        } catch {
            KeepAliveLog.add("新建灵动岛失败：\(error.localizedDescription)")
        }
    }

    /// 超过 4 小时的活动在前台换新，重新计系统时限。
    func renewIfOld() {
        guard let activity else { return }
        let born = UserDefaults.standard.double(forKey: Self.bornKey)
        guard born > 0, Date.now.timeIntervalSince1970 - born > Self.renewAfter else { return }
        carriedAttributes = activity.attributes
        lastStartAttempt = .distantPast
        KeepAliveLog.add("灵动岛超过 4 小时，前台续期")
        let id = activity.id
        self.activity = nil
        Task { await Self.end(id, nil, dismissal: .immediate) }
    }

    private func update(_ activity: Activity<ChargeActivityAttributes>,
                        with state: ChargeActivityContentState) {
        let elapsed = state.date.timeIntervalSince(lastSentAt)
        // Muse改：插拔电是重要变化（左侧在瓦数/电池温度间切换），
        // 绕过更新节流立即送出，不等下个 tick。
        let plugChanged = lastSent.map {
            $0.leftMetric != state.leftMetric
                || $0.reading.externalConnected != state.reading.externalConnected
        } ?? false
        guard elapsed >= Self.minimumInterval || plugChanged else { return }
        if elapsed < Self.maximumInterval, let lastSent, !Self.differs(lastSent, state) { return }
        lastSent = state
        lastSentAt = state.date
        let content = content(for: state)
        let id = activity.id
        Task { await Self.update(id, content) }
    }

    private func end(with state: ChargeActivityContentState,
                     dismissal: ActivityUIDismissalPolicy) {
        guard let activity else { return }
        self.activity = nil
        lastSent = nil
        lastSentAt = .distantPast
        let final = ActivityContent(state: state, staleDate: nil)
        let id = activity.id
        Task { await Self.end(id, final, dismissal: dismissal) }
    }

    // `Activity` is not `Sendable`, and its `update` and `end` are nonisolated async.
    // Calling them on an instance that lives on the main actor — held in a property, or
    // just looked up from main-actor code — sends it off the actor, and Swift 6 refuses
    // to compile that. So the lookup and the call happen together off the actor: only an
    // id and the content, which are both `Sendable`, cross over.

    @concurrent
    nonisolated private static func update(_ id: String,
                                           _ content: ActivityContent<ChargeActivityContentState>) async {
        await activity(id)?.update(content)
    }

    @concurrent
    nonisolated private static func end(_ id: String,
                                        _ content: ActivityContent<ChargeActivityContentState>?,
                                        dismissal: ActivityUIDismissalPolicy) async {
        await activity(id)?.end(content, dismissalPolicy: dismissal)
    }

    nonisolated private static func activity(_ id: String) -> Activity<ChargeActivityAttributes>? {
        Activity<ChargeActivityAttributes>.activities.first { $0.id == id }
    }

    private func content(
        for state: ChargeActivityContentState
    ) -> ActivityContent<ChargeActivityContentState> {
        ActivityContent(state: state,
                        staleDate: state.date.addingTimeInterval(Self.staleAfter))
    }

    /// Whether a reading has moved enough to be worth an update on its own.
    private static func differs(
        _ old: ChargeActivityContentState,
        _ new: ChargeActivityContentState
    ) -> Bool {
        // The activity renders one decimal place. A larger threshold made a changing
        // foreground reading look frozen until the periodic 20-second heartbeat.
        let oldReading = old.reading
        let newReading = new.reading
        return old.selectedMetric != new.selectedMetric
            || old.leftMetric != new.leftMetric
            || old.rightMetric != new.rightMetric
            || old.temperatureUnit != new.temperatureUnit
            || oldReading.percent != newReading.percent
            || oldReading.source != newReading.source
            || oldReading.externalConnected != newReading.externalConnected
            || oldReading.isCharging != newReading.isCharging
            || oldReading.isOnHold != newReading.isOnHold
            || oldReading.isFull != newReading.isFull
            || abs((oldReading.watts ?? -1) - (newReading.watts ?? -1)) >= 0.05
            || abs((oldReading.batteryTemperature ?? 0)
                   - (newReading.batteryTemperature ?? 0)) >= 0.05
            || abs((old.socTemperature ?? 0) - (new.socTemperature ?? 0)) >= 0.05
            || abs((old.hottestTemperature ?? 0) - (new.hottestTemperature ?? 0)) >= 0.05
            || abs((old.displayTemperature ?? 0) - (new.displayTemperature ?? 0)) >= 0.05
            || abs((old.chargerTemperature ?? 0) - (new.chargerTemperature ?? 0)) >= 0.05
            || old.hottestSensorName != new.hottestSensorName
            || abs((old.downloadBytesPerSecond ?? -1) - (new.downloadBytesPerSecond ?? -1)) >= 1024
    }

    private static func contentState(
        from snapshot: PowerSnapshot,
        selectedMetric: LiveActivityMetric,
        temperatureUnit: TemperatureDisplayUnit
    ) -> ChargeActivityContentState {
        ChargeActivityContentState(
            reading: ChargeReading(snapshot),
            socTemperature: snapshot.socTemperature,
            hottestTemperature: snapshot.hottestSensor?.value,
            hottestSensorName: snapshot.hottestSensor?.name,
            selectedMetric: selectedMetric,
            temperatureUnit: temperatureUnit,
            displayTemperature: snapshot.temperature(in: .display),
            chargerTemperature: snapshot.temperature(in: .charger)
        )
    }
}
