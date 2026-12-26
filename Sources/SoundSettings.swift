// SoundSettings.swift — 2.4.0 全局声音参数（单例，车型页共用同一套）
// 速度上限 / 转速上限双滑块 + 低音、响度两个独立胶囊开关，都在
// 「速度 / 转速自定义」卡片里；不再有标准版/调音版模式：低音关=原声，
// 响度关=原声。参数存这里，UserDefaults 持久化，EngineManager（原车型）
// 与 OpenSimEngine（移植仿真）渲染时读同一份。原音源参数不改。
import Combine
import Foundation

final class SoundSettings: ObservableObject {
    static let shared = SoundSettings()

    /// 双滑块一：速度上限（码）1~50，默认 35。当前速度/上限 = 油门比例。
    @Published var speedCapKmh: Double = 35 {
        didSet { UserDefaults.standard.set(speedCapKmh, forKey: "sound.speedCapKmh") }
    }
    /// 双滑块二：转速上限 0~100%，默认 80。油门拉满只到红线的这个百分比。
    /// （存储键沿用旧名 sound.redlinePercent，界面文案 2.4.0 改叫「转速上限」。）
    @Published var redlinePercent: Double = 80 {
        didSet { UserDefaults.standard.set(redlinePercent, forKey: "sound.redlinePercent") }
    }
    /// 低音胶囊开关，默认关（关=原声，一根毛不改）。
    @Published var bassEnabled = false {
        didSet {
            bassOnCode = bassEnabled ? 1 : 0
            UserDefaults.standard.set(bassEnabled, forKey: "sound.bassEnabled")
        }
    }
    /// 低音强度倍数 0~1.5，默认 1.0（只在低音开关开时叠层）。
    @Published var bassLevel: Double = 1.0 {
        didSet { UserDefaults.standard.set(bassLevel, forKey: "sound.bassLevel") }
    }
    /// 响度胶囊开关，默认关（关=原声）。
    @Published var boostEnabled = false {
        didSet {
            boostOnCode = boostEnabled ? 1 : 0
            UserDefaults.standard.set(boostEnabled, forKey: "sound.boostEnabled")
        }
    }
    /// 响度加强 0~+30dB（+30dB = 31.6 倍），默认 0dB，步进 1dB。
    @Published var boostDb: Double = 0 {
        didSet { UserDefaults.standard.set(boostDb, forKey: "sound.boostDb") }
    }
    /// 开关的 Int 镜像：音频渲染线程只读镜像，不直接读 @Published Bool
    /// （跨线程读写有数据竞争风险，同旧 modeCode 的做法）。
    private(set) var bassOnCode = 0
    private(set) var boostOnCode = 0

    private init() {
        let d = UserDefaults.standard
        // 必须先查 object 是否存在：double(forKey:) 无值时返回 0，
        // 转速上限下限是 0，若不查，首启会把默认 80% 误读成 0%。
        if d.object(forKey: "sound.speedCapKmh") != nil {
            let cap = d.double(forKey: "sound.speedCapKmh")
            if cap >= 1 && cap <= 50 { speedCapKmh = cap }
        }
        if d.object(forKey: "sound.redlinePercent") != nil {
            let red = d.double(forKey: "sound.redlinePercent")
            if red >= 0 && red <= 100 { redlinePercent = red }
        }
        if d.object(forKey: "sound.bassLevel") != nil {
            bassLevel = min(1.5, max(0, d.double(forKey: "sound.bassLevel")))
        }
        // 2.4.0 迁移：旧版是标准版/调音版模式 + 响度倍数（1~3x）。
        // 旧调音版 → 低音、响度开关按旧状态开；旧标准版 → 两开关都关
        // （数值保留，用户打开开关即沿用旧调法）。响度倍数换算成 dB。
        let oldMode = d.string(forKey: "sound.mode")
        let wasTune = oldMode == "调音版" || oldMode == "可调低音版" || oldMode == "音量加强版"
        if d.object(forKey: "sound.boostDb") != nil {
            boostDb = min(30, max(0, d.double(forKey: "sound.boostDb")))
        } else if d.object(forKey: "sound.boostGain") != nil {
            let gain = min(3.0, max(1.0, d.double(forKey: "sound.boostGain")))
            boostDb = (20 * log10(gain)).rounded()   // 3x ≈ +9.5dB → +10dB
        }
        if d.object(forKey: "sound.bassEnabled") != nil, oldMode == nil {
            // 已是 2.4.0 存的开关状态，直接恢复。
            bassEnabled = d.bool(forKey: "sound.bassEnabled")
        } else if wasTune {
            // 旧调音版：低音开关沿用旧存值（旧默认开）。
            bassEnabled = d.object(forKey: "sound.bassEnabled") != nil
                ? d.bool(forKey: "sound.bassEnabled") : true
        }
        if d.object(forKey: "sound.boostEnabled") != nil, oldMode == nil {
            boostEnabled = d.bool(forKey: "sound.boostEnabled")
        } else if wasTune {
            boostEnabled = true
        }
        // 迁移完清掉旧模式键，避免下次启动重复迁移覆盖新开关状态。
        if oldMode != nil {
            d.removeObject(forKey: "sound.mode")
            d.set(bassEnabled, forKey: "sound.bassEnabled")
            d.set(boostEnabled, forKey: "sound.boostEnabled")
            d.set(boostDb, forKey: "sound.boostDb")
        }
        // init 内赋值不触发 didSet，手动同步音频线程镜像。
        bassOnCode = bassEnabled ? 1 : 0
        boostOnCode = boostEnabled ? 1 : 0
    }

    /// 转速上限比例 0~1.00
    var redlineFraction: Double { min(1, max(0, redlinePercent / 100)) }
    /// 速度上限（防除零）
    var speedCap: Double { max(1, speedCapKmh) }
    /// 2.4.4 GPS 死区：10 码以内 = 静止怠速（油门 0%），
    /// 超过 10 码才拉转速；速度上限处仍拉满 100%。
    /// 油门比例 = clamp((速度-10)/(上限-10))。上限 ≤10 时
    /// 死区无意义，退化为旧映射 速度/上限，防除零/负分母。
    /// 原车型与仿真共用这一份，只改油门映射，不碰真实车速
    /// （骑行统计/加速计时/超速提醒仍按真实速度）。
    func gpsThrottleFraction(speedKmh: Double) -> Double {
        let cap = speedCap
        guard speedKmh.isFinite else { return 0 }
        if cap <= 10 {
            return min(1, max(0, speedKmh / cap))
        }
        return min(1, max(0, (speedKmh - 10) / (cap - 10)))
    }
    /// 当前是否在 GPS 死区内（上限 >10 且速度 ≤10）
    func inGPSDeadZone(speedKmh: Double) -> Bool {
        speedCap > 10 && speedKmh <= 10
    }
    /// 实际响度倍数：开关开才放大（0~+30dB → 1~31.6x），关=1.0 原声。
    /// 渲染侧带 tanh 软限幅，+30dB 也不会硬削波。
    var effectiveBoost: Double {
        boostOnCode == 1 ? pow(10, min(30, max(0, boostDb)) / 20) : 1.0
    }
    /// 移植仿真的额外低音层倍数：低音关为 0（原声），开才叠。
    var portBassLevel: Double {
        bassOnCode == 1 ? min(1.5, max(0, bassLevel)) : 0
    }
    /// 原车型低音床倍数。低音关保持原样：警笛底衬 1、V12/柴油 0
    /// （旧版 engineMix 把 V12/柴油的低音床乘没了，关时不改变听感）；
    /// 低音开：滑块倍数 × 2.2 真正叠上（2.3.1 加大叠层增益，
    /// 旧版倍数太小听不出区别；只动叠层，不动原音源）。
    func nativeBassScale(quietBed: Bool) -> Double {
        if bassOnCode == 1 {
            return min(1.5, max(0, bassLevel)) * 2.2
        }
        return quietBed ? 1.0 : 0
    }
}
