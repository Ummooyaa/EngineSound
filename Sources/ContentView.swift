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
    @ObservedObject private var settings = SoundSettings.shared   // 2.3.0 全局声音参数
    @State private var overspeedFlash = false
    @AppStorage("statsEnabled") private var statsEnabled = true   // Claude修
    @State private var selfTest: Double = 0   // Claude修：仪表自检动画
    @State private var simAudioExpanded = true   // 「模拟音频」卡片默认展开

    /// 界面徽标直接读 IPA 的真实版本（Info.plist），和侧载页显示永远一致，不再写死。
    private var appVersionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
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

            // 2.3.0 车型页内三分页：标准版 / 可调低音版 / 音量加强版。
            // 三页共用同一套车型卡片与双滑块映射，只是声音模式不同；
            // 不做成三个 Tab 是因为底部已有驾驶/车型/记录，再加三个会挤进「更多」。
            page {
                soundModePicker
                modeControlCard
                dualSliderCard
                simAudioCard
                OpenSimView(engine: engine)
            }
            .tabItem { Label("车型", systemImage: "car.fill") }

            page {
                Toggle("加速计时 / 骑行统计", isOn: $statsEnabled)
                    .font(.headline).foregroundStyle(.white)
                    .padding().racingCard()
                    .onChange(of: statsEnabled) { _, on in engine.setAccelTimerEnabled(on) }
                if statsEnabled {
                    CollapsibleCard(title: "加速计时 · 0~35 码", icon: "timer") { accelerationCard }
                    CollapsibleCard(title: "骑行统计", icon: "map.fill") { tripCard }
                }
                overspeedCard
                tipsCard
            }
            .tabItem { Label("记录", systemImage: "list.bullet.rectangle") }
        }
        .preferredColorScheme(.dark)
        .tint(Racing.accent)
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
            Circle().fill(engine.isRunning ? Color.green : Color.gray).frame(width: 8, height: 8)
            Text(engine.vehicle.rawValue).font(.caption.bold()).foregroundStyle(Racing.accent)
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
            engine.toggleEngine()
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
                Toggle("", isOn: Binding(
                    get: { engine.accelTimerEnabled },
                    set: { engine.setAccelTimerEnabled($0) }
                ))
                .labelsHidden()
                .tint(Racing.accent)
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
                Text(engine.tripStatusText)
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.trailing)
            }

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
                .accessibilityLabel("喇叭，按住响")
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

            // 2.3.0：GPS / 手动改大按钮（原分段控件太窄不好按），手动时带大油门滑杆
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
            if engine.mode == .manual {
                VStack(spacing: 6) {
                    HStack {
                        Text("手动油门").font(.headline.bold()).foregroundStyle(.white)
                        Spacer()
                        Text("\(Int(engine.manualThrottle * 100))%")
                            .font(.headline.bold().monospacedDigit()).foregroundStyle(Racing.accent)
                    }
                    Slider(value: $engine.manualThrottle, in: 0...1)
                        .frame(height: 44)
                    HStack {
                        Text("怠速").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Text("地板油").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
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

    // 「模拟音频」卡片：5 个车型胶囊（自适应网格，短名一排三个、长名一排两个）+ 手动油门
    private var simAudioCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { simAudioExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("模拟音频").font(.title3.bold()).foregroundStyle(Racing.accent)
                    if engine.isRunning {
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                    ForEach(VehicleType.allCases) { v in
                        Button {
                            engine.setVehicle(v)
                        } label: {
                            Text(v.rawValue)
                                .font(.caption.bold())
                                .lineLimit(2).minimumScaleFactor(0.7)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(engine.vehicle == v ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .padding(.horizontal, 8)
                                .background(engine.vehicle == v ? Racing.accent : Color.white.opacity(0.09), in: Capsule())
                                .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(engine.vehicle.subtitle).font(.footnote).foregroundStyle(.secondary)
                // 与移植仿真卡片同款控制：油门滑杆 + 跟随 GPS 开关 + 停止按钮
                Divider().overlay(Color.white.opacity(0.12))
                HStack {
                    Text("油门").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $engine.manualThrottle, in: 0...1)
                        .disabled(engine.mode == .gps)
                    Text("\(Int(engine.manualThrottle * 100))%")
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                }
                HStack {
                    Toggle("跟随 GPS 车速（\(Int(settings.speedCapKmh)) 码拉到 \(Int(settings.redlinePercent))%）",
                           isOn: Binding(
                               get: { engine.mode == .gps },
                               set: { engine.setMode($0 ? .gps : .manual) }
                           ))
                        .font(.subheadline).foregroundStyle(.white)
                    Spacer()
                    if engine.isRunning {
                        Button("停止") { engine.stopEngine() }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Racing.accent2, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                Text("在家模拟：关掉跟随 GPS 后拖滑杆定住油门，记得先点火。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .racingCard()
    }

    // MARK: - 2.3.0 三分页 + 双滑块

    /// 标准版 / 可调低音版 / 音量加强版分页选择（全局声音模式，记住选择）
    private var soundModePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(SoundMode.allCases) { m in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            settings.mode = m
                        }
                    } label: {
                        Text(m.rawValue)
                            .font(.subheadline.bold())
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(settings.mode == m ? .black : .white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(settings.mode == m ? Racing.accent : Color.white.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(settings.mode.note).font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    /// 当前分页的控制卡：标准版无额外控制，低音版开关+强度，加强版响度增益
    @ViewBuilder
    private var modeControlCard: some View {
        switch settings.mode {
        case .standard:
            VStack(alignment: .leading, spacing: 6) {
                Text("标准版").font(.headline).foregroundStyle(.white)
                Text("移植仿真是原版声音不叠低音；V12 / 柴油 / 警笛保持原样。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .racingCard()
        case .bass:
            VStack(alignment: .leading, spacing: 12) {
                Toggle("低音总开关", isOn: $settings.bassEnabled)
                    .font(.headline).foregroundStyle(.white)
                    .tint(Racing.accent)
                HStack {
                    Text("低音强度").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $settings.bassLevel, in: 0...1.5, step: 0.05)
                        .disabled(!settings.bassEnabled)
                    Text("\(Int(settings.bassLevel * 100))%")
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .opacity(settings.bassEnabled ? 1 : 0.4)
                Text("100% 等于旧拉满；关掉总开关回到标准。调到喇叭不破音为止，设置会记住。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .racingCard()
        case .boost:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("响度加强").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $settings.boostGain, in: 1...3, step: 0.1)
                    Text(String(format: "%.1fx", settings.boostGain))
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                Text("音响开满还小就往上拉；带软限幅防削波，拉太高会糊会爆，先把低音和红线调到不破再加强。设置会记住。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .racingCard()
        }
    }

    /// 双滑块自定义（带记忆，三页共用）：速度上限 × 红线百分比交叉映射
    private var dualSliderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("速度 / 红线自定义").font(.headline).foregroundStyle(.white)
            HStack {
                Text("速度上限").font(.caption).foregroundStyle(.secondary)
                Slider(value: $settings.speedCapKmh, in: 1...50, step: 1)
                Text("\(Int(settings.speedCapKmh)) 码")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            HStack {
                Text("红线百分比").font(.caption).foregroundStyle(.secondary)
                Slider(value: $settings.redlinePercent, in: 0...100, step: 5)
                Text("\(Int(settings.redlinePercent))%")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            Text("骑到 \(Int(settings.speedCapKmh)) 码拉到红线 \(Int(settings.redlinePercent))%。例：上限 5 码、红线 100%，5 码就拉满；上限 50 码、红线 20%，50 码也只拉 20%。GPS 和手动油门都走这套，设置会记住。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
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

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("使用提示").font(.headline)
            Text("• 先点火，再骑行；声浪随时速升降，速度上限与红线百分比在车型页双滑块里调（默认 35 码拉到 80%）。\n• 支持后台播放，锁屏也能响；GPS 模式请允许定位。\n• 接蓝牙音响/车载音响低频更震，手机喇叭效果有限。\n• 注意音量，别扰民；骑行时别看手机，安全第一。\n• 倒车先开倒车开关，哔哔声提醒路人。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .racingCard()
    }
}

/// 折叠卡片：次要设置默认收起，页面不拖长
struct CollapsibleCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: icon).foregroundStyle(Racing.accent)
                    Text(title).font(.headline).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .buttonStyle(.plain)
            if expanded { content() }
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
