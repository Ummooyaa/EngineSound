// OpenSimEngine.swift — 开源仿真专区（真移植版）
// 四家核心算法逐行移植，见各 Port*.swift 文件头出处（均为 MIT）：
//  Engine_Sim → PortEngineSim.swift（16台）
//  firing-order → PortFiringOrder.swift（27台）
//  EngineLab → PortEngineLab.swift（5台，核心气体动力学）
//  engine-sound-generator → PortWaveguide.swift（5个缸数预设）
import AVFoundation
import Combine
import Foundation

struct OpenSimSpec: Identifiable, Hashable {
    let id: String
    let group: OpenSimGroup
    let presetIndex: Int
    let name: String
    let cylinders: Int
    let idleRpm: Double
    let redlineRpm: Double
    let turbo: Bool
}

enum OpenSimGroup: String, CaseIterable, Identifiable {
    case engineSim = "Engine_Sim · 物理波导（真移植）"
    case firingOrder = "firing-order · 气体模拟（真移植）"
    case engineLab = "EngineLab · 气体动力学（真移植核心）"
    case waveguide = "engine-sound-generator · 波导（真移植）"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .engineSim: return "原代码逐行翻：点火事件+排气波导+消音器+涡轮，16台"
        case .firingOrder: return "原C++逐行翻：气缸气体模拟+管路压力波，27台"
        case .engineLab: return "原C++核心翻：0D气缸+一维有限体积排气，5台"
        case .waveguide: return "原波导代码逐行翻：进气/缸体/排气三路（原版只有一套参数，缸数不同）"
        }
    }
}

enum OpenSimCatalog {
    static func specs(for group: OpenSimGroup) -> [OpenSimSpec] {
        switch group {
        case .engineSim:
            return PortEngineSimSynth.presets.enumerated().map { i, p in
                // rotary2 的 cylinders=4 是每 720° 的脉冲数，显示按双转子。
                OpenSimSpec(id: "es-\(p.id)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.id == "rotary2" ? 2 : p.cylinders,
                            idleRpm: p.idleRpm, redlineRpm: p.redlineRpm,
                            turbo: p.hasTurbo)
            }
        case .firingOrder:
            return PortFiringOrderSynth.presets.enumerated().map { i, p in
                OpenSimSpec(id: "fo-\(i)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.cylinders, idleRpm: p.idleRpm, redlineRpm: p.redlineRpm,
                            turbo: p.turbo)
            }
        case .engineLab:
            return PortEngineLabSynth.presets.enumerated().map { i, p in
                OpenSimSpec(id: "el-\(i)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.cylinderCount, idleRpm: p.idleRpm, redlineRpm: p.redlineRpm,
                            turbo: p.boostPressureRatio > 1.01)
            }
        case .waveguide:
            return PortWaveguideSynth.presets.enumerated().map { i, p in
                OpenSimSpec(id: "wg-\(i)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.cylinderCount, idleRpm: 800, redlineRpm: 7000,
                            turbo: false)
            }
        }
    }
}

@MainActor
final class OpenSimEngine: ObservableObject {
    @Published var playingId: String?
    @Published var throttle: Double = 0
    @Published var followGPS = false

    private var audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var currentSpec: OpenSimSpec?
    private var gpsKmh: Double = 0

    private var simES: PortEngineSimSynth?
    private var simFO: PortFiringOrderSynth?
    private var simEL: PortEngineLabSynth?
    private var simWG: PortWaveguideSynth?
    private var rpmSmooth: Double = 0
    /// 递增令牌：异步构造（firing-order 首次校准）回来时若已被 stop/换台则丢弃。
    private var playToken = 0
    /// firing-order 构造串行队列：首次校准要跑 0.85s×96kHz=81600 步仿真，
    /// 同步在主线程会冻结 UI；串行也保护其静态增益缓存不被并发写。
    private static let foBuildQueue = DispatchQueue(label: "opensim.firing-order.build",
                                                    qos: .userInitiated)

    func setGPSSpeed(_ kmh: Double) { gpsKmh = kmh }

    func play(_ spec: OpenSimSpec) {
        stop()
        playToken += 1
        let token = playToken
        currentSpec = spec
        rpmSmooth = spec.idleRpm
        if spec.group == .firingOrder {
            // 先亮「播放中」，校准完再出声；期间 stop/换台靠 token 作废。
            playingId = spec.id
            Self.foBuildQueue.async { [weak self] in
                let synth = PortFiringOrderSynth(presetIndex: spec.presetIndex)
                DispatchQueue.main.async {
                    guard let self, self.playToken == token,
                          self.currentSpec?.id == spec.id else { return }
                    self.simFO = synth
                    self.startAudio(spec)
                }
            }
            return
        }
        switch spec.group {
        case .engineSim: simES = PortEngineSimSynth(presetIndex: spec.presetIndex)
        case .firingOrder: break   // 上面已异步处理
        case .engineLab: simEL = PortEngineLabSynth(presetIndex: spec.presetIndex)
        case .waveguide: simWG = PortWaveguideSynth(presetIndex: spec.presetIndex)
        }
        startAudio(spec)
    }

    private func startAudio(_ spec: OpenSimSpec) {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            let sr = 44100.0
            let rawThr = self.followGPS ? min(1, self.gpsKmh / 35.0) : self.throttle
            let thr = rawThr.isFinite ? min(1, max(0, rawThr)) : 0
            let idle = self.currentSpec?.idleRpm ?? 800
            let red = self.currentSpec?.redlineRpm ?? 7000
            let t = thr
            // 35 码 / 手动油门拉满只到红线 80%（全部统一封顶）。
            let target = idle + (red - idle) * 0.8 * t
            for frame in 0..<frames {
                self.rpmSmooth += (target - self.rpmSmooth) * (1.0 / (sr * 0.25))
                var s: Double = 0
                if self.simES != nil { s = self.simES!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simFO != nil { s = self.simFO!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simEL != nil { s = self.simEL!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simWG != nil { s = self.simWG!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) * 0.25 }
                // NaN 守卫：min/max 遇 NaN 会吐出 0.95 直流，不能直接钳。
                let v = Float(s.isFinite ? max(-0.95, min(0.95, s)) : 0)
                for buffer in abl {
                    if let data = buffer.mData {
                        data.assumingMemoryBound(to: Float.self)[frame] = v
                    }
                }
            }
            return noErr
        }
        sourceNode = node
        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            try audioEngine.start()
            playingId = spec.id
        } catch {
            playingId = nil
        }
    }

    func stop() {
        playToken += 1   // 作废未回来的异步构造
        if audioEngine.isRunning { audioEngine.stop() }
        if let node = sourceNode { audioEngine.detach(node); sourceNode = nil }
        simES = nil; simFO = nil; simEL = nil; simWG = nil
        currentSpec = nil
        playingId = nil
    }
}
