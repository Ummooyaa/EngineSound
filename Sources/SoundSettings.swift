// SoundSettings.swift — 2.3.1 全局声音参数（单例，车型页一页共用同一套）
// 调音开关关=标准版、开=调音版（低音+响度同页），只是同一套车型与映射的两种声音模式，
// 不是三套逻辑：模式、双滑块、低音、加强增益都存这里，UserDefaults 持久化，
// EngineManager（原车型）与 OpenSimEngine（移植仿真）渲染时读同一份。
import Combine
import Foundation

enum SoundMode: String, CaseIterable, Identifiable {
    case standard = "标准版"
    case tune = "调音版"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .standard: return "原版声音：移植仿真不叠低音，原车型保持原样，一根毛不改。"
        case .tune: return "低音叠层 + 响度加强同页调；低音关掉、响度 1.0x 即回原声。"
        }
    }
}

final class SoundSettings: ObservableObject {
    static let shared = SoundSettings()

    /// 当前声音模式（标准 / 低音 / 加强），全局参数，记住选择。
    @Published var mode: SoundMode = .standard {
        didSet {
            modeCode = Self.code(for: mode)
            UserDefaults.standard.set(mode.rawValue, forKey: "sound.mode")
        }
    }
    /// 模式的 Int 镜像：音频渲染线程只读这个，不直接读 mode（String 枚举
    /// 跨线程读写有 ARC 数据竞争风险）。0=标准 1=调音。
    private(set) var modeCode = 0
    private static func code(for mode: SoundMode) -> Int {
        switch mode {
        case .standard: return 0
        case .tune: return 1
        }
    }
    /// 双滑块一：速度上限（码）1~50，默认 35。当前速度/上限 = 油门比例。
    @Published var speedCapKmh: Double = 35 {
        didSet { UserDefaults.standard.set(speedCapKmh, forKey: "sound.speedCapKmh") }
    }
    /// 双滑块二：红线百分比 0~100，默认 80。油门拉满只到红线的这个百分比。
    @Published var redlinePercent: Double = 80 {
        didSet { UserDefaults.standard.set(redlinePercent, forKey: "sound.redlinePercent") }
    }
    /// 低音总开关（只在调音版生效），默认开。
    @Published var bassEnabled = true {
        didSet { UserDefaults.standard.set(bassEnabled, forKey: "sound.bassEnabled") }
    }
    /// 低音强度倍数 0~1.5，默认 1.0。
    @Published var bassLevel: Double = 1.0 {
        didSet { UserDefaults.standard.set(bassLevel, forKey: "sound.bassLevel") }
    }
    /// 音量加强倍数 1.0~3.0（只在调音版生效），默认 1.0。
    @Published var boostGain: Double = 1.0 {
        didSet { UserDefaults.standard.set(boostGain, forKey: "sound.boostGain") }
    }

    private init() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: "sound.mode") {
            // 旧存的可调低音版/音量加强版都迁移到调音版。
            if let saved = SoundMode(rawValue: raw) {
                mode = saved
            } else if raw == "可调低音版" || raw == "音量加强版" {
                mode = .tune
            }
        }
        // 必须先查 object 是否存在：double(forKey:) 无值时返回 0，
        // 红线下限改 0 后若不查，首启会把默认 80% 误读成 0%。
        if d.object(forKey: "sound.speedCapKmh") != nil {
            let cap = d.double(forKey: "sound.speedCapKmh")
            if cap >= 1 && cap <= 50 { speedCapKmh = cap }
        }
        if d.object(forKey: "sound.redlinePercent") != nil {
            let red = d.double(forKey: "sound.redlinePercent")
            if red >= 0 && red <= 100 { redlinePercent = red }
        }
        if d.object(forKey: "sound.bassEnabled") != nil {
            bassEnabled = d.bool(forKey: "sound.bassEnabled")
        }
        if d.object(forKey: "sound.bassLevel") != nil {
            bassLevel = min(1.5, max(0, d.double(forKey: "sound.bassLevel")))
        }
        if d.object(forKey: "sound.boostGain") != nil {
            boostGain = min(3.0, max(1.0, d.double(forKey: "sound.boostGain")))
        }
        // init 内赋值不触发 didSet，手动同步音频线程镜像。
        modeCode = Self.code(for: mode)
    }

    /// 红线比例 0~1.00
    var redlineFraction: Double { min(1, max(0, redlinePercent / 100)) }
    /// 速度上限（防除零）
    var speedCap: Double { max(1, speedCapKmh) }
    /// 实际加强倍数：只有调音版才放大，标准版 1.0（原样）
    var effectiveBoost: Double { modeCode == 1 ? min(3, max(1, boostGain)) : 1.0 }
    /// 移植仿真的额外低音层倍数：标准版为 0（原声），调音版开才叠。
    var portBassLevel: Double {
        (modeCode == 1 && bassEnabled) ? min(1.5, max(0, bassLevel)) : 0
    }
    /// 原车型低音床倍数。标准版保持原样：警笛底衬 1、V12/柴油 0
    /// （旧版 engineMix 把 V12/柴油的低音床乘没了，标准版不改变听感）；
    /// 调音版：开 = 滑块倍数 × 2.2 真正叠上（2.3.1 加大叠层增益，
    /// 旧版倍数太小听不出区别；只动叠层，不动原音源），关 = 0。
    func nativeBassScale(quietBed: Bool) -> Double {
        if modeCode == 1 {
            return bassEnabled ? min(1.5, max(0, bassLevel)) * 2.2 : 0
        }
        return quietBed ? 1.0 : 0
    }
}
