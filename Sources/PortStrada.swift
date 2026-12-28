// PortStrada.swift
//
// 真移植自 STRADA · Passo Sera (MIT License, Copyright (c) 2026 Leonxlnx)
//   https://github.com/Leonxlnx/Strada
// 原作者合成算法逐行翻译为 Swift，公式、系数、参数原值均抄源码：
//   src/sonic-power.js  powerBank（三台车参数+脉冲响应生成）/ PowerUnit
//                       （fire 点火事件 / process 逐样本渲染）
//   src/engine.js       MotorSynth 的车厢后级（玻璃低通/早期反射/DC阻断/
//                       7810Hz 低通/软膝限幅），sine 波表 4096
//   src/sonic-state.js  参数包槽位含义（0转速 1油门 2负荷 3车速 9断油
//                       10存活 13倒挡 14车厢 19听者增益 33牵引力 34车头
//                       82挡位 83换挡进度 84降挡 85刹车 102磨损）
//   src/chassis.js      怠速约 917rpm（917+sin 摆动，取中值）、红线同 models
// 省略（与发动机声核心无关）：sonic-road 路噪、sonic-traffic 对手车、
//   sonic-weather 雨声、sonic-ambience 环境、sonic-cues/foley 拟音。
// 适配说明（非简化算法，仅接口/平台差异）：
//   - render(rpm:throttle:sampleRate:) 逐样本单声道，输出原立体声 (L+R)/2。
//   - 参数包由 rpm/throttle 填充：gas=torque=throttle（原 driveLoad 接口
//     给不出，用油门代替），speed 按转速比近似（原 vel/65），其余槽位取
//     正常行驶值（live=hear=1，cab=front=cut=wear=0，gear=3）。
//   - 原版参数在 128 样本 quantum 内插值（dx）；这里逐样本直给，dx=0。

import Foundation

// MARK: - powerBank（sonic-power.js 逐行）

private struct StradaPort {
    var pipe: [Double]
    var edge: [Double]
    var intake: [Double]
}

private struct StradaModel {
    var name: String
    var rpm: Double
    var scale: Double
    var lag: Double
    var turbo: Double
    var spacing: [Double]
    var gain: [Double]
    var mountArm: [Double]
    var height: Double
    var mix: Double
    var rock: Double
    var torque: Double
    var teeth: [Double]
    var outlet: Double
    var mount: Double
    var runner: [Double]
    var ducts: [Double]
    var modes: [Double]
    var chamber: Double
    var throat: Double
    var flap: Double
    var port: [StradaPort] = []
    var near: Int = 0
    var id: Int = 0
}

private func stradaModels() -> [StradaModel] {
    [
        StradaModel(name: "6S", rpm: 7850, scale: 1.042, lag: 10.4, turbo: 0.78,
                    spacing: [1, 1, 1, 1, 1, 1],
                    gain: [1.085, 0.925, 0.996, 1.076, 1.074, 0.943],
                    mountArm: [0.825, 0.294, -0.944, 0.916, 0.279, -1.094],
                    height: 0.348, mix: 0.899, rock: 0.086, torque: 0.998,
                    teeth: [13, 17, 21, 24, 27, 30, 33], outlet: 316, mount: 121,
                    runner: [0.098, -0.127, 0.022, 0.118, -0.094, -0.057],
                    ducts: [1.773, 3.319, 5.288],
                    modes: [115, 192, 307, 512, 758, 1316, 2350],
                    chamber: 186, throat: 712, flap: 3380),
        StradaModel(name: "R", rpm: 8850, scale: 0.707, lag: 16.5, turbo: 0,
                    spacing: [0.75, 1.25, 0.75, 1.25, 0.75, 1.25, 0.75, 1.25, 0.75, 1.25],
                    gain: [1.108, 0.887, 1.092, 0.968, 1.087, 0.854, 1.036, 1.131, 0.912, 0.925],
                    mountArm: [0.874, 0.562, -0.637, -0.961, 0.186, 0.918, 0.371, -0.527, -0.876, 0.098],
                    height: 0.427, mix: 0.667, rock: 0.678, torque: 1.79,
                    teeth: [12, 16, 19, 23, 26, 29, 31], outlet: 493, mount: 159,
                    runner: [-0.056, 0.032, 0.069, -0.041, -0.015, 0.057, -0.083, 0.028, 0.017, -0.022],
                    ducts: [1.458, 2.347, 4.608],
                    modes: [143, 244, 385, 586, 841, 1620, 2740],
                    chamber: 217, throat: 1058, flap: 4860),
        StradaModel(name: "82", rpm: 7440, scale: 0.967, lag: 4.71, turbo: 1.17,
                    spacing: [0.75, 1.25, 0.75, 1.25, 0.75, 1.25],
                    gain: [1.177, 0.884, 0.953, 1.054, 1.039, 0.783],
                    mountArm: [1.102, 0.362, -0.973, 0.943, -0.416, -1.191],
                    height: 0.391, mix: 0.49, rock: 1.04, torque: 1.322,
                    teeth: [13, 18, 23, 28, 32], outlet: 251, mount: 106,
                    runner: [-0.193, 0.294, 0.166, -0.235, 0.065, 0.247],
                    ducts: [2.207, 3.785, 6.472],
                    modes: [92, 156, 262, 407, 637, 997, 1880],
                    chamber: 142, throat: 557, flap: 2810),
    ]
}

private func stradaTune(_ yIn: [Double], _ energy: Double, _ rate: Double) -> [Double] {
    var y = yIn
    var dc = 0.0
    let n = y.count
    for i in 0..<n {
        y[i] *= min(1, Double(n - i - 1) * 8 / Double(n))
        dc += y[i]
    }
    var power = 0.0
    for i in 0..<n {
        y[i] -= dc * (1 - cos(2 * Double.pi * Double(i) / Double(n - 1))) / Double(n - 1)
        power += y[i] * y[i]
    }
    let gain = sqrt(energy * rate / power)
    for i in 0..<n { y[i] *= gain }
    return y
}

private func stradaResponse(_ model: StradaModel, _ side: Double, _ id: Int,
                            _ rate: Double) -> StradaPort {
    let skew = 1 + side * (id == 2 ? 0.045 : id == 0 ? 0.016 : 0.024)
    let length = Int(ceil(0.027 * rate))
    let mouth = Int(ceil(0.0154 * rate))
    var pipe = [Double](repeating: 0, count: length)
    var edge = [Double](repeating: 0, count: length)
    var intake = [Double](repeating: 0, count: mouth)
    let modes = model.modes
    func mode(_ y: inout [Double], _ freq: Double, _ loss: Double, _ amp: Double,
              _ delay: Int = 0) {
        let theta = 2 * Double.pi * freq / rate
        let decay = exp(-loss / rate)
        let g = 2 * decay * cos(theta), h = -decay * decay
        var a = 0.0, b = amp * sin(theta)
        if y.count > 1 + delay {
            for j in (1 + delay)..<y.count {
                y[j] += b
                let c = g * b + h * a
                a = b; b = c
            }
        }
    }
    let soft: [Double] = id == 0 ? [0.844, -0.716, 0.253, 0.251, -0.158, 0.12, 0.066]
                                 : [0.68, -0.586, 0.414, 0.243, -0.137, 0.083, 0.045]
    let open: [Double] = id == 2 ? [0.239, 0.338, -0.367, 0.33, 0.173, -0.237, 0.139]
                                 : [0.121, 0.236, -0.314, 0.352, 0.317, -0.411, 0.226]
    let plenum: [Double] = id == 1 ? [0.183, 0.561, -0.471, 0.383, -0.39, 0.433, -0.178]
                                   : [0.122, 0.41, -0.534, 0.606, -0.29, 0.373, -0.157]
    for k in 0..<modes.count {
        let f = modes[k] / skew
        mode(&pipe, f, 128 + f * (id == 0 ? 0.572 : 0.43), soft[k])
        mode(&edge, f * (0.989 + 0.006 * Double(k)), 171 + f * 0.37, open[k])
        mode(&intake, f * (id == 1 ? 1.34 : 1.21), 255 + f * 0.56, plenum[k])
    }
    let abc = model.ducts.map { Int(($0 * 0.001 * rate * skew).rounded()) }
    let (a, b, c) = (abc[0], abc[1], abc[2])
    let z = Int((0.00079 * rate * skew).rounded())
    let fast = exp(-17422 / rate), flow = exp(-1471 / rate), slow = exp(-429 / rate)
    var high = 1.0, mid = 1.0, bottom = 1.0
    let damp = 1 - exp(-2 * Double.pi * (id == 2 ? 2461 : id == 0 ? 3182 : 4513) / rate)
    var echo = 0.0, cone = 0.0, returning = 0.0
    for i in 0..<length {
        let jet = (mid - high) - 0.273 * (bottom - mid)
        high *= fast; mid *= flow; bottom *= slow
        pipe[i] += 0.262 * jet
        edge[i] += 1.371 * jet
        let carry = i >= a ? pipe[i - a] : 0
        echo += damp * (carry - echo)
        pipe[i] -= (id == 0 ? 0.201 : 0.286) * echo
        if i >= b { pipe[i] += (id == 0 ? 0.204 : 0.293) * pipe[i - b] }
        if i >= c { pipe[i] -= 0.152 * pipe[i - c] }
        let reflection = i >= a ? edge[i - a] : 0
        cone += damp * (reflection - cone)
        edge[i] -= 0.387 * cone
        if i >= b { edge[i] += 0.254 * edge[i - b] }
        if i >= c { edge[i] -= 0.159 * edge[i - c] }
        if i < mouth {
            intake[i] -= 0.733 * jet
            if i >= z { intake[i] += 0.217 * intake[i - z] }
            if i >= b { intake[i] -= 0.207 * intake[i - b] }
        }
        returning += damp * (edge[i] - returning)
        edge[i] = returning
    }
    return StradaPort(pipe: stradaTune(pipe, 0.00101, rate),
                      edge: stradaTune(edge, 0.000811, rate),
                      intake: stradaTune(intake, 0.000638, rate))
}

private func stradaPowerBank(_ rate: Double) -> [StradaModel] {
    var models = stradaModels()
    for id in models.indices {
        models[id].port = [stradaResponse(models[id], -1, id, rate),
                           stradaResponse(models[id], 1, id, rate)]
        models[id].near = Int((rate * (id == 1 ? 0.000093 : 0.000136)).rounded())
        models[id].id = id
    }
    return models
}

// MARK: - PowerUnit + MotorSynth 后级

final class PortStradaSynth {
    struct Preset {
        let name: String
        let cylinders: Int
        let idleRpm: Double
        let redlineRpm: Double
        let turbo: Bool
    }
    // 名字/红线/缸数抄 models 与 spacing 长度；怠速 chassis.js 约 917。
    static let presets: [Preset] = [
        Preset(name: "6S", cylinders: 6, idleRpm: 917, redlineRpm: 7850, turbo: true),
        Preset(name: "R", cylinders: 10, idleRpm: 917, redlineRpm: 8850, turbo: false),
        Preset(name: "82", cylinders: 6, idleRpm: 917, redlineRpm: 7440, turbo: true),
    ]

    private let rate: Double
    private let dt: Double
    private let sine: [Double]
    private let cars: [StradaModel]
    private var car: StradaModel
    private var carId: Int
    private var seed: Int32 = 19873157
    private var left: [Double], right: [Double], inlet: [Double]
    private var returnL: [Double], returnR: [Double]
    private let inside: Int, pane: Int, rear: Int, fender: Int
    private let mask: Int
    private var cursor = 0
    private var low = 0.0, rough = 0.0, mechanical = 0.0
    private var manifold = 0.0, airbox = 0.0, jet = 0.0
    private var chamber = 0.0, caseRing = 0.0, exhaustL = 0.0, exhaustR = 0.0
    private var charge = 0.0, gate = 0.0, turboState = 0.0, turbineState = 0.0
    private var flutter = 0.0, flap = 0.0, cycle = 0.0, cyl = 0, next = 0.0
    private var mesh = 0.0, valve = 0.0, crank = 0.0
    private var gearHz = 0.0, gearBody = 0.0, gearBand = 0.0
    private var blow = 0.0, drive = 0.0, flex = 0.0, mass = 0.0
    private var cloud = 0.0, gust = 0.0, core = 0.0, plume = 0.0, mixState = 0.0
    private var surge = 0.0, column = 0.0
    private var crankcase = 0.0, wallL = 0.0, wallR = 0.0
    private var heat = 0.0, releaseLoad = 0.0
    private var variation = 0.0, limiter = 0.0
    private var load = 0.0, force = 0.0, rise = 0.0
    private var idleState = 0.0, knock = 0.0
    private let level: Double
    private let pAir: Double, pEdge: Double, pFlutter: Double, pBody: Double
    private let pCase: Double, pServo: Double, pSpit: Double, pRumble: Double
    private let pChop: Double, pPipe: Double, pCrank: Double, pIn: Double, pOut: Double
    private let release: Double, blade: Double, knockLoss: Double, gasLoss: Double
    private var caseHz = 0.0, mountHz = 0.0, paving = 0
    // engine.js MotorSynth 后级状态
    private var earL: [Double], earR: [Double]
    private let earMask: Int
    private let shortTap: Int, longTap: Int, nearR: Int, farR: Int
    private var tap = 0
    private var glassL = 0.0, glassR = 0.0, lowL = 0.0, lowR = 0.0
    private var aL = 0.0, bL = 0.0, aR = 0.0, bR = 0.0
    private let pDC: Double, pGlass: [Double]
    private let lp0: Double, lp1: Double, lp2: Double

    init(presetIndex: Int, sampleRate: Double = 44100) {
        rate = sampleRate
        dt = 1 / sampleRate
        var s = [Double](repeating: 0, count: 4096)
        for i in 0..<4096 { s[i] = sin(Double(i) * Double.pi / 2048) }
        sine = s
        cars = stradaPowerBank(sampleRate)
        car = cars[min(max(presetIndex, 0), cars.count - 1)]
        carId = car.id
        let n = 1 << Int(ceil(log2(sampleRate * 0.054)))
        left = [Double](repeating: 0, count: n)
        right = [Double](repeating: 0, count: n)
        inlet = [Double](repeating: 0, count: n)
        returnL = [Double](repeating: 0, count: n)
        returnR = [Double](repeating: 0, count: n)
        inside = Int((sampleRate * 0.00211).rounded())
        pane = Int((sampleRate * 0.00347).rounded())
        rear = Int((sampleRate * 0.00617).rounded())
        fender = Int((sampleRate * 0.00719).rounded())
        mask = n - 1
        level = sqrt(sampleRate / 48000)
        func pole(_ hz: Double) -> Double { 1 - exp(-2 * Double.pi * hz / sampleRate) }
        pAir = pole(3627); pEdge = pole(5925)
        pFlutter = pole(11.9); pBody = pole(353)
        pCase = pole(2403); pServo = pole(41)
        pSpit = pole(935); pRumble = pole(142); pChop = pole(43)
        pPipe = pole(2593); pCrank = pole(372)
        pIn = pole(28); pOut = pole(17)
        release = exp(-16.5 / sampleRate)
        blade = exp(-1692 / sampleRate)
        knockLoss = exp(-566 / sampleRate)
        gasLoss = exp(-1043 / sampleRate)
        // MotorSynth 后级
        let en = 1 << Int(ceil(log2(0.012 * sampleRate)))
        earL = [Double](repeating: 0, count: en)
        earR = [Double](repeating: 0, count: en)
        earMask = en - 1
        shortTap = Int((sampleRate * 0.00371).rounded())
        longTap = Int((sampleRate * 0.00843).rounded())
        nearR = Int((sampleRate * 0.00386).rounded())
        farR = Int((sampleRate * 0.00908).rounded())
        pDC = pole(25)
        pGlass = [pole(916), pole(1132), pole(1240)]
        let k = tan(Double.pi * min(0.39, 7810 / sampleRate))
        let norm = 1 / (1 + k / 0.674 + k * k)
        lp0 = k * k * norm
        lp1 = 2 * (k * k - 1) * norm
        lp2 = (1 - k / 0.674 + k * k) * norm
        select(carId)
    }

    private func random() -> Double {
        var x = seed
        x ^= x << 13; x ^= Int32(bitPattern: UInt32(bitPattern: x) >> 17); x ^= x << 5
        seed = x
        return Double(x) / 2147483648
    }

    private func select(_ id: Int) {
        car = cars.indices.contains(id) ? cars[id] : cars[0]
        carId = car.id
        cyl = 0
        next = cycle * Double(car.spacing.count)
        charge = 0; gate = 0; turbineState = 0; turboState = 0
        caseHz = 2 * sin(Double.pi * car.chamber / rate)
        mountHz = 2 * sin(Double.pi * car.mount / rate)
        paving = Int((car.height * 1.52 * rate / 343).rounded())
        flap = 0
    }

    private func fire(at: Int, rpm: Double, gain: Double, load: Double, edge: Double,
                      cut: Double, wear: Double, over: Double, phase: Double) {
        let engine = car, id = carId
        let k = cyl, side = k & 1
        let port = engine.port[side]
        let uneven = random()
        variation = 0.811 * variation + 0.189 * uneven
        let low = 1 - rpm / engine.rpm
        let closure = releaseLoad
        let scatter = (0.181 * low + 0.127 + wear * 0.079 + 0.139 * closure) * uneven
        let delay = 0.678 + engine.runner[k] + scatter + (0.256 - 0.23 * wear) * variation
        let drift = max(0, Int((delay * 0.001 * rate - phase).rounded()))
        let l = at + drift + (side != 0 ? engine.near : 0)
        let r = at + drift + (side != 0 ? 0 : engine.near)
        let duct = at + Int((rate * (0.00045 + (id == 1 ? 5.2 : 3.85) / rpm) - phase).rounded())
        let weight = engine.gain[k] * (1 + (0.272 + 0.133 * low + closure * 0.428) * random()
                                       + 0.624 * variation)
        let weak = (wear > 0.09 && random() < wear * 0.222 - 1) ? 0.494 : 1.0
        let burn = gain * weight * engine.scale * weak
        let pumping = (1 - 0.81 * cut) * (1 - 0.321 * over)
        let soft = burn * (1 - 0.26 * edge) * pumping
        let hot = burn * edge * (1 - 0.931 * cut) * (1 - 0.55 * over) * (0.982 + 0.233 * uneven)
        let inletGain = burn * (0.191 + 0.311 * load + (id == 1 ? 0.237 : 0.063) * edge)
            * (1 - 0.411 * cut)
        let a = side != 0 ? engine.mix : 1, b = side != 0 ? 1 : engine.mix
        for i in 0..<port.pipe.count {
            let pressure = soft * port.pipe[i] + hot * port.edge[i]
            left[(l + i) & mask] += pressure * a
            right[(r + i) & mask] += pressure * b
        }
        for i in 0..<port.intake.count {
            inlet[(duct + i) & mask] += inletGain * port.intake[i]
        }
        valve = 0.592 + 0.397 * random()
        blow += burn * (1 - 0.83 * cut) * (1 + 0.37 * uneven)
        drive += engine.rock * blow * (side != 0 ? -0.81 : 1)
        let torque = burn * (0.41 + 0.39 * load + 0.254 * closure) * (1 - 0.91 * cut)
        flex += torque * (engine.torque * engine.mountArm[k] + 0.567 * uneven)
        if wear > 0.09 && (k == 0 || k == 3) { knock = wear * (0.69 + 0.3 * uneven) }
        crank += 0.017 * (low + 0.43) * (uneven - crank)
        next += engine.spacing[k]
        cyl = (k + 1) % engine.spacing.count
    }

    func render(rpm rpmIn: Double, throttle: Double, sampleRate: Double) -> Double {
        // 参数包（sonic-state.js 槽位）：见文件头适配说明。
        let m = car, id = carId
        let count = Double(m.spacing.count)
        let rpm = min(max(rpmIn, 600), m.rpm + 200)
        let gas = min(max(throttle, 0), 1)
        let torque = gas
        let speed = min(max(rpm / m.rpm, 0), 1.44)
        let cut = 0.0, wear = 0.0
        let live = 1.0, hear = 1.0, front = 0.0, cab = 0.0, reverse = 0.0, tc = 0.0
        let down = 0.0, brake = 0.0, gear = 3.0
        let closing = 0.0
        let flowHz = 2 * Double.pi * m.throat * dt * (0.74 + 0.317 * rpm / m.rpm + 0.229 * torque)
        let runner = 2 * Double.pi * dt * (id == 2 ? 785 : id == 0 ? 1026 : 1477)
            * (0.857 + 0.178 * torque + 0.061 * rpm / m.rpm)
        let rotorHz = 2 * Double.pi * dt * (869 + 2151 * charge + 106 * flutter)
        let gateLoss = id == 2 ? 4.13 : 7.03
        let casing = caseHz
        let outlet = 2 * Double.pi * dt * m.outlet * (0.896 + 0.26 * rpm / m.rpm + 0.093 * torque)
        let distant = min(1, max(0, 7.8125 * (1 - hear) - 2.94 * front - cab))
        let rearPosition = 0.836 - 0.108 * distant
        let moving = min(1, speed * 1.93) * (id == 2 ? 0.767 : 1)
        let meshGain = (0.339 + 0.661 * torque) * (1 - 0.39 * closing)
        let teeth = m.teeth.indices.contains(Int(gear) - 1) ? m.teeth[Int(gear) - 1] : m.teeth[0]
        let shaft = gear < 0 ? speed * 5171 : min(6490, rpm * teeth / 60)
        gearHz += (shaft - gearHz) * min(1, dt * 84)   // n=1 逐样本
        let meshHz = 2 * sin(Double.pi * gearHz * dt)

        let a = random() * level, b = random() * level
        low += pFlutter * (a - low)
        rough += pBody * (b - rough)
        mechanical += pCase * (b - mechanical)
        cloud += pSpit * (b - cloud)
        gust += pRumble * (b - gust)
        mixState += pChop * (a - mixState)
        let rev = rpm / m.rpm
        let blip = down * cut * (0.421 + 0.313 * rev)
        let pedal = max(blip, (gas * 0.327 + torque * 0.673) * (1 - cut * 0.933))
        load += (pedal - load) * (pedal > load ? pIn : pServo)
        let demand = load * (1 - 0.36 * tc)
        force += pOut * (demand - force)
        rise = max(rise * release, demand - force)
        heat += dt * (demand - heat) * (demand > heat ? 8.7 : 4.87)
        releaseLoad = max(0, heat - demand - 0.041) * (1 - cut)
        let over = max(0, 1 - 5 * demand) * min(1, max(0, (rev - 0.25) * 3.1))
            * (1 - cut) * (0.91 + 0.09 * brake)
        idleState += pIn * (over - idleState)
        let open = min(1, max(0, (rpm - m.flap) * 0.00069 + 0.74 * demand))
        flap += dt * 17 * (open - flap)
        let shake = (0.616 - 0.228 * rev + 0.231 * wear) * low + 0.094 * mixState
        let stroke = sine[Int(cycle * count * 4096) & 4095]
        let variationNow = shake + (0.033 - 0.029 * rev) * (stroke + crank)
        cycle += rpm * dt * (1 + variationNow) / 120
        if cycle >= 1 { cycle -= 1; next -= count }
        if cycle * count >= next {
            let hard = min(1, max(0, 67 * (rev - 0.983))) * gas
            limiter += min(0.93, 0.735 * hard + 0.211 * tc + 0.52 * cut * (1 - down))
            var loss = 0.0
            if limiter >= 1 { loss = 1; limiter -= 1 }
            let power = (0.191 + 0.059 * rev + 0.148 * demand + 0.122 * rise
                         + 0.094 * releaseLoad) * (1 - 0.401 * cut * (1 - down))
            let rasp = (0.217 + 0.436 * demand + 0.368 * flap + 0.111 * rise)
                * (id == 1 ? 1.21 : id == 2 ? 0.964 : 1.01)
            let past = (cycle * count - next) * 120 * rate / (rpm * count)
            fire(at: cursor, rpm: rpm, gain: power, load: demand, edge: rasp,
                 cut: loss, wear: wear, over: idleState, phase: past)
        }
        let l = left[cursor], r = right[cursor], breath = inlet[cursor]
        left[cursor] = 0; right[cursor] = 0; inlet[cursor] = 0
        cursor = (cursor + 1) & mask
        let flow = (l + r) * 0.5
        valve *= blade
        knock *= knockLoss
        blow *= gasLoss; drive *= gasLoss
        jet += pAir * (a - jet)
        airbox += flowHz * manifold
        manifold += flowHz * (jet - airbox - 0.61 * manifold)
        let inletNoise = (0.037 + 0.414 * demand + 0.139 * rise + 0.156 * rev)
            * (0.746 * manifold + 0.159 * jet)
            * (0.347 + 0.93 * abs(breath) + 0.38 * valve)
        let lash = (mechanical - rough)
            * (((id == 2 ? 0.09 : 0.069) + 0.105 * wear + 0.046 * rev) * (0.25 + valve)
               + 0.221 * knock)
        column += runner * surge
        surge += runner * (breath * (1 + 0.281 * jet) - column
                           - (0.312 + 0.15 * abs(surge)) * surge)
        let intakePulse = breath * (0.862 + 0.111 * demand)
            + surge * (0.162 + 0.415 * demand + 0.137 * rev)
        let inletOut = intakePulse + inletNoise * (id == 2 ? 0.684 : 0.867) + lash
        chamber += casing * caseRing
        caseRing += casing * (flow + 0.326 * breath - chamber - 0.82 * caseRing)
        mass += mountHz * flex
        flex += mountHz * (drive - mass - 0.772 * flex)
        crankcase += pCrank * (flex - crankcase)
        let body = (0.121 + 0.142 * cab) * caseRing + (0.594 + 0.147 * cab) * crankcase
        core += outlet * plume
        plume += outlet * (b - core - 0.684 * plume)
        let opening = (0.078 + 0.481 * demand + 0.209 * rev + 0.317 * releaseLoad)
            * (id == 2 ? 0.782 : 0.936)
        let turbulence = (gust * 0.868 + plume * 0.802 + (cloud - gust) * 0.492
                          + (mechanical - cloud) * 0.241) * opening
            * (0.321 + 1.89 * blow + 0.843 * abs(flow))
        let closed = (1 - flap) * (1 - 0.917 * demand)
        let response = pEdge * (0.434 + 0.279 * rev + 0.279 * demand - 0.184 * closed)
        exhaustL += response * (l - exhaustL)
        exhaustR += response * (r - exhaustR)
        let collector = rearPosition - 0.462 * front - 0.378 * cab
        let intakeGain = 0.607 + front * 0.589 + cab * 0.452 - 0.114 * distant
        var turbine = 0.0
        if m.turbo != 0 {
            let pump = rev * (demand + (1 - demand) * cut * gas * (id == 0 ? 0.948 : 0.902))
            charge += (pump - charge) * dt * (pump > charge ? m.lag : gateLoss)
            let excess = max(0, charge - pump - 0.058)
            gate += pOut * (excess - gate)
            turboState += rotorHz * turbineState
            turbineState += rotorHz * (jet - turboState - 0.245 * turbineState)
            flutter += dt * (8.71 + 11.64 * gate + 4.8 * low)
            if flutter >= 1 { flutter -= 1 }
            let releaseAmt = gate * (1 - 0.86 * gas)
                * (0.93 + (id == 2 ? 0.463 : 0.176) * sine[Int(flutter * 4096) & 4095])
            turbine = m.turbo * ((0.038 * charge + 0.147 * releaseAmt) * turbineState
                                 + 0.257 * releaseAmt * (jet - manifold * 0.63))
        }
        mesh += dt * gearHz * (1 + 0.009 * stroke + 0.044 * rough)
        if mesh >= 1 { mesh -= 1 }
        gearBody += meshHz * gearBand
        gearBand += meshHz * (a - gearBody - (0.226 - 0.118 * reverse) * gearBand)
        let transmission = (0.0119 + 0.066 * reverse) * min(1, speed * 4.8) * meshGain
            * (1 - 0.87 * cut)
            * (gearBand + (0.143 + 0.261 * reverse) * sine[Int(mesh * 4096) & 4095])
        let center = body + inletOut * intakeGain + turbine * (1 + 0.17 * front)
            + transmission * (1 + 0.42 * cab)
        let shellLoss = 1 - moving * (0.257 - 0.229 * demand - 0.142 * releaseLoad + 0.088 * closed)
        let gain = (id == 2 ? 0.934 : 0.898) * live * hear * (1 - 0.076 * cab) * shellLoss
        let gustGain = 0.937 + 0.791 * cloud + 0.153 * jet
        let outL = exhaustL * gustGain + turbulence
        let outR = exhaustR * gustGain + turbulence * 0.913
        wallL += pPipe * (outL + 0.29 * inletOut - wallL)
        wallR += pPipe * (outR + 0.29 * inletOut - wallR)
        returnL[cursor] = wallL; returnR[cursor] = wallR
        let floorIdx = (cursor - paving) & mask
        let pavingGain = 0.246 - 0.179 * front - 0.223 * cab + 0.085 * distant
        let crossing = 0.19 + 0.107 * distant + 0.052 * front
        let reflectedL = returnL[floorIdx] * pavingGain + returnR[(cursor - rear) & mask] * crossing
        let reflectedR = returnR[floorIdx] * pavingGain + returnL[(cursor - fender) & mask] * crossing
        let lp = outL * collector + center + reflectedL + cab * 0.121 * returnL[(cursor - inside) & mask]
        let rp = outR * collector + center + reflectedR + cab * 0.094 * returnR[(cursor - pane) & mask]
        var outLeft = gain * lp / (0.936 + 0.669 * abs(lp))
        var outRight = gain * rp / (0.936 + 0.669 * abs(rp))

        // engine.js MotorSynth 车厢后级（cab=0 时玻璃/反射项自然为零，
        // DC 阻断与 7810Hz 低通、软膝仍逐行执行；envelope 已满开=1）
        let glass = pGlass[id]
        let absorption = id == 0 ? 0.861 : id == 1 ? 0.772 : 0.717
        glassL += glass * (outLeft - glassL)
        glassR += glass * (outRight - glassR)
        earL[tap] = glassL; earR[tap] = glassR
        let early = (tap - shortTap) & earMask, late = (tap - longTap) & earMask
        outLeft += cab * (absorption * (glassL - outLeft) + 0.164 * earR[early] - 0.073 * earL[late])
        outRight += cab * (absorption * (glassR - outRight)
                           + 0.147 * earL[(tap - nearR) & earMask]
                           - 0.081 * earR[(tap - farR) & earMask])
        tap = (tap + 1) & earMask
        lowL += pDC * (outLeft - lowL); lowR += pDC * (outRight - lowR)
        outLeft -= lowL
        outRight -= lowR
        let fl = lp0 * outLeft / (0.991 + 0.291 * abs(outLeft))
        let fr = lp0 * outRight / (0.991 + 0.291 * abs(outRight))
        let yl = fl + aL, yr = fr + aR
        aL = 2 * fl - lp1 * yl + bL
        bL = fl - lp2 * yl
        aR = 2 * fr - lp1 * yr + bR
        bR = fr - lp2 * yr
        outLeft = yl; outRight = yr
        let kl = abs(outLeft) - 0.681, kr = abs(outRight) - 0.681
        if kl > 0 { outLeft = (outLeft < 0 ? -1 : 1) * (0.681 + kl / (1 + 3.82 * kl)) }
        if kr > 0 { outRight = (outRight < 0 ? -1 : 1) * (0.681 + kr / (1 + 3.82 * kr)) }
        let mono = (outLeft + outRight) / 2
        return mono.isFinite ? mono : 0
    }
}
