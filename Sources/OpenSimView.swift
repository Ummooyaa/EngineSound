// OpenSimView.swift — 「开源仿真」专区页面
// 每组标题标清来源，用户挨个听对比哪家最像。来源均为 MIT 开源项目，
// 参数出处见 OpenSimEngine.swift 文件头。原有三页和原声浪完全不动。

import SwiftUI

struct OpenSimView: View {
    @ObservedObject var engine: EngineManager
    @StateObject private var sim = OpenSimEngine()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                controls
                ForEach(OpenSimGroup.allCases) { group in
                    groupCard(group)
                }
                Text("参数来自各开源项目（MIT 许可），在此页对比哪家最像。播放仿真时原声浪自动停，反之亦然。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
        }
        .background(
            LinearGradient(colors: [Color.black, Racing.bgBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
        .onChange(of: engine.isRunning) { _, running in
            if running { sim.stop() }   // 原声浪点火，仿真停
        }
        .onChange(of: engine.speedKmh) { _, kmh in
            sim.setGPSSpeed(kmh)
        }
        .onDisappear { /* 切页不强制停，方便骑行时听；点停止按钮停 */ }
    }

    private var header: some View {
        HStack {
            Image(systemName: "waveform.path.ecg").foregroundStyle(Racing.accent)
            Text("开源仿真").font(.headline).foregroundStyle(.white)
            Spacer()
            if sim.playingId != nil {
                Circle().fill(Color.green).frame(width: 8, height: 8)
                Text("播放中").font(.caption.bold()).foregroundStyle(Racing.accent)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Text("油门").font(.caption).foregroundStyle(.secondary)
                Slider(value: $sim.throttle, in: 0...1)
                    .disabled(sim.followGPS)
                Text("\(Int(sim.throttle * 100))%")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
            }
            HStack {
                Toggle("跟随 GPS 车速（35 码拉满）", isOn: $sim.followGPS)
                    .font(.subheadline).foregroundStyle(.white)
                Spacer()
                if sim.playingId != nil {
                    Button("停止") { sim.stop() }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Racing.accent2, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
        }
        .padding().racingCard()
    }

    private func groupCard(_ group: OpenSimGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.rawValue)
                .font(.title3.bold()).foregroundStyle(Racing.accent)
            Text(group.note)
                .font(.caption).foregroundStyle(.secondary)
            ForEach(OpenSimCatalog.specs(for: group)) { spec in
                specRow(spec)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().racingCard()
    }

    private func specRow(_ spec: OpenSimSpec) -> some View {
        let playing = sim.playingId == spec.id
        return Button {
            if playing {
                sim.stop()
            } else {
                if engine.isRunning { engine.stopEngine() }  // 仿真播放，原声浪停
                sim.play(spec)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(playing ? Racing.accent2 : Racing.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec.name)
                        .font(.subheadline.bold()).foregroundStyle(.white)
                    Text("\(spec.cylinders) 缸 · 怠速 \(Int(spec.idleRpm)) · 红线 \(Int(spec.redlineRpm))\(spec.turbo ? " · 涡轮" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if playing {
                    Text("播放中").font(.caption.bold()).foregroundStyle(Racing.accent)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
