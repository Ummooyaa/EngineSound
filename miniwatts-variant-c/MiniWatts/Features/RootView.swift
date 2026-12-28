import SwiftUI
import UIKit

struct RootView: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(FloatingMeterController.self) private var floatingMeter
    @Environment(\.scenePhase) private var scenePhase
    @State private var liveActivity = ChargeActivityController()
    @State private var widgets = WidgetPublisher()
    // Muse改：后台静音音频保活，切后台时让 tick 和灵动岛更新继续跑。
    // 微型画中画版实测切后台灵动岛消失，已弃用，见 BackgroundKeepAlive。
    @State private var keepAlive = BackgroundKeepAlive()

    var body: some View {
        TabView {
            TabPage { DashboardView() }
                .tabItem { Label("Power", systemImage: "bolt.fill") }
            TabPage { ThermalView() }
                .tabItem { Label("Thermal", systemImage: "thermometer.medium") }
            TabPage { AdapterView() }
                .tabItem { Label("Adapter", systemImage: "powerplug.fill") }
            TabPage { DevicesView() }
                .tabItem { Label("Devices", systemImage: "square.stack.3d.up.fill") }
            TabPage { SessionsView() }
                .tabItem { Label("History", systemImage: "chart.xyaxis.line") }
        }
        .tint(.mwAccent)
        .background { ScreenAwakeHolder() }
        // C版 1.7.18：1x1 近透明视频通话型 PiP 源视图，
        // 在屏幕上系统才开窗，不用定位。
        .background(alignment: .topLeading) {
            HiddenPiPStage(keepAlive: keepAlive)
                .frame(width: 0.1, height: 0.1)
                .opacity(0.01)
                .allowsHitTesting(false)
        }
        // The layer Picture in Picture draws from has to be on screen for the system
        // to open a window from it, so it sits here, a few points across, for the
        // life of the app. Nothing is ever read off it here.
        .background(alignment: .topLeading) {
            FloatingMeterStage(controller: floatingMeter)
                .frame(width: 16, height: 9)
                .opacity(0.02)
                .allowsHitTesting(false)
        }
        .task {
            // Every glance is fed from the tick rather than from `onChange`: SwiftUI
            // stops updating views once the app is off screen, and off screen is
            // exactly where the floating meter earns its keep. Each consumer
            // throttles itself; this only hands over the reading.
            monitor.onTick = { [liveActivity, widgets, floatingMeter, keepAlive] snapshot in
                let reading = ChargeReading(snapshot)
                floatingMeter.render(snapshot: snapshot,
                                     thermalState: monitor.thermal.state,
                                     temperatureUnit: monitor.temperatureUnit)
                liveActivity.sync(snapshot,
                                  selectedMetric: monitor.liveActivityMetric,
                                  leftMetric: monitor.liveActivityLeftMetric,
                                  leftAutoSwitch: monitor.liveActivityLeftAutoSwitch,
                                  rightMetrics: monitor.liveActivityRotateMetrics,
                                  always: monitor.showsLiveActivityAlways,
                                  temperatureUnit: monitor.temperatureUnit,
                                  enabled: monitor.showsLiveActivityWhileCharging,
                                  isForeground: UIApplication.shared.applicationState == .active)
                widgets.publish(reading, lastSession: monitor.sessions.first)
                // Muse改：保活自愈。后台 tick 里发现静音没在播就
                // 重新拉起（重复调用安全）。悬浮表在跑时它自己就是
                // PiP 保活，不再叠静音。
                // A版：同一 App 只能开一个 PiP。用户开原悬浮表时
                // 先停一条缝保活，别挡住悬浮窗；悬浮表关了下个
                // tick 自愈会把一条缝拉回来。
                if floatingMeter.isRunning, keepAlive.isPlaying {
                    keepAlive.stop(deactivateSession: false)
                }
                // 前台后台都自愈：一条缝被系统收掉或被悬浮表挤掉后，
                // 下个 tick 就拉回来，不等切后台。
                if monitor.keepsAliveInBackground,
                   monitor.showsLiveActivityWhileCharging,
                   !floatingMeter.isRunning,
                   !keepAlive.isPlaying {
                    keepAlive.start(mode: monitor.keepAliveMode)
                }
            }
        }
        // Muse改：设置里关了保活就顺手把静音停掉。
        // 1.7.19：切换保活方式即时生效，只换手段不动灵动岛。
        .onChange(of: monitor.keepAliveMode) { _, mode in
            if monitor.keepsAliveInBackground,
               monitor.showsLiveActivityWhileCharging,
               !floatingMeter.isRunning {
                keepAlive.start(mode: mode)
            }
        }
        .onChange(of: monitor.keepsAliveInBackground) { _, enabled in
            if !enabled {
                keepAlive.stop(deactivateSession: !floatingMeter.isRunning)
            } else if monitor.showsLiveActivityWhileCharging,
                      !floatingMeter.isRunning {
                keepAlive.start(mode: monitor.keepAliveMode)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                monitor.start()
                // Muse改：App 一打开就预启动静音，不等 .inactive。
                // 1.7.7 实测回主页岛消失，.inactive 才启动可能太晚，
                // 系统已挂起进程。mixWithOthers 不抢其他声音。
                if monitor.keepsAliveInBackground,
                   monitor.showsLiveActivityWhileCharging,
                   !floatingMeter.isRunning {
                    keepAlive.start(mode: monitor.keepAliveMode)
                }
            case .inactive:
                // Muse改：进后台前先把静音开起来。等 .background
                // 才开有时来不及，系统可能已经把进程挂起。
                // 悬浮表在跑时不叠静音，它自己就是 PiP 保活。
                if monitor.keepsAliveInBackground,
                   monitor.showsLiveActivityWhileCharging,
                   !floatingMeter.isRunning {
                    keepAlive.start(mode: monitor.keepAliveMode)
                }
            case .background:
                // Sensor reads are pointless while suspended, so the tick stops —
                // but an open charge session stays open. It ends when the charger
                // comes out, not when the app goes off screen.
                //
                // Unless the floating meter is up: PiP keeps the process running, so
                // the sensors can still be read, the window keeps a live number on
                // screen and the charge is recorded through a locked screen.
                // Muse改：保活开着且静音真在播（或悬浮表在跑），
                // 就不暂停 tick，灵动岛在后台每秒更新；保活失败
                // 或没开，维持原逻辑。
                // Muse改：保活开就不 pause，不再以 isPlaying 为门槛
                // （判断可能误报，pause 后 tick 停了连自愈机会都没有）。
                // 静音没起来由 tick 内自愈每秒拉起。
                if monitor.keepsAliveInBackground,
                   monitor.showsLiveActivityWhileCharging,
                   !floatingMeter.isRunning {
                    keepAlive.start(mode: monitor.keepAliveMode)
                }
                let keepingAlive = monitor.keepsAliveInBackground
                    && monitor.showsLiveActivityWhileCharging
                if !floatingMeter.isRunning && !keepingAlive {
                    monitor.pause()
                }
                // Last chance to leave the widget something fresh to fall back on.
                widgets.flush(ChargeReading(monitor.snapshot), lastSession: monitor.sessions.first)
            default:
                // `.inactive` is transient and the app is still on screen for most
                // of it: a pulled-down Control Center, the app switcher, an
                // incoming call. Nothing to do.
                break
            }
        }
    }
}

/// A tab's page, built only while the tab is on screen.
///
/// A `TabView` keeps every tab that has been visited alive, and keeps updating it:
/// each page reads the monitor, so each one was re-evaluated on every tick, on
/// screen or not. With all five visited that was five pages rebuilt once a second,
/// and scrolling the one in front hitched at exactly that rhythm. The price is that
/// a tab comes back scrolled to the top.
///
/// The switch has to live inside the tab. Deciding it in `RootView` from the
/// selection does not work: a tab that is not showing never receives its parent's
/// update, so it kept the page it had and went on updating it.
private struct TabPage<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var isOnScreen = true

    var body: some View {
        ZStack {
            if isOnScreen {
                content()
            } else {
                Color.clear
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
    }
}

/// Holds the screen on, but only while it is actually earning something: the app
/// is in front and the phone is plugged in. Keeping a battery instrument awake on
/// battery would be a poor joke.
///
/// A view of its own because deciding needs the snapshot, which changes every
/// second. Read in `RootView`'s body, it re-ran that body — and the tab view under
/// it — on every tick; here it re-runs an empty view.
private struct ScreenAwakeHolder: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Color.clear
            .onChange(of: shouldStayAwake, initial: true) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake
            }
    }

    private var shouldStayAwake: Bool {
        monitor.keepScreenAwakeWhileCharging
            && monitor.snapshot.externalConnected
            && scenePhase == .active
    }
}

/// Shared page chrome: the instrument backdrop behind a scrolling column of panels —
/// two columns on a wide iPad, see `PanelScroll`.
///
/// The page's content and glow are closures, called by small views of their own
/// rather than here. Every page reads the monitor, and whatever a body reads
/// during evaluation re-runs that body when it changes: called here, a page's
/// reads made this scaffold re-run every tick, and with it the navigation stack,
/// the title, the toolbar and the scroll view. Now only `PageContent` and
/// `PageBackdrop` re-run, and the chrome stays as it is. For the same reason a
/// page must not read the monitor in its own body outside these closures.
struct PageScaffold<Content: View>: View {
    let title: LocalizedStringResource
    var glow: () -> Color
    var toolbar: AnyView?
    var layout: PanelLayout
    @ViewBuilder var content: () -> Content

    init(_ title: LocalizedStringResource,
         glow: @autoclosure @escaping () -> Color = .mwAccent,
         toolbar: AnyView? = nil,
         layout: PanelLayout = .panels,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.glow = glow
        self.toolbar = toolbar
        self.layout = layout
        self.content = content
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackdrop(glow: glow)
                PanelScroll(layout: layout, content: content)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if let toolbar {
                    ToolbarItem(placement: .topBarTrailing) { toolbar }
                }
            }
        }
    }
}

/// The backdrop, with its glow read here for the same reason.
private struct PageBackdrop: View {
    let glow: () -> Color

    var body: some View {
        Backdrop(glow: glow())
    }
}

/// Used wherever a probe legitimately has nothing to report.
/// Shown where the input figure would be, when the input sensors answered but more
/// power is reaching the cell than they account for. See `PowerSnapshot.partialInputWatts`.
struct PartialInputNote: View {
    let sensedWatts: Double
    let cellWatts: Double

    var body: some View {
        EmptyNote(text: "The input sensors read \(Formatting.watts(sensedWatts)) W while \(Formatting.watts(cellWatts)) W is reaching the cell, so on this model they see only part of what comes in. That figure is not shown as the input, and nothing is worked out from it.",
                  systemImage: "exclamationmark.triangle")
    }
}

struct EmptyNote: View {
    let text: LocalizedStringResource
    var systemImage: String = "info.circle"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mwMuted)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.mwMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
