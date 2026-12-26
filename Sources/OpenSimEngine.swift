// OpenSimEngine.swift — 开源仿真专区独立合成引擎（与原 EngineManager 互不干扰）
//
// 参数与方法来源（均为 MIT 许可，保留出处）：
//  - Engine_Sim  https://github.com/yigitsalihemecen/engine_sim
//    profiles.js 的 16 台发动机物理参数（缸数/点火顺序/怠速/红线/
//    排气波导管长/反射/阻尼/进气亥姆霍兹频率）逐项抄入；
//    每缸按曲轴角度点火、每循环随机变化、偶尔缺火、排气波导延迟线。
//  - firing-order https://github.com/Meenic/firing-order
//    代表车型名与不等长歧管节奏思路（左右排气管长差拉大）。
//  - EngineLab https://github.com/zolaski333/EngineLab
//    代表车型（K20A/2JZ/LS3/EJ25/Merlin）与气门压力脉冲思路（脉冲更陡）。
//  - engine-sound-generator https://github.com/antonio-r1/engine-sound-generator
//    波导法进气/缸体/排气分开合成（进气共振增益单独拉高）。

import AVFoundation
import Combine
import Foundation

/// 一台开源仿真发动机的参数（字段对应 Engine_Sim profiles.js）。
struct OpenSimSpec: Identifiable, Hashable {
    let id: String
    let name: String          // 显示名
    let cylinders: Int
    let firingOrder: [Int]
    let idleRpm: Double
    let redlineRpm: Double
    let bankLen: Double       // 排气歧管长（米）
    let bankBLen: Double      // 另一侧歧管长（不等长节奏来源），0 = 与 bankLen 相同
    let collectorLen: Double  // 汇合后总管长（米）
    let reflection: Double    // 波导反射系数
    let damping: Double       // 消音器阻尼 0~1，越大越闷
    let intakeHz: Double      // 进气亥姆霍兹共振频率
    let pinOffsetDeg: Double  // 点火角度偏移（V-twin 270/450 间隔等）
    let pulseHardness: Double // 脉冲陡度 0~1
    let intakeGain: Double    // 进气层增益（波导家拉高）
    let turbo: Bool
}

enum OpenSimGroup: String, CaseIterable, Identifiable {
    case engineSim = "Engine_Sim · 物理波导"
    case firingOrder = "firing-order · 气体模拟"
    case engineLab = "EngineLab · 气门压力"
    case waveguide = "engine-sound-generator · 进气/排气波导"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .engineSim: return "16 台全搬：每缸曲轴角度点火 + 排气波导管"
        case .firingOrder: return "不等长歧管节奏，V8 burble / 水平对置咕噜"
        case .engineLab: return "气门压力脉冲，脉冲更陡更冲"
        case .waveguide: return "进气和排气分开合成，进气声更明显"
        }
    }
}

enum OpenSimCatalog {
    static func specs(for group: OpenSimGroup) -> [OpenSimSpec] {
        switch group {
        case .engineSim: return engineSimSpecs
        case .firingOrder: return firingOrderSpecs
        case .engineLab: return engineLabSpecs
        case .waveguide: return waveguideSpecs
        }
    }

    // Engine_Sim profiles.js 16 台，参数逐项抄入
    private static let engineSimSpecs: [OpenSimSpec] = [
        .init(id: "es-vtwin", name: "V-twin 90° 1.2", cylinders: 2, firingOrder: [1, 2], idleRpm: 1150, redlineRpm: 9500, bankLen: 0.95, bankBLen: 1.10, collectorLen: 0.55, reflection: 0.50, damping: 0.34, intakeHz: 165, pinOffsetDeg: -90, pulseHardness: 0.72, intakeGain: 0.40, turbo: false),
        .init(id: "es-i3", name: "直列三缸 1.0", cylinders: 3, firingOrder: [1, 2, 3], idleRpm: 850, redlineRpm: 6500, bankLen: 1.45, bankBLen: 0, collectorLen: 1.10, reflection: 0.55, damping: 0.42, intakeHz: 105, pinOffsetDeg: 0, pulseHardness: 0.62, intakeGain: 0.35, turbo: false),
        .init(id: "es-rotary", name: "转子 1.3 双转子", cylinders: 4, firingOrder: [1, 2, 3, 4], idleRpm: 900, redlineRpm: 9000, bankLen: 1.05, bankBLen: 0, collectorLen: 0.80, reflection: 0.52, damping: 0.30, intakeHz: 145, pinOffsetDeg: 0, pulseHardness: 0.66, intakeGain: 0.42, turbo: false),
        .init(id: "es-i4", name: "直列四缸 2.0", cylinders: 4, firingOrder: [1, 3, 4, 2], idleRpm: 800, redlineRpm: 7200, bankLen: 1.30, bankBLen: 0, collectorLen: 1.05, reflection: 0.52, damping: 0.44, intakeHz: 118, pinOffsetDeg: 0, pulseHardness: 0.60, intakeGain: 0.36, turbo: false),
        .init(id: "es-boxer4", name: "水平对置四缸（不等长歧管）", cylinders: 4, firingOrder: [1, 3, 2, 4], idleRpm: 800, redlineRpm: 6800, bankLen: 1.62, bankBLen: 0.98, collectorLen: 1.15, reflection: 0.58, damping: 0.40, intakeHz: 100, pinOffsetDeg: 0, pulseHardness: 0.64, intakeGain: 0.38, turbo: false),
        .init(id: "es-i5", name: "直列五缸 2.5", cylinders: 5, firingOrder: [1, 2, 4, 5, 3], idleRpm: 820, redlineRpm: 7000, bankLen: 1.38, bankBLen: 0, collectorLen: 1.08, reflection: 0.56, damping: 0.41, intakeHz: 108, pinOffsetDeg: 0, pulseHardness: 0.63, intakeGain: 0.37, turbo: false),
        .init(id: "es-i6", name: "直列六缸 3.0", cylinders: 6, firingOrder: [1, 5, 3, 6, 2, 4], idleRpm: 750, redlineRpm: 7000, bankLen: 1.55, bankBLen: 0, collectorLen: 1.20, reflection: 0.54, damping: 0.38, intakeHz: 95, pinOffsetDeg: 0, pulseHardness: 0.61, intakeGain: 0.36, turbo: false),
        .init(id: "es-i6d", name: "直列六缸柴油 6.7", cylinders: 6, firingOrder: [1, 5, 3, 6, 2, 4], idleRpm: 640, redlineRpm: 4600, bankLen: 1.35, bankBLen: 0, collectorLen: 1.65, reflection: 0.52, damping: 0.60, intakeHz: 88, pinOffsetDeg: 0, pulseHardness: 0.70, intakeGain: 0.30, turbo: true),
        .init(id: "es-v6", name: "V6 60°", cylinders: 6, firingOrder: [1, 4, 2, 5, 3, 6], idleRpm: 780, redlineRpm: 6800, bankLen: 1.20, bankBLen: 0, collectorLen: 1.05, reflection: 0.56, damping: 0.40, intakeHz: 102, pinOffsetDeg: 0, pulseHardness: 0.62, intakeGain: 0.37, turbo: false),
        .init(id: "es-v6tt", name: "V6 3.8 双涡轮", cylinders: 6, firingOrder: [1, 4, 2, 5, 3, 6], idleRpm: 750, redlineRpm: 7100, bankLen: 0.95, bankBLen: 0, collectorLen: 1.30, reflection: 0.50, damping: 0.52, intakeHz: 112, pinOffsetDeg: 0, pulseHardness: 0.64, intakeGain: 0.40, turbo: true),
        .init(id: "es-flat6", name: "水平对置六缸 3.8", cylinders: 6, firingOrder: [1, 6, 2, 4, 3, 5], idleRpm: 800, redlineRpm: 8500, bankLen: 0.85, bankBLen: 0, collectorLen: 0.72, reflection: 0.48, damping: 0.30, intakeHz: 138, pinOffsetDeg: 0, pulseHardness: 0.68, intakeGain: 0.44, turbo: false),
        .init(id: "es-v8cross", name: "V8 十字曲轴 5.0", cylinders: 8, firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], idleRpm: 700, redlineRpm: 7000, bankLen: 1.75, bankBLen: 0, collectorLen: 1.35, reflection: 0.63, damping: 0.34, intakeHz: 78, pinOffsetDeg: 0, pulseHardness: 0.66, intakeGain: 0.34, turbo: false),
        .init(id: "es-v8tt", name: "V8 4.0 双涡轮", cylinders: 8, firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], idleRpm: 660, redlineRpm: 6800, bankLen: 1.10, bankBLen: 0, collectorLen: 1.55, reflection: 0.58, damping: 0.55, intakeHz: 74, pinOffsetDeg: 0, pulseHardness: 0.64, intakeGain: 0.36, turbo: true),
        .init(id: "es-v8flat", name: "V8 平面曲轴 4.5", cylinders: 8, firingOrder: [1, 5, 3, 7, 4, 8, 2, 6], idleRpm: 900, redlineRpm: 9000, bankLen: 0.78, bankBLen: 0, collectorLen: 0.62, reflection: 0.44, damping: 0.26, intakeHz: 155, pinOffsetDeg: 0, pulseHardness: 0.74, intakeGain: 0.46, turbo: false),
        .init(id: "es-v10", name: "V10 5.2", cylinders: 10, firingOrder: [1, 6, 5, 10, 2, 7, 3, 8, 4, 9], idleRpm: 900, redlineRpm: 8700, bankLen: 0.82, bankBLen: 0, collectorLen: 0.66, reflection: 0.46, damping: 0.27, intakeHz: 148, pinOffsetDeg: 0, pulseHardness: 0.72, intakeGain: 0.45, turbo: false),
        .init(id: "es-v12", name: "V12 6.5", cylinders: 12, firingOrder: [1, 7, 5, 11, 3, 9, 6, 12, 2, 8, 4, 10], idleRpm: 850, redlineRpm: 8500, bankLen: 0.90, bankBLen: 0, collectorLen: 0.70, reflection: 0.47, damping: 0.28, intakeHz: 142, pinOffsetDeg: 0, pulseHardness: 0.70, intakeGain: 0.44, turbo: false),
    ]

    // firing-order 代表作：不等长歧管拉大（bankB 与 bank 差得多）
    private static let firingOrderSpecs: [OpenSimSpec] = [
        .init(id: "fo-muscle", name: "Muscle V8", cylinders: 8, firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], idleRpm: 680, redlineRpm: 6500, bankLen: 1.90, bankBLen: 1.15, collectorLen: 1.40, reflection: 0.66, damping: 0.32, intakeHz: 72, pinOffsetDeg: 0, pulseHardness: 0.68, intakeGain: 0.32, turbo: false),
        .init(id: "fo-boxer", name: "Boxer Four Turbo", cylinders: 4, firingOrder: [1, 3, 2, 4], idleRpm: 780, redlineRpm: 7000, bankLen: 1.85, bankBLen: 0.85, collectorLen: 1.10, reflection: 0.60, damping: 0.42, intakeHz: 98, pinOffsetDeg: 0, pulseHardness: 0.66, intakeGain: 0.40, turbo: true),
        .init(id: "fo-gpv10", name: "Grand Prix V10", cylinders: 10, firingOrder: [1, 6, 5, 10, 2, 7, 3, 8, 4, 9], idleRpm: 1100, redlineRpm: 12000, bankLen: 0.65, bankBLen: 0.55, collectorLen: 0.50, reflection: 0.42, damping: 0.20, intakeHz: 175, pinOffsetDeg: 0, pulseHardness: 0.80, intakeGain: 0.50, turbo: false),
        .init(id: "fo-rotary", name: "Twin-rotor Rotary", cylinders: 4, firingOrder: [1, 2, 3, 4], idleRpm: 950, redlineRpm: 9500, bankLen: 0.95, bankBLen: 0.80, collectorLen: 0.75, reflection: 0.50, damping: 0.28, intakeHz: 152, pinOffsetDeg: 0, pulseHardness: 0.70, intakeGain: 0.44, turbo: false),
        .init(id: "fo-vtwin", name: "Cruiser V-twin", cylinders: 2, firingOrder: [1, 2], idleRpm: 1050, redlineRpm: 6500, bankLen: 1.15, bankBLen: 1.35, collectorLen: 0.70, reflection: 0.55, damping: 0.36, intakeHz: 150, pinOffsetDeg: -90, pulseHardness: 0.74, intakeGain: 0.36, turbo: false),
    ]

    // EngineLab 代表作：气门压力脉冲更陡（hardness 拉高）
    private static let engineLabSpecs: [OpenSimSpec] = [
        .init(id: "el-k20", name: "本田 K20A 直四", cylinders: 4, firingOrder: [1, 3, 4, 2], idleRpm: 850, redlineRpm: 8600, bankLen: 1.05, bankBLen: 0, collectorLen: 0.90, reflection: 0.50, damping: 0.34, intakeHz: 132, pinOffsetDeg: 0, pulseHardness: 0.82, intakeGain: 0.42, turbo: false),
        .init(id: "el-2jz", name: "丰田 2JZ 直六涡轮", cylinders: 6, firingOrder: [1, 5, 3, 6, 2, 4], idleRpm: 720, redlineRpm: 7200, bankLen: 1.25, bankBLen: 0, collectorLen: 1.35, reflection: 0.55, damping: 0.48, intakeHz: 92, pinOffsetDeg: 0, pulseHardness: 0.80, intakeGain: 0.38, turbo: true),
        .init(id: "el-ls3", name: "GM LS3 V8", cylinders: 8, firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], idleRpm: 650, redlineRpm: 6600, bankLen: 1.65, bankBLen: 0, collectorLen: 1.30, reflection: 0.62, damping: 0.36, intakeHz: 76, pinOffsetDeg: 0, pulseHardness: 0.82, intakeGain: 0.34, turbo: false),
        .init(id: "el-ej25", name: "斯巴鲁 EJ25 水平对置", cylinders: 4, firingOrder: [1, 3, 2, 4], idleRpm: 760, redlineRpm: 6700, bankLen: 1.70, bankBLen: 0.95, collectorLen: 1.12, reflection: 0.59, damping: 0.42, intakeHz: 99, pinOffsetDeg: 0, pulseHardness: 0.80, intakeGain: 0.38, turbo: true),
        .init(id: "el-merlin", name: "梅林 V12（战机）", cylinders: 12, firingOrder: [1, 7, 5, 11, 3, 9, 6, 12, 2, 8, 4, 10], idleRpm: 900, redlineRpm: 3200, bankLen: 0.70, bankBLen: 0, collectorLen: 0.45, reflection: 0.45, damping: 0.24, intakeHz: 120, pinOffsetDeg: 0, pulseHardness: 0.84, intakeGain: 0.40, turbo: false),
    ]

    // engine-sound-generator 代表作：进气层单独拉高
    private static let waveguideSpecs: [OpenSimSpec] = [
        .init(id: "wg-i4", name: "波导直列四缸", cylinders: 4, firingOrder: [1, 3, 4, 2], idleRpm: 800, redlineRpm: 7000, bankLen: 1.20, bankBLen: 0, collectorLen: 1.00, reflection: 0.54, damping: 0.40, intakeHz: 125, pinOffsetDeg: 0, pulseHardness: 0.60, intakeGain: 0.85, turbo: false),
        .init(id: "wg-v6", name: "波导 V6", cylinders: 6, firingOrder: [1, 4, 2, 5, 3, 6], idleRpm: 780, redlineRpm: 6800, bankLen: 1.10, bankBLen: 0, collectorLen: 0.95, reflection: 0.55, damping: 0.38, intakeHz: 110, pinOffsetDeg: 0, pulseHardness: 0.62, intakeGain: 0.85, turbo: false),
        .init(id: "wg-v8", name: "波导 V8", cylinders: 8, firingOrder: [1, 8, 7, 3, 6, 5, 4, 2], idleRpm: 700, redlineRpm: 6800, bankLen: 1.60, bankBLen: 0, collectorLen: 1.25, reflection: 0.60, damping: 0.36, intakeHz: 82, pinOffsetDeg: 0, pulseHardness: 0.64, intakeGain: 0.80, turbo: false),
        .init(id: "wg-i6", name: "波导直列六缸", cylinders: 6, firingOrder: [1, 5, 3, 6, 2, 4], idleRpm: 750, redlineRpm: 7000, bankLen: 1.45, bankBLen: 0, collectorLen: 1.15, reflection: 0.53, damping: 0.36, intakeHz: 100, pinOffsetDeg: 0, pulseHardness: 0.61, intakeGain: 0.85, turbo: false),
    ]
}

/// 独立物理风格合成：曲轴角度点火事件 → 脉冲激励 → 排气波导延迟线
/// （管长决定共振）+ 消音器低通 + 进气亥姆霍兹共振 + 涡轮啸叫。
final class OpenSimEngine: ObservableObject {
    @Published var playingId: String?
    @Published var throttle: Double = 0.25   // 0~1 手动油门
    @Published var followGPS = false

    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var spec: OpenSimSpec?
    private var gpsSpeedKmh: Double = 0

    // 渲染状态（只在音频线程读写，参数经下面几个变量传递）
    private var crankDeg: Double = 0
    private var rpmSmooth: Double = 800
    private var delayBuf = [Float](repeating: 0, count: 8192)
    private var delayWrite = 0
    private var lpState: Double = 0
    private var intakePhase: Double = 0
    private var turboPhase: Double = 0
    private var pulseEnv: Double = 0
    private var noiseSeed: UInt64 = 0x9E3779B97F4A7C15
    private var nextFireIdx = 0

    func setGPSSpeed(_ kmh: Double) { gpsSpeedKmh = kmh }

    func play(_ spec: OpenSimSpec) {
        stop()
        self.spec = spec
        crankDeg = 0; nextFireIdx = 0; pulseEnv = 0; lpState = 0
        rpmSmooth = spec.idleRpm
        delayBuf = [Float](repeating: 0, count: 8192); delayWrite = 0

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self, let spec = self.spec else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let buf = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.render(spec: spec, into: buf, frames: Int(frameCount), sampleRate: 44100)
            return noErr
        }
        sourceNode = node
        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
        try? audioEngine.start()
        playingId = spec.id
    }

    func stop() {
        if audioEngine.isRunning { audioEngine.stop() }
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
            sourceNode = nil
        }
        playingId = nil
        spec = nil
    }

    private func rand() -> Double {
        noiseSeed ^= noiseSeed << 13; noiseSeed ^= noiseSeed >> 7; noiseSeed ^= noiseSeed << 17
        return Double(noiseSeed % 100000) / 100000.0
    }

    private func render(spec: OpenSimSpec, into buf: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double) {
        // 目标转速：手动油门或跟随 GPS（35 码拉到红线 55%）
        let target: Double
        if followGPS {
            let t = min(max(gpsSpeedKmh / 35.0, 0), 1)
            target = spec.idleRpm + t * (spec.redlineRpm * 0.55 - spec.idleRpm)
        } else {
            target = spec.idleRpm + throttle * (spec.redlineRpm - spec.idleRpm)
        }
        let load = min(max((target - spec.idleRpm) / max(spec.redlineRpm - spec.idleRpm, 1), 0), 1)

        // 点火角度表：720° 循环内按点火顺序均布，pinOffset 制造不等间隔
        let cyl = max(spec.cylinders, 1)
        var fireAngles: [Double] = []
        for i in 0..<cyl {
            var a = Double(i) * 720.0 / Double(cyl)
            if i == cyl - 1 { a += spec.pinOffsetDeg }
            fireAngles.append(a)
        }
        fireAngles.sort()

        // 波导延迟：管长 / 声速（热废气 ×1.3）
        let totalLen = spec.bankLen + spec.collectorLen
        let delaySamples = max(16, min(8000, Int(totalLen / (343.0 * 1.3) * sampleRate)))
        let delaySamplesB = spec.bankBLen > 0
            ? max(16, min(8000, Int((spec.bankBLen + spec.collectorLen) / (343.0 * 1.3) * sampleRate)))
            : delaySamples
        let lpCoeff = 0.55 - spec.damping * 0.38   // 阻尼越大低通越闷

        for f in 0..<frames {
            rpmSmooth += (target - rpmSmooth) * 0.0006
            let degPerSample = rpmSmooth / 60.0 * 360.0 / sampleRate
            crankDeg += degPerSample
            if crankDeg >= 720 { crankDeg -= 720; nextFireIdx = 0 }

            // 点火事件：随机幅值 + 偶尔缺火
            while nextFireIdx < fireAngles.count && crankDeg >= fireAngles[nextFireIdx] {
                nextFireIdx += 1
                if rand() > 0.004 {  // 缺火率约 0.4%
                    pulseEnv = 0.75 + rand() * 0.45
                }
            }

            // 脉冲激励：噪声 × 指数衰减包络，hardness 决定陡度
            let decay = 0.90 + spec.pulseHardness * 0.075
            pulseEnv *= decay
            let noise = rand() * 2 - 1
            let excitation = noise * pulseEnv * (0.35 + load * 0.85)

            // 排气波导：两条延迟线（左右歧管）+ 反射反馈
            let readA = (delayWrite - delaySamples + delayBuf.count * 2) % delayBuf.count
            let readB = (delayWrite - delaySamplesB + delayBuf.count * 2) % delayBuf.count
            let pipeOut = (Double(delayBuf[readA]) + Double(delayBuf[readB])) * 0.5
            let intoPipe = excitation + pipeOut * spec.reflection * 0.72
            delayBuf[delayWrite] = Float(intoPipe)
            delayWrite = (delayWrite + 1) % delayBuf.count

            // 消音器低通
            lpState += (pipeOut - lpState) * lpCoeff
            var out = lpState * 1.15 + excitation * 0.12

            // 进气亥姆霍兹共振（随负荷增强）
            intakePhase += 2 * Double.pi * spec.intakeHz * (0.7 + load * 0.9) / sampleRate
            if intakePhase > 2 * Double.pi { intakePhase -= 2 * Double.pi }
            out += sin(intakePhase) * spec.intakeGain * (0.04 + load * 0.16) * (0.4 + pulseEnv)

            // 涡轮啸叫
            if spec.turbo && load > 0.25 {
                turboPhase += 2 * Double.pi * (900 + load * 4200) / sampleRate
                if turboPhase > 2 * Double.pi { turboPhase -= 2 * Double.pi }
                out += sin(turboPhase) * (load - 0.25) * 0.05
            }

            buf[f] = Float(max(-0.92, min(0.92, out)))
        }
    }
}
