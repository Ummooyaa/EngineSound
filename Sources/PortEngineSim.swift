// PortEngineSim.swift
//
// 真移植自 Engine_Sim (MIT License)
//   https://github.com/yigitsalihemecen/engine_sim
//   package.json: "license": "MIT"
// 原作者的合成算法逐行翻译为 Swift（Web Audio 节点图 -> 逐样本 DSP），
// 公式、系数、参数原值均抄源码，注释标注对应源文件/函数。
//
// 移植范围：
//   profiles.js          ENGINE_PROFILES(16台) / firingAngles / bankAngles /
//                        pipeFrequency / pipeDelay
//   pulse.js             pulseAt / combustionSpec(事件表+校准增益) / crankRipple
//                        (buildCycle/cycleToCoefficients 是 PeriodicWave 备用
//                         路径，worklet 路径不用，故未移植 FFT 波表)
//   combustion-worklet.js CombustionProcessor.process/_fire/_schedule/rand/gauss
//   resonators.js        Waveguide / Muffler(peakCoincidence/_decorrelate) /
//                        IntakeResonator / Nonlinearity(shockCurve) /
//                        ExhaustSystem / CabinFilter(外置位) / lowpassPhase /
//                        tunedLoopDelay
//   layers.js            TurboLayer.update/_stepSurge/_fireBov / bladeWave /
//                        grainCurve / surgePulseCurve / sharedNoise(粉噪)
//   engine-sim.js        _writeParams 的 load/bark/ampl/ripple/low 映射、
//                        tone stage、mix、turbineShelf
//   physics.js           _writeParams 的 load 平滑 / overrun / rpmNorm / f0、
//                        torqueFactor(仅供参考量，未参与发声)
// 省略（与排气声核心无关或接口只有 rpm/throttle 给不出）：
//   完整传动/变速箱/换挡/离合 (physics.js Drivetrain 主体、gearbox.js、shift.js)
//   TransmissionLayer 齿轮啸叫、TransientBank 爆震/敲击、character.js、fx.js
//   (EQ/混响/动态/立体声)、gate.js；最终只做 -1...1 硬限幅代替 SafetyClipper。
// 适配说明（非简化算法，仅接口/平台差异）：
//   - render(rpm:throttle:sampleRate:) 逐样本；load 由 throttle 按
//     physics.js 的平滑律导出，overrun 由「收油且转速>1.7*怠速」近似
//     (原版还要挡位与传动扭矩符号，接口没有)。
//   - Web Audio 的 setTargetAtTime 平滑 -> 一阶平滑，控制量每 128 样本
//     (一个 render quantum) 更新一次滤波器系数/延迟长度。
//   - Swift 没有 Web Audio 的 128 样本反馈延迟下限，短管(collector)
//     直接用真延迟线，不走 resonators.js 的 bandpass fallback；
//     Waveguide.update 本就写 nominalDelay/scale，这里照抄。
//   - turbo 在原版是 bolt-on 开关(presets.js DEFAULT_SOUND.turbo)；
//     这里 v6tt/v8tt 两台 twin-turbo build 标记 hasTurbo=true 并启用，
//     参数用 DEFAULT_SOUND.turbo 原值。

import Foundation

// MARK: - 基础工具 (各源文件共有的 clamp / seeded)

@inline(__always) private func portClamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
    v < lo ? lo : (v > hi ? hi : v)
}

/// pulse.js seeded() / layers.js seeded() / combustion-worklet.js rand():
/// xorshift32，返回 0..<1。
private struct PortRNG {
    var seed: UInt32
    init(_ s: UInt32) { seed = s == 0 ? 1 : s }
    mutating func next() -> Double {
        var s = seed
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        seed = s
        return Double(s) / 4294967296.0
    }
    /// combustion-worklet.js gauss(): Irwin-Hall 近似，±3σ 有界。
    mutating func gauss() -> Double {
        (next() + next() + next() + next() - 2) * 1.732
    }
}

// MARK: - Biquad (Web Audio BiquadFilterNode 的 RBJ 系数，resonators.js lowpassPhase 同源公式)

private enum PortBiquadType {
    case lowpass, highpass, bandpass, peaking, lowshelf, highshelf
}

private struct PortBiquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    /// Web Audio 规范系数：lowpass/highpass/bandpass 的 Q 为线性值；
    /// peaking/shelf 的 gain 为 dB。频率按 resonators.js _f() 钳到 [10, 0.49*sr]。
    mutating func set(_ type: PortBiquadType, freq: Double, q: Double,
                      gainDB: Double = 0, sampleRate sr: Double) {
        let f = portClamp(freq.isFinite ? freq : 10, 10, min(20000, 0.49 * sr))
        let w = 2 * Double.pi * f / sr
        let cw = cos(w), sw = sin(w)
        let alpha = sw / (2 * max(1e-4, q))
        var nb0 = 1.0, nb1 = 0.0, nb2 = 0.0, na0 = 1.0, na1 = 0.0, na2 = 0.0
        switch type {
        case .lowpass:
            nb0 = (1 - cw) / 2; nb1 = 1 - cw; nb2 = (1 - cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .highpass:
            nb0 = (1 + cw) / 2; nb1 = -(1 + cw); nb2 = (1 + cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .bandpass:
            // Web Audio bandpass: constant 0 dB peak gain
            nb0 = alpha; nb1 = 0; nb2 = -alpha
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .peaking:
            let a = pow(10, gainDB / 40)
            nb0 = 1 + alpha * a; nb1 = -2 * cw; nb2 = 1 - alpha * a
            na0 = 1 + alpha / a; na1 = -2 * cw; na2 = 1 - alpha / a
        case .lowshelf:
            let a = pow(10, gainDB / 40)
            let t = 2 * sqrt(a) * alpha
            nb0 = a * ((a + 1) - (a - 1) * cw + t)
            nb1 = 2 * a * ((a - 1) - (a + 1) * cw)
            nb2 = a * ((a + 1) - (a - 1) * cw - t)
            na0 = (a + 1) + (a - 1) * cw + t
            na1 = -2 * ((a - 1) + (a + 1) * cw)
            na2 = (a + 1) + (a - 1) * cw - t
        case .highshelf:
            let a = pow(10, gainDB / 40)
            let t = 2 * sqrt(a) * alpha
            nb0 = a * ((a + 1) + (a - 1) * cw + t)
            nb1 = -2 * a * ((a - 1) + (a + 1) * cw)
            nb2 = a * ((a + 1) + (a - 1) * cw - t)
            na0 = (a + 1) - (a - 1) * cw + t
            na1 = 2 * ((a - 1) - (a + 1) * cw)
            na2 = (a + 1) - (a - 1) * cw - t
        }
        b0 = nb0 / na0; b1 = nb1 / na0; b2 = nb2 / na0
        a1 = na1 / na0; a2 = na2 / na0
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x
        y2 = y1; y1 = y
        return y
    }
}

/// 分数延迟线（线性插值），代替 Web Audio DelayNode。
private struct PortDelayLine {
    private var buf = [Double](repeating: 0, count: 32768)
    private var write = 0
    mutating func push(_ x: Double) {
        buf[write] = x
        write = (write + 1) & 32767
    }
    func read(delaySamples d: Double) -> Double {
        let dd = portClamp(d, 0, 32760)
        let i0 = Int(dd.rounded(.down))
        let frac = dd - Double(i0)
        let a = buf[(write - 1 - i0) & 32767]
        let b = buf[(write - 2 - i0) & 32767]
        return a + (b - a) * frac
    }
}

// MARK: - 主合成器

public struct PortEngineSimSynth {

    /// profiles.js ENGINE_PROFILES 的一条，字段与原值一一对应。
    public struct Preset {
        public let id: String
        public let name: String          // label
        public let cylinders: Int
        public let firingOrder: [Int]
        public let banks: [[Int]]
        public let pinOffsets: [Int: Double]
        public let idleRpm: Double
        public let redlineRpm: Double
        public let peakTorque: Double
        public let peakTorqueRpm: Double
        public let gears: Int
        public let engineInertia: Double
        public let gasTempFactor: Double
        // pulse: { attack, decay, hardness, jitter }
        public let pulseAttack: Double
        public let pulseDecay: Double
        public let pulseHardness: Double
        public let pulseJitter: Double
        // exhaust: { bank, bankB?, collector, reflection, damping, muffler[] }
        public let exhaustBank: Double
        public let exhaustBankB: Double? // 仅 vtwin / boxer4 有
        public let exhaustCollector: Double
        public let exhaustReflection: Double
        public let exhaustDamping: Double
        public let mufflerChambers: [Double]
        // intake: { helmholtz, q, level }
        public let intakeHelmholtz: Double
        public let intakeQ: Double
        public let intakeLevel: Double
        public let voice: Double
        /// twin-turbo build 标记（v6tt / v8tt）；turbo 本体参数见文件头说明。
        public let hasTurbo: Bool
    }

    /// profiles.js ENGINE_PROFILES 全 16 台，顺序与源码一致，参数抄原值。
    public static let presets: [Preset] = [
        Preset(id: "vtwin", name: "V-twin 90° 1.2", cylinders: 2,
               firingOrder: [1, 2], banks: [[1], [2]], pinOffsets: [2: -90],
               idleRpm: 1150, redlineRpm: 9500, peakTorque: 125, peakTorqueRpm: 8000,
               gears: 6, engineInertia: 0.055, gasTempFactor: 1.34,
               pulseAttack: 40, pulseDecay: 6.5, pulseHardness: 0.72, pulseJitter: 2.0,
               exhaustBank: 0.95, exhaustBankB: 1.10, exhaustCollector: 0.55,
               exhaustReflection: 0.50, exhaustDamping: 0.34, mufflerChambers: [0.16, 0.11, 0.075],
               intakeHelmholtz: 165, intakeQ: 6.0, intakeLevel: 0.40, voice: 0.92, hasTurbo: false),
        Preset(id: "i3", name: "Inline-3 1.0", cylinders: 3,
               firingOrder: [1, 2, 3], banks: [[1, 2, 3]], pinOffsets: [:],
               idleRpm: 850, redlineRpm: 6500, peakTorque: 200, peakTorqueRpm: 2200,
               gears: 5, engineInertia: 0.16, gasTempFactor: 1.30,
               pulseAttack: 34, pulseDecay: 5.5, pulseHardness: 0.62, pulseJitter: 1.6,
               exhaustBank: 1.45, exhaustBankB: nil, exhaustCollector: 1.10,
               exhaustReflection: 0.55, exhaustDamping: 0.42, mufflerChambers: [0.32, 0.21, 0.14],
               intakeHelmholtz: 105, intakeQ: 5.5, intakeLevel: 0.34, voice: 1.00, hasTurbo: false),
        Preset(id: "rotary2", name: "Rotary 1.3 twin-rotor", cylinders: 4,
               firingOrder: [1, 2, 3, 4], banks: [[1, 2, 3, 4]], pinOffsets: [:],
               idleRpm: 900, redlineRpm: 9000, peakTorque: 220, peakTorqueRpm: 5500,
               gears: 5, engineInertia: 0.14, gasTempFactor: 1.40,
               pulseAttack: 18, pulseDecay: 3.0, pulseHardness: 0.70, pulseJitter: 1.2,
               exhaustBank: 1.05, exhaustBankB: nil, exhaustCollector: 0.80,
               exhaustReflection: 0.52, exhaustDamping: 0.30, mufflerChambers: [0.20, 0.13, 0.09],
               intakeHelmholtz: 145, intakeQ: 6.6, intakeLevel: 0.46, voice: 0.94, hasTurbo: false),
        Preset(id: "i4", name: "Inline-4 2.0", cylinders: 4,
               firingOrder: [1, 3, 4, 2], banks: [[1, 2, 3, 4]], pinOffsets: [:],
               idleRpm: 800, redlineRpm: 7200, peakTorque: 240, peakTorqueRpm: 3900,
               gears: 6, engineInertia: 0.19, gasTempFactor: 1.28,
               pulseAttack: 38, pulseDecay: 6.2, pulseHardness: 0.66, pulseJitter: 1.1,
               exhaustBank: 1.30, exhaustBankB: nil, exhaustCollector: 1.05,
               exhaustReflection: 0.52, exhaustDamping: 0.44, mufflerChambers: [0.30, 0.19, 0.12],
               intakeHelmholtz: 118, intakeQ: 6.0, intakeLevel: 0.32, voice: 0.96, hasTurbo: false),
        Preset(id: "boxer4", name: "Flat-4 boxer (unequal headers)", cylinders: 4,
               firingOrder: [1, 3, 2, 4], banks: [[1, 3], [2, 4]], pinOffsets: [3: 6, 4: -6],
               idleRpm: 800, redlineRpm: 6800, peakTorque: 300, peakTorqueRpm: 3200,
               gears: 6, engineInertia: 0.20, gasTempFactor: 1.27,
               pulseAttack: 32, pulseDecay: 5.4, pulseHardness: 0.60, pulseJitter: 2.2,
               exhaustBank: 1.62, exhaustBankB: 0.98, exhaustCollector: 1.15,
               exhaustReflection: 0.58, exhaustDamping: 0.40, mufflerChambers: [0.34, 0.22, 0.15],
               intakeHelmholtz: 100, intakeQ: 5.2, intakeLevel: 0.36, voice: 1.00, hasTurbo: false),
        Preset(id: "i5", name: "Inline-5 2.5", cylinders: 5,
               firingOrder: [1, 2, 4, 5, 3], banks: [[1, 2, 3, 4, 5]], pinOffsets: [:],
               idleRpm: 820, redlineRpm: 7000, peakTorque: 360, peakTorqueRpm: 3200,
               gears: 6, engineInertia: 0.24, gasTempFactor: 1.29,
               pulseAttack: 33, pulseDecay: 5.6, pulseHardness: 0.64, pulseJitter: 1.5,
               exhaustBank: 1.38, exhaustBankB: nil, exhaustCollector: 1.08,
               exhaustReflection: 0.56, exhaustDamping: 0.41, mufflerChambers: [0.31, 0.20, 0.13],
               intakeHelmholtz: 108, intakeQ: 5.6, intakeLevel: 0.34, voice: 1.00, hasTurbo: false),
        Preset(id: "i6", name: "Inline-6 3.0", cylinders: 6,
               firingOrder: [1, 5, 3, 6, 2, 4], banks: [[1, 2, 3, 4, 5, 6]], pinOffsets: [:],
               idleRpm: 750, redlineRpm: 7000, peakTorque: 420, peakTorqueRpm: 3000,
               gears: 7, engineInertia: 0.27, gasTempFactor: 1.28,
               pulseAttack: 30, pulseDecay: 5.0, pulseHardness: 0.58, pulseJitter: 0.7,
               exhaustBank: 1.55, exhaustBankB: nil, exhaustCollector: 1.20,
               exhaustReflection: 0.54, exhaustDamping: 0.38, mufflerChambers: [0.33, 0.21, 0.14],
               intakeHelmholtz: 95, intakeQ: 6.4, intakeLevel: 0.33, voice: 0.98, hasTurbo: false),
        Preset(id: "i6diesel", name: "Inline-6 diesel 6.7", cylinders: 6,
               firingOrder: [1, 5, 3, 6, 2, 4], banks: [[1, 2, 3, 4, 5, 6]], pinOffsets: [:],
               idleRpm: 640, redlineRpm: 4600, peakTorque: 950, peakTorqueRpm: 1900,
               gears: 8, engineInertia: 0.62, gasTempFactor: 1.16,
               pulseAttack: 68, pulseDecay: 9.5, pulseHardness: 0.88, pulseJitter: 1.4,
               exhaustBank: 1.35, exhaustBankB: nil, exhaustCollector: 1.65,
               exhaustReflection: 0.52, exhaustDamping: 0.60, mufflerChambers: [0.46, 0.30, 0.20],
               intakeHelmholtz: 88, intakeQ: 4.6, intakeLevel: 0.24, voice: 1.02, hasTurbo: false),
        Preset(id: "v6", name: "V6 60°", cylinders: 6,
               firingOrder: [1, 4, 2, 5, 3, 6], banks: [[1, 2, 3], [4, 5, 6]], pinOffsets: [:],
               idleRpm: 780, redlineRpm: 6800, peakTorque: 380, peakTorqueRpm: 3600,
               gears: 6, engineInertia: 0.26, gasTempFactor: 1.28,
               pulseAttack: 31, pulseDecay: 5.2, pulseHardness: 0.61, pulseJitter: 1.3,
               exhaustBank: 1.20, exhaustBankB: nil, exhaustCollector: 1.05,
               exhaustReflection: 0.56, exhaustDamping: 0.40, mufflerChambers: [0.30, 0.20, 0.13],
               intakeHelmholtz: 102, intakeQ: 5.8, intakeLevel: 0.33, voice: 0.98, hasTurbo: false),
        Preset(id: "v6tt", name: "V6 3.8 twin-turbo build", cylinders: 6,
               firingOrder: [1, 4, 2, 5, 3, 6], banks: [[1, 2, 3], [4, 5, 6]], pinOffsets: [:],
               idleRpm: 750, redlineRpm: 7100, peakTorque: 640, peakTorqueRpm: 3600,
               gears: 7, engineInertia: 0.29, gasTempFactor: 1.22,
               pulseAttack: 29, pulseDecay: 5.0, pulseHardness: 0.60, pulseJitter: 1.2,
               exhaustBank: 0.95, exhaustBankB: nil, exhaustCollector: 1.30,
               exhaustReflection: 0.50, exhaustDamping: 0.52, mufflerChambers: [0.34, 0.23, 0.15],
               intakeHelmholtz: 112, intakeQ: 5.4, intakeLevel: 0.30, voice: 0.98, hasTurbo: true),
        Preset(id: "flat6", name: "Flat-6 3.8", cylinders: 6,
               firingOrder: [1, 6, 2, 4, 3, 5], banks: [[1, 2, 3], [4, 5, 6]], pinOffsets: [:],
               idleRpm: 800, redlineRpm: 8500, peakTorque: 420, peakTorqueRpm: 5000,
               gears: 7, engineInertia: 0.22, gasTempFactor: 1.31,
               pulseAttack: 44, pulseDecay: 7.0, pulseHardness: 0.74, pulseJitter: 0.9,
               exhaustBank: 0.85, exhaustBankB: nil, exhaustCollector: 0.72,
               exhaustReflection: 0.48, exhaustDamping: 0.30, mufflerChambers: [0.22, 0.15, 0.10],
               intakeHelmholtz: 138, intakeQ: 7.2, intakeLevel: 0.42, voice: 1.00, hasTurbo: false),
        Preset(id: "v8cross", name: "V8 cross-plane 5.0", cylinders: 8,
               firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], banks: [[1, 2, 3, 4], [5, 6, 7, 8]], pinOffsets: [:],
               idleRpm: 700, redlineRpm: 7000, peakTorque: 540, peakTorqueRpm: 4200,
               gears: 6, engineInertia: 0.38, gasTempFactor: 1.26,
               pulseAttack: 26, pulseDecay: 4.4, pulseHardness: 0.55, pulseJitter: 2.6,
               exhaustBank: 1.75, exhaustBankB: nil, exhaustCollector: 1.35,
               exhaustReflection: 0.63, exhaustDamping: 0.34, mufflerChambers: [0.40, 0.26, 0.17],
               intakeHelmholtz: 78, intakeQ: 5.0, intakeLevel: 0.30, voice: 1.06, hasTurbo: false),
        Preset(id: "v8tt", name: "V8 4.0 twin-turbo build", cylinders: 8,
               firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], banks: [[1, 2, 3, 4], [5, 6, 7, 8]], pinOffsets: [:],
               idleRpm: 660, redlineRpm: 6800, peakTorque: 800, peakTorqueRpm: 3000,
               gears: 8, engineInertia: 0.42, gasTempFactor: 1.21,
               pulseAttack: 24, pulseDecay: 4.2, pulseHardness: 0.54, pulseJitter: 2.4,
               exhaustBank: 1.10, exhaustBankB: nil, exhaustCollector: 1.55,
               exhaustReflection: 0.58, exhaustDamping: 0.55, mufflerChambers: [0.42, 0.28, 0.18],
               intakeHelmholtz: 74, intakeQ: 4.8, intakeLevel: 0.28, voice: 1.05, hasTurbo: true),
        Preset(id: "v8flat", name: "V8 flat-plane 4.5", cylinders: 8,
               firingOrder: [1, 5, 3, 7, 4, 8, 2, 6], banks: [[1, 2, 3, 4], [5, 6, 7, 8]], pinOffsets: [:],
               idleRpm: 900, redlineRpm: 9000, peakTorque: 460, peakTorqueRpm: 6000,
               gears: 7, engineInertia: 0.25, gasTempFactor: 1.33,
               pulseAttack: 52, pulseDecay: 8.4, pulseHardness: 0.82, pulseJitter: 0.6,
               exhaustBank: 0.78, exhaustBankB: nil, exhaustCollector: 0.62,
               exhaustReflection: 0.44, exhaustDamping: 0.26, mufflerChambers: [0.18, 0.12, 0.08],
               intakeHelmholtz: 155, intakeQ: 7.8, intakeLevel: 0.44, voice: 1.00, hasTurbo: false),
        Preset(id: "v10", name: "V10 5.2", cylinders: 10,
               firingOrder: [1, 6, 5, 10, 2, 7, 3, 8, 4, 9], banks: [[1, 2, 3, 4, 5], [6, 7, 8, 9, 10]], pinOffsets: [:],
               idleRpm: 900, redlineRpm: 8700, peakTorque: 560, peakTorqueRpm: 6500,
               gears: 7, engineInertia: 0.30, gasTempFactor: 1.32,
               pulseAttack: 48, pulseDecay: 7.8, pulseHardness: 0.80, pulseJitter: 0.8,
               exhaustBank: 0.82, exhaustBankB: nil, exhaustCollector: 0.66,
               exhaustReflection: 0.46, exhaustDamping: 0.27, mufflerChambers: [0.19, 0.13, 0.09],
               intakeHelmholtz: 148, intakeQ: 7.4, intakeLevel: 0.45, voice: 1.02, hasTurbo: false),
        Preset(id: "v12", name: "V12 6.5", cylinders: 12,
               firingOrder: [1, 7, 5, 11, 3, 9, 6, 12, 2, 8, 4, 10],
               banks: [[1, 2, 3, 4, 5, 6], [7, 8, 9, 10, 11, 12]], pinOffsets: [:],
               idleRpm: 850, redlineRpm: 8500, peakTorque: 690, peakTorqueRpm: 5800,
               gears: 8, engineInertia: 0.36, gasTempFactor: 1.31,
               pulseAttack: 46, pulseDecay: 7.4, pulseHardness: 0.78, pulseJitter: 0.5,
               exhaustBank: 0.90, exhaustBankB: nil, exhaustCollector: 0.70,
               exhaustReflection: 0.47, exhaustDamping: 0.28, mufflerChambers: [0.20, 0.14, 0.09],
               intakeHelmholtz: 142, intakeQ: 7.0, intakeLevel: 0.44, voice: 1.04, hasTurbo: false),
    ]

    // MARK: profiles.js 几何/声学辅助

    /// profiles.js firingAngles(): 缸号 -> 点火曲轴角(0..<720°)。
    static func firingAngles(_ p: Preset) -> [Int: Double] {
        let interval = 720.0 / Double(p.cylinders)
        var map: [Int: Double] = [:]
        for (i, cyl) in p.firingOrder.enumerated() {
            let trim = p.pinOffsets[cyl] ?? 0
            map[cyl] = (Double(i) * interval + trim + 720).truncatingRemainder(dividingBy: 720)
        }
        return map
    }

    /// profiles.js bankAngles(): 一列排气缸的点火角，排序。
    static func bankAngles(_ p: Preset, _ bankIndex: Int) -> [Double] {
        let all = firingAngles(p)
        return p.banks[bankIndex].map { all[$0] ?? 0 }.sorted()
    }

    /// profiles.js pipeFrequency(): 四分之一波长共振 c*g/(4L)，c=343。
    static func pipeFrequency(_ length: Double, _ gasTempFactor: Double) -> Double {
        (343 * gasTempFactor) / (4 * max(0.05, length))
    }

    /// profiles.js pipeDelay(): 往返延迟 2L/(c*g)，波导延迟线长度。
    static func pipeDelay(_ length: Double, _ gasTempFactor: Double) -> Double {
        (2 * max(0.05, length)) / (343 * gasTempFactor)
    }

    /// pulse.js pulseAt(): p(d) = (1-e^(-a*d)) * e^(-b*d)，d 为周期数(720°=1)。
    static func pulseAt(_ d: Double, _ a: Double, _ b: Double) -> Double {
        if d < 0 || d > 1 { return 0 }
        return (1 - exp(-a * d)) * exp(-b * d)
    }

    /// pulse.js crankRipple(): 每点火一次的曲轴转速波动(占平均转速比例)。
    /// Δω/ω ≈ 0.3*T*(4π/n) / (J*ω²)，钳到 0.12。
    static func crankRipple(_ p: Preset, rpm: Double, load: Double) -> Double {
        let j = max(0.02, p.engineInertia)
        let n = max(1.0, Double(p.cylinders))
        let w = max(40, rpm * Double.pi / 30)
        let t = p.peakTorque * (0.12 + 0.88 * portClamp(load, 0, 1))
        let r = 0.3 * t * (4 * Double.pi / n) / (j * w * w)
        return portClamp(r, 0, 0.12)
    }

    /// physics.js torqueFactor(): 归一化扭矩曲线(峰值在 peakTorqueRpm)。
    static func torqueFactor(_ p: Preset, rpm: Double) -> Double {
        let k = (rpm - p.peakTorqueRpm) / (p.redlineRpm * 0.75)
        return portClamp(1 - 0.85 * k * k, 0.3, 1)
    }

    // MARK: 状态

    public let presetIndex: Int
    public var preset: Preset { Self.presets[presetIndex] }
    /// engine-sim.js inputs.roughness(失火/粗糙)，默认 0。
    public var roughness: Double = 0

    // combustion-worklet.js CombustionProcessor 状态
    private struct FireEvent { var out: Int; var angle: Double; var ampTrim: Double; var decayTrim: Double }
    private struct LivePulse { var out: Int; var a: Double; var b: Double; var amp: Double; var t: Double; var ts: Double }
    private var events: [FireEvent] = []
    private var nOut = 0
    private var hardnessNorm = 1.0   // pulse.js combustionSpec: hardness/0.65
    private var ccv = 0.0
    private var jitterCycles = 0.0
    private var calibGains: [[Double]] = []  // [out][5]，load 0...1
    private var absPhase = 0.0
    private var pulses: [LivePulse] = []
    private var prevP: [Double] = []
    private var radLP: [Double] = []
    private var cycleOf: [Double] = []
    private var nextAt: [Double] = []
    private var rng = PortRNG(1)
    private var crankV = 0.0         // 曲轴转速偏差 v
    private var nFire = 0

    // physics.js / engine-sim.js 控制量状态
    private var loadSm = 0.0
    private var overrunSm = 0.0
    private var bark = 0.0
    private var prevLoad = 0.0

    // resonators.js Waveguide 状态(每列 + collector)
    private struct WaveguideState {
        var length: Double; var reflection: Double; var damping: Double
        var frequency: Double; var nominalDelay: Double; var lpBase: Double
        var delay = PortDelayLine()
        var loopLP = PortBiquad()
        var delaySec: Double; var lpFreq: Double; var fbGain: Double
        // resonators.js Waveguide._fbMag(load)
        func fbMag(_ load: Double) -> Double {
            portClamp(reflection * (0.92 + 0.08 * portClamp(load, 0, 1)), 0, 0.92)
        }
        // resonators.js Waveguide._heatScale(p): thermalSpan=0.05, bias=0.35
        func heatScale(load: Double, rpmNorm: Double) -> Double {
            let heat = portClamp(0.6 * load + 0.4 * rpmNorm, 0, 1)
            return 1 + 0.05 * (heat - 0.35)
        }
        // in -+-> dry(0.30) -+-> out ;  +- (+) -> [T] -> [LP] -+-> wet(0.90) -> out
        //                 ^                                  |
        //                 +------------ [x -r] --------------+
        mutating func process(_ x: Double, sampleRate sr: Double) -> Double {
            let wet = loopLP.process(delay.read(delaySamples: delaySec * sr))
            delay.push(x + fbGain * wet)
            return 0.30 * x + 0.90 * wet
        }
    }
    private var bankWG: [WaveguideState] = []
    private var transitDelay: [PortDelayLine] = []
    private var transitSec: [Double] = []
    private var collectorWG: WaveguideState!

    // resonators.js Muffler 状态
    private struct MufflerStage {
        var t: Double; var taper: Double
        var delay = PortDelayLine()
        var delaySec: Double; var branchGain: Double
    }
    private var mufflerStages: [MufflerStage] = []
    private var mufflerBranchBase = 0.0
    private var mufflerPackingBase = 0.0
    private var mufflerTrim = 1.0
    private var packingLP = PortBiquad()

    // resonators.js Nonlinearity 状态 (shockCurve kp=3.2 kn=2.0, maxDrive=4.5, idleDrive=1.0)
    private var nlDrive = 1.0
    private var nlMakeup = 1.0
    private var dcBlock = PortBiquad()

    // resonators.js IntakeResonator 状态
    private var helmBP = PortBiquad()
    private var directLP = PortBiquad()
    private var noiseHP = PortBiquad()
    private var noiseBP = PortBiquad()
    private var helmGain = 0.0
    private var directGain = 0.0
    private var intakeNoiseGain = 0.0
    private var noiseToHelmGain = 0.0
    private var intakeRNG = PortRNG(0x9e3779b9)
    private var pinkB0 = 0.0, pinkB1 = 0.0

    // engine-sim.js tone stage / turbineShelf / cabin(外置)
    private var turbineShelf = PortBiquad()
    private var intakeTrim = 1.0
    private var infra1 = PortBiquad(), infra2 = PortBiquad()
    private var rumbleShelf = PortBiquad(), bodyBump = PortBiquad()
    private var presence = PortBiquad(), airCut = PortBiquad(), cabinLP = PortBiquad()

    private var lastSampleRate = 0.0
    private var blockCounter = 0

    // MARK: init

    public init(presetIndex: Int) {
        let idx = portClamp(Double(presetIndex), 0, Double(Self.presets.count - 1))
        self.presetIndex = Int(idx)
        let p = Self.presets[self.presetIndex]

        // ---- pulse.js combustionSpec(profile, bankAngles) ----
        let jit = p.pulseJitter / 100
        // seeded(cylinders * 2654435761 + round(attack*97) + 7)，JS >>>0 截断
        let seed0 = UInt32(truncatingIfNeeded:
            UInt64(p.cylinders) &* 2654435761 &+ UInt64(Int((p.pulseAttack * 97).rounded())) &+ 7)
        var specRNG = PortRNG(seed0)
        var evts: [FireEvent] = []
        var intakeAngles: [(angle: Double, ampTrim: Double, decayTrim: Double)] = []
        let nBanks = p.banks.count
        for b in 0..<nBanks {
            for angle in Self.bankAngles(p, b) {
                let ampTrim = 1 + (specRNG.next() * 2 - 1) * jit * 2.5
                let angTrim = (specRNG.next() * 2 - 1) * jit * 6
                let decayTrim = 1 + (specRNG.next() * 2 - 1) * jit * 1.5
                let u = (((angle + angTrim).truncatingRemainder(dividingBy: 720) + 720)
                    .truncatingRemainder(dividingBy: 720)) / 720
                evts.append(FireEvent(out: b, angle: u, ampTrim: ampTrim, decayTrim: decayTrim))
                intakeAngles.append((angle + angTrim + 360, ampTrim, decayTrim))
            }
        }
        for c in intakeAngles {
            let u = (((c.angle).truncatingRemainder(dividingBy: 720) + 720)
                .truncatingRemainder(dividingBy: 720)) / 720
            evts.append(FireEvent(out: nBanks, angle: u, ampTrim: c.ampTrim, decayTrim: c.decayTrim))
        }
        hardnessNorm = portClamp(p.pulseHardness, 0, 1.5) / 0.65
        // 校准增益: 每输出在 5 个 load 点渲染名义周期，缩放到 0.25 RMS
        let n = 8192, knee = 48.0   // TABLE_SIZE, KNEE=2*RADIATION_KNEE_ORDER(24)
        let kk = 1 - exp(-2 * Double.pi * knee / Double(n))
        var gains: [[Double]] = []
        for o in 0...nBanks {
            var row: [Double] = []
            for l in 0...4 {
                let load = Double(l) / 4, h = hardnessNorm * load
                let a = p.pulseAttack * (0.55 + 0.85 * h)
                let b0 = p.pulseDecay * (1.25 - 0.35 * h)
                var cyc = [Double](repeating: 0, count: n)
                for e in evts where e.out == o {
                    for i in 0..<n {
                        var d = Double(i) / Double(n) - e.angle
                        if d < 0 { d += 1 }
                        cyc[i] += e.ampTrim * Self.pulseAt(d, a, b0 * e.decayTrim)
                    }
                }
                var lp = 0.0, ss = 0.0
                for pass in 0..<2 {
                    for i in 0..<n {
                        let g = (cyc[i] - cyc[(i + n - 1) % n]) * Double(n)
                        lp += kk * (g - lp)
                        if pass == 1 { ss += lp * lp }
                    }
                }
                let rms = sqrt(ss / Double(n))
                row.append(0.25 / (rms == 0 ? 1 : rms))
            }
            gains.append(row)
        }
        events = evts.sorted { $0.angle < $1.angle }
        nOut = nBanks + 1
        calibGains = gains
        ccv = 0.012 + 0.012 * p.pulseJitter
        jitterCycles = (0.4 + 0.5 * p.pulseJitter) / 720
        prevP = [Double](repeating: 0, count: nOut)
        radLP = [Double](repeating: 0, count: nOut)
        cycleOf = [Double](repeating: 0, count: events.count)
        nextAt = events.map { $0.angle }
        rng = PortRNG(UInt32(truncatingIfNeeded:
            p.cylinders * 40503 + Int((p.pulseAttack * 131).rounded())))
        nFire = events.filter { $0.out < nOut - 1 }.count

        // ---- resonators.js ExhaustSystem: bank 波导 + transit + collector ----
        func makeWG(length: Double, reflection: Double, damping: Double) -> WaveguideState {
            // Waveguide constructor: lpBase = clamp(freq * (1.8/damping), 150, 12000)
            let freq = Self.pipeFrequency(length, p.gasTempFactor)
            let lpBase = portClamp(freq * (1.8 / damping), 150, 12000)
            return WaveguideState(
                length: length,
                reflection: portClamp(reflection, 0, 0.92),
                damping: portClamp(damping, 0.05, 2),
                frequency: freq,
                nominalDelay: Self.pipeDelay(length, p.gasTempFactor),
                lpBase: lpBase,
                delaySec: Self.pipeDelay(length, p.gasTempFactor),
                lpFreq: lpBase,
                fbGain: -portClamp(reflection * 0.92, 0, 0.92))
        }
        // bankLengths: bankB 只用于 bank 1 (vtwin/boxer4 不等长头段)
        for i in 0..<nBanks {
            let len = (i == 1 && p.exhaustBankB != nil) ? p.exhaustBankB! : p.exhaustBank
            let wg = makeWG(length: len, reflection: p.exhaustReflection, damping: p.exhaustDamping)
            bankWG.append(wg)
            transitDelay.append(PortDelayLine())
            transitSec.append(wg.nominalDelay / 2)   // 单程 L/(c*g)
        }
        // collector: reflection*0.7, damping*1.5 (ExhaustSystem constructor)
        collectorWG = makeWG(length: p.exhaustCollector,
                             reflection: p.exhaustReflection * 0.7,
                             damping: p.exhaustDamping * 1.5)

        // ---- resonators.js Muffler constructor ----
        let baseDelays = p.mufflerChambers.map { Self.pipeDelay($0, p.gasTempFactor) }
        let delays = Self.mufflerDecorrelate(baseDelays, spread: 0.06)
        mufflerBranchBase = portClamp(0.55 + 0.30 * portClamp(p.exhaustReflection, 0, 1), 0.05, 0.9)
        mufflerPackingBase = portClamp(
            Self.pipeFrequency(p.mufflerChambers.max() ?? 0.3, p.gasTempFactor) * 7, 500, 11000)
        var peakProd = 1.0
        for i in 0..<delays.count {
            let taper = pow(0.92, Double(i))
            let bg = mufflerBranchBase * taper
            peakProd *= (1 + bg)
            mufflerStages.append(MufflerStage(t: delays[i], taper: taper,
                                              delaySec: delays[i], branchGain: bg))
        }
        mufflerTrim = 1 / max(1, peakProd * 0.72)

        initTurbo()
    }

    /// resonators.js Muffler.peakCoincidence(delays, kMax=6, tolHz=45)
    static func mufflerPeakCoincidence(_ delays: [Double]) -> Double {
        var cost = 0.0
        for i in 0..<delays.count {
            for j in (i + 1)..<delays.count {
                for a in 1...6 {
                    for b in 1...6 {
                        let fa = Double(a) / delays[i], fb = Double(b) / delays[j]
                        if fa > 8000 || fb > 8000 { continue }
                        let d = (fa - fb) / 45
                        cost += exp(-d * d) / Double(a * b)
                    }
                }
            }
        }
        return cost
    }

    /// resonators.js Muffler._decorrelate(): 41 步贪心微调 ±spread。
    static func mufflerDecorrelate(_ delays: [Double], spread: Double) -> [Double] {
        var out = delays
        let steps = 41
        if out.count < 2 { return out }
        for i in 1..<out.count {
            var best = out[i], bestCost = Double.infinity
            for s in 0..<steps {
                let k = 1 + spread * ((2 * Double(s)) / Double(steps - 1) - 1)
                var trial = Array(out[0...i])
                trial[i] = delays[i] * k
                let c = mufflerPeakCoincidence(trial)
                if c < bestCost - 1e-12 { bestCost = c; best = delays[i] * k }
            }
            out[i] = best
        }
        return out
    }

    /// resonators.js lowpassPhase(): 循环内低通在 f 处的相位(RBJ 系数)。
    static func lowpassPhase(f: Double, fc: Double, q: Double, sampleRate sr: Double) -> Double {
        let w = 2 * Double.pi * portClamp(fc, 1, 0.49 * sr) / sr
        let cw = cos(w), sw = sin(w)
        let al = sw / (2 * max(1e-4, q))
        let a0 = 1 + al
        let b0 = ((1 - cw) / 2) / a0, b1 = (1 - cw) / a0, b2 = b0
        let a1 = (-2 * cw) / a0, a2 = (1 - al) / a0
        let t = 2 * Double.pi * portClamp(f, 0.01, 0.49 * sr) / sr
        let c1 = cos(t), s1 = sin(t), c2 = cos(2 * t), s2 = sin(2 * t)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        let ph = atan2(ni, nr) - atan2(di, dr)
        return ph.isFinite ? ph : 0
    }

    /// resonators.js tunedLoopDelay(): D = (π + φ_LP(ω)) / ω。
    /// (Waveguide.update 稳态写 nominalDelay/scale，此式为构造期调谐值。)
    static func tunedLoopDelay(f: Double, fc: Double, q: Double, sampleRate sr: Double) -> Double {
        let w = 2 * Double.pi * f
        if !(w > 0) { return 0 }
        let phi = lowpassPhase(f: f, fc: fc, q: q, sampleRate: sr)
        let d = (Double.pi + phi) / w
        return (d > 0 && d.isFinite) ? d : 1 / (2 * f)
    }

    // MARK: layers.js TurboLayer 状态
    // 参数 = presets.js DEFAULT_SOUND.turbo 原值；setProfile() 的钳制照抄。
    private var turboSpool = 0.0, turboBoost = 0.0, turboVent = 0.0
    private var turboSurge = 0.0, turboClimb = 0.0
    private var liftRate = 13.0, liftPitch = 1.0, liftTau = 0.26
    private var turboPrevThrottle = 0.0, turboClosedT = 0.0
    private var turboRNG = PortRNG(0x51ed270b)
    private var whineRef = 1000.0, boostRpmCap = 3500.0
    private var whinePhase = 0.0, hiPhase = 0.0, buzzPhase = 0.0, fwPhase = 0.0
    private var shaftPhase = 0.0, wander1Phase = 0.0, wander2Phase = 0.0
    private var surgePhase = 0.0, wgPhase = 0.0
    private var whineHz = 1200.0, whineLvl = 0.0, whineNoiseLvl = 0.0
    private var airflowLvl = 0.0, hissLvl = 0.0, whooshLvl = 0.0
    private var wgLvl = 0.0, wgRate = 24.0, buzzLvl = 0.0, hiLvl = 0.0, hiHz = 6000.0
    private var surgeRate = 16.0, surgeBodyLvl = 0.0, surgeEdgeLvl = 0.0, fwLvl = 0.0, fwHz = 7000.0
    private var grainLvl = 0.0  // grainBP 输出(AM 用)，逐样本更新
    private var bovT = -1.0, bovAmp = 0.0, bovDur = 0.0, bovStored = 0.0
    private var whineBP = PortBiquad(), whineNoiseBP = PortBiquad(), hissBP = PortBiquad()
    private var airflowHP = PortBiquad(), airflowLP = PortBiquad(), grainBP = PortBiquad()
    private var bovBP = PortBiquad(), bovHissHP = PortBiquad(), wgBP = PortBiquad()
    private var buzzBP = PortBiquad(), whooshBP = PortBiquad()
    private var surgeBodyBP = PortBiquad(), surgeEdgeBP = PortBiquad(), fwBP = PortBiquad()
    private var turboAirLP = PortBiquad(), turboAirShelf = PortBiquad(), surgeLP = PortBiquad()
    private var whiteRNG = PortRNG(0x85ebca6b)
    private var pinkRNG = PortRNG(0x9e3779b9)
    private var pkB = [Double](repeating: 0, count: 7)  // layers.js sharedNoise pink (Kellett)

    private mutating func initTurbo() {
        // TurboLayer.setProfile(): boostRpm 钳到 65% 红线；
        // whineRef = clamp((redline/120) * (0.5*whineOrder), 200, TURBO_WHINE_MAX_HZ=1150)
        boostRpmCap = min(portClamp(3500, 800, 9000), 0.65 * preset.redlineRpm)
        whineRef = portClamp((preset.redlineRpm / 120) * (0.5 * 52), 200, 1150)
    }

    /// layers.js sharedNoise('pink') 的 Paul Kellett 粉噪，逐样本生成。
    private mutating func pinkNoise() -> Double {
        let w = pinkRNG.next() * 2 - 1
        pkB[0] = 0.99886 * pkB[0] + w * 0.0555179
        pkB[1] = 0.99332 * pkB[1] + w * 0.0750759
        pkB[2] = 0.96900 * pkB[2] + w * 0.1538520
        pkB[3] = 0.86650 * pkB[3] + w * 0.3104856
        pkB[4] = 0.55000 * pkB[4] + w * 0.5329522
        pkB[5] = -0.7616 * pkB[5] - w * 0.0168980
        let out = (pkB[0] + pkB[1] + pkB[2] + pkB[3] + pkB[4] + pkB[5] + pkB[6] + w * 0.5362) * 0.11
        pkB[6] = w * 0.115926
        return out
    }

    /// layers.js bladeWave(): 谐波幅值 (1/k^1.4)*(奇次1.25/偶次0.8)，k=1...10。
    /// PeriodicWave imag 系数即 sin 分量；disableNormalization=false 的归一化
    /// 近似为除以峰值和。此为涡轮叶片音源，非发动机正弦叠加。
    private func bladeWaveSample(phase: Double) -> Double {
        var s = 0.0
        for k in 1...10 {
            let odd = (k % 2 == 1) ? 1.25 : 0.8
            s += (1 / pow(Double(k), 1.4)) * odd * sin(2 * Double.pi * Double(k) * phase)
        }
        return s / 2.6
    }

    /// layers.js grainCurve(n, bias=0.55): 非对称 tanh。
    private func grainShape(_ x: Double) -> Double {
        let xx = portClamp(x, -1, 1)
        let k = xx >= 0 ? 2.4 * (1 + 0.55) : 2.4 * (1 - 0.55)
        return tanh(k * xx) / tanh(k)
    }

    /// layers.js surgePulseCurve(): RISE=0.24 升余弦起、exp(-4.5t) 落。
    private func surgePulse(_ phase: Double) -> Double {
        let t = phase - phase.rounded(.down)
        let rise = 0.24
        let a = t < rise ? 0.5 - 0.5 * cos(Double.pi * t / rise) : 1
        return a * exp(-4.5 * max(0, t - rise))
    }

    /// layers.js TurboLayer.update() 的轴动力学 + 各声部电平/频率(控制率)。
    /// inertia=0.42, bov=0.40, valve=1, surge=1, flutterHz=13 (DEFAULT_SOUND.turbo)
    private mutating func turboControl(dt: Double, rpm: Double, load: Double,
                                       throttle: Double, rpmNorm: Double, overrun: Double) {
        let inertia = 0.42
        let full = max(0.6 * preset.redlineRpm, boostRpmCap + 1500)
        let onGate = portClamp((rpm - boostRpmCap) / (full - boostRpmCap), 0, 1)
        let drive = portClamp(load * (0.08 + 0.92 * onGate), 0, 1)
        let coasting = throttle < 0.12
        let climbNow = portClamp((drive - turboSpool) * 3, 0, 1)
        turboClimb += (climbNow - turboClimb) * min(1, dt / 0.08)
        let tau = drive > turboSpool ? inertia * 1.1 : inertia * (coasting ? 0.45 : 1.3)
        let alpha = dt > 0 ? (1 - exp(-dt / max(1e-3, tau))) : 0
        turboSpool += (drive - turboSpool) * alpha
        let floorSpool = 0.04 + 0.07 * rpmNorm
        if turboSpool < floorSpool { turboSpool = floorSpool }
        turboSpool = portClamp(turboSpool, 0, 1)
        if turboVent > 0 {
            turboVent *= exp(-dt / 0.18)
            if turboVent < 1e-3 { turboVent = 0 }
        }
        turboBoost = portClamp(turboSpool * turboSpool * (1 - 0.92 * turboVent), 0, 1)

        // whine / aero 电平 (TurboLayer.update)
        whineHz = max(120, whineRef * pow(max(0.05, turboSpool), 1.55))
        let aero = pow(turboSpool, 2.0)
        let flow = portClamp(max(load, throttle * 0.7), 0, 1)
        whineLvl = 0.085 * aero * (0.62 + 0.38 * flow)
        whineNoiseLvl = 0.30 * aero * (0.5 + 0.5 * flow)
        airflowLvl = 0.20 * (0.15 + 0.85 * turboSpool) * turboSpool * (0.25 + 0.75 * flow)
        hissLvl = 0.10 * aero * (0.45 + 0.55 * flow)
        let nearCeiling = portClamp((turboSpool - 0.40) / 0.30, 0, 1)
            * portClamp((rpmNorm - 0.40) / 0.30, 0, 1)
        wgLvl = nearCeiling * throttle * 0.7          // screamer=0
        wgRate = 18 + 12 * nearCeiling + 8 * rpmNorm
        let nearSurge = portClamp((turboBoost - 0.12) / 0.45, 0, 1) * throttle * (1 - 0.75 * rpmNorm)
        whooshLvl = 0.18 * (nearSurge + 0.6 * turboClimb * sqrt(turboSpool))
        buzzLvl = 0.08 * portClamp((turboSpool - 0.62) / 0.25, 0, 1) * flow
        hiHz = portClamp(5000 + 8000 * pow(turboSpool, 1.4), 3000, 15000)
        hiLvl = 0.022 * aero * (0.55 + 0.45 * flow)

        // ---- _stepSurge(): 收油触发 compressor surge ----
        turboSurge *= exp(-dt / liftTau)
        turboClosedT = throttle < 0.10 ? turboClosedT + dt : 0
        if turboSurge < 1e-3 { turboSurge = 0 }
        let closed = throttle < 0.10
        let justClosed = closed && turboPrevThrottle >= 0.25
        let dropped = (turboPrevThrottle - throttle) > 0.2 && throttle < 0.5
        let head = portClamp((turboSpool - 0.12) / 0.28, 0, 1)
        let relief = portClamp(1 - 0.9 * 0.40, 0.15, 1)   // valve=1, bovLevel=0.40
        let stall = head * relief
        let arm = (justClosed || dropped) ? stall : 0
        if arm > 0 {
            if turboSurge < 0.1 {
                liftRate = 13 * (0.7 + 0.45 * rpmNorm + 0.35 * turboBoost) * (0.85 + 0.3 * turboRNG.next())
                liftPitch = (0.85 + 0.25 * rpmNorm) * (0.92 + 0.16 * turboRNG.next())
                liftTau = 0.10 + 0.10 * turboRNG.next() + 0.04 * turboBoost
            }
            turboSurge = max(turboSurge, arm)
            // _fireBov(): 收油泄压 (physics 的 evBov 在此由收油边沿代替)
            if justClosed { fireBov() }
        }
        if closed && stall > 0.06 && turboClosedT < 0.15 {
            turboSurge = max(turboSurge, stall * 0.8)
        }
        let reopening = throttle > 0.5 || throttle > turboPrevThrottle + 0.05
        if !closed && reopening { turboSurge *= exp(-dt / 0.11) }
        let s = portClamp(turboSurge, 0, 1)
        surgeRate = liftRate * (0.7 + 0.45 * s)
        let engineMix = (0.6 + 0.4 * rpmNorm) * (0.8 + 0.3 * overrun)
        surgeBodyLvl = 6.5 * s * engineMix            // BODY=6.5, surgeTrim=1
        surgeEdgeLvl = 0.25 * s * s * engineMix
        fwHz = portClamp(5500 + 3500 * turboSpool, 4500, 9500)
        fwLvl = 1.6 * s * engineMix                   // FW=1.6
        turboPrevThrottle = throttle
    }

    /// layers.js TurboLayer._fireBov(): amp/dur 由储存 boost 决定。
    private mutating func fireBov() {
        let stored = portClamp(turboBoost, 0, 1)
        bovAmp = portClamp(0.40 * 1.35 * (0.15 + 0.85 * stored), 0.0005, 2.5)
        bovDur = portClamp(0.11 + 0.26 * stored, 0.05, 0.5)
        bovStored = stored
        bovT = 0
        turboVent = portClamp(0.40, 0.15, 1)
        turboSpool *= 0.97
    }

    /// TurboLayer 逐样本发声: whine+hiss+airflow+wg+buzz+whoosh 经 tone stage
    /// (airLP 3800Hz + highshelf 2600Hz/-5.5dB)，surge/BOV 走 surgeLP 6500，
    /// hi whistle 直出。grain AM = 粉噪过 grainBP(28+120*spool Hz, Q0.6)。
    private mutating func turboSample(sampleRate sr: Double) -> Double {
        let white = whiteRNG.next() * 2 - 1
        grainLvl = grainBP.process(pinkNoise())
        let rough = 0.55 - 0.30 * turboSpool

        // blade tone: wander 两路(0.31/2.17Hz, 深度 cents) + grain/shaft AM
        wander1Phase += 0.31 / sr; wander2Phase += 2.17 / sr
        let wanderCents = 26 * (1 - 0.75 * turboSpool)
        let detune = pow(2, (wanderCents * sin(2 * Double.pi * wander1Phase)
            + wanderCents * 0.4 * sin(2 * Double.pi * wander2Phase)) / 1200)
        whinePhase += whineHz * detune / sr
        let drive = 0.8 + 0.9 * turboSpool
        var whine = grainShape(bladeWaveSample(phase: whinePhase) * drive)
        whine = whineBP.process(whine)
        shaftPhase += portClamp(whineHz / 11, 4, 400) / sr   // BLADES=11
        let whineAM = whineLvl + grainLvl * whineLvl * rough
            + sin(2 * Double.pi * shaftPhase) * whineLvl * (0.52 - 0.28 * turboSpool)
        var bus = whine * max(0, whineAM)
        bus += whineNoiseBP.process(white) * whineNoiseLvl
        bus += hissBP.process(white) * max(0, hissLvl + grainLvl * hissLvl * 0.65)
        bus += airflowLP.process(airflowHP.process(pinkNoise())) * airflowLvl
        // wastegate stutter: sawtooth -> surgePulseCurve AM, 基底 0.05
        wgPhase += wgRate / sr
        let wgAM = 0.05 + surgePulse(wgPhase)
        bus += wgBP.process(white) * wgAM * max(0, wgLvl + grainLvl * wgLvl * 0.5)
        // buzz-saw: sawtooth at whineHz/11 -> buzzBP
        buzzPhase += portClamp(whineHz / 11, 20, 400) / sr
        let saw = 2 * (buzzPhase - buzzPhase.rounded(.down)) - 1
        bus += buzzBP.process(saw) * buzzLvl
        var out = turboAirShelf.process(turboAirLP.process(bus))
        out += whooshBP.process(white) * max(0, whooshLvl + grainLvl * whooshLvl * 0.6)
        // high whistle 直出 (不经 tone stage)
        hiPhase += hiHz / sr
        out += sin(2 * Double.pi * hiPhase) * max(0, hiLvl + grainLvl * hiLvl * 0.4)
        // surge: burst 包络调制 body/edge 噪声带 + flutter whistle
        if turboSurge > 0.001 {
            surgePhase += surgeRate / sr
            let env = surgePulse(surgePhase)
            var surge = surgeBodyBP.process(white) * env * surgeBodyLvl
            surge += surgeEdgeBP.process(white) * env * surgeEdgeLvl
            fwPhase += fwHz / sr
            surge += (sin(2 * Double.pi * fwPhase) * 0.2 + fwBP.process(white) * 3.2) * env * fwLvl
            out += surgeLP.process(surge * 0.7)
        }
        // BOV: 频率 2600+1800*stored -> 520+180*stored 指数下滑, Q 4.5->11
        if bovT >= 0 {
            bovT += 1 / sr
            if bovT >= bovDur + 0.005 {
                bovT = -1
            } else {
                let frac = min(1, bovT / (bovDur * 0.8))
                let f = (2600 + 1800 * bovStored)
                    * pow((520 + 180 * bovStored) / (2600 + 1800 * bovStored), frac)
                let q = 4.5 + (11 - 4.5) * min(1, bovT / (bovDur * 0.6))
                bovBP.set(.bandpass, freq: f, q: q, sampleRate: sr)
                let env = bovT < 0.012 ? bovAmp * (bovT / 0.012)
                    : bovAmp * exp(-6.9 * (bovT - 0.012) / max(0.01, bovDur - 0.012))
                out += bovBP.process(white) * env
                let hissEnv = bovT < 0.008 ? bovAmp * 0.45 * (bovT / 0.008)
                    : bovAmp * 0.45 * exp(-6.9 * bovT / max(0.01, bovDur * 0.9))
                out += bovHissHP.process(white) * hissEnv
            }
        }
        return out
    }

    // MARK: 控制率更新 (每 128 样本 = 一个 render quantum)
    // Web Audio setTargetAtTime(v, now, tc) -> 一阶平滑 alpha=1-exp(-dt/tc)

    private func smooth(_ cur: Double, _ target: Double, tc: Double, dt: Double) -> Double {
        cur + (target - cur) * (1 - exp(-dt / tc))
    }

    private mutating func updateControls(dt: Double, rpm: Double, load: Double,
                                         throttle: Double, rpmNorm: Double,
                                         overrun: Double, sampleRate sr: Double) {
        let p = preset
        // resonators.js Waveguide.update(p) / ExhaustSystem.update(p)
        for i in 0..<bankWG.count {
            let scale = bankWG[i].heatScale(load: load, rpmNorm: rpmNorm)
            bankWG[i].delaySec = smooth(bankWG[i].delaySec,
                bankWG[i].nominalDelay / scale, tc: 0.09, dt: dt)      // TC_DELAY
            bankWG[i].lpFreq = smooth(bankWG[i].lpFreq,
                bankWG[i].lpBase * scale * (1 + 0.35 * load), tc: 0.02, dt: dt)
            bankWG[i].fbGain = smooth(bankWG[i].fbGain, -bankWG[i].fbMag(load), tc: 0.02, dt: dt)
            bankWG[i].loopLP.set(.lowpass, freq: bankWG[i].lpFreq, q: 0.5, sampleRate: sr)
            transitSec[i] = smooth(transitSec[i],
                (bankWG[i].nominalDelay / 2) / scale, tc: 0.09, dt: dt)
        }
        let cScale = collectorWG.heatScale(load: load, rpmNorm: rpmNorm)
        collectorWG.delaySec = smooth(collectorWG.delaySec,
            collectorWG.nominalDelay / cScale, tc: 0.09, dt: dt)
        collectorWG.lpFreq = smooth(collectorWG.lpFreq,
            collectorWG.lpBase * cScale * (1 + 0.35 * load), tc: 0.02, dt: dt)
        collectorWG.fbGain = smooth(collectorWG.fbGain, -collectorWG.fbMag(load), tc: 0.02, dt: dt)
        collectorWG.loopLP.set(.lowpass, freq: collectorWG.lpFreq, q: 0.5, sampleRate: sr)

        // resonators.js Muffler.update(p): thermalSpan=0.025, valve=0
        let mHeat = portClamp(0.6 * load + 0.4 * rpmNorm, 0, 1)
        let mScale = 1 + 0.025 * (mHeat - 0.35)
        for i in 0..<mufflerStages.count {
            mufflerStages[i].delaySec = smooth(mufflerStages[i].delaySec,
                mufflerStages[i].t / mScale, tc: 0.09, dt: dt)
            mufflerStages[i].branchGain = smooth(mufflerStages[i].branchGain,
                portClamp(mufflerBranchBase * mufflerStages[i].taper * (1 - 0.12 * load), 0, 0.95),
                tc: 0.02, dt: dt)
        }
        packingLP.set(.lowpass,
            freq: mufflerPackingBase * (1 + 0.30 * load) * mScale, q: 0.6, sampleRate: sr)

        // resonators.js Nonlinearity.update(p)
        let boost = p.hasTurbo ? turboBoost : 0
        let ampNL = portClamp(pow(load, 1.5) * (0.55 + 0.45 * rpmNorm) + 0.55 * boost * load, 0, 1.4)
        let od = 0.25 * overrun * (0.3 + 0.7 * rpmNorm)
        let drive = portClamp(1.0 + (4.5 - 1.0) * portClamp(ampNL + od, 0, 1), 0.1, 4.5)
        nlDrive = smooth(nlDrive, drive, tc: 0.02, dt: dt)
        nlMakeup = smooth(nlMakeup, portClamp(1 / pow(max(0.05, drive), 0.70), 0.05, 4), tc: 0.02, dt: dt)

        // resonators.js IntakeResonator.update(p)
        let excite = pow(max(load, 1e-3), 0.7)
        let flow = portClamp(throttle * (0.25 + 0.75 * rpmNorm), 0, 1)
        let coast = portClamp(overrun * (0.15 + 0.85 * rpmNorm), 0, 1)
        helmBP.set(.bandpass, freq: p.intakeHelmholtz,
                   q: portClamp(p.intakeQ * (0.55 + 0.45 * throttle), 0.3, 30), sampleRate: sr)
        directLP.set(.lowpass, freq: p.intakeHelmholtz * 4, q: 0.7, sampleRate: sr)
        noiseHP.set(.highpass, freq: p.intakeHelmholtz * 0.8, q: 0.7, sampleRate: sr)
        noiseBP.set(.bandpass, freq: p.intakeHelmholtz * (3 + 9 * flow) * (1 + 0.6 * coast),
                    q: portClamp(0.9 + 0.7 * flow, 0.3, 6), sampleRate: sr)
        helmGain = smooth(helmGain, portClamp((0.12 + 0.88 * excite) * (0.35 + 0.65 * rpmNorm), 0, 4), tc: 0.02, dt: dt)
        directGain = smooth(directGain, portClamp(0.30 * (0.2 + 0.8 * excite), 0, 4), tc: 0.02, dt: dt)
        intakeNoiseGain = smooth(intakeNoiseGain,
            portClamp(0.42 * pow(flow, 1.2) + 0.16 * coast, 0, 4), tc: 0.02, dt: dt)
        noiseToHelmGain = smooth(noiseToHelmGain, portClamp(0.20 * flow + 0.05 * coast, 0, 2), tc: 0.02, dt: dt)

        // engine-sim.js _writeParams: turbineShelf / intakeTrim
        let turb = p.hasTurbo ? 0.55 + 0.45 * portClamp(turboSpool, 0, 1) : 0
        turbineShelf.set(.highshelf, freq: 700, q: 0.7071, gainDB: -7 * turb, sampleRate: sr)
        intakeTrim = smooth(intakeTrim, 1 - 0.4 * turb, tc: 0.12, dt: dt)

        if p.hasTurbo {
            turboControl(dt: dt, rpm: rpm, load: load, throttle: throttle,
                         rpmNorm: rpmNorm, overrun: overrun)
            whineBP.set(.bandpass, freq: whineHz * 1.25, q: 1.5, sampleRate: sr)
            whineNoiseBP.set(.bandpass, freq: whineHz, q: 6, sampleRate: sr)
            hissBP.set(.bandpass, freq: portClamp(whineHz * 2.2, 900, 4200), q: 0.8, sampleRate: sr)
            airflowHP.set(.highpass, freq: 280, q: 0.5, sampleRate: sr)
            airflowLP.set(.lowpass, freq: 900 + 1300 * turboSpool, q: 0.5, sampleRate: sr)
            grainBP.set(.bandpass, freq: 28 + 120 * turboSpool, q: 0.6, sampleRate: sr)
            bovHissHP.set(.highpass, freq: 1800, q: 0.7071, sampleRate: sr)
            wgBP.set(.bandpass, freq: 1400 + 1300 * turboSpool, q: 0.6, sampleRate: sr)
            buzzBP.set(.bandpass, freq: portClamp(whineHz * 1.5, 400, 6000), q: 1.2, sampleRate: sr)
            whooshBP.set(.bandpass, freq: portClamp(4000 + 3500 * turboSpool, 3000, 8000), q: 0.7, sampleRate: sr)
            let s = portClamp(turboSurge, 0, 1)
            surgeBodyBP.set(.bandpass, freq: (2400 + 700 * s + 500 * rpmNorm) * liftPitch, q: 1.1, sampleRate: sr)
            surgeEdgeBP.set(.bandpass, freq: (4600 + 600 * s + 600 * rpmNorm) * liftPitch, q: 0.8, sampleRate: sr)
            fwBP.set(.bandpass, freq: fwHz, q: 3, sampleRate: sr)
        }
    }

    /// 采样率变化时设置固定滤波器 (engine-sim.js _buildGraph tone stage 等)。
    private mutating func setupFixedFilters(sampleRate sr: Double) {
        dcBlock.set(.highpass, freq: 22, q: 0.7, sampleRate: sr)          // Nonlinearity
        infra1.set(.highpass, freq: 36, q: 0.7071, sampleRate: sr)        // LR4 infrasonic
        infra2.set(.highpass, freq: 36, q: 0.7071, sampleRate: sr)
        rumbleShelf.set(.lowshelf, freq: 145, q: 0.7071, gainDB: 2, sampleRate: sr)
        bodyBump.set(.peaking, freq: 78, q: 1.0, gainDB: 1.5, sampleRate: sr)
        presence.set(.peaking, freq: 3000, q: 0.85, gainDB: -1.5, sampleRate: sr)
        airCut.set(.highshelf, freq: 2900, q: 0.7071, gainDB: -2, sampleRate: sr)
        cabinLP.set(.lowpass, freq: 17000, q: 0.6, sampleRate: sr)         // CabinFilter 外置
        turboAirLP.set(.lowpass, freq: 3800, q: 0.7071, sampleRate: sr)    // TURBO_AIR_HZ
        turboAirShelf.set(.highshelf, freq: 2600, q: 0.7071, gainDB: -5.5, sampleRate: sr)
        surgeLP.set(.lowpass, freq: 6500, q: 0.7071, sampleRate: sr)
    }

    // MARK: combustion-worklet.js CombustionProcessor.process() 逐样本

    private mutating func scheduleEvent(_ k: Int, load: Double, rough: Double, low: Double) {
        // _schedule(): spread = jitterCycles*(0.6+1.4(1-load))*(1+2rough)*(1+0.8low)
        let spread = jitterCycles * (0.6 + 1.4 * (1 - load)) * (1 + 2 * rough) * (1 + 0.8 * low)
        cycleOf[k] += 1
        nextAt[k] = cycleOf[k] + events[k].angle
            + portClamp(rng.gauss() * spread, -0.02, 0.02)
    }

    private mutating func fireEvent(_ e: FireEvent, load: Double, rough: Double,
                                    low: Double, ripple: Double) {
        // _fire(): COV 随轻载/rough/low 增大；偶发失火只剩 12% 脉冲。
        let cov = ccv * (0.7 + 2.3 * (1 - load) * (1 - load)) * (1 + 2.5 * rough) * (1 + low)
        let trim = 1 + (e.ampTrim - 1) * (1 + 1.5 * low)
        var a = trim * max(0.15, 1 + rng.gauss() * cov)
        if rough > 0 && rng.next() < 0.06 * rough * rough { a *= 0.12 }
        let h = hardnessNorm * load
        let attack = preset.pulseAttack * (0.55 + 0.85 * h)
        let decay = preset.pulseDecay * (1.25 - 0.35 * h) * e.decayTrim
            * (1 + 0.5 * cov * rng.gauss())
        pulses.append(LivePulse(out: e.out, a: attack, b: decay, amp: a, t: 0, ts: 0))
        if e.out < nOut - 1 { crankV += ripple * a }   // 只有点火踢曲轴，进气不踢
    }

    /// 返回各输出(每列排气 + 最后进气)的辐射压力梯度，已乘校准增益与 amp。
    private mutating func combustionSample(f0: Double, load: Double, amp: Double,
                                           rough: Double, ripple: Double, low: Double,
                                           sampleRate sr: Double) -> [Double] {
        let drag = ripple * Double(nFire)
        let dph = f0 / sr
        let dts = 1 / sr
        let gi = load * 4
        let g0 = min(3, Int(gi.rounded(.down)))
        let gf = gi - Double(g0)
        // 辐射膝点一阶低通: KNEE_HALF_ORDERS=48
        let fc = min(48 * f0, 0.45 * sr)
        let lpk = 1 - exp(-2 * Double.pi * fc / sr)

        let dphv = dph * (1 + crankV)
        let invv = dphv > 1e-9 ? 1 / dphv : 0
        crankV -= (drag + 6 * crankV) * dph
        crankV = portClamp(crankV, -0.2, 0.2)
        absPhase += dphv
        for k in 0..<events.count {
            if absPhase >= nextAt[k] {
                fireEvent(events[k], load: load, rough: rough, low: low, ripple: ripple)
                let past = min(1, absPhase - nextAt[k])
                pulses[pulses.count - 1].t = past
                pulses[pulses.count - 1].ts = f0 > 0 ? past / f0 : 0
                scheduleEvent(k, load: load, rough: rough, low: low)
                while nextAt[k] < absPhase {
                    scheduleEvent(k, load: load, rough: rough, low: low)
                }
            }
        }
        var acc = [Double](repeating: 0, count: nOut)
        var j = pulses.count - 1
        while j >= 0 {
            var pulse = pulses[j]
            if pulse.t > 1 || pulse.b * pulse.t > 9 {
                pulses[j] = pulses[pulses.count - 1]
                pulses.removeLast()
                j -= 1
                continue
            }
            // ONSET_S=60µs 高斯起始: on = 1-exp(-(ts/ONSET_S)^2)
            let on = 1 - exp(-(pulse.ts * pulse.ts) / (60e-6 * 60e-6))
            acc[pulse.out] += pulse.amp * on
                * (1 - exp(-pulse.a * pulse.t)) * exp(-pulse.b * pulse.t)
            pulse.t += dphv
            pulse.ts += dts
            pulses[j] = pulse
            j -= 1
        }
        var out = [Double](repeating: 0, count: nOut)
        for o in 0..<nOut {
            let grad = (acc[o] - prevP[o]) * invv     // dp/d(phase)
            prevP[o] = acc[o]
            radLP[o] += lpk * (grad - radLP[o])
            let g = calibGains[o]
            let gain = g[g0] + (g[g0 + 1] - g[g0]) * gf
            out[o] = radLP[o] * gain * amp
        }
        return out
    }

    // MARK: 对外逐样本渲染

    /// rpm: 当前转速；throttle: 油门 0...1；sampleRate: Hz。输出 -1...1。
    public mutating func render(rpm: Double, throttle: Double, sampleRate: Double) -> Double {
        let sr = sampleRate > 0 ? sampleRate : 48000
        let p = preset
        let thr = portClamp(throttle.isFinite ? throttle : 0, 0, 1)
        let rpmC = max(0, rpm.isFinite ? rpm : 0)
        let dt = 1 / sr
        if sr != lastSampleRate {
            lastSampleRate = sr
            setupFixedFilters(sampleRate: sr)
            blockCounter = 0
        }

        // physics.js _writeParams: load 平滑 sm=clamp(dt*12)、overrun、rpmNorm、f0
        loadSm += (thr - loadSm) * portClamp(dt * 12, 0, 1)
        let load = portClamp(loadSm, 0, 1)
        let overrunTarget = (thr < 0.05 && rpmC > p.idleRpm * 1.7) ? 1.0 : 0.0
        overrunSm += (overrunTarget - overrunSm) * portClamp(dt * 8, 0, 1)
        let overrun = portClamp(overrunSm, 0, 1)
        let rpmNorm = portClamp((rpmC - p.idleRpm) / (p.redlineRpm - p.idleRpm), 0, 1)
        let f0 = portClamp(rpmC / 120, 0.02, 4000)

        // engine-sim.js _writeParams: tip-in bark + ampl
        let rise = (load - prevLoad) / dt
        bark = max(bark * exp(-dt / 0.16), portClamp(rise / 10, 0, 1))
        prevLoad = load
        let x = portClamp(load + 0.3 * bark, 0, 1)
        let ampl = (1 + 0.35 * bark)
            * (0.32 + 0.68 * pow(x, 0.7))
            * (0.45 + 0.55 * rpmNorm)
            * (1 - 0.45 * overrun)
            * portClamp(p.voice, 0.2, 2)

        if blockCounter == 0 {
            updateControls(dt: 128 / sr, rpm: rpmC, load: x, throttle: thr,
                           rpmNorm: rpmNorm, overrun: overrun, sampleRate: sr)
        }
        blockCounter = (blockCounter + 1) & 127

        // 燃烧源: 每列排气 + 进气(最后一路)
        let outs = combustionSample(
            f0: f0, load: x, amp: ampl,
            rough: portClamp(roughness, 0, 1),
            ripple: Self.crankRipple(p, rpm: rpmC, load: x),
            low: 1 - rpmNorm, sampleRate: sr)

        // ExhaustSystem: bank 波导 -> transit -> collectorNode(1/sqrt(banks))
        //                -> collector 波导 -> Muffler -> Nonlinearity
        var collectorIn = 0.0
        for i in 0..<bankWG.count {
            let bankOut = bankWG[i].process(outs[i], sampleRate: sr)
            transitDelay[i].push(bankOut)
            collectorIn += transitDelay[i].read(delaySamples: transitSec[i] * sr)
        }
        collectorIn /= sqrt(Double(bankWG.count))
        var exhaust = collectorWG.process(collectorIn, sampleRate: sr)
        // Muffler: 每级前馈梳 in + g*in(t-T)，再 packing 低通 + trim
        for i in 0..<mufflerStages.count {
            let delayed = mufflerStages[i].delay.read(
                delaySamples: mufflerStages[i].delaySec * sr)
            mufflerStages[i].delay.push(exhaust)
            exhaust = exhaust + mufflerStages[i].branchGain * delayed
        }
        exhaust = packingLP.process(exhaust) * mufflerTrim
        // Nonlinearity: drive -> /6 -> shockCurve(kp3.2/kn2.0) -> dcBlock -> makeup
        // shockCurve: cp=1.05, cn=1.36; y = c*tanh(xIn/c)，xIn 钳 ±6
        let shapedIn = portClamp(exhaust * nlDrive, -6, 6)
        let shaped = shapedIn >= 0 ? 1.05 * tanh(shapedIn / 1.05)
                                   : 1.36 * tanh(shapedIn / 1.36)
        exhaust = dcBlock.process(shaped) * nlMakeup
        exhaust = turbineShelf.process(exhaust)

        // IntakeResonator: helm 带通 + direct 低通 + 湍流噪声(_makeNoise 粉噪)
        let intakeIn = outs[nOut - 1]
        let w = intakeRNG.next() * 2 - 1
        pinkB0 = 0.997 * pinkB0 + w * 0.0555179
        pinkB1 = 0.985 * pinkB1 + w * 0.3104856
        let pink = portClamp((pinkB0 + pinkB1 + w * 0.1848) * 0.32, -1, 1)
        let noiseHPOut = noiseHP.process(pink)
        var intake = helmBP.process(intakeIn + noiseHPOut * noiseToHelmGain) * helmGain
        intake += directLP.process(intakeIn) * directGain
        intake += noiseBP.process(noiseHPOut) * intakeNoiseGain
        intake *= p.intakeLevel * intakeTrim

        // 混音: DEFAULT_SOUND.mix exhaust1.0 / intake0.75 / turbo0.40, mixBus0.95
        var mix = exhaust * 1.0 + intake * 0.75
        if p.hasTurbo { mix += turboSample(sampleRate: sr) * 0.40 }
        mix *= 0.95
        // tone stage + cabin 外置 + master volume 0.7 (DEFAULT_SOUND.volume)
        mix = infra2.process(infra1.process(mix))
        mix = rumbleShelf.process(mix)
        mix = bodyBump.process(mix)
        mix = presence.process(mix)
        mix = airCut.process(mix)
        mix = cabinLP.process(mix)
        return portClamp(mix * 0.7, -1, 1)
    }
}
