// ◆ CLAUDE-ENGINESOUND ◆ 2.4.8（基于 2.4.7）
// 改动：删 V12/柴油机/喷气与排气阀门；新增三种警报并重做警笛；倒车提示音；首页响度加强；车型按缸数合并。
// 接手的人或 AI：请保留此段，改过的话在下面追加记录。

// OpenSimView.swift — 车型页：所有声音按缸数分组，放在一张卡里。
import SwiftUI

struct OpenSimView: View {
    @ObservedObject var engine: EngineManager
    @ObservedObject var sim: OpenSimEngine
    let onSiren: (VehicleType) -> Void
    @State private var expanded: Set<Int> = []
    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
    private static let allSpecs: [OpenSimSpec] = OpenSimGroup.allCases.flatMap { OpenSimCatalog.specs(for: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("车型").font(.title3.bold()).foregroundStyle(Racing.accent)
            ForEach(cylinderCounts, id: \.self) { n in
                section(n)
            }
            header("警笛", count: VehicleType.allCases.count, key: 0)
            if expanded.contains(0) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(VehicleType.allCases) { v in
                        capsule(v.rawValue, selected: sim.selectedId == nil && engine.vehicle == v) {
                            onSiren(v)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().racingCard()
        .onAppear {
            expanded.insert(sim.selectedSpec?.cylinders ?? 0)
        }
    }

    private var cylinderCounts: [Int] {
        Set(Self.allSpecs.map { $0.cylinders }).sorted()
    }

    private func specs(_ n: Int) -> [OpenSimSpec] {
        Self.allSpecs.filter { $0.cylinders == n }
    }

    /// 同名的加序号，避免两个胶囊长得一样
    private func title(_ spec: OpenSimSpec) -> String {
        let same = Self.allSpecs.filter { $0.name == spec.name }
        if same.count > 1, let i = same.firstIndex(of: spec), i > 0 {
            return "\(spec.name) \(i + 1)"
        }
        return spec.name
    }

    private func header(_ text: String, count: Int, key: Int) -> some View {
        let open = expanded.contains(key)
        let holdsSelection = key == 0 ? sim.selectedId == nil : sim.selectedSpec?.cylinders == key
        return Button {
            if open { expanded.remove(key) } else { expanded.insert(key) }
        } label: {
            HStack {
                Text(text).font(.headline).foregroundStyle(.white)
                Text("\(count)").font(.caption).foregroundStyle(.secondary)
                if holdsSelection { Circle().fill(Racing.accent).frame(width: 8, height: 8) }
                Spacer()
                Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(.white.opacity(0.6))
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func section(_ n: Int) -> some View {
        header("\(n) 缸", count: specs(n).count, key: n)
        if expanded.contains(n) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(specs(n)) { spec in
                    capsule(title(spec), selected: sim.selectedId == spec.id) {
                        sim.select(spec)
                        engine.setSimMuted(true)
                        sim.play(spec)
                    }
                }
            }
        }
    }

    private func capsule(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.caption.bold())
                .lineLimit(2).minimumScaleFactor(0.6)
                .multilineTextAlignment(.center)
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .padding(.horizontal, 6)
                .background(selected ? Racing.accent : Color.white.opacity(0.09), in: Capsule())
                .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
