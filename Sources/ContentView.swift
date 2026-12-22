import SwiftUI

struct ContentView: View {
    @StateObject private var engine = EngineManager()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                vehicleCard
                gaugeCard
                startButton
                modeCard
                reverseCard
                if engine.mode == .manual { manualCard }
                volumeCard
                tipsCard
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("声浪模拟").font(.largeTitle.bold())
            Text("Engine Sound · 时速 0~50 直接拉满声浪")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var gaugeCard: some View {
        VStack(spacing: 8) {
            RPMGauge(rpm: engine.rpm, redline: engine.vehicle.redlineRPM)
                .frame(height: 190)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: engine.rpm)
            VStack(spacing: 0) {
                Text("\(Int(engine.speedKmh.rounded()))")
                    .font(.system(size: 76, weight: .heavy, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: Int(engine.speedKmh.rounded()))
                Text("km/h · 码").font(.subheadline.bold()).foregroundStyle(.secondary)
            }
            HStack(spacing: 24) {
                statView(title: "挡位", value: engine.effectiveReverse && engine.isRunning ? "R" : (engine.shiftEffectEnabled && engine.isRunning ? "\(engine.gear)" : "—"), unit: engine.effectiveReverse ? "倒车" : (engine.shiftEffectEnabled ? "挡" : "无换挡"))
                statView(title: "油门", value: "\(Int(engine.throttle * 100))", unit: "%")
            }
            Text("运动状态：\(engine.motionStateText) · 前后加速度 \(String(format: "%+.2f", engine.longitudinalAccelG))g")
                .font(.footnote).foregroundStyle(engine.effectiveReverse ? .orange : .secondary)
            if engine.mode == .gps {
                Text(engine.locationStatusText + (engine.gpsAccuracy >= 0 ? " · 精度 \(Int(engine.gpsAccuracy))m" : ""))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
        .buttonStyle(.borderedProminent)
        .tint(engine.isRunning ? .red : .green)
    }

    private var vehicleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("车型").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(VehicleType.allCases) { v in
                    Button {
                        engine.setVehicle(v)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: v.icon)
                                .font(.system(size: 30))
                                .frame(width: 56, height: 56)
                                .background(engine.vehicle == v ? Color.orange.opacity(0.2) : Color.gray.opacity(0.12), in: Circle())
                                .foregroundStyle(engine.vehicle == v ? .orange : .primary)
                            Text(v.rawValue).font(.subheadline.bold())
                            Text(v.subtitle).font(.caption2).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(engine.vehicle == v ? .orange : .gray)
                }
            }
            Toggle("换挡音效（电瓶车无换挡，默认关）", isOn: $engine.shiftEffectEnabled)
                .font(.subheadline)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
                 ? "骑电瓶车用：时速 0~50 直接映射转速，50 码拉满红线，无换挡。加速更炸，收油回火。电车提示音低速响、超过 30 码自动消失。"
                 : "在家演示：拖油门滑杆轰油门。开了换挡音效才会升挡掉转。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var reverseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("倒车").font(.headline)
            Toggle("倒车提示音（哔哔 + 低速声浪）", isOn: Binding(
                get: { engine.reverseManual },
                set: { engine.setReverseManual($0) }
            ))
            .font(.subheadline)
            HStack {
                Button(engine.forwardCalibrated ? "重新校准车头方向" : "校准车头方向") {
                    engine.calibrateForward()
                }
                .buttonStyle(.bordered)
                Spacer()
                Text(engine.autoReverseDetected ? "加速度计：疑似倒车" : "加速度计待命")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("GPS 分不清前进倒车：手动开开关最准。加速度计辅助识别——静止时向后加速判疑似倒车，行驶中负加速度判减速。校准时手机顶部朝车头，或起步加速瞬间点校准；行驶加速时也会自动学习车头方向。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("音量").font(.headline)
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $engine.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("使用提示").font(.headline)
            Text("• 先点火，再骑行；声浪随时速升降，50 码拉满。\n• 支持后台播放，锁屏也能响；GPS 模式请允许定位。\n• 接蓝牙音响/车载音响低频更震，手机喇叭效果有限。\n• 注意音量，别扰民；骑行时别看手机，安全第一。\n• 倒车先开倒车开关，哔哔声提醒路人。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
            ctx.stroke(bg, with: .color(.gray.opacity(0.3)), lineWidth: 10)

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
                ctx.stroke(tick, with: .color(i >= 7 ? .red : .primary), lineWidth: 2)
                let labelPos = point(angleDeg: ang, r: radius - 42)
                ctx.draw(Text("\(Int((gaugeMax / 8 * Double(i) / 1000).rounded()))").font(.caption.bold())
                    .foregroundColor(i >= 7 ? .red : .primary), at: labelPos)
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
                .font(.title3.bold().monospacedDigit()),
                     at: CGPoint(x: center.x, y: center.y - radius * 0.38))
        }
    }
}

#Preview { ContentView() }
