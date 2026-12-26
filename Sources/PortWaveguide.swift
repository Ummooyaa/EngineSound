//
//  PortWaveguide.swift
//  EngineSound
//
//  真移植（逐行对应，非简化重写）自开源项目 engine-sound-generator：
//    https://github.com/antonio-r1/engine-sound-generator
//  Copyright (c) 2021-2022 Antonio-R1
//  License: MIT（https://github.com/Antonio-R1/engine-sound-generator/blob/main/LICENSE）
//
//  MIT License
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the "Software"), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//  The above copyright notice and this permission notice shall be included in all
//  copies or substantial portions of the Software.
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//  SOFTWARE.
//
//  移植来源文件与对应关系：
//    - src/engine_sound_generator/waveguide.js
//        DelayLine / Waveguide（双延迟线 upper/lower + 两端反射系数）
//    - src/engine_sound_generator/engine_sound_generator_worklet.js
//        LowpassFilter / Cylinder / Muffler / EngineSoundGenerator._updateSample
//        （这是 README 所述第二版 AudioWorklet 实现，为本移植的主干）
//    - src/engine_sound_generator/sound_generator_wasm/waveguide.cpp / waveguide.h
//    - src/engine_sound_generator/sound_generator_wasm/engine_sound_generator.cpp
//        C++ 版与 Worklet JS 版算法一致；本移植采用 C++ 版的两点：
//        内部全程 Float（JS 版 DelayLine 亦为 Float32Array），以及
//        缸数 > 4 时 cylindersFactor = 4.0 / cylinderCount 的幅度缩放
//        （JS Worklet 版没有这一缩放，C++ 版有）。
//    - src/engine_sound_generator/sound_generator_worklet.js
//        仅取三路增益 gainIntake / gainEngineBlockVibrations / gainOutlet 均为 1.0
//        这一事实，用于把三路输出合成单样本（见 render 末尾说明）。
//    - src/engine_sound_generator/engine_sound_generator.js
//        第一版（非 Worklet）Cylinder / Muffler 与 Worklet 版逐行相同，
//        仅 SoundEngine 的参数与混音取点不同（见下方“未移植”说明），未采用。
//
//  信号链（三路波导 + 缸体 + 直管/消声器/尾管）：
//    每缸四条波导：cylinderWaveguide（长 10，两端反射 0.75，源码写死）、
//    intakeWaveguide、exhaustWaveguide、extractorWaveguide（长度由预设给出）。
//    进气门/排气门开度随曲轴相位 x（0..<1 为一个四冲程循环）变化，
//    实时插值进/排气波导与缸体波导两端的反射系数（开 0.01 / 闭 0.95）；
//    缸体激励 = 活塞运动 cos(4πx)*1.5 + 点火脉冲 sin(2πx/t)*5.0（仅 x<0.5t）。
//    各缸 extractor 输出汇入 straightPipe → muffler（4 条并联波导）→ outlet。
//    三路输出：intake（进气波导左端）、engineBlockVibrations（缸体波导左端，
//    经 125Hz 低通）、outlet（尾管波导右端）。
//
//  与原版的必要适配（仅接口层，不改算法）：
//    - 原版 Worklet 输出 3 个独立声道；本接口逐样本返回一个 Double，
//      故按 sound_generator_worklet.js 三路增益均为 1.0、且第一版
//      engine_sound_generator.js 的混音式 sound = LPF125(缸体) + 进气 + 尾管
//      合成一路。125Hz 低通在原版是对整个 chunk 第二遍顺序处理，
//      逐样本处理顺序相同、滤波状态连续，结果一致。
//      三路原始值另存于 lastIntake / lastEngineBlockVibrations / lastOutlet。
//    - 原版 throttle 参数被声明并存入 this.throttle，但 _updateSample
//      从未读取它（JS 与 C++ 版皆然）；本移植保持原样：render 的 throttle
//      不参与计算。油门对转速的影响在原仓库 src/engine.js 的车辆模型里，
//      不属于声音合成核心，未移植。
//    - 波导长度在原版以“样本数”给出（44100Hz 下标定），本移植不按
//      sampleRate 缩放长度：换采样率时共振频率随之偏移，与原版行为一致。
//      低通 alpha 按 C++ 版 LowpassFilter(frequency, sampleRate) 以实际
//      sampleRate 计算（JS 版把 44100 写死在 alpha 里，C++ 版传参）。
//    - 随机数：原版 JS 用 Math.random()、C++ 用 rand()/RAND_MAX，
//      本移植用 Float.random(in: 0...1)，分布相同、序列不同。
//    - 输出不做限幅/归一化（原版亦无），幅度可超过 ±1，调用方自行增益。
//
//  未移植部分：
//    - Three.js PositionalAudio、AudioWorklet 注册与三声道节点连接
//      （sound_generator_worklet.js / sound_generator.js 的宿主层）。
//    - 多普勒效应：sound_generator_worklet.js 中以 DelayNode.delayTime =
//      距离 / 343（声速）实现的传播延迟，属空间音频宿主层，未移植。
//    - 第一版非 Worklet 的 SoundEngine 路由差异：其参数为开阀反射 0.25、
//      straightPipe 反射 0.1、muffler action 0.25，且缸体取 outputRight、
//      直管输入取缸体 outputRight（Worklet/C++ 版取 outputLeft 与
//      extractor outputRight）。本移植只保留 Worklet/C++ 版这一套路由。
//    - src/engine.js 车辆动力学（功率样条、转速积分）与 sine 测试音。
//

import Foundation

// MARK: - DelayLine
// 对应 waveguide.js / waveguide.cpp 的 DelayLine：环形缓冲，
// updateLeft 向右写、updateRight 向左写，getAtPosition 按相对偏移读。

private struct PortDelayLine {
    private var data: [Float]
    private var index: Int

    init(length: Int) {
        // 原版 length < 1 时抛错；预设长度均为正，此处钳制到至少 1。
        let clampedLength = max(1, length)
        data = [Float](repeating: 0, count: clampedLength)
        index = 0
    }

    // 对应 engine_sound_generator_worklet.js 中 DelayLine.setValues
    // （原版未被调用，保留以对应源码）。
    mutating func setValues(_ values: [Float], factor: Float) {
        precondition(data.count == values.count,
                     "The \"values\" array needs to have the same length as the delay line.")
        for i in 0..<values.count {
            data[i] = factor * values[i]
        }
    }

    mutating func updateLeft(_ value: Float) {
        data[index] = value
        index += 1
        if index >= data.count {
            index = 0
        }
    }

    mutating func updateRight(_ value: Float) {
        data[index] = value
        index -= 1
        if index < 0 {
            index = data.count - 1
        }
    }

    func getAtPosition(_ offset: Int) -> Float {
        var position = index + offset
        while position < 0 {
            position += data.count
        }
        while position >= data.count {
            position -= data.count
        }
        return data[position]
    }
}

// MARK: - Waveguide
// 对应 waveguide.js / waveguide.cpp 的 Waveguide：upper/lower 两条反向
// 延迟线构成一维波导，两端为散射结——到达端点的波按 reflectionFactor
// 反射回波导、按 (1 - reflectionFactor) 作为 output 输出到外部。

private struct PortWaveguide {
    private var upper: PortDelayLine
    private var lower: PortDelayLine
    var reflectionFactorLeft: Float
    var reflectionFactorRight: Float
    private let maxIndex: Int
    private(set) var outputLeft: Float = 0.0
    private(set) var outputRight: Float = 0.0

    init(length: Int, reflectionFactorLeft: Float, reflectionFactorRight: Float) {
        upper = PortDelayLine(length: length)
        lower = PortDelayLine(length: length)
        self.reflectionFactorLeft = reflectionFactorLeft
        self.reflectionFactorRight = reflectionFactorRight
        maxIndex = length - 1
    }

    // 逐行对应 Waveguide.add(valueLeft, valueRight)。
    // JS Worklet 版写作 getAtPosition(0*maxIndex)，与 waveguide.js 及
    // C++ 版的 getAtPosition(0) 等价，此处保留 0 * maxIndex 的写法。
    mutating func add(_ valueLeft: Float, _ valueRight: Float) {
        let reflectedValueLeft = lower.getAtPosition(0 * maxIndex) * reflectionFactorLeft
        outputLeft = lower.getAtPosition(0 * maxIndex) * (1.0 - reflectionFactorLeft)

        let reflectedValueRight = upper.getAtPosition(0 * maxIndex) * reflectionFactorRight
        outputRight = upper.getAtPosition(0 * maxIndex) * (1.0 - reflectionFactorRight)

        upper.updateRight(valueLeft + reflectedValueLeft)
        lower.updateLeft(valueRight + reflectedValueRight)
    }
}

// MARK: - LowpassFilter
// 对应 engine_sound_generator_worklet.js / engine_sound_generator.cpp 的
// LowpassFilter：一阶 IIR，alpha = 2πf/sr / (2πf/sr + 1)。

private struct PortLowpassFilter {
    private let frequency: Float
    private var alpha: Float
    private var lastValue: Float

    init(frequency: Float, sampleRate: Float = 44100.0, lastValue: Float = 0.0) {
        self.frequency = frequency
        let samplingRateInverse = 1.0 / sampleRate
        alpha = 2.0 * Float.pi * samplingRateInverse * frequency
            / (2.0 * Float.pi * samplingRateInverse * frequency + 1.0)
        self.lastValue = lastValue
    }

    // 采样率变化时按 C++ 版构造公式重算 alpha，保留滤波状态 lastValue。
    mutating func setSampleRate(_ sampleRate: Float) {
        let samplingRateInverse = 1.0 / sampleRate
        alpha = 2.0 * Float.pi * samplingRateInverse * frequency
            / (2.0 * Float.pi * samplingRateInverse * frequency + 1.0)
    }

    mutating func getFilteredValue(_ value: Float) -> Float {
        let filteredValue = lastValue + alpha * (value - lastValue)
        lastValue = filteredValue
        return filteredValue
    }
}

// MARK: - Cylinder
// 对应 engine_sound_generator_worklet.js / engine_sound_generator.cpp 的
// Cylinder：缸体 + 进气 + 排气 + 萃取（extractor）四条波导，
// 气门开度调制反射系数，活塞运动与点火脉冲作缸体激励。

private struct PortCylinder {
    let index: Int

    var cylinderWaveguide: PortWaveguide
    var intakeWaveguide: PortWaveguide
    var exhaustWaveguide: PortWaveguide
    var extractorWaveguide: PortWaveguide

    private let intakeOpenReflectionFactor: Float
    private let intakeClosedReflectionFactor: Float
    private let exhaustOpenReflectionFactor: Float
    private let exhaustClosedReflectionFactor: Float
    private let ignitionTime: Float

    private var intakeValve: Float = 0.0
    private var exhaustValve: Float = 0.0
    private var pistonMotion: Float = 0.0
    private var fuelIgnition: Float = 0.0

    init(index: Int,
         intakeWaveguideLength: Int,
         exhaustWaveguideLength: Int,
         extractorWaveguideLength: Int,
         intakeOpenReflectionFactor: Float,
         intakeClosedReflectionFactor: Float,
         exhaustOpenReflectionFactor: Float,
         exhaustClosedReflectionFactor: Float,
         ignitionTime: Float) {
        self.index = index

        // 原版注释：缸体波导延迟时间的变化暂未实现，长度 10、两端反射 0.75 写死。
        cylinderWaveguide = PortWaveguide(length: 10, reflectionFactorLeft: 0.75, reflectionFactorRight: 0.75)

        intakeWaveguide = PortWaveguide(length: intakeWaveguideLength,
                                        reflectionFactorLeft: 0.01,
                                        reflectionFactorRight: intakeOpenReflectionFactor)
        exhaustWaveguide = PortWaveguide(length: exhaustWaveguideLength,
                                         reflectionFactorLeft: exhaustClosedReflectionFactor,
                                         reflectionFactorRight: 0.01)
        extractorWaveguide = PortWaveguide(length: extractorWaveguideLength,
                                           reflectionFactorLeft: 0.01,
                                           reflectionFactorRight: 0.01)

        self.intakeOpenReflectionFactor = intakeOpenReflectionFactor
        self.intakeClosedReflectionFactor = intakeClosedReflectionFactor
        self.exhaustOpenReflectionFactor = exhaustOpenReflectionFactor
        self.exhaustClosedReflectionFactor = exhaustClosedReflectionFactor
        self.ignitionTime = ignitionTime
    }

    // 气门开度在开/闭反射系数之间线性插值，同步写入相邻波导的两端。
    private mutating func updateWaveguidesReflectionValues() {
        intakeWaveguide.reflectionFactorRight = intakeOpenReflectionFactor * intakeValve
            + intakeClosedReflectionFactor * (1.0 - intakeValve)
        cylinderWaveguide.reflectionFactorLeft = intakeOpenReflectionFactor * intakeValve
            + intakeClosedReflectionFactor * (1.0 - intakeValve)

        exhaustWaveguide.reflectionFactorLeft = exhaustOpenReflectionFactor * exhaustValve
            + exhaustClosedReflectionFactor * (1.0 - exhaustValve)
        cylinderWaveguide.reflectionFactorRight = exhaustOpenReflectionFactor * exhaustValve
            + exhaustClosedReflectionFactor * (1.0 - exhaustValve)
    }

    // 逐行对应 Cylinder.update(intakeNoise, straightPipeOutputLeft, x)，
    // x 为该缸在四冲程循环中的相位（0..<1）。
    // 注意各波导输出先快照、再依次 add，顺序与原版一致，不可交换：
    // 后 add 的波导读到的是上一采样时刻的邻居输出。
    mutating func update(intakeNoise: Float, straightPipeOutputLeft: Float, x: Float) {
        exhaustValve = Self._exhaustValve(x)
        intakeValve = Self._intakeValve(x)
        pistonMotion = Self._pistonMotion(x)
        fuelIgnition = Self._fuelIgnition(x, ignitionTime)

        updateWaveguidesReflectionValues()

        let gatedIntakeNoise = intakeNoise * intakeValve
        let currentCylinderAmplitude = pistonMotion * 1.5 + fuelIgnition * 5.0

        let extractorOutputLeft = extractorWaveguide.outputLeft
        let cylinderOutputLeft = cylinderWaveguide.outputLeft
        let cylinderOutputRight = cylinderWaveguide.outputRight
        let intakeOutputRight = intakeWaveguide.outputRight

        extractorWaveguide.add(exhaustWaveguide.outputRight, straightPipeOutputLeft)
        // 原版此处写作 (1.0 - 0*reflectionFactorLeft)，即恒为 1，保留原样。
        exhaustWaveguide.add(cylinderOutputRight * (1.0 - 0 * exhaustWaveguide.reflectionFactorLeft),
                             extractorOutputLeft)
        cylinderWaveguide.add(currentCylinderAmplitude
                                + intakeOutputRight * (1.0 - intakeWaveguide.reflectionFactorRight),
                              extractorOutputLeft * (1.0 - exhaustWaveguide.reflectionFactorLeft))
        intakeWaveguide.add(gatedIntakeNoise,
                            cylinderOutputLeft * (1.0 - intakeWaveguide.reflectionFactorRight))
    }

    // 排气门：相位 0.75..<1（排气冲程）内开度为 -sin(4πx)，其余为 0。
    private static func _exhaustValve(_ x: Float) -> Float {
        if 0.75 < x && x < 1.0 {
            return -sin(4.0 * Float.pi * x)
        }
        return 0
    }

    // 进气门：相位 0..<0.25（进气冲程）内开度为 sin(4πx)，其余为 0。
    private static func _intakeValve(_ x: Float) -> Float {
        if 0 < x && x < 0.25 {
            return sin(4.0 * Float.pi * x)
        }
        return 0
    }

    // 活塞运动：cos(4πx)，一个四冲程循环内两个往复。
    private static func _pistonMotion(_ x: Float) -> Float {
        return cos(4.0 * Float.pi * x)
    }

    // 点火脉冲：相位 0..<0.5t 内 sin(2πx/t) 的前半个正弦（原版注：
    // 与论文所用函数不同），t 为 ignitionTime（原版 0.016）。
    private static func _fuelIgnition(_ x: Float, _ t: Float) -> Float {
        if 0.0 < x && x < 0.5 * t {
            return sin(2.0 * Float.pi * (x / t))
        }
        return 0
    }
}

// MARK: - Muffler
// 对应 engine_sound_generator_worklet.js / engine_sound_generator.cpp 的
// Muffler：多条不同长度波导并联模拟消声器，输入/输出均按条数均分求和。

private struct PortMuffler {
    private var elements: [PortWaveguide]
    private let elementsCount: Int
    private let elementsCountInverse: Float
    private(set) var outputLeft: Float = 0.0
    private(set) var outputRight: Float = 0.0

    init(elementLengths: [Int], action: Float) {
        elementsCount = elementLengths.count
        elementsCountInverse = 1.0 / Float(elementsCount)
        elements = elementLengths.map {
            PortWaveguide(length: $0, reflectionFactorLeft: 0.0, reflectionFactorRight: action)
        }
    }

    // 逐行对应 Muffler.update(mufflerInput, outletValue)：
    // 先汇总各元件上一时刻的输出，再把均分后的输入写入各元件。
    mutating func update(mufflerInput: Float, outletValue: Float) {
        let scaledInput = elementsCountInverse * mufflerInput
        let scaledOutlet = elementsCountInverse * outletValue
        outputLeft = 0.0
        outputRight = 0.0
        for i in 0..<elementsCount {
            outputLeft += elements[i].outputLeft
            outputRight += elements[i].outputRight
            elements[i].add(scaledInput, scaledOutlet)
        }
    }
}

// MARK: - PortWaveguideSynth
// 对应 engine_sound_generator_worklet.js 的 EngineSoundGenerator
// （AudioWorkletProcessor）与 C++ 版 EngineSoundGenerator。

public struct PortWaveguideSynth {

    /// 一套发动机参数，字段与原版 processorOptions 一一对应。
    public struct Preset {
        public let name: String
        public let cylinderCount: Int
        public let intakeWaveguideLength: Int
        public let exhaustWaveguideLength: Int
        public let extractorWaveguideLength: Int
        public let intakeOpenReflectionFactor: Float
        public let intakeClosedReflectionFactor: Float
        public let exhaustOpenReflectionFactor: Float
        public let exhaustClosedReflectionFactor: Float
        public let ignitionTime: Float
        public let straightPipeWaveguideLength: Int
        public let straightPipeReflectionFactor: Float
        public let mufflerElementsLength: [Int]
        public let action: Float
        public let outletWaveguideLength: Int
        public let outletReflectionFactor: Float
    }

    // 预设参数全部抄自原仓库示例（README 及 sounds_worklet.htm 中
    // cylinders: 4 的那套 processorOptions）：进气/排气/萃取波导各长 100，
    // 开阀反射 0.01、闭阀反射 0.95、ignitionTime 0.016、直管长 128 反射
    // 0.01、消声器元件长 [10, 15, 20, 25] action 0.1、尾管长 5 反射 0.01。
    // 原仓库没有 V6/V8 等专属参数，下方各预设仅缸数不同、其余参数原值不变；
    // 本模型没有点火顺序与气缸夹角几何，各缸相位仅按 i*(1/缸数+曲轴噪声)
    // 均布，因此 V6 与直六在本模型中参数完全相同、声音相同，不作假区分。
    public static let presets: [Preset] = [
        Preset(name: "直四 I4（原版示例）", cylinderCount: 4,
               intakeWaveguideLength: 100, exhaustWaveguideLength: 100, extractorWaveguideLength: 100,
               intakeOpenReflectionFactor: 0.01, intakeClosedReflectionFactor: 0.95,
               exhaustOpenReflectionFactor: 0.01, exhaustClosedReflectionFactor: 0.95,
               ignitionTime: 0.016,
               straightPipeWaveguideLength: 128, straightPipeReflectionFactor: 0.01,
               mufflerElementsLength: [10, 15, 20, 25], action: 0.1,
               outletWaveguideLength: 5, outletReflectionFactor: 0.01),
        Preset(name: "V6", cylinderCount: 6,
               intakeWaveguideLength: 100, exhaustWaveguideLength: 100, extractorWaveguideLength: 100,
               intakeOpenReflectionFactor: 0.01, intakeClosedReflectionFactor: 0.95,
               exhaustOpenReflectionFactor: 0.01, exhaustClosedReflectionFactor: 0.95,
               ignitionTime: 0.016,
               straightPipeWaveguideLength: 128, straightPipeReflectionFactor: 0.01,
               mufflerElementsLength: [10, 15, 20, 25], action: 0.1,
               outletWaveguideLength: 5, outletReflectionFactor: 0.01),
        Preset(name: "直六 I6", cylinderCount: 6,
               intakeWaveguideLength: 100, exhaustWaveguideLength: 100, extractorWaveguideLength: 100,
               intakeOpenReflectionFactor: 0.01, intakeClosedReflectionFactor: 0.95,
               exhaustOpenReflectionFactor: 0.01, exhaustClosedReflectionFactor: 0.95,
               ignitionTime: 0.016,
               straightPipeWaveguideLength: 128, straightPipeReflectionFactor: 0.01,
               mufflerElementsLength: [10, 15, 20, 25], action: 0.1,
               outletWaveguideLength: 5, outletReflectionFactor: 0.01),
        Preset(name: "V8", cylinderCount: 8,
               intakeWaveguideLength: 100, exhaustWaveguideLength: 100, extractorWaveguideLength: 100,
               intakeOpenReflectionFactor: 0.01, intakeClosedReflectionFactor: 0.95,
               exhaustOpenReflectionFactor: 0.01, exhaustClosedReflectionFactor: 0.95,
               ignitionTime: 0.016,
               straightPipeWaveguideLength: 128, straightPipeReflectionFactor: 0.01,
               mufflerElementsLength: [10, 15, 20, 25], action: 0.1,
               outletWaveguideLength: 5, outletReflectionFactor: 0.01),
        Preset(name: "V12", cylinderCount: 12,
               intakeWaveguideLength: 100, exhaustWaveguideLength: 100, extractorWaveguideLength: 100,
               intakeOpenReflectionFactor: 0.01, intakeClosedReflectionFactor: 0.95,
               exhaustOpenReflectionFactor: 0.01, exhaustClosedReflectionFactor: 0.95,
               ignitionTime: 0.016,
               straightPipeWaveguideLength: 128, straightPipeReflectionFactor: 0.01,
               mufflerElementsLength: [10, 15, 20, 25], action: 0.1,
               outletWaveguideLength: 5, outletReflectionFactor: 0.01),
    ]

    public let preset: Preset

    /// 最近一个样本的进气路输出（原版 channelIntake，未滤波）。
    public private(set) var lastIntake: Double = 0.0
    /// 最近一个样本的缸体振动路输出（原版 channelEngineBlockVibrations，
    /// 已过 125Hz 低通）。
    public private(set) var lastEngineBlockVibrations: Double = 0.0
    /// 最近一个样本的尾管路输出（原版 channelOutlet，未滤波）。
    public private(set) var lastOutlet: Double = 0.0

    private var secondsPerSample: Float
    private var currentSampleRate: Float
    private var currentRevolution: Float = 0.0
    private var intakeNoiseLowPassFilter: PortLowpassFilter
    private var crankshaftLowPassFilter: PortLowpassFilter
    private var engineLowPassFilter: PortLowpassFilter
    private var cylinders: [PortCylinder]
    private let cylindersCountInverse: Float
    private let cylindersFactor: Float
    private var straightPipe: PortWaveguide
    private var muffler: PortMuffler
    private var outlet: PortWaveguide

    public init(presetIndex: Int) {
        let clampedIndex = min(max(0, presetIndex), Self.presets.count - 1)
        self.init(preset: Self.presets[clampedIndex])
    }

    public init(preset: Preset) {
        self.preset = preset
        // 原版构造时 sampleRate 为宿主采样率（JS 版全局 sampleRate、
        // C++ 版构造参数）；此处先按 44100 建滤波器，render 传入不同
        // sampleRate 时再按 C++ 公式重算 alpha。
        currentSampleRate = 44100.0
        secondsPerSample = 1.0 / currentSampleRate
        intakeNoiseLowPassFilter = PortLowpassFilter(frequency: 11000.0, sampleRate: currentSampleRate)
        crankshaftLowPassFilter = PortLowpassFilter(frequency: 75.0, sampleRate: currentSampleRate)
        engineLowPassFilter = PortLowpassFilter(frequency: 125.0, sampleRate: currentSampleRate)

        // 对应 updateParameters：按参数重建全部气缸、直管、消声器与尾管。
        cylindersCountInverse = 1.0 / Float(preset.cylinderCount)
        // C++ 版独有：cylindersFactor = 4.0 * cylindersCountInverse，
        // 缸数 > 4 时三路求和各乘此因子（JS Worklet 版无此缩放）。
        cylindersFactor = 4.0 * cylindersCountInverse
        cylinders = (0..<preset.cylinderCount).map { i in
            PortCylinder(index: i,
                         intakeWaveguideLength: preset.intakeWaveguideLength,
                         exhaustWaveguideLength: preset.exhaustWaveguideLength,
                         extractorWaveguideLength: preset.extractorWaveguideLength,
                         intakeOpenReflectionFactor: preset.intakeOpenReflectionFactor,
                         intakeClosedReflectionFactor: preset.intakeClosedReflectionFactor,
                         exhaustOpenReflectionFactor: preset.exhaustOpenReflectionFactor,
                         exhaustClosedReflectionFactor: preset.exhaustClosedReflectionFactor,
                         ignitionTime: preset.ignitionTime)
        }
        straightPipe = PortWaveguide(length: preset.straightPipeWaveguideLength,
                                     reflectionFactorLeft: preset.straightPipeReflectionFactor,
                                     reflectionFactorRight: preset.straightPipeReflectionFactor)
        muffler = PortMuffler(elementLengths: preset.mufflerElementsLength, action: preset.action)
        outlet = PortWaveguide(length: preset.outletWaveguideLength,
                               reflectionFactorLeft: preset.outletReflectionFactor,
                               reflectionFactorRight: preset.outletReflectionFactor)
    }

    /// 逐样本渲染，对应 EngineSoundGenerator._updateSample + process 中
    /// 对缸体路的 125Hz 低通第二遍处理。
    ///
    /// - Parameters:
    ///   - rpm: 发动机转速（转/分钟）。相位推进为
    ///     secondsPerSample * rpm / 120（四冲程：两转一个循环）。
    ///   - throttle: 原版声明并存储但从未参与合成（见文件头说明），
    ///     此处同样不参与计算，仅保留接口对应原版参数表。
    ///   - sampleRate: 当前采样率；与上一样本不同时重算三路低通 alpha
    ///     并更新 secondsPerSample，波导长度（样本数）不缩放。
    /// - Returns: 三路以增益 1.0 合成的单样本，未限幅，可超过 ±1。
    public mutating func render(rpm: Double, throttle: Double, sampleRate: Double) -> Double {
        _ = throttle // 原版 this.throttle 仅被赋值、从未被读取，保持原样。

        let sampleRateFloat = Float(sampleRate)
        if sampleRateFloat != currentSampleRate && sampleRateFloat > 0 {
            currentSampleRate = sampleRateFloat
            secondsPerSample = 1.0 / currentSampleRate
            intakeNoiseLowPassFilter.setSampleRate(currentSampleRate)
            crankshaftLowPassFilter.setSampleRate(currentSampleRate)
            engineLowPassFilter.setSampleRate(currentSampleRate)
        }

        let rpmFloat = Float(rpm)
        let cylinderCount = cylinders.count

        var sound: Float = 0.0

        // 进气噪声：白噪声过 11000Hz 低通；rpm < 25 时置零
        // （滤波器照常更新，与原版一致）。
        var intakeNoise = intakeNoiseLowPassFilter.getFilteredValue(2.0 * Float.random(in: 0...1) - 1.0)
        if rpmFloat < 25.0 {
            intakeNoise = 0
        }

        // 曲轴相位抖动：0.25*随机数过 75Hz 低通，叠加到各缸相位间隔上。
        let crankshaftValue = crankshaftLowPassFilter.getFilteredValue(0.25 * Float.random(in: 0...1))
        for i in 0..<cylinderCount {
            let x = currentRevolution + Float(i) * (cylindersCountInverse + crankshaftValue)
            // JS 版 x % 1 与 C++ 版 x - (long long)x 在 x >= 0 时等价；
            // 此处用 truncatingRemainder 对应 JS 版写法。
            cylinders[i].update(intakeNoise: intakeNoise,
                                straightPipeOutputLeft: straightPipe.outputLeft,
                                x: x.truncatingRemainder(dividingBy: 1.0))
            if cylinderCount <= 4 {
                sound += cylinders[i].cylinderWaveguide.outputLeft
            } else {
                sound += cylindersFactor * cylinders[i].cylinderWaveguide.outputLeft
            }
        }
        currentRevolution += secondsPerSample * rpmFloat / 120.0
        if currentRevolution > 1.0 {
            currentRevolution -= 1.0
        }

        var intakeSound: Float = 0.0
        for i in 0..<cylinderCount {
            if cylinderCount <= 4 {
                intakeSound += cylinders[i].intakeWaveguide.outputLeft
            } else {
                intakeSound += cylindersFactor * cylinders[i].intakeWaveguide.outputLeft
            }
        }

        var straightPipeInput: Float = 0.0
        for i in 0..<cylinderCount {
            if cylinderCount <= 4 {
                straightPipeInput += cylinders[i].extractorWaveguide.outputRight
            } else {
                straightPipeInput += cylindersFactor * cylinders[i].extractorWaveguide.outputRight
            }
        }

        // 直管 → 尾管 → 消声器的更新顺序与原版一致：
        // straightPipe 与 outlet 读的是 muffler 上一样本的输出，
        // muffler 读的是本样本刚更新的 straightPipe.outputRight 与
        // outlet.outputLeft。
        straightPipe.add(straightPipeInput, muffler.outputLeft)
        outlet.add(muffler.outputRight, 0.0)
        let outletSound = outlet.outputRight

        muffler.update(mufflerInput: straightPipe.outputRight, outletValue: outlet.outputLeft)

        // 原版 process 第二遍：仅缸体路过 125Hz 低通，进气/尾管路原样输出。
        let engineBlockVibrations = engineLowPassFilter.getFilteredValue(sound)

        lastIntake = Double(intakeSound)
        lastEngineBlockVibrations = Double(engineBlockVibrations)
        lastOutlet = Double(outletSound)

        // 三路增益均为 1.0（sound_generator_worklet.js），合成单样本；
        // 与第一版 engine_sound_generator.js 的混音式一致。
        return Double(engineBlockVibrations + intakeSound + outletSound)
    }
}
