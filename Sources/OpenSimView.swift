// ◆ CLAUDE-ENGINESOUND ◆ 2.4.8（基于 2.4.7）
// 改动：删 V12/柴油机/喷气与排气阀门；新增三种警报并重做警笛；倒车提示音；首页响度加强；车型按缸数合并。
// 接手的人或 AI：请保留此段，改过的话在下面追加记录。
// 2.4.9 UI 改版：横向筛选条（全部/收藏/4/6/8缸/V10/V12/警笛）+ 两列方卡片
// （大名字+缸数圆点图形，选中橙光）+ 长按收藏加星（持久化、排最前）。
// 只改界面，不动声音合成与选择/播放逻辑。

// OpenSimView.swift — 车型页：筛选条 + 两列声音卡片，只管选声音。
import SwiftUI

struct OpenSimView: View {
    @ObservedObject var engine: EngineManager
    @ObservedObject var sim: OpenSimEngine
    let onSiren: (VehicleType) -> Void

    /// 收藏的声音 id 列表（逗号分隔持久化）：仿真用 spec.id，警笛用 "siren:名字"。
    @AppStorage("favoriteSoundIds") private var favoriteIdsRaw: String = ""
    @State private var filter: SoundFilter = .all

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    private static let allSpecs: [OpenSimSpec] = OpenSimGroup.allCases.flatMap { OpenSimCatalog.specs(for: $0) }

    enum SoundFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case favorites = "收藏"
        case cyl4 = "4缸"
        case cyl6 = "6缸"
        case cyl8 = "8缸"
        case v10 = "V10"
        case v12 = "V12"
        case siren = "警笛"
        var id: String { rawValue }
        /// 对应缸数（nil = 不按缸数筛）
        var cylinders: Int? {
            switch self {
            case .cyl4: return 4
            case .cyl6: return 6
            case .cyl8: return 8
            case .v10: return 10
            case .v12: return 12
            case .all, .favorites, .siren: return nil
            }
        }
    }

    /// 统一的声音条目：仿真或警笛
    private enum SoundItem: Identifiable {
        case sim(OpenSimSpec)
        case siren(VehicleType)
        var id: String {
            switch self {
            case .sim(let spec): return spec.id
            case .siren(let v): return "siren:\(v.rawValue)"
            }
        }
    }

    private var favoriteIds: [String] {
        favoriteIdsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    private func isFavorite(_ item: SoundItem) -> Bool {
        favoriteIds.contains(item.id)
    }

    private func toggleFavorite(_ item: SoundItem) {
        var ids = favoriteIds
        if let i = ids.firstIndex(of: item.id) {
            ids.remove(at: i)
        } else {
            ids.append(item.id)
        }
        favoriteIdsRaw = ids.joined(separator: ",")
    }

    private var allItems: [SoundItem] {
        Self.allSpecs.map { .sim($0) } + VehicleType.allCases.map { .siren($0) }
    }

    /// 当前筛选下的条目，收藏永远排最前（组内保持原顺序）。
    private var visibleItems: [SoundItem] {
        let filtered: [SoundItem]
        switch filter {
        case .all:
            filtered = allItems
        case .favorites:
            filtered = allItems.filter { isFavorite($0) }
        case .siren:
            filtered = VehicleType.allCases.map { .siren($0) }
        default:
            let n = filter.cylinders ?? -1
            filtered = Self.allSpecs.filter { $0.cylinders == n }.map { .sim($0) }
        }
        return filtered.filter { isFavorite($0) } + filtered.filter { !isFavorite($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            filterBar
            if visibleItems.isEmpty {
                Text(filter == .favorites
                     ? "还没有收藏，长按任意卡片加星。"
                     : "这一档暂时没有声音。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(visibleItems) { item in
                        card(item)
                    }
                }
            }
            Text("点卡片选声音，长按加星收藏，收藏排最前。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 横向筛选条

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SoundFilter.allCases) { f in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { filter = f }
                    } label: {
                        HStack(spacing: 4) {
                            if f == .favorites {
                                Image(systemName: "star.fill").font(.caption2)
                            }
                            Text(f.rawValue).font(.subheadline.bold())
                        }
                        .foregroundStyle(filter == f ? .black : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(filter == f ? Racing.accent : Color.white.opacity(0.09),
                                    in: Capsule())
                        .overlay(Capsule().stroke(Racing.accent.opacity(0.45), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 两列方卡片

    private func isSelected(_ item: SoundItem) -> Bool {
        switch item {
        case .sim(let spec): return sim.selectedId == spec.id
        case .siren(let v): return sim.selectedId == nil && engine.vehicle == v
        }
    }

    private func select(_ item: SoundItem) {
        switch item {
        case .sim(let spec):
            sim.select(spec)
            engine.setSimMuted(true)
            sim.play(spec)
        case .siren(let v):
            onSiren(v)
        }
    }

    /// 同名的加序号，避免两张卡长得一样
    private func title(_ spec: OpenSimSpec) -> String {
        let same = Self.allSpecs.filter { $0.name == spec.name }
        if same.count > 1, let i = same.firstIndex(of: spec), i > 0 {
            return "\(spec.name) \(i + 1)"
        }
        return spec.name
    }

    private func card(_ item: SoundItem) -> some View {
        let selected = isSelected(item)
        let favorite = isFavorite(item)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                switch item {
                case .sim(let spec):
                    Text("\(spec.cylinders) 缸")
                        .font(.caption.bold())
                        .foregroundStyle(selected ? Racing.accent : .secondary)
                case .siren:
                    Text("警笛")
                        .font(.caption.bold())
                        .foregroundStyle(selected ? Racing.accent : .secondary)
                }
                Spacer()
                if favorite {
                    Image(systemName: "star.fill")
                        .font(.subheadline)
                        .foregroundStyle(.yellow)
                }
            }
            Spacer(minLength: 0)
            switch item {
            case .sim(let spec):
                cylinderDots(spec.cylinders, lit: selected)
                Text(title(spec))
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
            case .siren(let v):
                Image(systemName: v.icon)
                    .font(.title2)
                    .foregroundStyle(selected ? Racing.accent : .white.opacity(0.7))
                Text(v.rawValue)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(selected ? Racing.accent.opacity(0.16) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(selected ? Racing.accent : Color.white.opacity(0.10),
                        lineWidth: selected ? 2 : 1)
        )
        .shadow(color: selected ? Racing.accent.opacity(0.55) : .clear,
                radius: selected ? 12 : 0)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        // 长按与轻点互斥：长按只加星不顺带选中，轻点只选中
        .gesture(
            LongPressGesture(minimumDuration: 0.5)
                .exclusively(before: TapGesture())
                .onEnded { value in
                    switch value {
                    case .first: toggleFavorite(item)
                    case .second: select(item)
                    }
                }
        )
        .accessibilityLabel(accessibilityName(item))
        .accessibilityHint("轻点选择，长按收藏或取消收藏")
    }

    private func accessibilityName(_ item: SoundItem) -> String {
        switch item {
        case .sim(let spec): return "\(title(spec))，\(spec.cylinders)缸"
        case .siren(let v): return v.rawValue
        }
    }

    /// 缸数图形：小圆点。6 缸以上偶数排 V 形（两列），其余直列。
    @ViewBuilder
    private func cylinderDots(_ n: Int, lit: Bool) -> some View {
        let color = lit ? Racing.accent : Color.white.opacity(0.55)
        if n >= 6 && n % 2 == 0 {
            // V 形：每行左右各一颗，越往下张得越开
            VStack(spacing: 4) {
                ForEach(0..<(n / 2), id: \.self) { row in
                    HStack(spacing: CGFloat(4 + row * 5)) {
                        dot(color)
                        dot(color)
                    }
                }
            }
        } else {
            HStack(spacing: 4) {
                ForEach(0..<max(1, n), id: \.self) { _ in dot(color) }
            }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }
}
