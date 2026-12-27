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
    @State private var overspeedFlash = false
    @State private var selfTest: Double = 0   // Claude修：仪表自检动画
    @State private var simAudioExpanded = true   // 「模拟音频」卡片默认展开
    // 2.4.5 声浪轮换：随机/顺序，每 5 分钟换一种；警笛和喷气不参与。
    @State private var rotationMode: RotationMode = .off
    @State private var rotationLastSwitch = Date()
    enum RotationMode { case off, random, sequential }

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
        [.original(.v12), .original(.truckDiesel)]
            + OpenSimGroup.allCases.flatMap { OpenSimCatalog.specs(for: $0) }.map { .sim($0) }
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
    private func rotationTick() {
        guard rotationMode != .off, engine.isRunning || engine.isStarting,
              Date().timeIntervalSince(rotationLastSwitch) >= 300 else { return }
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
    }

    /// 2.4.4 点火/熄火统一入口，按当前选择恢复：
    /// 熄火只停声不改选择（选中仿真时保持静音，淡出不闪原声浪）；
    /// 点火选中仿真就恢复仿真播放（已在播不重启），
    /// 选中原车型就解除静音播原声浪。
    private func toggleIgnition() {
        if engine.isRunning || engine.isStarting {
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

    /// 2.4.4 模拟音频卡「停止」：等同熄火，只停声不改选择。
    private func stopOriginal() {
        sim.stop()
        engine.setSimMuted(sim.selectedId != nil)
        engine.stopEngine()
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

            // 2.4.0 车型页：GPS/手动选择 + 速度/转速自定义（低音、响度
            // 胶囊开关同卡）+ 模拟音频 + 开源仿真。手动油门只有一个滑杆，
            // 在模拟音频卡里，仿真卡共用同一油门值。
            page {
                driveModeCard
                dualSliderCard
                simAudioCard
                OpenSimView(engine: engine, sim: sim)
            }
            .tabItem { Label("车型", systemImage: "car.fill") }

            // 2.4.0 记录页默认展开、去重复：超速提醒最上面，
            // 加速 0~35 / 0~50 / 骑行统计各一张卡、各带胶囊开关。
            page {
                overspeedCard
                accelerationCard.padding().racingCard()
                accel50Card
                tripCard.padding().racingCard()
            }
            .tabItem { Label("记录", systemImage: "list.bullet.rectangle") }
        }
        .preferredColorScheme(.dark)
        .tint(Racing.accent)
        .onReceive(Timer.publish(every: 10, on: .main, in: .common).autoconnect()) { _ in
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
            if engine.isOverspeed {
                Label("超速！超过 \(Int(engine.overspeedLimitKmh)) 码", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline.bold()).foregroundStyle(.red)
            }
            HStack(spacing: 8) {
                Text("油门").font(.caption).foregroundStyle(.secondary)
                ProgressView(value: min(1, max(0, engine.throttle))).tint(Racing.accent)
                Text("\(Int(engine.throttle * 100))%").font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
            }
            Text("运动状态：\(engine.motionStateText) · 前后加速度 \(String(format: "%+.2f", engine.longitudinalAccelG))g")
                .font(.footnote).foregroundStyle(engine.effectiveReverse ? .orange : .secondary)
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
        .overlay {
            if engine.isOverspeed {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.red, lineWidth: 4)
                    .opacity(overspeedFlash ? 1 : 0.15)
            }
        }
        .onChange(of: engine.isOverspeed) { _, over in
            if over {
                overspeedFlash = false
                withAnimation(.easeInOut(duration: 0.35).repeatForever(autoreverses: true)) {
                    overspeedFlash = true
                }
            } else {
                withAnimation(.default) { overspeedFlash = false }
            }
        }
    }

    // Claude修：圆形点火按钮
    private var startButton: some View {
        Button {
            toggleIgnition()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "power").font(.system(size: 30, weight: .bold))
                Text(engine.isStarting ? "打火中" : (engine.isRunning ? "熄火" : "点火"))
                    .font(.caption.bold())
            }
            .foregroundStyle(.white)
            .frame(width: 92, height: 92)
            .background(LinearGradient(colors: engine.isRunning ? [.red, .orange] : [.green, .teal],
                                       startPoint: .top, endPoint: .bottom), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 3))
            .shadow(color: (engine.isRunning ? Color.red : Color.green).opacity(0.45), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    /// 1.9 加速计时：0~35 码（电瓶车版百公里），停车停稳自动待命，起步自动计时
    private var accelerationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "timer")
                    .font(.title3.bold()).foregroundStyle(Racing.accent)
                Text("加速计时 · 0~35 码").font(.headline).foregroundStyle(.white)
                if engine.accelIsNewBest && engine.accelTimerState == .finished {
                    Text("新纪录")
                        .font(.caption.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.yellow, in: Capsule())
                }
                Spacer()
                capsuleSwitch(isOn: Binding(
                    get: { engine.accelTimerEnabled },
                    set: { engine.setAccelTimerEnabled($0) }
                ))
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(accelDisplayTime)
                    .font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(accelTimeColor)
                Text("秒").font(.headline.bold()).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(engine.accelStatusText)
                        .font(.subheadline.bold())
                        .foregroundStyle(accelTimeColor)
                        .multilineTextAlignment(.trailing)
                    Text(engine.mode == .gps ? "GPS 真实车速计成绩" : "手动模式不计成绩")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
            }

            // 进度：当前码数 / 35
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: 10)
                    Capsule()
                        .fill(LinearGradient(colors: [Racing.accent, Racing.accent2],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, engine.speedKmh / 35))), height: 10)
                }
            }
            .frame(height: 10)
            .animation(.easeOut(duration: 0.15), value: engine.speedKmh)

            // 分段成绩
            if engine.accelSplit10 != nil || engine.accelSplit20 != nil || engine.accelSplit30 != nil {
                HStack(spacing: 12) {
                    accelSplitView(title: "0~10 码", value: engine.accelSplit10)
                    accelSplitView(title: "0~20 码", value: engine.accelSplit20)
                    accelSplitView(title: "0~30 码", value: engine.accelSplit30)
                }
            }

            HStack(spacing: 12) {
                accelRecordView(icon: "trophy.fill", title: "历史最佳",
                                value: engine.accelBestTime.map { String(format: "%.2f 秒", $0) } ?? "暂无",
                                sub: engine.accelBestDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "冲一趟 35 码就有")
                accelRecordView(icon: "flag.checkered", title: "上一趟",
                                value: engine.accelLastTime.map { String(format: "%.2f 秒", $0) } ?? "暂无",
                                sub: "已完成 \(engine.accelRunCount) 趟")
            }

            HStack {
                Text("停车停稳自动待命，起步自动开始，冲到 35 码自动停表；中途停下或明显减速作废。骑行别看手机，安全第一。")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                Spacer()
                if engine.accelBestTime != nil {
                    Button("清除最佳") { engine.resetAccelBest() }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(.white.opacity(0.7))
                }
            }
        }
        .overlay {
            if engine.accelTimerState == .ready {
                RoundedRectangle(cornerRadius: 20).stroke(Color.green.opacity(0.7), lineWidth: 2)
            } else if engine.accelTimerState == .timing {
                RoundedRectangle(cornerRadius: 20).stroke(Racing.accent.opacity(0.8), lineWidth: 2)
            }
        }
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

    /// 2.0 单次骑行统计：点火开始、熄火结算，带历史记录
    private var tripCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "map.fill")
                    .font(.title3.bold()).foregroundStyle(Racing.accent)
                Text("骑行统计").font(.headline).foregroundStyle(.white)
                if engine.tripActive {
                    Text("统计中")
                        .font(.caption.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.green, in: Capsule())
                }
                Spacer()
                capsuleSwitch(isOn: Binding(
                    get: { engine.tripStatsEnabled },
                    set: { engine.setTripStatsEnabled($0) }
                ))
            }
            Text(engine.tripStatusText)
                .font(.caption).foregroundStyle(.white.opacity(0.55))

            // 本次四项：时间 / 距离 / 平均速度 / 最高速度
            HStack(spacing: 10) {
                tripStatView(icon: "clock.fill", title: "骑行时间",
                             value: formatDuration(engine.tripElapsedSec),
                             sub: "移动 \(formatDuration(engine.tripMovingSec))")
                tripStatView(icon: "road.lanes", title: "距离",
                             value: formatDistance(engine.tripDistanceKm),
                             sub: engine.mode == .gps ? "GPS 累计" : "手动不计")
            }
            HStack(spacing: 10) {
                tripStatView(icon: "gauge.medium", title: "平均速度",
                             value: String(format: "%.1f 码", engine.tripAvgSpeedKmh),
                             sub: "移动均速 \(String(format: "%.1f", engine.tripMovingAvgSpeedKmh)) 码")
                tripStatView(icon: "flame.fill", title: "最高速度",
                             value: String(format: "%.0f 码", engine.tripMaxSpeedKmh),
                             sub: "本次最高")
            }

            // 上次结算
            if !engine.tripActive, let last = engine.lastTrip {
                Text("上次：\(formatDistance(last.distanceKm)) · \(formatDuration(last.durationSec)) · 均速 \(String(format: "%.1f", last.avgSpeedKmh)) 码 · 最高 \(String(format: "%.0f", last.maxSpeedKmh)) 码 · \(last.vehicleName)")
                    .font(.footnote).foregroundStyle(.white.opacity(0.75))
            }

            // 历史记录（最近 5 条）
            if !engine.rideHistory.isEmpty {
                Divider().overlay(Color.white.opacity(0.12))
                HStack {
                    Text("历史记录（共 \(engine.rideHistory.count) 次 · 累计 \(formatDistance(engine.rideTotalDistanceKm))）")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                    Spacer()
                    Button("清除历史") { engine.clearRideHistory() }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(.white.opacity(0.7))
                }
                ForEach(engine.rideHistory.prefix(5)) { record in
                    HStack(spacing: 8) {
                        Text(record.startDate.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(formatDistance(record.distanceKm)) · \(formatDuration(record.durationSec)) · 均 \(String(format: "%.0f", record.avgSpeedKmh)) · 最高 \(String(format: "%.0f", record.maxSpeedKmh)) 码")
                            .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                    }
                }
                Text("点火自动开始、熄火自动结算；太短的（<0.1km 且 <60 秒）不进历史。平均速度含等红灯，移动均速不含。")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            } else {
                Text("点火自动开始、熄火自动结算，骑一趟就有历史记录。")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
        }
        .overlay {
            if engine.tripActive {
                RoundedRectangle(cornerRadius: 20).stroke(Color.green.opacity(0.55), lineWidth: 2)
            }
        }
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
            // 2.1.6：第一排 倒车 / 点火 / 转向（左右转向合成一个，声音一样）；
            // 第二排 超速音频开关 / 大喇叭 / 校准（原倒车位置改超速音频）
            HStack {
                Button {
                    engine.setReverseManual(!engine.reverseManual)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "r.circle.fill").font(.headline)
                        Text(engine.reverseManual ? "倒车中" : "倒车").font(.caption.bold())
                    }
                    .foregroundStyle(engine.reverseManual ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(engine.reverseManual ? Color.red : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .frame(width: 84)
                Spacer()
                startButton
                Spacer()
                turnToggleButton.frame(width: 84)
            }
            HStack {
                Button {
                    engine.setOverspeedEnabled(!engine.overspeedEnabled)
                } label: {
                    roundLabel(title: engine.overspeedEnabled ? "超速音频开" : "超速音频",
                               icon: engine.overspeedEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                               active: engine.overspeedEnabled)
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
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !engine.isHornPressed { engine.setHornPressed(true) }
                        }
                        .onEnded { _ in engine.setHornPressed(false) }
                )
                .accessibilityLabel("喇叭，轻点短响，按住长响")
                Spacer()
                Button {
                    engine.calibrateForward()
                } label: {
                    roundLabel(title: engine.forwardCalibrated ? "重新校准" : "校准车头", icon: "location.north.fill",
                               active: false)
                }
                .buttonStyle(.plain)
            }
            if engine.autoReverseDetected {   // Claude修：保留原倒车按钮里的疑似倒车提示
                Text("加速度计：疑似倒车").font(.caption).foregroundStyle(.orange)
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

            Divider().overlay(Color.white.opacity(0.12))

            // 排气阀门：开=炸，关=闷
            HStack(spacing: 12) {
                Image(systemName: engine.exhaustValveOpen ? "flame.fill" : "moon.fill")
                    .font(.title2)
                    .foregroundStyle(engine.exhaustValveOpen ? Racing.accent : .cyan)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("排气阀门 \(engine.exhaustValveOpen ? "开 · 炸" : "关 · 闷")")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                    Text(engine.exhaustValveOpen
                         ? "阀门全开：排气通透、低音更猛、回火更响。"
                         : "阀门关闭：排气闷声、低调不扰民。")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { engine.exhaustValveOpen },
                    set: { engine.setExhaustValveOpen($0) }
                ))
                .labelsHidden()
                .tint(Racing.accent)
            }

            // 2.4.0 超速提醒开关（与记录页超速提醒卡同一状态，任一处改两处同步）
            HStack(spacing: 12) {
                Image(systemName: engine.overspeedEnabled ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(engine.overspeedEnabled ? .red : .secondary)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("超速提醒 \(engine.overspeedEnabled ? "开" : "关")")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                    Text("超过 \(Int(engine.overspeedLimitKmh)) 码双哔提醒 + 红闪，限速在记录页调。")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { engine.overspeedEnabled },
                    set: { engine.setOverspeedEnabled($0) }
                ))
                .labelsHidden()
                .tint(Racing.accent)
            }

        }
        .padding()
        .racingCard()
    }

    // Claude修：圆形小按钮样式
    private func roundLabel(title: String, icon: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title2.bold())
            Text(title).font(.caption2.bold())
        }
        .foregroundStyle(.white)
        .frame(width: 72, height: 72)
        .background(active ? Color.red : Color.white.opacity(0.09), in: Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
    }

    // 2.1.6：转向合成一个开关（左右声音一样），内部用 .left 表示开
    private var turnToggleButton: some View {
        let selected = engine.turnSignal != .off
        return TimelineView(.periodic(from: .now, by: 0.353)) { context in
            let blinkOn = Int(context.date.timeIntervalSince1970 / 0.353) % 2 == 0
            Button {
                engine.setTurnSignal(selected ? .off : .left)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "arrow.left.and.right")
                        .font(.headline)
                        .opacity(selected && !blinkOn ? 0.25 : 1)
                    Text("转向").font(.caption.bold())
                }
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(selected ? Color.green : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12))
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

    // 「模拟音频」卡片：车型胶囊（自适应网格，短名一排三个、长名一排两个）+ 手动油门
    private var simAudioCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { simAudioExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("模拟音频").font(.title3.bold()).foregroundStyle(Racing.accent)
                    if engine.isRunning && !engine.simMuted {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text("播放中").font(.caption.bold()).foregroundStyle(Racing.accent)
                    }
                    Spacer()
                    Image(systemName: simAudioExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if simAudioExpanded {
                // 2.4.5 轮换按钮：点开后每 5 分钟自动换一种声浪（警笛/喷气不参与），再点关
                HStack(spacing: 10) {
                    rotationButton(title: "随机轮换", icon: "shuffle", mode: .random)
                    rotationButton(title: "顺序轮换", icon: "arrow.right.circle", mode: .sequential)
                }
                if rotationMode != .off {
                    Text(rotationMode == .random
                         ? "随机轮换中：点火播放时每 5 分钟随机换一种，警笛和喷气不参与。再点一次关闭。"
                         : "顺序轮换中：点火播放时每 5 分钟按列表换下一种，警笛和喷气不参与。再点一次关闭。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                    ForEach(VehicleType.allCases) { v in
                        // 2.4.4 高亮 = 当前选中：选了仿真时原车型不高亮
                        let selected = sim.selectedId == nil && engine.vehicle == v
                        Button {
                            selectOriginal(v)
                        } label: {
                            Text(v.rawValue)
                                .font(.caption.bold())
                                .lineLimit(2).minimumScaleFactor(0.7)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(selected ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .padding(.horizontal, 8)
                                .background(selected ? Racing.accent : Color.white.opacity(0.09), in: Capsule())
                                .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(engine.vehicle.subtitle).font(.footnote).foregroundStyle(.secondary)
                // 2.4.0：唯一的手动油门滑杆（仿真卡共用同一油门值，不重复加）。
                // GPS/手动在车型页顶部整体选，卡片内不再有跟随开关。
                Divider().overlay(Color.white.opacity(0.12))
                HStack {
                    Text("手动油门").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $engine.manualThrottle, in: 0...1)
                        .disabled(engine.mode == .gps)
                    Text("\(Int(engine.manualThrottle * 100))%")
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    if engine.isRunning {
                        Button("停止") { stopOriginal() }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Racing.accent2, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                Text(engine.mode == .gps
                     ? "当前跟随 GPS 车速；切到手动油门后拖滑杆定住油门，记得先点火。"
                     : "手动油门中：拖滑杆定住油门，记得先点火。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .racingCard()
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
                 : "手动油门：拖模拟音频卡里的滑杆定油门（只有一个滑杆，仿真卡共用）。")
                .font(.footnote).foregroundStyle(.secondary)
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
                Text("低音强度").font(.subheadline.bold()).foregroundStyle(.white)
                Spacer()
                capsuleSwitch(isOn: $settings.bassEnabled)
            }
            HStack {
                Text("强度").font(.caption).foregroundStyle(.secondary)
                Slider(value: $settings.bassLevel, in: 0...1.5, step: 0.05)
                    .disabled(!settings.bassEnabled)
                Text("\(Int(settings.bassLevel * 100))%")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .opacity(settings.bassEnabled ? 1 : 0.4)

            Divider().overlay(Color.white.opacity(0.12))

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


            Text("低音是额外叠层，关掉回原声，不改原音源。响度最高 +30dB，带软限幅防削波，拉太高会糊会爆，先把低音和转速上限调到不破再加强。设置会记住。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    /// 2.4.0 0~47 码加速：单独卡片、胶囊开关。与 0~35 共用一趟计时，
    /// 冲过 35 先记 35 成绩线，再冲到 50 记 50 成绩。
    private var accel50Card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "timer")
                    .font(.title3.bold()).foregroundStyle(Racing.accent)
                Text("加速计时 · 0~47 码").font(.headline).foregroundStyle(.white)
                if engine.accel50IsNewBest && engine.accelTimerState == .finished {
                    Text("新纪录")
                        .font(.caption.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.yellow, in: Capsule())
                }
                Spacer()
                capsuleSwitch(isOn: Binding(
                    get: { engine.accel50Enabled },
                    set: { engine.setAccel50Enabled($0) }
                ))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(accel50DisplayTime)
                    .font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(accelTimeColor)
                Text("秒").font(.headline.bold()).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(engine.accelStatusText)
                        .font(.subheadline.bold())
                        .foregroundStyle(accelTimeColor)
                        .multilineTextAlignment(.trailing)
                    Text(engine.mode == .gps ? "GPS 真实车速计成绩" : "手动模式不计成绩")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: 10)
                    Capsule()
                        .fill(LinearGradient(colors: [Racing.accent, Racing.accent2],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, engine.speedKmh / 47))), height: 10)
                }
            }
            .frame(height: 10)
            .animation(.easeOut(duration: 0.15), value: engine.speedKmh)
            if engine.accelSplit35 != nil {
                HStack(spacing: 12) {
                    accelSplitView(title: "0~35 码", value: engine.accelSplit35)
                }
            }
            HStack(spacing: 12) {
                accelRecordView(icon: "trophy.fill", title: "历史最佳",
                                value: engine.accel50BestTime.map { String(format: "%.2f 秒", $0) } ?? "暂无",
                                sub: engine.accel50BestDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "冲一趟 47 码就有")
                accelRecordView(icon: "flag.checkered", title: "上一趟",
                                value: engine.accel50LastTime.map { String(format: "%.2f 秒", $0) } ?? "暂无",
                                sub: "已完成 \(engine.accel50RunCount) 趟")
            }
            HStack {
                Text("开关开着时，冲过 35 码先记 35 成绩线、不停表，冲到 47 码停表记 50 成绩；关着只记 35。停车停稳自动待命，骑行别看手机。")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                Spacer()
                if engine.accel50BestTime != nil {
                    Button("清除最佳") { engine.resetAccel50Best() }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(.white.opacity(0.7))
                }
            }
        }
        .padding()
        .racingCard()
        .overlay {
            if engine.accel50Enabled && engine.accelTimerState == .ready {
                RoundedRectangle(cornerRadius: 20).stroke(Color.green.opacity(0.7), lineWidth: 2)
            } else if engine.accel50Enabled && engine.accelTimerState == .timing {
                RoundedRectangle(cornerRadius: 20).stroke(Racing.accent.opacity(0.8), lineWidth: 2)
            }
        }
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

    private var overspeedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("超速提醒").font(.headline)
            Toggle("开启超速提醒（默认关）", isOn: Binding(
                get: { engine.overspeedEnabled },
                set: { engine.setOverspeedEnabled($0) }
            ))
            .font(.subheadline)
            HStack {
                Text("超过").font(.subheadline)
                Slider(value: Binding(
                    get: { engine.overspeedLimitKmh },
                    set: { engine.setOverspeedLimit($0) }
                ), in: 10...60, step: 1)
                Text("\(Int(engine.overspeedLimitKmh)) 码").font(.subheadline.bold())
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .disabled(!engine.overspeedEnabled)
            .opacity(engine.overspeedEnabled ? 1 : 0.4)
            Text("自己定多少码算超速：超过设定码数就双哔提醒 + 界面红闪，降下来自动停。设置会记住。手动油门模式虚拟车速超了也会响，方便在家试。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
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
