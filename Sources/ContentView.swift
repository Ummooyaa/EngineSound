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
        self.background(Racing.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Racing.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

struct ContentView: View {
    @StateObject private var engine = EngineManager()
    @State private var overspeedFlash = false

    /// 界面徽标直接读 IPA 的真实版本（Info.plist），和侧载页显示永远一致，不再写死。
    private var appVersionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                gaugeCard
                startButton
                accelerationCard
                tripCard
                controlsCard
                vehicleCard
                modeCard
                if engine.mode == .manual { manualCard }
                CollapsibleCard(title: "更多设置（硬件 / 超速 / 音量 / 提示）", icon: "slider.horizontal.3") {
                    VStack(spacing: 16) {
                        hardwareCard
                        overspeedCard
                        volumeCard
                        tipsCard
                    }
                }
            }
            .padding()
        }
        .background(
            LinearGradient(colors: [Racing.bgTop, Racing.bgBottom],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
        .preferredColorScheme(.dark)
        .tint(Racing.accent)
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "flag.checkered")
                    .font(.title2.bold()).foregroundStyle(Racing.accent)
                Text("声浪模拟").font(.largeTitle.bold()).foregroundStyle(.white)
                Text(appVersionText)
                    .font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(LinearGradient(colors: [Racing.accent, Racing.accent2],
                                               startPoint: .leading, endPoint: .trailing),
                                in: Capsule())
            }
            Text("ENGINE SOUND · 时速 0~35 直接拉满声浪")
                .font(.caption.bold()).foregroundStyle(.white.opacity(0.55))
                .tracking(1.5)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private var gaugeCard: some View {
        VStack(spacing: 8) {
            RPMGauge(rpm: engine.rpm, redline: engine.vehicle.redlineRPM)
                .frame(height: 190)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: engine.rpm)
            VStack(spacing: 0) {
                Text("\(Int(engine.speedKmh.rounded()))")
                    .font(.system(size: 76, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(engine.isOverspeed ? .red : .white)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: Int(engine.speedKmh.rounded()))
                Text("km/h · 码").font(.subheadline.bold()).foregroundStyle(.secondary)
                if engine.isOverspeed {
                    Label("超速！超过 \(Int(engine.overspeedLimitKmh)) 码", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline.bold()).foregroundStyle(.red)
                }
            }
            HStack(spacing: 24) {
                statView(title: "挡位", value: engine.effectiveReverse && engine.isRunning ? "R" : (engine.shiftEffectEnabled && engine.isRunning ? "\(engine.gear)" : "—"), unit: engine.effectiveReverse ? "倒车" : (engine.shiftEffectEnabled ? "挡" : "无换挡"))
                statView(title: "油门", value: "\(Int(engine.throttle * 100))", unit: "%")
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

    private func statView(title: String, value: String, unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 34, weight: .bold, design: .rounded))
            Text("\(title) \(unit)").font(.footnote).foregroundStyle(.secondary)
        }
        .frame(minWidth: 80)
    }

    private var startButton: some View {
        Button {
            engine.toggleEngine()
        } label: {
            Label(engine.isStarting ? "打火中…" : (engine.isRunning ? "熄火" : "点火启动"),
                  systemImage: "power")
                .font(.title3.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: engine.isRunning ? [.red, .orange] : [.green, .teal],
                           startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: (engine.isRunning ? Color.red : Color.green).opacity(0.45), radius: 12, y: 4)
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
        .padding()
        .racingCard()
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
        .padding()
        .racingCard()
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
            Text("驾驶控制").font(.headline).foregroundStyle(.white)

            // Claude修：喇叭风格选择器，放在喇叭按钮上方；选择由 EngineManager 保存。
            VStack(alignment: .leading, spacing: 6) {
                Text("喇叭风格").font(.caption).foregroundStyle(.white.opacity(0.7))
                Picker("喇叭风格", selection: $engine.hornStyle) {
                    ForEach(HornStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            // 喇叭：按住响、松开停（未点火也能按）
            HStack(spacing: 12) {
                VStack(spacing: 4) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(engine.isHornPressed ? .white : Racing.accent)
                    Text(engine.isHornPressed ? "喇叭响着…" : "按住喇叭")
                        .font(.caption.bold()).foregroundStyle(.white)
                }
                .frame(width: 104, height: 84)
                .background(
                    engine.isHornPressed
                        ? AnyShapeStyle(LinearGradient(colors: [Racing.accent, Racing.accent2],
                                                       startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Color.white.opacity(0.07)),
                    in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(engine.isHornPressed ? Racing.accent : Racing.border, lineWidth: 1))
                .scaleEffect(engine.isHornPressed ? 0.96 : 1)
                .animation(.easeOut(duration: 0.1), value: engine.isHornPressed)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !engine.isHornPressed { engine.setHornPressed(true) }
                        }
                        .onEnded { _ in engine.setHornPressed(false) }
                )
                .accessibilityLabel("喇叭，按住响")

                VStack(alignment: .leading, spacing: 8) {
                    Text("转向灯").font(.subheadline.bold()).foregroundStyle(.white)
                    HStack(spacing: 8) {
                        ForEach(TurnSignal.allCases) { signal in
                            turnSignalButton(signal)
                        }
                    }
                    Text("继电器哒哒声 + 箭头闪烁，左右转向分开控制。")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // 倒车醒目大按钮
            Button {
                engine.setReverseManual(!engine.reverseManual)
            } label: {
                HStack(spacing: 12) {
                    Text("R").font(.system(size: 34, weight: .heavy, design: .rounded))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engine.reverseManual ? "倒车中 · 哔哔提醒" : "倒车")
                            .font(.title3.bold())
                        Text(engine.autoReverseDetected ? "加速度计：疑似倒车" : "点开哔哔 + 低速声浪，再点关闭")
                            .font(.caption).opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: engine.reverseManual ? "speaker.wave.3.fill" : "arrow.uturn.backward")
                        .font(.title2.bold())
                }
                .foregroundStyle(.white)
                .padding(.vertical, 16).padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
                .background(engine.reverseManual
                    ? AnyShapeStyle(LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.white.opacity(0.09)),
                    in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(engine.reverseManual ? Color.red : Color.white.opacity(0.25), lineWidth: engine.reverseManual ? 2 : 1))
                .shadow(color: engine.reverseManual ? Color.red.opacity(0.55) : .clear, radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            HStack {
                Button(engine.forwardCalibrated ? "重新校准车头方向" : "校准车头方向") {
                    engine.calibrateForward()
                }
                .buttonStyle(.bordered).tint(.white.opacity(0.7))
                Spacer()
                Text("GPS 分不清方向，手动开关最准")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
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
        }
        .padding()
        .racingCard()
    }

    private func turnSignalButton(_ signal: TurnSignal) -> some View {
        let selected = engine.turnSignal == signal
        return TimelineView(.periodic(from: .now, by: 0.353)) { context in
            let blinkOn = Int(context.date.timeIntervalSince1970 / 0.353) % 2 == 0
            Button {
                engine.setTurnSignal(selected && signal != .off ? .off : signal)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: signal.icon)
                        .font(.headline)
                        .opacity(selected && signal != .off && !blinkOn ? 0.25 : 1)
                    Text(signal.rawValue).font(.caption.bold())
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

    private var vehicleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("车型").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(VehicleType.allCases) { v in
                    Button {
                        engine.setVehicle(v)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: v.icon)
                                .font(.system(size: 24))
                                .frame(width: 44, height: 44)
                                .background(engine.vehicle == v ? Color.orange.opacity(0.2) : Color.white.opacity(0.08), in: Circle())
                                .foregroundStyle(engine.vehicle == v ? .orange : .white)
                            Text(v.rawValue).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            Text(v.subtitle).font(.caption2).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(engine.vehicle == v ? .orange : .white.opacity(0.35))
                }
            }
            Toggle("换挡音效（电瓶车无换挡，默认关）", isOn: $engine.shiftEffectEnabled)
                .font(.subheadline)
        }
        .padding()
        .racingCard()
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("模式").font(.headline)
            Picker("模式", selection: Binding(
                get: { engine.mode },
                set: { engine.setMode($0) }
            )) {
                ForEach(DriveMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            Text(engine.mode == .gps
                 ? "骑电瓶车用：时速 0~35 直接映射转速，35 码拉满红线，无换挡。加速更炸，收油回火。"
                 : "在家演示：拖油门滑杆轰油门。开了换挡音效才会升挡掉转。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("硬件配合").font(.headline)
            // 压弯倾斜指示条：中间直立，往哪边倾滑块往哪边跑
            VStack(spacing: 4) {
                HStack {
                    Text("左倾").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(engine.leanText) \(Int(abs(engine.leanDegrees).rounded()))°")
                        .font(.subheadline.bold())
                        .foregroundStyle(abs(engine.leanDegrees) > 15 ? .orange : .white)
                    Spacer()
                    Text("右倾").font(.caption).foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.14)).frame(height: 10)
                        Capsule().fill(Color.orange).frame(width: 22, height: 22)
                            .offset(x: (geo.size.width - 22) * CGFloat(min(1, max(0, (engine.leanDegrees + 45) / 90))))
                    }
                }
                .frame(height: 22)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: engine.leanDegrees)
            }
            HStack(spacing: 12) {
                hardwareStat(icon: "mountain.2.fill", title: "坡度",
                             value: String(format: "%+.1f%%", engine.gradePercent),
                             sub: engine.gradePercent > 2 ? "上坡吃力" : (engine.gradePercent < -3 ? "下坡收油" : "平路"))
                hardwareStat(icon: "gauge.with.dots.needle.50percent", title: "海拔变化",
                             value: String(format: "%+.1fm", engine.relativeAltitudeM),
                             sub: engine.pressureKPa > 0 ? String(format: "%.1f kPa", engine.pressureKPa) : "气压计待命")
                hardwareStat(icon: "safari.fill", title: "方向",
                             value: engine.headingText,
                             sub: engine.headingDegrees >= 0 ? "\(Int(engine.headingDegrees.rounded()))°" : "指南针待命")
            }
            Toggle("震动马达模拟引擎震动（转速越高震越强）", isOn: Binding(
                get: { engine.hapticsEnabled },
                set: { engine.setHapticsEnabled($0) }
            ))
            .font(.subheadline)
            Toggle("闪光灯倒车闪烁（可选，默认关）", isOn: Binding(
                get: { engine.torchReverseEnabled },
                set: { engine.setTorchReverseEnabled($0) }
            ))
            .font(.subheadline)
            if engine.hardwareStatusText.contains("不可用") || engine.hardwareStatusText.contains("无气压计") {
                Text(engine.hardwareStatusText).font(.footnote).foregroundStyle(.orange)
            }
            Text("陀螺仪测压弯倾斜：倾得越狠声浪越炸、声像往倾斜方向偏。气压计测海拔算坡度：上坡油门自动加深。指南针显示朝向。点火后开始识别，手机竖装支架最准。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    private func hardwareStat(icon: String, title: String, value: String, sub: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.title3).foregroundStyle(.orange)
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(sub).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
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

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("油门").font(.headline)
            Slider(value: $engine.manualThrottle, in: 0...1)
            HStack {
                Text("怠速").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text("地板油").font(.footnote).foregroundStyle(.secondary)
            }
            Text(engine.isHoldingThrottle ? "轰油门中…松开回落" : "按住轰油门")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(engine.isHoldingThrottle ? Color.red : Color.orange,
                            in: RoundedRectangle(cornerRadius: 16))
                .scaleEffect(engine.isHoldingThrottle ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: engine.isHoldingThrottle)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !engine.isHoldingThrottle { engine.setThrottleHold(true) }
                        }
                        .onEnded { _ in engine.setThrottleHold(false) }
                )
            Text("在家模拟：按住按钮油门往上爬，松开自动回落到怠速；也可以拖上面滑杆定住油门。记得先点火。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("音量").font(.headline)
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $engine.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            Text("低音已默认拉满：所有声浪都带 18~60Hz 次谐波 + 低八度层 + 低频共振峰 + 排气轰鸣，接蓝牙音响/低音炮最震，先听到低音再看到车。2.0.5 去滋版：带缸字车型保持，其余车型再降脉冲/高频、强低通、留足余量防削波，整体小声一点，把音响开大听低音。别扰民。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .racingCard()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("使用提示").font(.headline)
            Text("• 先点火，再骑行；声浪随时速升降，35 码拉满。\n• 支持后台播放，锁屏也能响；GPS 模式请允许定位。\n• 接蓝牙音响/车载音响低频更震，手机喇叭效果有限。\n• 注意音量，别扰民；骑行时别看手机，安全第一。\n• 倒车先开倒车开关，哔哔声提醒路人。")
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

/// 转速表：弧形刻度 + 指针，红线区红色。
struct RPMGauge: View, Animatable {
    var rpm: Double
    let redline: Double
    var animatableData: Double {
        get { rpm }
        set { rpm = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height * 0.92)
            let radius = min(size.width * 0.44, size.height * 0.88)
            let startAngle = 150.0   // 度，左下
            let sweep = 240.0

            func point(angleDeg: Double, r: Double) -> CGPoint {
                let a = angleDeg * .pi / 180
                return CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
            }

            // 背景弧
            var bg = Path()
            bg.addArc(center: center, radius: radius,
                      startAngle: .degrees(startAngle), endAngle: .degrees(startAngle + sweep),
                      clockwise: false)
            ctx.stroke(bg, with: .color(.white.opacity(0.14)), lineWidth: 10)

            // 红线弧（6500 起）
            let gaugeMax = redline * 1.07
            let redStart = startAngle + sweep * (redline * 0.87 / gaugeMax)
            var red = Path()
            red.addArc(center: center, radius: radius,
                       startAngle: .degrees(redStart), endAngle: .degrees(startAngle + sweep),
                       clockwise: false)
            ctx.stroke(red, with: .color(.red.opacity(0.8)), lineWidth: 10)

            // 刻度 0~8 等分（按车型红线缩放，摩托到 14 千转）
            for i in 0...8 {
                let ang = startAngle + sweep * Double(i) / 8
                let p1 = point(angleDeg: ang, r: radius - 14)
                let p2 = point(angleDeg: ang, r: radius - 26)
                var tick = Path()
                tick.move(to: p1); tick.addLine(to: p2)
                ctx.stroke(tick, with: .color(i >= 7 ? .red : .white.opacity(0.75)), lineWidth: 2)
                let labelPos = point(angleDeg: ang, r: radius - 42)
                ctx.draw(Text("\(Int((gaugeMax / 8 * Double(i) / 1000).rounded()))").font(.caption.bold())
                    .foregroundColor(i >= 7 ? .red : .white.opacity(0.8)), at: labelPos)
            }

            // 指针
            let ratio = min(1, max(0, rpm / gaugeMax))
            let needleAngle = startAngle + sweep * ratio
            var needle = Path()
            needle.move(to: center)
            needle.addLine(to: point(angleDeg: needleAngle, r: radius - 20))
            ctx.stroke(needle, with: .color(.orange), lineWidth: 4)
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)),
                     with: .color(.orange))

            // 转速数字
            ctx.draw(Text("\(Int(rpm.rounded())) rpm")
                .font(.title3.bold().monospacedDigit()).foregroundColor(.white),
                     at: CGPoint(x: center.x, y: center.y - radius * 0.38))
        }
    }
}

#Preview { ContentView() }
