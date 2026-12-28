// ◆ CLAUDE-ENGINESOUND ◆ 2.4.8（基于 2.4.7）
// 改动：删 V12/柴油机/喷气与排气阀门；新增三种警报并重做警笛；倒车提示音；首页响度加强；车型按缸数合并。
// 接手的人或 AI：请保留此段，改过的话在下面追加记录。
// 2.4.9 UI 改版：车型页顶部大卡片（当前声音/缸数/状态/点火）+ 筛选条两列卡片
// （见 OpenSimView）+ 设置收进右上角齿轮（车速来源/轮换/响度/上限）。只改界面。

import SwiftUI

/// 1.8 深色赛车风配色
enum Racing {
    static let bgTop = Color(red: 0.05, green: 0.05, blue: 0.08)
    static let bgBottom = Color(red: 0.10, green: 0.04, blue: 0.04)
    static let card = Color.white.opacity(0.06)
    static let border = Color.white.opacity(0.10)
    static let accent = Color.orange
    static let accent2 = Color.red
}

extension View {
    func racingCard() -> some View {
        // Claude修（卡顿）：阴影原来套在整张卡片内容上，每次刷新都要离屏渲染；改为只加在底板上。
        self.background(RoundedRectangle(cornerRadius: 20).fill(Racing.card)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Racing.border, lineWidth: 1))
    }
}

struct ContentView: View {
    @StateObject private var engine = EngineManager()
    @StateObject private var sim = OpenSimEngine()   // 2.4.3 提升共享：原车型胶囊要能停仿真
    @ObservedObject private var settings = SoundSettings.shared   // 2.3.0 全局声音参数
    @GestureState private var hornHeld = false   // Claude修
    @State private var showSettings = false   // 2.4.9 设置收进齿轮，弹窗打开
    @State private var selfTest: Double = 0   // Claude修：仪表自检动画
    // 2.4.5 声浪轮换：随机/顺序，每 5 分钟换一种；警笛不参与。
    @State private var rotationMode: RotationMode = .off
    @State private var rotationLastSwitch = Date()
    enum RotationMode { case off, random, sequential }
    // Claude修（随机轮换失灵）：定时器原来写在 body 里，界面每次刷新都重建、重新计时，
    // 引擎运行时刷新很频繁，10 秒永远走不到。改为只创建一次。
    private static let rotationTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    /// 界面徽标直接读 IPA 的真实版本（Info.plist），和侧载页显示永远一致，不再写死。
    private var appVersionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// 2.4.4 当前选中音效名（右上角显示）：选仿真显示仿真名，
    /// 选原车型显示车型名。选择持久化，熄火/切页/重开都不变。
    private var selectedSoundName: String {
        sim.selectedSpec?.name ?? engine.vehicle.rawValue
    }

    /// 2.4.4 点原车型胶囊：改选原车型（清仿真选择与存档），
    /// 仿真播放中立即停仿真、解除静音恢复原声浪（原引擎没运行时
    /// 顺带启动，不用再点点火）；无仿真时保持原习惯，
    /// 未点火只选择不自动点火，点火中直接换车型。
    private func selectOriginal(_ v: VehicleType) {
        let wasSimPlaying = sim.playingId != nil
        let wasSimSelected = sim.selectedId != nil
        if wasSimSelected {
            sim.clearSelection()   // 停仿真 + 清选择
            engine.setSimMuted(false)
        }
        engine.setVehicle(v)
        if wasSimPlaying && !engine.isRunning && !engine.isStarting {
            engine.startEngine()
        }
    }

    /// 2.4.5 轮换池：模拟音频只留 V12/柴油（警笛、喷气排除）+ 全部开源仿真。
    private enum RotationItem { case original(VehicleType), sim(OpenSimSpec) }
    private var rotationPool: [RotationItem] {
        OpenSimGroup.allCases.flatMap { OpenSimCatalog.specs(for: $0) }.map { .sim($0) }   // Claude修：只轮换仿真音色
    }
    private var rotationCurrentIndex: Int? {
        rotationPool.firstIndex { item in
            switch item {
            case .original(let v): return sim.selectedId == nil && engine.vehicle == v
            case .sim(let spec): return sim.selectedId == spec.id
            }
        }
    }
    private func applyRotationItem(_ item: RotationItem) {
        switch item {
        case .original(let v):
            selectOriginal(v)
        case .sim(let spec):
            sim.select(spec)
            engine.setSimMuted(true)
            if !engine.isRunning && !engine.isStarting { engine.startEngine() }
            if sim.playingId != spec.id { sim.play(spec) }
        }
        rotationLastSwitch = Date()
    }
    private func rotationTick(force: Bool = false) {
        guard rotationMode != .off, engine.isRunning || engine.isStarting,
              force || Date().timeIntervalSince(rotationLastSwitch) >= 300 else { return }
        let pool = rotationPool
        guard pool.count > 1 else { return }
        let current = rotationCurrentIndex
        let next: Int
        switch rotationMode {
        case .sequential:
            next = ((current ?? -1) + 1) % pool.count
        case .random:
            var pick = Int.random(in: 0..<pool.count)
            if pick == current { pick = (pick + 1) % pool.count }
            next = pick
        case .off:
            return
        }
        applyRotationItem(pool[next])
    }
    private func setRotation(_ mode: RotationMode) {
        rotationMode = rotationMode == mode ? .off : mode
        rotationLastSwitch = Date()
        rotationTick(force: true)   // Claude修：点火状态下一点就先换一种，之后每 5 分钟换
    }

    /// 2.4.4 点火/熄火统一入口，按当前选择恢复：
    /// 熄火只停声不改选择（选中仿真时保持静音，淡出不闪原声浪）；
    /// 点火选中仿真就恢复仿真播放（已在播不重启），
    /// 选中原车型就解除静音播原声浪。
    private func toggleIgnition() {
        if (engine.isRunning || engine.isStarting) && !engine.isStoppingNow {
            sim.stop()
            engine.setSimMuted(sim.selectedId != nil)
            engine.stopEngine()
        } else if let spec = sim.selectedSpec {
            engine.setSimMuted(true)
            engine.startEngine()
            if sim.playingId != spec.id {
                sim.play(spec)
            }
        } else {
            engine.setSimMuted(false)
            engine.startEngine()
        }
    }


    // Claude修：车机风三页布局（驾驶 / 车型 / 记录），不用一直往下滑
    var body: some View {
        TabView {
            page {
                header
                gaugeCard
                controlsCard
            }
            .tabItem { Label("驾驶", systemImage: "gauge.with.needle") }

            // 2.4.9 车型页只管选声音：顶部大卡片 + 筛选条 + 两列卡片；
            // 车速来源/轮换/响度/上限收进右上角齿轮弹窗。
            page {
                vehicleHeader
                topSoundCard
                OpenSimView(engine: engine, sim: sim, onSiren: selectOriginal)
            }
            .tabItem { Label("车型", systemImage: "car.fill") }

        }
        .preferredColorScheme(.dark)
        .tint(Racing.accent)
        .sheet(isPresented: $showSettings) { settingsSheet }
        .onAppear { settings.bassEnabled = false }   // Claude修：低音强度已删，固定原声
        // Claude修：原来这些同步挂在车型页，没打开过车型页时仿真收不到车速
        .onChange(of: engine.speedKmh) { _, kmh in sim.setGPSSpeed(kmh) }
        .onChange(of: engine.mode) { _, m in sim.followGPS = (m == .gps) }
        .onChange(of: engine.manualThrottle) { _, t in sim.throttle = t }
        .onAppear {
            sim.followGPS = (engine.mode == .gps)
            sim.throttle = engine.manualThrottle
            if sim.selectedId != nil { engine.setSimMuted(true) }
        }
        .onReceive(Self.rotationTimer) { _ in
            rotationTick()
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 14) { content() }
                .padding()
        }
        .background(
            LinearGradient(colors: [Color.black, Racing.bgBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private var header: some View {
        HStack {
            Image(systemName: "flag.checkered").foregroundStyle(Racing.accent)
            Text("声浪模拟").font(.headline).foregroundStyle(.white)
            Text(appVersionText).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Circle().fill(engine.isRunning || sim.playingId != nil ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
            Text(selectedSoundName).font(.caption.bold()).foregroundStyle(Racing.accent)
                .lineLimit(1)
        }
    }

    // MARK: - 2.4.9 车型页顶部大卡片 + 齿轮设置

    /// 当前声音的缸数文案：仿真显示缸数，警笛显示「警笛」。
    private var selectedCylinderText: String {
        if let spec = sim.selectedSpec { return "\(spec.cylinders) 缸" }
        return "警笛"
    }

    /// 播放状态文案。
    private var playbackStatusText: String {
        if engine.isStarting { return "打火中" }
        if engine.isRunning && !engine.isStoppingNow { return "播放中" }
        return "已熄火"
    }

    private var isPlayingNow: Bool {
        (engine.isRunning && !engine.isStoppingNow) || sim.playingId != nil
    }

    /// 车型页标题行：右边齿轮打开设置弹窗。
    private var vehicleHeader: some View {
        HStack {
            Text("车型").font(.title3.bold()).foregroundStyle(Racing.accent)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.09), in: Circle())
                    .overlay(Circle().stroke(Racing.border, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
    }

    /// 顶部大卡片：正在用的声音、缸数、播放状态 + 点火按钮。
    private var topSoundCard: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("正在用").font(.caption).foregroundStyle(.secondary)
                Text(selectedSoundName)
                    .font(.title.bold()).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
                HStack(spacing: 8) {
                    Text(selectedCylinderText)
                        .font(.caption.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Racing.accent, in: Capsule())
                    Circle()
                        .fill(isPlayingNow ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(playbackStatusText)
                        .font(.caption.bold())
                        .foregroundStyle(isPlayingNow ? .green : .secondary)
                }
            }
            Spacer(minLength: 0)
            startButton
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Racing.accent.opacity(0.12))
                .shadow(color: Racing.accent.opacity(isPlayingNow ? 0.35 : 0.12),
                        radius: 12, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 20)
            .stroke(Racing.accent.opacity(0.5), lineWidth: 1))
    }

    /// 设置弹窗：车速来源 + 轮换 + 响度 + 速度/转速上限。
    private var settingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    driveModeCard
                    dualSliderCard
                }
                .padding()
            }
            .background(
                LinearGradient(colors: [Color.black, Racing.bgBottom],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Racing.accent)
    }

    private var gaugeCard: some View {
        VStack(spacing: 8) {
            // Claude修：双弧形仪表；点火时指针扫一圈自检
            HStack(spacing: 6) {
                ArcGauge(value: max(engine.rpm, selfTest * engine.vehicle.redlineRPM),
                         maxValue: engine.vehicle.redlineRPM * 1.07,
                         text: "\(Int(engine.rpm.rounded()))", unit: "RPM", warnFrom: 0.82)
                ArcGauge(value: max(engine.speedKmh, selfTest * 40),
                         maxValue: max(40, settings.speedCapKmh),
                         text: "\(Int(engine.speedKmh.rounded()))", unit: "km/h", warnFrom: 0.88)
            }
            .frame(height: 165)
            .animation(.easeOut(duration: 0.18), value: engine.rpm)
            .animation(.easeOut(duration: 0.18), value: engine.speedKmh)
            .onChange(of: engine.isStarting) { _, starting in
                guard starting else { return }
                withAnimation(.easeInOut(duration: 0.45)) { selfTest = 1 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation(.easeInOut(duration: 0.45)) { selfTest = 0 }
                }
            }
            HStack(spacing: 8) {
                Text("油门").font(.caption).foregroundStyle(.secondary)
                ProgressView(value: min(1, max(0, engine.throttle))).tint(Racing.accent)
                Text("\(Int(engine.throttle * 100))%").font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
            }
            Text("运动状态：\(engine.motionStateText) · 前后加速度 \(String(format: "%+.2f", engine.longitudinalAccelG))g")
                .font(.footnote).foregroundStyle(.secondary)
            if engine.isColdStart {
                VStack(spacing: 4) {
                    Label("冷启动高怠速 · 暖机中（目标怠速 \(Int(engine.effectiveIdleRPM)) rpm）",
                          systemImage: "thermometer.snowflake")
                        .font(.footnote.bold()).foregroundStyle(.cyan)
                    ProgressView(value: engine.warmupProgress)
                        .tint(.cyan)
                        .frame(maxWidth: 240)
                }
            }
            if engine.mode == .gps {
                Text(engine.locationStatusText + (engine.gpsAccuracy >= 0 ? " · 精度 \(Int(engine.gpsAccuracy))m" : ""))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .racingCard()
    }

    // Claude修：圆形点火按钮
    private var startButton: some View {
        Button {
            toggleIgnition()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "power").font(.system(size: 30, weight: .bold))
                Text(engine.isStarting ? "打火中" : ((engine.isRunning && !engine.isStoppingNow) ? "熄火" : "点火"))
                    .font(.caption.bold())
            }
            .foregroundStyle(.white)
            .frame(width: 92, height: 92)
            .background(LinearGradient(colors: (engine.isRunning && !engine.isStoppingNow) ? [.red, .orange] : [.green, .teal],
                                       startPoint: .top, endPoint: .bottom), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 3))
            .shadow(color: ((engine.isRunning && !engine.isStoppingNow) ? Color.red : Color.green).opacity(0.45), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }


    private var accelDisplayTime: String {
        switch engine.accelTimerState {
        case .timing, .finished:
            return String(format: "%.2f", engine.accelElapsed)
        case .ready:
            return "0.00"
        case .idle:
            return engine.accelLastTime.map { String(format: "%.2f", $0) } ?? "0.00"
        }
    }

    private var accelTimeColor: Color {
        switch engine.accelTimerState {
        case .ready: return .green
        case .timing: return Racing.accent
        case .finished: return engine.accelIsNewBest ? .yellow : .green
        case .idle: return .white
        }
    }

    private func accelSplitView(title: String, value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(value.map { String(format: "%.2f", $0) } ?? "—")
                .font(.headline.monospacedDigit()).foregroundStyle(.white)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func accelRecordView(icon: String, title: String, value: String, sub: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.title3).foregroundStyle(.yellow)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(.white)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(sub).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }


    private func tripStatView(icon: String, title: String, value: String, sub: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.title3).foregroundStyle(Racing.accent)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(sub).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    /// 秒 → 12:34 或 1:02:03
    private func formatDuration(_ sec: Double) -> String {
        let total = Int(sec.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// 公里 → 850 米 / 3.25 公里
    private func formatDistance(_ km: Double) -> String {
        if km < 1 { return "\(Int((km * 1000).rounded())) 米" }
        return String(format: "%.2f 公里", km)
    }

    /// 1.8 驾驶控制：喇叭 / 转向灯 / 排气阀门
    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Claude修：第一排 点火 / 转向，第二排 大喇叭
            HStack {
                Button {
                    engine.setReverseBeep(!engine.isReverseBeeping)
                } label: {
                    bigButton("倒车", icon: "r.circle.fill", active: engine.isReverseBeeping)
                }
                .buttonStyle(.plain)
                Spacer()
                startButton
                Spacer()
                turnToggleButton.frame(width: 92)
            }
            HStack {
                Button {
                    if !settings.boostEnabled && settings.boostDb < 1 { settings.boostDb = 8 }
                    settings.boostEnabled.toggle()
                } label: {
                    bigButton("响度加强", icon: "speaker.wave.3.fill", active: settings.boostEnabled)
                }
                .buttonStyle(.plain)
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "megaphone.fill").font(.system(size: 44))
                        .foregroundStyle(engine.isHornPressed ? .white : Racing.accent)
                    Text(engine.isHornPressed ? "响着…" : "按住喇叭")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                }
                .frame(width: 150, height: 150)
                .background(
                    engine.isHornPressed
                        ? AnyShapeStyle(LinearGradient(colors: [Racing.accent, Racing.accent2],
                                                       startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Color.white.opacity(0.09)),
                    in: Circle())
                .overlay(Circle().stroke(Racing.accent.opacity(0.7), lineWidth: 2))
                .contentShape(Circle())
                .scaleEffect(engine.isHornPressed ? 0.96 : 1)
                // Claude修：GestureState 在手势被滚动/来电打断时也会复位，喇叭不会卡住
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($hornHeld) { _, held, _ in held = true }
                )
                .onChange(of: hornHeld) { _, held in engine.setHornPressed(held) }
                .onDisappear { if engine.isHornPressed { engine.setHornPressed(false) } }
                .accessibilityLabel("喇叭，轻点短响，按住长响")
                Spacer()
                Color.clear.frame(width: 92, height: 1)
            }
            HStack {
                Text("喇叭声音").font(.subheadline.bold()).foregroundStyle(.white)
                Spacer()
                Picker("喇叭声音", selection: $engine.hornStyle) {
                    ForEach(HornStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.menu)
            }

        }
        .padding()
        .racingCard()
    }


    // 2.1.6：转向合成一个开关（左右声音一样），内部用 .left 表示开
    // Claude修：倒车、响度加强用的大圆按钮
    private func bigButton(_ title: String, icon: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title2.bold())
            Text(title).font(.caption.bold()).minimumScaleFactor(0.7).lineLimit(1)
        }
        .foregroundStyle(active ? .black : .white)
        .frame(width: 92, height: 92)
        .background(active ? Racing.accent : Color.white.opacity(0.08), in: Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
        .contentShape(Circle())
    }

    private var turnToggleButton: some View {
        let selected = engine.turnSignal != .off
        return TimelineView(.periodic(from: .now, by: 0.353)) { context in
            let blinkOn = Int(context.date.timeIntervalSince1970 / 0.353) % 2 == 0
            Button {
                engine.setTurnSignal(selected ? .off : .left)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "arrow.left.and.right")
                        .font(.title2.bold())
                        .opacity(selected && !blinkOn ? 0.25 : 1)
                    Text("转向").font(.caption.bold())
                }
                .foregroundStyle(selected ? .black : .white)
                .frame(width: 92, height: 92)
                .background(selected ? Color.green : Color.white.opacity(0.08),
                            in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func rotationButton(title: String, icon: String, mode: RotationMode) -> some View {
        let on = rotationMode == mode
        return Button { setRotation(mode) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).font(.subheadline.bold())
            }
            .foregroundStyle(on ? .black : .white)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(on ? Racing.accent : Color.white.opacity(0.09), in: Capsule())
            .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }


    // MARK: - GPS/手动选择 + 速度/转速自定义（含低音、响度胶囊开关）

    /// 胶囊开关：点一下开/关，开=橙底黑字，关=灰底白字。
    private func capsuleSwitch(isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            Text(isOn.wrappedValue ? "开" : "关")
                .font(.caption.bold())
                .foregroundStyle(isOn.wrappedValue ? .black : .white)
                .frame(width: 52, height: 30)
                .background(isOn.wrappedValue ? Racing.accent : Color.white.opacity(0.12),
                            in: Capsule())
                .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn.wrappedValue ? "开" : "关")
    }

    /// 2.4.0 GPS / 手动油门选择搬到车型页，整体控制所有卡片。
    private var driveModeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("车速来源").font(.headline).foregroundStyle(.white)
            HStack(spacing: 10) {
                ForEach(DriveMode.allCases) { m in
                    Button {
                        engine.setMode(m)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: m == .gps ? "location.fill" : "hand.tap.fill")
                            Text(m.rawValue).font(.headline.bold())
                        }
                        .foregroundStyle(engine.mode == m ? .black : .white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                        .background(engine.mode == m ? Racing.accent : Color.white.opacity(0.09),
                                    in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16)
                            .stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(engine.mode == .gps
                 ? "跟随 GPS 真实车速，声浪随速度升降。"
                 : "手动油门：拖下面的滑杆定油门，记得先点火。")
                .font(.footnote).foregroundStyle(.secondary)
            if engine.mode == .manual {
                HStack {
                    Slider(value: $engine.manualThrottle, in: 0...1)
                    Text("\(Int(engine.manualThrottle * 100))%")
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                }
            }
            // Claude修：从模拟音频卡移到车速来源下面
            // 2.4.5 轮换按钮：点开后每 5 分钟自动换一种声浪（警笛不参与），再点关
            HStack(spacing: 10) {
                rotationButton(title: "随机轮换", icon: "shuffle", mode: .random)
                rotationButton(title: "顺序轮换", icon: "arrow.right.circle", mode: .sequential)
            }
            if rotationMode != .off {
                Text(rotationMode == .random
                     ? "随机轮换中：点火播放时每 5 分钟随机换一种，警笛不参与。再点一次关闭。"
                     : "顺序轮换中：点火播放时每 5 分钟按列表换下一种，警笛不参与。再点一次关闭。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .racingCard()
    }

    /// 速度 / 转速自定义（带记忆）：速度上限 × 转速上限交叉映射，
    /// 低音强度、响度加强同卡，各带胶囊开关，关=原声。
    private var dualSliderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("速度 / 转速自定义").font(.headline).foregroundStyle(.white)
            HStack {
                Text("响度加强").font(.subheadline.bold()).foregroundStyle(.white)
                Spacer()
                capsuleSwitch(isOn: $settings.boostEnabled)
            }
            HStack(spacing: 10) {
                Button {
                    settings.boostDb = max(0, settings.boostDb - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.headline.bold()).foregroundStyle(.white)
                        .frame(width: 44, height: 36)
                        .background(Color.white.opacity(0.10), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!settings.boostEnabled || settings.boostDb <= 0)
                Slider(value: $settings.boostDb, in: 0...30, step: 1)
                    .disabled(!settings.boostEnabled)
                Button {
                    settings.boostDb = min(30, settings.boostDb + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.bold()).foregroundStyle(.white)
                        .frame(width: 44, height: 36)
                        .background(Color.white.opacity(0.10), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!settings.boostEnabled || settings.boostDb >= 30)
                Text("+\(Int(settings.boostDb))dB")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .opacity(settings.boostEnabled ? 1 : 0.4)
            Divider().overlay(Color.white.opacity(0.12))

            HStack {
                Text("速度上限").font(.caption).foregroundStyle(.secondary)
                Slider(value: $settings.speedCapKmh, in: 1...50, step: 1)
                Text("\(Int(settings.speedCapKmh)) 码")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            HStack {
                Text("转速上限").font(.caption).foregroundStyle(.secondary)
                Slider(value: $settings.redlinePercent, in: 0...100, step: 5)
                Text("\(Int(settings.redlinePercent))%")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            Text("两个滑块分开选、交叉生效：骑到速度上限时，转速拉到转速上限的百分比。GPS 和手动油门都走这套，设置会记住。")
                .font(.footnote).foregroundStyle(.secondary)


            Text("响度最高 +30dB，带软限幅防削波，拉太高会糊。设置会记住。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }


    private var accel50DisplayTime: String {
        switch engine.accelTimerState {
        case .timing, .finished:
            return String(format: "%.2f", engine.accelElapsed)
        case .ready:
            return "0.00"
        case .idle:
            return engine.accel50LastTime.map { String(format: "%.2f", $0) } ?? "0.00"
        }
    }


}

// Claude修：车机风弧形仪表，发光进度弧 + 刻度 + 大数字
struct ArcGauge: View, Animatable {
    var value: Double
    let maxValue: Double
    let text: String
    let unit: String
    let warnFrom: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let cx: Double = Double(size.width) / 2
                let cy: Double = Double(size.height) * 0.56
                let center = CGPoint(x: cx, y: cy)
                let radius: Double = min(Double(size.width) * 0.46, Double(size.height) * 0.52)
                let ratio = min(1, max(0, value / max(1, maxValue)))
                let color: Color = ratio >= warnFrom ? .red : .orange

                func arc(_ from: Double, _ to: Double) -> Path {
                    var p = Path()
                    p.addArc(center: center, radius: radius,
                             startAngle: .degrees(150 + 240 * from), endAngle: .degrees(150 + 240 * to),
                             clockwise: false)
                    return p
                }

                ctx.stroke(arc(0, 1), with: .color(.white.opacity(0.10)), lineWidth: 10)
                ctx.stroke(arc(warnFrom, 1), with: .color(.red.opacity(0.35)), lineWidth: 10)
                if ratio > 0.002 {
                    ctx.stroke(arc(0, ratio), with: .color(color.opacity(0.28)), lineWidth: 18)
                    ctx.stroke(arc(0, ratio), with: .color(color), lineWidth: 8)
                }
                for i in 0...24 {
                    let a = (150 + 240 * Double(i) / 24) * .pi / 180
                    let inner: Double = radius - (i % 3 == 0 ? 18 : 13)
                    let outer: Double = radius - 9
                    var tick = Path()
                    tick.move(to: CGPoint(x: cx + outer * cos(a), y: cy + outer * sin(a)))
                    tick.addLine(to: CGPoint(x: cx + inner * cos(a), y: cy + inner * sin(a)))
                    ctx.stroke(tick, with: .color(.white.opacity(i % 3 == 0 ? 0.7 : 0.3)), lineWidth: 1.5)
                }
            }
            VStack(spacing: 0) {
                Text(text)
                    .font(.system(size: 38, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                Text(unit).font(.caption2.bold()).foregroundStyle(.secondary)
            }
            .offset(y: 14)
        }
    }
}

#Preview { ContentView() }
