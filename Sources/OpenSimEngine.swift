// OpenSimEngine.swift — 开源仿真专区（真移植版）
// 四家核心算法逐行移植，见各 Port*.swift 文件头出处（均为 MIT）：
//  Engine_Sim → PortEngineSim.swift（16台）
//  firing-order → PortFiringOrder.swift（27台）
//  EngineLab → PortEngineLab.swift（5台，核心气体动力学）
//  2.3.0：波导（engine-sound-generator）模拟不像，已移除入口；
//  PortWaveguide.swift 文件保留但不再引用。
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
    case engineSim = "Engine_Sim · 物理波导"
    case firingOrder = "firing-order · 气体模拟"
    case engineLab = "EngineLab · 气体动力学"
    case strada = "STRADA"
    case blindCrest = "Blind Crest"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .engineSim: return "原代码逐行翻：点火事件+排气波导+消音器+涡轮，16台"
        case .firingOrder: return "原C++逐行翻：气缸气体模拟+管路压力波，27台"
        case .engineLab: return "原C++核心翻：0D气缸+一维有限体积排气，5台"
        case .strada: return "原JS逐行翻：脉冲响应+点火事件+涡轮，3台"
        case .blindCrest: return "原JS逐行翻：摩托脉冲波表+滤波链，4台"
        }
    }
}

enum OpenSimCatalog {
    static func spec(id: String) -> OpenSimSpec? {
        for group in OpenSimGroup.allCases {
            if let hit = specs(for: group).first(where: { $0.id == id }) {
                return hit
            }
        }
        return nil
    }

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
        case .strada:
            return PortStradaSynth.presets.enumerated().map { i, p in
                OpenSimSpec(id: "st-\(i)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.cylinders, idleRpm: p.idleRpm, redlineRpm: p.redlineRpm,
                            turbo: p.turbo)
            }
        case .blindCrest:
            return PortBlindCrestSynth.presets.enumerated().map { i, p in
                OpenSimSpec(id: "bc-\(i)", group: group, presetIndex: i, name: p.name,
                            cylinders: p.cylinders, idleRpm: p.idleRpm, redlineRpm: p.redlineRpm,
                            turbo: p.turbo)
            }
        }
    }
}

@MainActor
final class OpenSimEngine: ObservableObject {
    @Published var playingId: String?
    @Published var throttle: Double = 0
    @Published var followGPS = false
    /// 2.4.4 当前选中的仿真（nil = 选中原车型）。选择与播放分开：
    /// 熄火/停止只停声不改选择，再点火恢复选中的那个；
    /// 持久化到 UserDefaults，杀 App 重开也记住。
    @Published private(set) var selectedId: String?

    var selectedSpec: OpenSimSpec? {
        selectedId.flatMap { OpenSimCatalog.spec(id: $0) }
    }

    init() {
        if let saved = UserDefaults.standard.string(forKey: "selectedSimId"),
           OpenSimCatalog.spec(id: saved) != nil {
            selectedId = saved
        } else {
            selectedId = nil
            UserDefaults.standard.removeObject(forKey: "selectedSimId")
            // Claude修：没有存过有效的警笛选择时，默认选第一台仿真，避免一点火就是警笛
            let siren = UserDefaults.standard.string(forKey: "vehicle").flatMap { VehicleType(rawValue: $0) }
            if siren == nil { selectedId = OpenSimCatalog.specs(for: .engineSim).first?.id }
        }
    }

    /// 选中一台仿真并持久化（播放由调用方决定）。
    func select(_ spec: OpenSimSpec) {
        selectedId = spec.id
        UserDefaults.standard.set(spec.id, forKey: "selectedSimId")
    }

    /// 改选原车型：停仿真、清选择与存档。
    func clearSelection() {
        stop()
        selectedId = nil
        UserDefaults.standard.removeObject(forKey: "selectedSimId")
    }

    private var audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var currentSpec: OpenSimSpec?
    private var gpsKmh: Double = 0

    private var simES: PortEngineSimSynth?
    private var simFO: PortFiringOrderSynth?
    private var simEL: PortEngineLabSynth?
    private var simST: PortStradaSynth?
    private var simBC: PortBlindCrestSynth?
    // 2.3.1 调音版的额外低音层状态（次谐波振荡器 + 增益平滑防咔哒）
    private var bassPhase: Double = 0
    private var bassGainSmooth: Double = 0
    private var boostSmooth: Double = 1.0
    // LS3 物理半速率状态（见 render 处注释）
    private var elTick = 0
    private var elPrev: Double = 0
    private var elCurr: Double = 0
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
        elTick = 0; elPrev = 0; elCurr = 0
        // 平滑状态对齐当前模式，避免停播期间切模式后新播头几十毫秒增益串台。
        bassGainSmooth = 0
        boostSmooth = SoundSettings.shared.effectiveBoost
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
        case .strada: simST = PortStradaSynth(presetIndex: spec.presetIndex)
        case .blindCrest: simBC = PortBlindCrestSynth(presetIndex: spec.presetIndex)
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
            // 2.4.4 双滑块映射 + GPS 死区：10 码以内油门 0%（怠速），
            // (速度-10)/(上限-10) 拉满到转速上限；手动滑杆本身就是比例。
            // 与原车型共用 SoundSettings.gpsThrottleFraction 同一份映射。
            let settings = SoundSettings.shared
            let rawThr = self.followGPS
                ? settings.gpsThrottleFraction(speedKmh: self.gpsKmh)
                : self.throttle
            let thr = rawThr.isFinite ? min(1, max(0, rawThr)) : 0
            let idle = self.currentSpec?.idleRpm ?? 800
            let red = self.currentSpec?.redlineRpm ?? 7000
            let target = idle + (red - idle) * settings.redlineFraction * thr
            let bassTarget = settings.portBassLevel
            let boost = settings.effectiveBoost
            let cylinders = Double(self.currentSpec?.cylinders ?? 4)
            for frame in 0..<frames {
                self.rpmSmooth += (target - self.rpmSmooth) * (1.0 / (sr * 0.25))
                var s: Double = 0
                if self.simES != nil { s = self.simES!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simFO != nil { s = self.simFO!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simST != nil { s = self.simST!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simBC != nil { s = self.simBC!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr) }
                else if self.simEL != nil {
                    if self.currentSpec?.presetIndex == 2 {
                        // LS3 没声音根因：58 格管路（他台 22~32 格）逐采样算
                        // 超过音频回调预算，系统丢整块缓冲。数值验算 LS3 输出
                        // 本是 5 台最响（RMS 0.42@3000转），不是参数问题。
                        // 物理改半速率（每 2 采样算 1 步 dt 加倍，CFL~0.4 仍稳）
                        // + 线性插值，算力减半；配合 PortEngineLab 零分配改造。
                        if self.elTick % 2 == 0 {
                            self.elPrev = self.elCurr
                            self.elCurr = self.simEL!.render(rpm: self.rpmSmooth,
                                                             throttle: thr,
                                                             sampleRate: sr / 2)
                            // 线性插值：偶采样出中点，奇采样出端点。
                            s = (self.elPrev + self.elCurr) / 2
                        } else {
                            s = self.elCurr
                        }
                        self.elTick += 1
                    } else {
                        s = self.simEL!.render(rpm: self.rpmSmooth, throttle: thr, sampleRate: sr)
                    }
                }
                // 2.3.1 调音版：额外次谐波低音层（标准版 bassTarget=0，原声不动）。
                // 旧版没感觉：增益仅 0.30、基频压 25~90Hz 手机喇叭放不出、谐波弱。
                // 只加大叠层：增益 0.55、基频 30~90Hz、二/三次谐波加重到
                // 0.8/0.5（落在 60~270Hz 喇叭放得出的轮廓区），怠速系数 0.7。
                // 原音源参数一根毛不改，关掉低音即回原声。
                self.bassGainSmooth += (bassTarget - self.bassGainSmooth) * 0.001
                if self.bassGainSmooth > 0.001 {
                    let firingHz = self.rpmSmooth / 60.0 * cylinders / 2.0
                    let subHz = min(90.0, max(30.0, firingHz * 0.5))
                    self.bassPhase += 2 * Double.pi * subHz / sr
                    if self.bassPhase > 2 * Double.pi * 1000 {
                        self.bassPhase.formTruncatingRemainder(dividingBy: 2 * Double.pi)
                    }
                    let sub = sin(self.bassPhase) + 0.8 * sin(self.bassPhase * 2)
                        + 0.5 * sin(self.bassPhase * 3)
                    s += sub / 1.6 * 0.55 * self.bassGainSmooth * (0.7 + 0.3 * thr)
                }
                // 2.4.0 响度加强（0~+30dB）：总增益 + tanh 软限幅防削波；boost=1 时与旧版一致。
                // NaN 守卫：min/max 遇 NaN 会吐出 0.95 直流，不能直接钳。
                self.boostSmooth += (boost - self.boostSmooth) * 0.001
                let boosted = self.boostSmooth > 1.001
                    ? 0.95 * tanh(s * self.boostSmooth / 0.95) : s
                let v = Float(boosted.isFinite ? max(-0.95, min(0.95, boosted)) : 0)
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

    /// 只停声，不改选择（2.4.4）：熄火/停止后再点火恢复选中的仿真。
    func stop() {
        playToken += 1   // 作废未回来的异步构造
        if audioEngine.isRunning { audioEngine.stop() }
        if let node = sourceNode { audioEngine.detach(node); sourceNode = nil }
        simES = nil; simFO = nil; simEL = nil; simST = nil; simBC = nil
        currentSpec = nil
        playingId = nil
    }
}
