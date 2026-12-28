// PortBlindCrest.swift
//
// 真移植自 Blind Crest (MIT License, Copyright (c) 2026 zavrenn)
//   https://github.com/zavrenn/blind-crest
// 原作者合成算法逐行翻译为 Swift，公式、系数、参数原值均抄源码：
//   src/sound.js  engineNote（音高/泵气/怠速/电平/爆裂）
//                 engine() 四台摩托：点火顺序/种子/管路延迟/共振，
//                 三路脉冲波表生成（200 循环、rng、时序漂移、压力、
//                 脉宽、环振 487/1080Hz、噪声 hiss）、滤波链
//                 （exhaust LP / body HP+peaking / intake BP / box BP）、
//                 pipe 延迟回授 -0.24、chatter/induction/whine/dogs/lash、
//                 vary 的 setTargetAtTime 平滑、master/output 增益
//   src/math.js   clamp / smooth / rng（LCG 1664525）
//   src/race.js   怠速 1650rpm、红线 14000rpm
// 四台（sound.js init 原文）：
//   玩家 [0,270,450,540] seed881 delay.0034；27号直四 [0,180,360,540]
//   seed115 delay.0027；8号 V4 [0,90,290,380] seed373 delay.0022 共振1.21；
//   64号三缸 [0,240,480] seed642 delay.0041 共振0.82
// 没搬（明确）：intake.wav 进气采样层与 breath.wav 呼吸采样（仓库里的
//   录音素材，不是合成代码，未随包分发）；风噪/胎噪/对手车多普勒/墙面
//   回声/换挡 dogs-lash 触发（接口没有挡位与车速事件，dogs/lash 噪声
//   通道本身保留、增益为零）；DynamicsCompressor 限幅器（Web Audio
//   动态处理，最终由 App 统一钳幅代替，增益 .51×.78 照抄）。
// 适配说明：render(rpm:throttle:sampleRate:) 逐样本单声道；power=gas=
//   throttle，brake=0，volume=.806（玩家车原值）；whine 的 rearSpeed 按
//   转速比×72m/s 近似（原 rearSpeed 接口给不出）；波表 playbackRate
//   变速用线性插值重采样（Web Audio 内部插值方式未公开）。

import Foundation

private func bcClamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double {
    max(a, min(b, x))
}
private func bcSmooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = bcClamp((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}

/// math.js rng：LCG，返回 0..<1
private struct BCRng {
    var seed: UInt32
    init(_ s: UInt32) { seed = s }
    mutating func next() -> Double {
        seed = 1664525 &* seed &+ 1013904223
        return Double(seed) / 4294967296
    }
}

/// Web Audio BiquadFilterNode（RBJ 系数，Q 线性值；peaking gain 为 dB）
private struct BCBiquad {
    enum Kind { case lowpass, highpass, bandpass, peaking }
    let kind: Kind
    var frequency: Double
    var q: Double
    var gainDb: Double = 0
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    private let rate: Double
    init(_ kind: Kind, _ frequency: Double, _ q: Double = 0.71, rate: Double) {
        self.kind = kind; self.frequency = frequency; self.q = q; self.rate = rate
        updateCoefficients()
    }
    mutating func updateCoefficients() {
        let f = min(max(frequency, 10), rate * 0.49)
        let w = 2 * Double.pi * f / rate
        let alpha = sin(w) / (2 * q)
        let cw = cos(w)
        var nb0 = 0.0, nb1 = 0.0, nb2 = 0.0, na0 = 1.0, na1 = 0.0, na2 = 0.0
        switch kind {
        case .lowpass:
            nb0 = (1 - cw) / 2; nb1 = 1 - cw; nb2 = (1 - cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .highpass:
            nb0 = (1 + cw) / 2; nb1 = -(1 + cw); nb2 = (1 + cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .bandpass:   // Web Audio bandpass：峰值增益 = Q 的恒定 0dB 型
            nb0 = alpha; nb1 = 0; nb2 = -alpha
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .peaking:
            let amp = pow(10, gainDb / 40)
            nb0 = 1 + alpha * amp; nb1 = -2 * cw; nb2 = 1 - alpha * amp
            na0 = 1 + alpha / amp; na1 = -2 * cw; na2 = 1 - alpha / amp
        }
        b0 = nb0 / na0; b1 = nb1 / na0; b2 = nb2 / na0
        a1 = na1 / na0; a2 = na2 / na0
    }
    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

/// vary() 的 setTargetAtTime 一阶平滑（response 为时间常数）
private struct BCSmoothParam {
    var value: Double
    var target: Double
    init(_ v: Double) { value = v; target = v }
    mutating func step(dt: Double, response: Double) {
        if response > 0 {
            value += (target - value) * (1 - exp(-dt / response))
        } else {
            value = target
        }
    }
}

final class PortBlindCrestSynth {
    struct Preset {
        let name: String
        let cylinders: Int
        let idleRpm: Double
        let redlineRpm: Double
        let turbo: Bool
        let order: [Double]
        let seed: UInt32
        let delay: Double
        let resonance: Double
    }
    // sound.js init 原文四台；名字取原文注释（玩家车十字曲轴点火顺序）
    static let presets: [Preset] = [
        Preset(name: "Crossplane", cylinders: 4, idleRpm: 1650, redlineRpm: 14000,
               turbo: false, order: [0, 270, 450, 540], seed: 881, delay: 0.0034, resonance: 1),
        Preset(name: "Inline Four", cylinders: 4, idleRpm: 1650, redlineRpm: 14000,
               turbo: false, order: [0, 180, 360, 540], seed: 115, delay: 0.0027, resonance: 1),
        Preset(name: "V4", cylinders: 4, idleRpm: 1650, redlineRpm: 14000,
               turbo: false, order: [0, 90, 290, 380], seed: 373, delay: 0.0022, resonance: 1.21),
        Preset(name: "Triple", cylinders: 3, idleRpm: 1650, redlineRpm: 14000,
               turbo: false, order: [0, 240, 480], seed: 642, delay: 0.0041, resonance: 0.82),
    ]

    private let preset: Preset
    private let rate: Double
    private let dt: Double
    // 三路脉冲波表（combustion / intake / overrun），各 2 秒循环
    private var waves: [[Double]] = []
    private var voicePhase: [Double] = [0, 0, 0]
    private var playbackRate = BCSmoothParam(1650.0 / 120 / 100)
    // 滤波链
    private var exhaustLP: BCBiquad
    private var bodyHP: BCBiquad
    private var bodyPeak: BCBiquad
    private var intakeBP: BCBiquad
    private var boxBP: BCBiquad
    private var pipeLP: BCBiquad
    private var pipeDelay: [Double]
    private var pipeIndex = 0
    // 噪声通道（airflow：HP→LP 串联，9 秒白噪循环、偏移 2.618s 递增）
    private var noise: [Double]
    private var noisePos: [Double] = []
    private var chatterHP: BCBiquad, chatterLP: BCBiquad
    private var dogsHP: BCBiquad, dogsLP: BCBiquad
    private var lashHP: BCBiquad, lashLP: BCBiquad
    private var whinePhase = 0.0
    // vary 平滑参数
    private var masterGain = BCSmoothParam(0)
    private var overrunGain = BCSmoothParam(0)
    private var exhaustFreq = BCSmoothParam(2700)
    private var intakeFreq = BCSmoothParam(880)
    private var inductionGain = BCSmoothParam(0)
    private var bodyGainDb = BCSmoothParam(0)
    private var chatterGain = BCSmoothParam(0)
    private var whineFreq = BCSmoothParam(0)
    private var gearboxGain = BCSmoothParam(0)
    private var firstRender = true

    init(presetIndex: Int, sampleRate: Double = 44100) {
        preset = Self.presets[min(max(presetIndex, 0), Self.presets.count - 1)]
        rate = sampleRate
        dt = 1 / sampleRate
        let res = preset.resonance
        exhaustLP = BCBiquad(.lowpass, 2700, 0.61, rate: sampleRate)
        bodyHP = BCBiquad(.highpass, 112, rate: sampleRate)
        bodyPeak = BCBiquad(.peaking, 550 * res, 1.06, rate: sampleRate)
        intakeBP = BCBiquad(.bandpass, 880, 1.04, rate: sampleRate)
        boxBP = BCBiquad(.bandpass, 740 * res, 1.82, rate: sampleRate)
        pipeLP = BCBiquad(.lowpass, 1650, rate: sampleRate)
        pipeDelay = [Double](repeating: 0, count: max(1, Int(preset.delay * sampleRate)))
        chatterHP = BCBiquad(.highpass, 140, rate: sampleRate)
        chatterLP = BCBiquad(.lowpass, 2100, rate: sampleRate)
        dogsHP = BCBiquad(.highpass, 520, rate: sampleRate)
        dogsLP = BCBiquad(.lowpass, 2700 * res, rate: sampleRate)
        lashHP = BCBiquad(.highpass, 88, rate: sampleRate)
        lashLP = BCBiquad(.lowpass, 340 * res, rate: sampleRate)
        // 9 秒白噪（原 Math.random，这里用 rng 种子保证可复现，分布同为均匀）
        var noiseRng = BCRng(preset.seed &+ 777)
        noise = (0..<Int(9 * sampleRate)).map { _ in 2 * noiseRng.next() - 1 }
        // airflow 偏移：chatter/dogs/lash 依次 offset+=2.618（秒）
        noisePos = [0, 2.618 * sampleRate, 2 * 2.618 * sampleRate]
        buildWaves()
    }

    /// engine() 三路波表生成逐行（side 0=combustion 1=intake 2=overrun）
    private func buildWaves() {
        var rnd = BCRng(preset.seed)
        let order = preset.order
        let res = preset.resonance
        for side in 0..<3 {
            var wave = [Double](repeating: 0, count: Int(rate * 2))
            let period = rate / 100
            var timing = 0.0
            for i in 0..<200 {
                timing = 0.75 * timing + 0.009 * (rnd.next() - 0.5)
                for angle in order {
                    if side == 2 && rnd.next() < 0.8 { continue }
                    let start = Int((period * (Double(i) + angle / 720 + timing
                                                + 0.005 * (rnd.next() - 0.5))).rounded())
                    let pressure = side == 2 ? 0.35 + 0.9 * rnd.next()
                                             : 0.63 + 0.32 * rnd.next()
                    let hiss = side == 2 ? 0.84 : 0.3
                    let pulseWidth = (side == 2 ? 0.000052 : 0.00028) + 0.00009 * rnd.next()
                    var air = 0.0
                    let steps = Int(period * 0.81)
                    for j in 0..<steps {
                        let t = Double(j) / rate
                        let k = ((start + j) % wave.count + wave.count) % wave.count
                        let x = t / pulseWidth
                        air = 0.6 * air + 0.4 * (rnd.next() * 2 - 1)
                        let pulse = (1 - x) * exp(-x)
                        let ring = sin(2 * Double.pi * (side != 0 ? 1080 : 487) * res * t)
                            * exp(-t * 790)
                        let p = pressure * (pulse + ring * 0.15 + air * hiss * exp(-t * 760))
                        wave[k] += p
                    }
                }
            }
            waves.append(wave)
        }
    }

    private func noiseSample(_ channel: Int) -> Double {
        let pos = noisePos[channel]
        let idx = Int(pos) % noise.count
        noisePos[channel] = pos + 1
        if noisePos[channel] >= Double(noise.count) {
            noisePos[channel] -= Double(noise.count)
        }
        return noise[idx]
    }

    private func voiceSample(_ side: Int, rate playback: Double) -> Double {
        let wave = waves[side]
        let pos = voicePhase[side]
        let i0 = Int(pos) % wave.count
        let i1 = (i0 + 1) % wave.count
        let frac = pos - floor(pos)
        let v = wave[i0] * (1 - frac) + wave[i1] * frac
        voicePhase[side] = pos + playback
        if voicePhase[side] >= Double(wave.count) {
            voicePhase[side] -= Double(wave.count)
                * floor(voicePhase[side] / Double(wave.count))
        }
        return v
    }

    func render(rpm: Double, throttle: Double, sampleRate: Double) -> Double {
        let power = bcClamp(throttle)
        let gas = power
        let brake = 0.0
        let volume = 0.806   // 玩家车 motor(b,reset,{volume:.806})
        // engineNote 逐行
        let pitch = rpm / 120
        let revs = bcSmooth(2200, 8500, rpm)
        let pumping = revs * (1 - gas)
        let idle = (1 - revs) * (1 - gas)
        let level = 0.54 + 0.43 * power - 0.12 * idle
        let crackle = pumping * (0.56 + 0.69 * brake) + 1.36 * idle
        let cycles = pitch / 100

        // vary 目标（update 返回函数逐行，response 原值）
        let res = preset.resonance
        let fresh = firstRender
        firstRender = false
        playbackRate.target = cycles
        playbackRate.step(dt: dt, response: fresh ? 0 : 0.032)
        masterGain.target = volume * level
        masterGain.step(dt: dt, response: 0.026)
        overrunGain.target = crackle
        overrunGain.step(dt: dt, response: 0.038)
        exhaustFreq.target = 1480 + power * 1240 + pitch * 4 + 940 * idle  // clarity=1
        exhaustFreq.step(dt: dt, response: 0.023)
        intakeFreq.target = (770 + 280 * power + pitch * 2.2) * res
        intakeFreq.step(dt: dt, response: 0.032)
        inductionGain.target = 0.12 + 0.71 * power
        inductionGain.step(dt: dt, response: 0.044)
        bodyGainDb.target = 2.2 + 4.1 * power + 1.1 * pumping + 1.8 * idle
        bodyGainDb.step(dt: dt, response: 0.032)
        chatterGain.target = 0.08 + 0.1 * power + 0.085 * pumping + 0.105 * idle
        chatterGain.step(dt: dt, response: 0.032)
        let speed = rpm / 14000 * 72   // rearSpeed 近似，见文件头
        whineFreq.target = speed * 14.2
        whineFreq.step(dt: dt, response: fresh ? 0 : 0.032)
        gearboxGain.target = (0.005 + 0.01 * pumping) * bcSmooth(7, 27, speed)
        gearboxGain.step(dt: dt, response: 0.032)

        // 滤波器系数随频率/dB 更新（Web Audio 参数自动化等效）
        exhaustLP.frequency = exhaustFreq.value; exhaustLP.updateCoefficients()
        intakeBP.frequency = intakeFreq.value; intakeBP.updateCoefficients()
        bodyPeak.gainDb = bodyGainDb.value; bodyPeak.updateCoefficients()

        let pr = playbackRate.value
        let combustion = voiceSample(0, rate: pr)
        let intakeVoice = voiceSample(1, rate: pr)
        let overrun = voiceSample(2, rate: pr) * overrunGain.value

        // pipe 回授：combustion → delay → LP1650 → gain(-.24) → body
        let delayed = pipeDelay[pipeIndex]
        pipeDelay[pipeIndex] = combustion
        pipeIndex = (pipeIndex + 1) % pipeDelay.count
        let pipeReturn = pipeLP.process(delayed) * -0.24

        // body = peaking(HP(exhaust 输入))；combustion/overrun/pipeReturn 进 body，
        // body 输出进 exhaust。intake 路：gain(.4)→BP→exhaust；
        // induction 路：voices[1]→gain→box BP→master(airborne)。
        // chatter 噪声进 exhaust。exhaust 输出进 master。
        let bodyIn = combustion + overrun + pipeReturn
        let bodyOut = bodyPeak.process(bodyHP.process(bodyIn))
        let intakeOut = intakeBP.process(intakeVoice * 0.4)
        let chatter = chatterLP.process(chatterHP.process(noiseSample(0)))
            * chatterGain.value
        let exhaustOut = exhaustLP.process(bodyOut + intakeOut + chatter)
        let induction = boxBP.process(intakeVoice) * inductionGain.value
        // whine 振荡器 → gearbox gain → master
        whinePhase += 2 * Double.pi * whineFreq.value * dt
        if whinePhase > 2 * Double.pi * 1000 {
            whinePhase.formTruncatingRemainder(dividingBy: 2 * Double.pi)
        }
        let whine = sin(whinePhase) * gearboxGain.value
        // dogs/lash 噪声通道（换挡触发没搬，增益零，仅保持滤波状态推进）
        _ = dogsLP.process(dogsHP.process(noiseSample(1)))
        _ = lashLP.process(lashHP.process(noiseSample(2)))

        let master = (exhaustOut + induction + whine) * masterGain.value
        // output gain .51（start）× destination gain .78；限幅器没搬
        let out = master * 0.51 * 0.78
        return out.isFinite ? out : 0
    }
}
