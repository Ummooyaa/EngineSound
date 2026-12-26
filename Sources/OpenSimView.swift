// OpenSimView.swift — 「开源仿真」嵌入式区块（挂在「车型」页「模拟音频」卡片下面）
// 每家一张可折叠卡片，默认收起；发动机用小胶囊自适应网格，点胶囊播放/停止。
// 来源均为 MIT 开源项目，参数出处见 OpenSimEngine.swift 文件头。

import SwiftUI

struct OpenSimView: View {
    @ObservedObject var engine: EngineManager
    @ObservedObject private var settings = SoundSettings.shared
    @StateObject private var sim = OpenSimEngine()
    @State private var expandedGroups: Set<String> = []   // 已展开的组（group.rawValue），默认全收起

    var body: some View {
        VStack(spacing: 14) {
            ForEach(OpenSimGroup.allCases) { group in
                groupCard(group)
            }
            Text("参数来自各开源项目（MIT 许可），在此对比哪家最像。播放仿真时原声浪自动停，反之亦然。")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: engine.isRunning) { _, running in
            if running { sim.stop() }   // 原声浪点火，仿真停
        }
        .onChange(of: engine.speedKmh) { _, kmh in
            sim.setGPSSpeed(kmh)
        }
        // 2.4.0：GPS/手动整体由车型页顶部选择，卡片内无跟随开关；
        // 手动油门只有一个滑杆（模拟音频卡），仿真共用同一油门值。
        .onChange(of: engine.mode) { _, m in
            sim.followGPS = (m == .gps)
        }
        .onChange(of: engine.manualThrottle) { _, t in
            sim.throttle = t
        }
        .onAppear {
            sim.followGPS = (engine.mode == .gps)
            sim.throttle = engine.manualThrottle
        }
    }

    /// 当前正在播放的发动机属于哪一家
    private var playingGroup: OpenSimGroup? {
        guard let id = sim.playingId else { return nil }
        return OpenSimGroup.allCases.first { group in
            OpenSimCatalog.specs(for: group).contains { $0.id == id }
        }
    }

    private func groupCard(_ group: OpenSimGroup) -> some View {
        let expanded = expandedGroups.contains(group.rawValue)
        let specs = OpenSimCatalog.specs(for: group)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    if expanded { expandedGroups.remove(group.rawValue) }
                    else { expandedGroups.insert(group.rawValue) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(group.rawValue)
                        .font(.title3.bold()).foregroundStyle(Racing.accent)
                        .multilineTextAlignment(.leading)
                    if playingGroup == group {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text("播放中").font(.caption.bold()).foregroundStyle(Racing.accent)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text(group.note)
                .font(.caption).foregroundStyle(.secondary)
            if expanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: capsuleMinWidth(for: specs)), spacing: 10)], spacing: 10) {
                    ForEach(specs) { spec in
                        specCapsule(spec)
                    }
                }
                controls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().racingCard()
    }

    /// 胶囊最小宽：名字短一排三个、长一排两个
    private func capsuleMinWidth(for specs: [OpenSimSpec]) -> CGFloat {
        let longest = specs.map { capsuleText($0).count }.max() ?? 0
        return longest <= 8 ? 100 : 145
    }

    private func capsuleText(_ spec: OpenSimSpec) -> String {
        "\(spec.name) · \(spec.cylinders)缸"
    }

    private func specCapsule(_ spec: OpenSimSpec) -> some View {
        let playing = sim.playingId == spec.id
        return Button {
            if playing {
                sim.stop()
            } else {
                if engine.isRunning { engine.stopEngine() }  // 仿真播放，原声浪停
                sim.play(spec)
            }
        } label: {
            Text(capsuleText(spec))
                .font(.caption.bold())
                .lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .foregroundStyle(playing ? .black : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .padding(.horizontal, 8)
                .background(playing ? Racing.accent : Color.white.opacity(0.09), in: Capsule())
                .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 停止按钮：油门滑杆只在模拟音频卡有一根，仿真共用同一油门值，
    /// 卡片内不再放滑杆和跟随 GPS 开关（2.4.0）。
    private var controls: some View {
        VStack(spacing: 10) {
            Divider().overlay(Color.white.opacity(0.12))
            HStack {
                Text(engine.mode == .gps ? "跟随 GPS 车速中" : "手动油门中（滑杆在模拟音频卡）")
                    .font(.caption).foregroundStyle(.secondary)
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
    }
}
