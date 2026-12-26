// =============================================================================
//  PortFiringOrder.swift
//
//  Swift port of the physically based engine sound simulator from
//  "firing-order" by Meenic: https://github.com/Meenic/firing-order
//  Original single-file C++17 source: firing-order.cpp
//
//  SPDX-License-Identifier: MIT
//  MIT License, Copyright (c) 2026 Meenic. Permission is hereby granted, free
//  of charge, to any person obtaining a copy of this software and associated
//  documentation files (the "Software"), to deal in the Software without
//  restriction, including without limitation the rights to use, copy, modify,
//  merge, publish, distribute, sublicense, and/or sell copies of the Software,
//  and to permit persons to whom the Software is furnished to do so, subject
//  to the following conditions: the above copyright notice and this permission
//  notice shall be included in all copies or substantial portions of the
//  Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
//  EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
//  MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
//
//  What is ported (line-for-line, same formulas and constants):
//    * per-cylinder volume / pressure / temperature / gas mass, slider-crank
//      geometry, valve/port opening by crank angle, implicit valve flow
//    * combustion heat release (incl. residual-gas dilution, diesel premixed
//      clack, crackle late-firing, afterfire pops in the exhaust)
//    * intake runners, plenum, throttle, duct; exhaust headers, collectors,
//      muffler sections and tailpipes as 1-D pressure-wave pipes with
//      reflections at every joint, X-pipe mixing, wave steepening, tip
//      radiation, turbulence hiss
//    * two-stroke crankcase pumping + expansion chamber, rotary faces,
//      turbo / Roots boost, blow-off / flutter, propeller, loose flap,
//      mechanical knock / valve ticks / block resonances, pump-injector
//      knock, level calibration on a virtual dyno, all 27 engine presets
//
//  What is omitted (the host app supplies rpm/throttle, like the original's
//  Engine::hold()): crankshaft speed integration, clutch, gearbox, car /
//  tyre / road noise, starter motor, gear whine, terminal UI, and the
//  Studio ground-reflection / reverb space. The Studio mono mix, DC block,
//  level control and soft limiter are kept.
//
//  Simulation runs at the original fixed 96 kHz (SR = 2 x 48 kHz); render()
//  runs as many sub-steps as the caller's sample rate needs and averages
//  them (the original uses a 47-tap half-band FIR for 96k -> 48k).
// =============================================================================

import Foundation

// MARK: - Public interface

public struct PortFiringOrderSynth {
    public struct Preset {
        public let name: String
        public let blurb: String
        public let cylinders: Int
        public let litres: Double
        public let idleRpm: Double
        public let redlineRpm: Double
        /// Turbocharged or Roots-supercharged (spec.blown != .none).
        public let turbo: Bool
    }

    /// All engines from the original makeEngines() table, in source order.
    /// Rotary cylinder count is rotor count (spec.cyl holds 3 faces/rotor).
    public static let presets: [Preset] = foSpecs.map {
        Preset(name: $0.name, blurb: $0.blurb,
               cylinders: $0.kind == .rotary ? $0.cyl.count / 3 : $0.cyl.count,
               litres: $0.litres, idleRpm: $0.idle, redlineRpm: $0.redline,
               turbo: $0.blown != .none)
    }

    public let presetIndex: Int
    private var engine: FOEngine
    // Studio output stage state (mono): DC block, level-control envelope/gain.
    private var dcOut = FOOnePole()
    private var env = 0.0
    private var gain = 0.3
    private var stepAcc = 0.0
    private var lastSample = 0.0

    public init(presetIndex: Int) {
        let idx = min(max(presetIndex, 0), foSpecs.count - 1)
        self.presetIndex = idx
        self.engine = FOEngine(spec: foSpecs[idx], calibrate: true)
    }

    /// Render one output sample. rpm/throttle are imposed on the engine
    /// (original Engine::hold(rpm, gas)); throttle 0...1 is pedal position,
    /// idle air is added internally so throttle 0 at idle rpm still idles.
    public mutating func render(rpm: Double, throttle: Double, sampleRate: Double) -> Double {
        let sr = sampleRate > 0 ? sampleRate : 48000
        engine.omega = max(0, rpm) * 2 * Double.pi / 60
        engine.pedal = foClamp(throttle, 0, 1)
        stepAcc += foSR / sr
        let steps = Int(stepAcc)
        if steps < 1 { return lastSample }          // caller rate above 96 kHz
        stepAcc -= Double(steps)
        var mono = 0.0
        for _ in 0..<steps {
            let s = engine.step()
            // Studio "Outside" microphone, summed to mono:
            // L = exL + 0.55*in + 0.8*mech, R likewise with exR.
            mono += (s.exL + s.exR) / 2 + 0.55 * s.intake + 0.8 * s.mech
        }
        mono /= Double(steps)
        // Studio: 30 Hz DC block, recorder level control, soft limiter.
        dcOut.a = foLpCoef(30, sr)
        mono = dcOut.hp(mono)
        let scale = 48000 / sr                       // env coefficients are per 48 kHz sample
        let pk = mono * mono
        env += (pk > env ? 0.0009 : 0.00010) * scale * (pk - env)
        let lvl = sqrt(env) + 1e-4
        let g = pow(lvl / 0.9, -0.55) * 0.24
        gain += 0.002 * scale * (min(g, 1.6) - gain)
        lastSample = foLimit(mono * gain * 0.8 * 1.15)   // volume 0.8, as Studio default
        return lastSample
    }
}

// MARK: - 1. Constants and small helpers (C++ section 1)

private let foPI = 3.14159265358979323846
private let foSR = 96000.0                  // SR: simulation rate (2x oversampled)
private let foDT = 1.0 / foSR               // DT
private let foPATM = 101325.0               // PATM, Pa
private let foRGAS = 287.0                  // RGAS, J/(kg K)
private let foGAM = 1.33                    // GAM, heat capacity ratio

private func foClamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { x < lo ? lo : (x > hi ? hi : x) }
private func foSmooth01(_ x0: Double) -> Double { let x = foClamp(x0, 0, 1); return x * x * (3 - 2 * x) }
private func foLpCoef(_ fc: Double, _ sr: Double = foSR) -> Double { 1.0 - exp(-2 * foPI * fc / sr) }
private func foLimit(_ x: Double) -> Double {   // Studio::limit: clean to 0.6, then rounds off
    let a = abs(x)
    if a <= 0.6 { return x }
    let y = 0.6 + 0.38 * tanh((a - 0.6) / 0.38)
    return x < 0 ? -y : y
}

/// C++ struct Rng (xorshift32).
private struct FORng {
    var s: UInt32 = 0x9E3779B9
    mutating func next() -> UInt32 { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s }
    mutating func uni() -> Double { Double(next()) * (1.0 / 4294967296.0) }       // 0..1
    mutating func bi() -> Double { uni() * 2.0 - 1.0 }                            // -1..1
    mutating func gauss() -> Double { (uni() + uni() + uni() + uni() - 2.0) * 1.732 }
}

/// C++ struct OnePole (6 dB/oct low-pass).
private struct FOOnePole {
    var a = 1.0, z = 0.0
    mutating func set(_ fc: Double, _ sr: Double = foSR) { a = foLpCoef(fc, sr) }
    mutating func lp(_ x: Double) -> Double { z += a * (x - z); return z }
    mutating func hp(_ x: Double) -> Double { z += a * (x - z); return x - z }
}

/// C++ struct Biquad (transposed direct form II).
private struct FOBiquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
    mutating func bandpass(_ f: Double, _ q: Double, _ sr: Double) {
        let w = 2 * foPI * f / sr, al = sin(w) / (2 * q), a0 = 1 + al
        b0 = al / a0; b1 = 0; b2 = -b0; a1 = -2 * cos(w) / a0; a2 = (1 - al) / a0
    }
    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// C++ struct Delay (power-of-two ring, linear-interpolated read, d >= 1).
private struct FODelay {
    var buf: [Float] = []
    var mask = 0, w = 0
    mutating func initDelay(_ maxSamples: Double) {
        var n = 16
        while n < Int(maxSamples) + 8 { n <<= 1 }
        buf = [Float](repeating: 0, count: n); mask = n - 1; w = 0
    }
    mutating func write(_ x: Double) { buf[w & mask] = Float(x); w += 1 }
    func read(_ d: Double) -> Double {
        let i = Int(d)
        let f = d - Double(i)
        return Double(buf[(w - i) & mask]) * (1 - f) + Double(buf[(w - i - 1) & mask]) * f
    }
}

// MARK: - 2. Pipes (C++ section 2)

/// C++ struct Pipe: 1-D pressure waves running in both directions.
/// outF = wave arriving at the far end, outB = wave arriving at engine end,
/// both as pressure/2-style wave amplitudes (junction math uses 2*out).
private struct FOPipe {
    var fwd = FODelay(), bwd = FODelay()    // fwd runs away from the engine, bwd runs back
    var lossF = FOOnePole(), lossB = FOOnePole()   // wall friction eats the high frequencies
    var D = 10.0                            // travel time in samples
    var S = 1e-3, Z = 1.0, Y = 1.0          // area, impedance, admittance
    var g = 1.0                             // broadband loss
    var steep = 0.0, shF = 0.0              // wave steepening (loud peaks travel faster)
    var outF = 0.0, outB = 0.0

    mutating func initPipe(len: Double, area: Double, c: Double, rho: Double,
                           lossHz: Double, gain: Double, steepness: Double) {
        S = area; Z = rho * c / S; Y = 1 / Z
        D = max(3.0, len / c * foSR)
        fwd.initDelay(D * 1.5 + 8); bwd.initDelay(D * 1.5 + 8)
        lossF.set(lossHz); lossB.set(lossHz)
        g = gain; steep = steepness
    }
    mutating func arrive(_ speed: Double) {  // speed: relative speed of sound (hot gas is faster)
        let d = D / speed
        // Finite-amplitude waves: crests catch up with troughs and form shock fronts.
        let k = foClamp(outF * 8.9e-6 * steep, -0.14, 0.14)
        shF += 0.25 * (k - shF)
        outF = lossF.lp(fwd.read(max(1.0, d * (1 - shF)))) * g
        outB = lossB.lp(bwd.read(max(1.0, d))) * g
    }
    mutating func send(_ inF: Double, _ inB: Double) { fwd.write(inF); bwd.write(inB) }
}

/// C++ valveFlow(): gas flow through a valve between a volume (cylinder) and
/// the end of a pipe, solved implicitly so it stays stable however far the
/// valve is open. Returns mass flow out of the volume (kg/s) and Upipe, the
/// volume flow entering the pipe.
private func foValveFlow(Pc: Double, Tc: Double, V: Double, Pp0: Double, Tp: Double,
                         Z: Double, A: Double) -> (md: Double, upipe: Double) {
    var Pp = Pp0
    if Pp < 0.1 * foPATM { Pp = 0.1 * foPATM }
    let d = Pc - Pp
    let out = d >= 0
    let Pu = out ? Pc : Pp, Pd = out ? Pp : Pc, Tu = out ? Tc : Tp
    let rho = Pu / (foRGAS * Tu)
    // Volume change on the way through: the gas expands, and takes on the pipe's temperature.
    let rat = min(6.0, Pu / Pd) * (out ? Tp / Tc : 1.0)
    let comp = foGAM * Pc * foDT / V
    let Zt = out ? Z * rat + comp : Z + comp * rat
    let k = 2 * A * A / rho
    var U = 0.5 * (-k * Zt + sqrt(k * k * Zt * Zt + 4 * k * abs(d)))
    U = min(U, 0.67 * A * sqrt(foRGAS * Tu))               // choked at sonic speed
    if !out {                                              // density at the actual port pressure
        return (-U * max(0.1 * foPATM, Pp - Z * U) / (foRGAS * Tp), -U)
    }
    return (U * rho, U * rat)
}

// MARK: - 3. Engine description (C++ section 3, struct EngineSpec)

private enum FOKind { case fourStroke, twoStroke, rotary }
private enum FOBlown { case none, turbo, roots }
private enum FOValve { case none, blowOff, flutter }

private struct FOCylSpec { var fireDeg: Double; var bank: Int; var headerLen: Double; var header: Int }
private struct FOPipeSpec {
    var len: Double, dia: Double, lossHz: Double, gain: Double   // metres, metres, Hz, 0..1
    init(_ len: Double, _ dia: Double, _ lossHz: Double, _ gain: Double) {
        self.len = len; self.dia = dia; self.lossHz = lossHz; self.gain = gain
    }
}

private struct FOSpec {
    var name = "", blurb = ""
    var kind = FOKind.fourStroke
    var diesel = false
    var pumpInjector = false
    var cyl: [FOCylSpec] = []

    var litres = 2.0, boreStroke = 1.0, compression = 10.5, rodRatio = 1.7
    var idle = 850.0, redline = 6500.0, inertia = 0.12
    var breath = 1.0                         // valve area multiplier
    var evo = 128.0, evc = 374.0, ivo = 346.0, ivc = 588.0   // valve timing, deg after firing TDC
    var friction = 1.0
    var burnVar = 0.03
    var burnDur = 52.0
    var flap = false

    var headerDia = 0.042
    var exhaust: [FOPipeSpec] = []           // per bank, collector to tip
    var crossAfter = -1                      // X-pipe after this exhaust section
    var crossMix = 0.0
    var steep = 1.0                          // exhaust rasp
    var exNoise = 1.0                        // turbulence hiss
    var intakeHiss = 1.0, turboHiss = 1.0
    var airHz = 11000.0

    var runnerLen = 0.32, plenum = 3.0       // metres, litres
    var ductLen = 0.45

    var blown = FOBlown.none
    var boostBar = 0.0, spool = 1.0, whistle = 1.0
    var bov = FOValve.none

    var plain = false
    var bare = 0.0
    var crackle = 0.0
    var catalyst = 0.0
    var exLevel = 1.0, inLevel = 0.35, mechLevel = 0.18, gearWhine = 0.0
    var block: [Double] = [850, 1900, 3600]  // structure resonances, Hz

    var shiftTime = 0.22                     // only sets throttle-plate closing speed here
    var propeller = false
    var propGear = 1.0, propBlades = 3, propLevel = 0.5
    // Vehicle fields (mass, vmax, gears, spread, grip, squeal, pedalTime)
    // are omitted: rpm is imposed by the caller.
}

// MARK: - 5. The engines (C++ makeEngines(), parameters copied verbatim)

/// C++ layout(): firing angles, one bank index per cylinder, header lengths.
private func foLayout(_ deg: [Double], _ bank: [Int], _ headerLen: [Double]) -> [FOCylSpec] {
    deg.indices.map { FOCylSpec(fireDeg: deg[$0], bank: bank[$0 % bank.count],
                                headerLen: headerLen[$0 % headerLen.count], header: -1) }
}
/// C++ even(): evenly spaced firing angles over the cycle.
private func foEven(_ n: Int, _ cycle: Double = 720) -> [Double] {
    (0..<n).map { Double($0) * cycle / Double(n) }
}

private let foSpecs: [FOSpec] = {
    var list: [FOSpec] = []
    func add(_ name: String, _ blurb: String, _ f: (inout FOSpec) -> Void) {
        var s = FOSpec(); s.name = name; s.blurb = blurb; f(&s); list.append(s)
    }

    add("Muscle V8", "6.2 L cross-plane, X-pipe, street mufflers") { s in
        // Firing order 1-8-4-3-6-5-7-2: each bank fires unevenly, and that is the burble.
        s.cyl = foLayout(foEven(8), [0, 1, 1, 0, 1, 0, 0, 1], [0.62, 0.78, 0.55, 0.85, 0.70, 0.60, 0.90, 0.66])
        s.litres = 6.2; s.boreStroke = 1.12; s.idle = 680; s.redline = 6600; s.inertia = 0.38
        s.evo = 118; s.evc = 384; s.ivo = 338; s.ivc = 598; s.burnVar = 0.05
        s.headerDia = 0.046
        s.exhaust = [.init(1.3, 0.070, 8000, 0.97), .init(0.9, 0.068, 7000, 0.97), .init(0.50, 0.150, 2600, 0.93), .init(0.75, 0.066, 7000, 0.97)]
        s.crossAfter = 0; s.crossMix = 0.45; s.crackle = 0.35; s.steep = 0.9
        s.inLevel = 0.30
    }
    add("Supercharged V8", "6.6 L drag car, open headers, Roots blower") { s in
        s.cyl = foLayout(foEven(8), [0, 1, 1, 0, 1, 0, 0, 1], [0.75, 0.80, 0.70, 0.85, 0.78, 0.72, 0.88, 0.76])
        s.litres = 6.6; s.boreStroke = 1.15; s.compression = 8.8; s.idle = 950; s.redline = 7200; s.inertia = 0.42
        s.evo = 108; s.evc = 392; s.ivo = 328; s.ivc = 604; s.burnVar = 0.09
        s.headerDia = 0.052
        s.exhaust = [.init(0.45, 0.089, 12000, 0.99), .init(0.35, 0.089, 12000, 0.99)]
        s.steep = 1.25; s.exNoise = 1.3; s.crackle = 0.55; s.bare = 1
        s.blown = .roots; s.boostBar = 0.8; s.inLevel = 0.5; s.whistle = 1.3
        s.shiftTime = 0.16
    }
    add("Flat-plane V8", "4.5 L exotic, 9000 rpm scream") { s in
        s.cyl = foLayout(foEven(8), [0, 1], [0.620, 0.624, 0.628, 0.618, 0.622, 0.630, 0.625, 0.619])
        s.litres = 4.5; s.boreStroke = 1.16; s.compression = 12.3; s.idle = 950; s.redline = 9000; s.inertia = 0.17
        s.breath = 1.2; s.evo = 122; s.evc = 380; s.ivo = 340; s.ivc = 600
        s.headerDia = 0.044
        s.exhaust = [.init(0.85, 0.064, 11000, 0.98), .init(0.30, 0.115, 5500, 0.95), .init(0.45, 0.058, 11000, 0.98)]
        s.crossAfter = 0; s.crossMix = 0.25; s.steep = 1.15; s.crackle = 0.45
        s.runnerLen = 0.24; s.inLevel = 0.42; s.shiftTime = 0.08
    }
    add("Exotic V10", "5.2 L, even-firing, two five-cylinder banks") { s in
        s.cyl = foLayout(foEven(10), [0, 1], [0.600, 0.606, 0.612, 0.597, 0.609, 0.603, 0.598, 0.614, 0.607, 0.601])
        s.litres = 5.2; s.boreStroke = 0.91; s.compression = 12.5; s.idle = 900; s.redline = 8700; s.inertia = 0.19
        s.breath = 1.2; s.evo = 122; s.evc = 380; s.ivo = 342; s.ivc = 600
        s.headerDia = 0.042
        s.exhaust = [.init(1.0, 0.066, 10000, 0.98), .init(0.35, 0.125, 4500, 0.94), .init(0.5, 0.060, 10000, 0.98)]
        s.crossAfter = 0; s.crossMix = 0.35; s.steep = 1.1; s.crackle = 0.6
        s.inLevel = 0.42; s.shiftTime = 0.08
    }
    add("Grand Tourer V12", "6.5 L, silky, six cylinders per side") { s in
        s.cyl = foLayout(foEven(12), [0, 1], [0.575, 0.580, 0.586, 0.572, 0.588, 0.581, 0.577, 0.585, 0.583, 0.574, 0.590, 0.579])
        s.litres = 6.5; s.boreStroke = 1.2; s.compression = 12; s.idle = 850; s.redline = 8500; s.inertia = 0.24
        s.breath = 1.15; s.evo = 124; s.evc = 378; s.ivo = 344; s.ivc = 596
        s.headerDia = 0.042
        s.exhaust = [.init(1.1, 0.066, 10000, 0.98), .init(0.40, 0.130, 4500, 0.94), .init(0.55, 0.060, 10000, 0.98)]
        s.crossAfter = 0; s.crossMix = 0.2; s.steep = 1.1; s.crackle = 0.4
        s.inLevel = 0.45; s.shiftTime = 0.10
    }
    add("Grand Prix V10", "3.0 L race engine, 18,500 rpm") { s in
        s.cyl = foLayout(foEven(10), [0, 1], [0.420, 0.421, 0.422, 0.419, 0.420, 0.422, 0.421, 0.419, 0.422, 0.420])
        s.litres = 3.0; s.boreStroke = 2.3; s.compression = 13; s.rodRatio = 2.6; s.idle = 4200; s.redline = 18500; s.inertia = 0.036
        s.breath = 1.35; s.evo = 112; s.evc = 396; s.ivo = 324; s.ivc = 612; s.burnVar = 0.05; s.burnDur = 60; s.friction = 1.7
        s.headerDia = 0.050
        s.exhaust = [.init(0.22, 0.074, 18000, 0.99), .init(0.18, 0.078, 18000, 0.99)]
        s.steep = 1.4; s.exNoise = 0.8; s.crackle = 0.5; s.runnerLen = 0.13; s.plenum = 9; s.ductLen = 0.25
        s.inLevel = 0.40; s.mechLevel = 0.14; s.gearWhine = 0.9; s.shiftTime = 0.045
        s.block = [1400, 2900, 5200]
    }
    add("Air-cooled Flat-six", "3.6 L sports car, raspy, fan and valve clatter") { s in
        s.cyl = foLayout(foEven(6), [0, 1], [0.40, 0.44, 0.52, 0.42, 0.47, 0.50])
        s.litres = 3.6; s.boreStroke = 1.31; s.compression = 11.3; s.idle = 850; s.redline = 7600; s.inertia = 0.15
        s.evo = 122; s.evc = 380; s.ivo = 342; s.ivc = 596; s.burnVar = 0.045
        s.headerDia = 0.044
        s.exhaust = [.init(0.55, 0.060, 9000, 0.97), .init(0.32, 0.130, 3600, 0.93), .init(0.35, 0.062, 9000, 0.97)]
        s.crossAfter = 1; s.crossMix = 0.6; s.steep = 1.1; s.crackle = 0.4
        s.inLevel = 0.45; s.mechLevel = 0.30; s.shiftTime = 0.18
        s.block = [1100, 2400, 4300]
    }
    add("Turbo Straight-six", "3.0 L big single turbo, blow-off valve") { s in
        s.cyl = foLayout(foEven(6), [0], [0.45, 0.42, 0.50, 0.44, 0.52, 0.47])
        s.litres = 3.0; s.boreStroke = 1.0; s.compression = 8.8; s.idle = 820; s.redline = 7800; s.inertia = 0.2
        s.headerDia = 0.044
        s.exhaust = [.init(0.18, 0.055, 3500, 0.82), .init(1.8, 0.089, 7000, 0.97), .init(0.45, 0.170, 3000, 0.94), .init(0.55, 0.089, 8000, 0.97)]
        s.steep = 1.0; s.crackle = 0.7; s.exNoise = 1.2
        s.blown = .turbo; s.boostBar = 1.4; s.spool = 1.35; s.bov = .blowOff; s.whistle = 1.2
        s.inLevel = 0.40
    }
    add("Rally Five-cylinder", "2.2 L turbo, offbeat warble, flutter, bangs") { s in
        s.cyl = foLayout(foEven(5), [0], [0.40, 0.52, 0.46, 0.58, 0.43])
        s.litres = 2.2; s.boreStroke = 0.94; s.compression = 8.0; s.idle = 1050; s.redline = 8000; s.inertia = 0.11
        s.evo = 116; s.evc = 386; s.ivo = 334; s.ivc = 600; s.burnVar = 0.07
        s.headerDia = 0.044
        s.exhaust = [.init(0.16, 0.055, 5000, 0.86), .init(1.7, 0.080, 10000, 0.98), .init(0.5, 0.076, 10000, 0.98)]
        s.steep = 1.25; s.crackle = 1.0; s.exNoise = 1.2
        s.blown = .turbo; s.boostBar = 1.5; s.spool = 1.2; s.bov = .flutter; s.whistle = 1.2
        s.inLevel = 0.45; s.gearWhine = 0.7; s.shiftTime = 0.12
    }
    add("Hot Hatch Four", "2.0 L naturally aspirated, 8400 rpm") { s in
        s.cyl = foLayout(foEven(4), [0], [0.60, 0.64, 0.62, 0.66])
        s.litres = 2.0; s.boreStroke = 1.0; s.compression = 11.5; s.idle = 850; s.redline = 8400; s.inertia = 0.105
        s.breath = 1.15; s.evo = 124; s.evc = 378; s.ivo = 344; s.ivc = 598
        s.headerDia = 0.042
        s.exhaust = [.init(1.9, 0.060, 8000, 0.97), .init(0.45, 0.150, 3000, 0.93), .init(0.40, 0.056, 8000, 0.97)]
        s.steep = 1.0; s.crackle = 0.3; s.inLevel = 0.60
    }
    add("Boxer Four Turbo", "2.5 L, unequal headers, that off-beat rumble") { s in
        // One side's pulses travel almost a metre further before they reach the collector.
        s.cyl = foLayout(foEven(4), [0], [0.50, 0.58, 1.35, 1.48])
        s.litres = 2.5; s.boreStroke = 1.26; s.compression = 8.4; s.idle = 780; s.redline = 6900; s.inertia = 0.165
        s.burnVar = 0.06; s.headerDia = 0.044
        s.exhaust = [.init(0.22, 0.055, 3500, 0.88), .init(1.9, 0.076, 6500, 0.97), .init(0.45, 0.165, 2600, 0.94), .init(0.45, 0.076, 7000, 0.97)]
        s.steep = 0.9; s.crackle = 0.6
        s.blown = .turbo; s.boostBar = 1.0; s.spool = 0.9; s.bov = .blowOff
        s.inLevel = 0.32
    }
    add("Twin-rotor Rotary", "1.3 L peripheral port, brapping idle") { s in
        s.kind = .rotary
        // Two rotors, three faces each. All faces of a rotor share one exhaust port.
        for r in 0..<2 { for f in 0..<3 {
            s.cyl.append(FOCylSpec(fireDeg: Double(r) * 180 + Double(f) * 360, bank: 0,
                                   headerLen: r != 0 ? 0.62 : 0.56, header: r))
        } }
        s.litres = 1.3; s.compression = 9.4; s.idle = 1150; s.redline = 9200; s.inertia = 0.082; s.breath = 1.1
        s.evo = 112; s.evc = 380; s.ivo = 338; s.ivc = 592; s.burnVar = 0.08; s.burnDur = 66
        s.headerDia = 0.050
        s.exhaust = [.init(1.7, 0.070, 11000, 0.98), .init(0.35, 0.120, 6000, 0.95), .init(0.35, 0.070, 11000, 0.98)]
        s.steep = 1.4; s.crackle = 0.8; s.exNoise = 1.2; s.inLevel = 0.45; s.mechLevel = 0.08
        s.shiftTime = 0.22
    }
    add("Cruiser V-twin", "1.8 L, 45 degree, uneven potato-potato beat") { s in
        // A shared crankpin gives firing gaps of 315 and 405 degrees.
        s.cyl = foLayout([0, 315], [0, 0], [0.45, 0.62])
        s.litres = 1.8; s.boreStroke = 0.9; s.compression = 9.6; s.idle = 780; s.redline = 5600; s.inertia = 0.18
        s.evo = 116; s.evc = 388; s.ivo = 332; s.ivc = 604; s.burnVar = 0.09
        s.headerDia = 0.046
        s.exhaust = [.init(0.50, 0.050, 12000, 0.98), .init(0.45, 0.070, 9000, 0.96), .init(0.08, 0.054, 12000, 0.99)]
        s.steep = 1.4; s.exNoise = 1.5; s.crackle = 0.35; s.inLevel = 0.35; s.mechLevel = 0.22
        s.runnerLen = 0.16; s.plenum = 0.7
        s.block = [700, 1500, 3100]
    }
    add("Superbike Four", "1.0 L, 14,000 rpm, race can") { s in
        s.cyl = foLayout(foEven(4), [0], [0.480, 0.484, 0.478, 0.486])
        s.litres = 1.0; s.boreStroke = 1.55; s.compression = 13; s.rodRatio = 2.0; s.idle = 1300; s.redline = 14000; s.inertia = 0.023
        s.breath = 1.3; s.evo = 118; s.evc = 386; s.ivo = 334; s.ivc = 606; s.friction = 1.4
        s.headerDia = 0.036
        s.exhaust = [.init(0.70, 0.052, 13000, 0.98), .init(0.30, 0.085, 6500, 0.95), .init(0.08, 0.052, 13000, 0.99)]
        s.steep = 1.25; s.crackle = 0.6; s.runnerLen = 0.15; s.plenum = 2.2; s.ductLen = 0.3
        s.inLevel = 0.55; s.shiftTime = 0.055
        s.block = [1300, 2700, 4800]
    }
    add("Two-stroke Dirt Bike", "200 cc single with an expansion chamber") { s in
        s.kind = .twoStroke
        s.cyl = foLayout([0], [0], [0.18])
        s.litres = 0.20; s.friction = 1.5; s.boreStroke = 0.92; s.compression = 8.5; s.idle = 1700; s.redline = 9200; s.inertia = 0.011
        s.breath = 1.6; s.evo = 86; s.ivo = 116; s.burnVar = 0.10; s.burnDur = 46
        s.headerDia = 0.040
        // header, diffuser, belly, baffle cone, stinger, silencer
        s.exhaust = [.init(0.20, 0.052, 12000, 0.99), .init(0.16, 0.078, 12000, 0.99), .init(0.22, 0.110, 12000, 0.99),
                     .init(0.10, 0.060, 12000, 0.99), .init(0.22, 0.026, 12000, 0.98), .init(0.24, 0.036, 6500, 0.95)]
        s.steep = 1.2; s.crackle = 0.25; s.runnerLen = 0.12; s.plenum = 0.6; s.ductLen = 0.25
        s.inLevel = 0.40; s.mechLevel = 0.20; s.shiftTime = 0.09
        s.block = [1300, 2800, 5000]
    }
    add("Semi-truck Diesel", "13 L turbo six, clatter and whistle") { s in
        s.diesel = true
        s.cyl = foLayout(foEven(6), [0], [0.40, 0.45, 0.50, 0.42, 0.48, 0.52])
        s.litres = 13; s.boreStroke = 0.81; s.compression = 16.5; s.idle = 600; s.redline = 2150; s.inertia = 3.4
        s.evo = 126; s.evc = 372; s.ivo = 348; s.ivc = 580; s.burnVar = 0.05; s.friction = 1.3
        s.headerDia = 0.055
        s.exhaust = [.init(0.25, 0.080, 2600, 0.85), .init(2.2, 0.127, 5000, 0.97), .init(0.9, 0.260, 2200, 0.93), .init(1.6, 0.127, 5000, 0.97)]
        s.steep = 0.8; s.blown = .turbo; s.boostBar = 1.9; s.spool = 1.9; s.whistle = 1.8; s.plenum = 12
        s.inLevel = 0.30; s.mechLevel = 0.62; s.shiftTime = 0.45
        s.block = [620, 1450, 2700]
    }
    add("Radial Aircraft", "30 L nine-cylinder and a big propeller") { s in
        // Fires every second cylinder around the circle: 1-3-5-7-9-2-4-6-8.
        s.cyl = foLayout(foEven(9), [0], [0.35, 0.48, 0.62, 0.75, 0.90, 0.42, 0.55, 0.70, 0.82])
        s.litres = 30; s.boreStroke = 0.89; s.compression = 6.7; s.idle = 520; s.redline = 2400; s.inertia = 11
        s.evo = 112; s.evc = 390; s.ivo = 338; s.ivc = 600; s.burnVar = 0.13
        s.headerDia = 0.072
        s.exhaust = [.init(0.60, 0.120, 9000, 0.98), .init(0.40, 0.120, 9000, 0.98)]
        s.steep = 1.1; s.crackle = 0.3; s.exNoise = 0.7; s.airHz = 3200; s.plenum = 14; s.runnerLen = 0.6
        s.inLevel = 0.2; s.mechLevel = 0.22; s.propeller = true; s.propGear = 0.5625; s.propBlades = 3; s.propLevel = 0.75
        s.block = [520, 1200, 2400]
    }
    add("Fighter-plane V12", "27 L supercharged, twelve open stub exhausts") { s in
        // Every cylinder exhales through its own short stack: twelve separate "banks".
        s.cyl = foLayout(foEven(12), [0, 11, 4, 7, 2, 9, 5, 6, 1, 10, 3, 8], [0.16])
        s.litres = 27; s.boreStroke = 0.9; s.compression = 6.0; s.idle = 600; s.redline = 3000; s.inertia = 8
        s.evo = 114; s.evc = 384; s.ivo = 340; s.ivc = 598; s.burnVar = 0.10
        s.headerDia = 0.062
        s.exhaust = [.init(0.16, 0.066, 14000, 0.99)]
        s.steep = 1.3; s.crackle = 0.35; s.exNoise = 0.35; s.airHz = 1600; s.plenum = 14; s.runnerLen = 0.4
        s.blown = .roots; s.boostBar = 0.6; s.whistle = 0.35
        s.inLevel = 0.25; s.mechLevel = 0.20; s.propeller = true; s.propGear = 0.477; s.propBlades = 4; s.propLevel = 0.5
        s.block = [600, 1300, 2600]
    }
    add("Fart Engine", "100 cc natural gas single, one loose valve, no muffler") { s in
        s.kind = .twoStroke
        s.cyl = foLayout([0], [0], [0.05])
        s.litres = 0.10; s.compression = 7; s.idle = 1500; s.redline = 8000; s.inertia = 0.006; s.friction = 1.5
        s.breath = 1.6; s.evo = 86; s.ivo = 116; s.burnVar = 0.25; s.burnDur = 60; s.flap = true
        s.headerDia = 0.040
        s.exhaust = [.init(0.10, 0.034, 2600, 0.90), .init(0.05, 0.045, 2600, 0.90)]
        s.crackle = 0.4
        s.runnerLen = 0.12; s.plenum = 0.6; s.ductLen = 0.25; s.inLevel = 0; s.mechLevel = 0
        s.shiftTime = 0.15
    }
    add("1.9 TDI", "1.9 L pump-injector diesel, clatter and early boost") { s in
        s.diesel = true
        s.cyl = foLayout(foEven(4), [0], [0.24, 0.20, 0.21, 0.25])    // fires 1-3-4-2 into a short log manifold
        s.litres = 1.9; s.boreStroke = 0.83; s.compression = 19; s.idle = 900; s.redline = 4700; s.inertia = 0.15
        s.breath = 0.85; s.evo = 128; s.evc = 372; s.ivo = 348; s.ivc = 578; s.burnVar = 0.05
        s.headerDia = 0.036
        s.exhaust = [.init(0.15, 0.045, 2800, 0.84), .init(1.9, 0.055, 5500, 0.97), .init(0.50, 0.160, 2400, 0.93), .init(0.60, 0.054, 6000, 0.97)]
        s.steep = 0.8; s.blown = .turbo; s.boostBar = 1.2; s.spool = 0.75; s.whistle = 1.4
        s.inLevel = 0.32; s.mechLevel = 0.50; s.plain = true; s.pumpInjector = true
        s.shiftTime = 0.25
        s.block = [800, 1750, 3300]
    }
    add("Street Triple", "765 cc inline three, growl low down, howl up top") { s in
        // Fires every 240 degrees: 1.5 pulses per turn, between a twin's thump and a four's scream.
        s.cyl = foLayout(foEven(3), [0], [0.470, 0.455, 0.475])
        s.litres = 0.765; s.boreStroke = 1.46; s.compression = 13.2; s.rodRatio = 1.9; s.idle = 1250; s.redline = 12600; s.inertia = 0.021
        s.breath = 1.25; s.evo = 120; s.evc = 382; s.ivo = 338; s.ivc = 602; s.friction = 1.3; s.burnVar = 0.04
        s.headerDia = 0.038
        s.exhaust = [.init(0.60, 0.050, 12000, 0.98), .init(0.32, 0.090, 5500, 0.95), .init(0.08, 0.048, 12000, 0.99)]
        s.steep = 1.2; s.crackle = 0.5; s.runnerLen = 0.17; s.plenum = 1.8; s.ductLen = 0.3
        s.inLevel = 0.60; s.mechLevel = 0.20; s.gearWhine = 0.15; s.shiftTime = 0.06
        s.block = [1150, 2400, 4400]
    }
    add("2.0 TSI EA888", "2.0 L turbo hot hatch, quick spool, dual-clutch") { s in
        // Fires 1-3-4-2. The manifold is cast into the head: 1+4 and 2+3 each share a port to the turbo.
        s.cyl = [FOCylSpec(fireDeg: 0, bank: 0, headerLen: 0.16, header: 0),
                 FOCylSpec(fireDeg: 180, bank: 0, headerLen: 0.12, header: 1),
                 FOCylSpec(fireDeg: 360, bank: 0, headerLen: 0.16, header: 0),
                 FOCylSpec(fireDeg: 540, bank: 0, headerLen: 0.12, header: 1)]
        s.litres = 2.0; s.boreStroke = 0.89; s.compression = 9.6; s.idle = 800; s.redline = 6800; s.inertia = 0.14
        s.breath = 0.80; s.headerDia = 0.040
        s.exhaust = [.init(0.15, 0.050, 3200, 0.85), .init(1.9, 0.070, 6500, 0.97), .init(0.45, 0.160, 2700, 0.94), .init(0.50, 0.066, 7000, 0.97)]
        s.steep = 0.95; s.crackle = 0.5
        s.blown = .turbo; s.boostBar = 0.9; s.spool = 0.65; s.bov = .blowOff; s.whistle = 1.1
        s.inLevel = 0.40; s.mechLevel = 0.22; s.shiftTime = 0.08
    }
    add("VW Type 1 Flat-four", "1.6 L air-cooled bus engine, putters and clatters") { s in
        // Fires 1-4-3-2. The front cylinders (1, 3) reach the muffler through the heat exchangers, the rear ones directly.
        s.cyl = foLayout(foEven(4), [0], [0.85, 0.25, 0.88, 0.23])
        s.litres = 1.584; s.boreStroke = 1.24; s.compression = 7.5; s.rodRatio = 1.99; s.idle = 850; s.redline = 4800; s.inertia = 0.13
        s.breath = 0.70; s.evo = 135.5; s.evc = 364; s.ivo = 352.5; s.ivc = 577; s.burnDur = 62
        s.burnVar = 0.25                          // one small carburettor feeds all four through long pipes
        s.friction = 1.8                          // includes the cooling fan
        s.headerDia = 0.034
        s.exhaust = [.init(0.50, 0.130, 2600, 0.93), .init(0.22, 0.040, 8000, 0.97)]    // straight into the muffler, one tailpipe
        s.steep = 0.9; s.crackle = 0.12; s.runnerLen = 0.28; s.plenum = 0.6; s.ductLen = 0.25
        s.inLevel = 0.30; s.mechLevel = 0.32; s.gearWhine = 0.3; s.plain = true; s.shiftTime = 0.40
        s.block = [950, 2100, 3900]
    }
    add("4-Rotor Wankel", "2.6 L peripheral port, 9500 rpm Le Mans scream") { s in
        s.kind = .rotary
        // Four rotors, 90 degrees apart; each rotor's three faces share one exhaust port.
        let hdrLen = [0.58, 0.61, 0.60, 0.59]
        for r in 0..<4 { for f in 0..<3 {
            s.cyl.append(FOCylSpec(fireDeg: Double(r) * 90 + Double(f) * 360, bank: 0,
                                   headerLen: hdrLen[r], header: r))
        } }
        s.litres = 2.6; s.compression = 10.0; s.idle = 1400; s.redline = 9500; s.inertia = 0.14; s.breath = 1.25
        s.evo = 110; s.evc = 382; s.ivo = 336; s.ivc = 594; s.burnVar = 0.05; s.burnDur = 58
        s.headerDia = 0.048
        s.exhaust = [.init(1.5, 0.075, 13000, 0.99), .init(0.25, 0.105, 8000, 0.97), .init(0.25, 0.075, 13000, 0.99)]
        s.steep = 1.35; s.crackle = 0.85; s.exNoise = 1.3
        s.runnerLen = 0.24; s.plenum = 4.0; s.ductLen = 0.35
        s.inLevel = 0.55; s.mechLevel = 0.10; s.gearWhine = 0.25; s.shiftTime = 0.09
    }
    add("Cosworth GMA V12", "4.0 L, 12,100 rpm, the Gordon Murray T.50") { s in
        // Real bore, stroke and compression. Valve timing and pipes are tuned to pull all the way to the limiter.
        s.cyl = foLayout(foEven(12), [0, 1], [0.433, 0.436, 0.439, 0.431, 0.435, 0.438, 0.432, 0.437, 0.434, 0.440, 0.433, 0.436])
        s.litres = 3.994; s.boreStroke = 1.277; s.compression = 14; s.idle = 1050; s.redline = 12100; s.inertia = 0.105
        s.breath = 1.55; s.evo = 127; s.evc = 374; s.ivo = 356; s.ivc = 590; s.friction = 0.65; s.burnDur = 56; s.burnVar = 0.02
        s.headerDia = 0.045
        s.exhaust = [.init(0.39, 0.068, 13000, 0.98), .init(0.30, 0.110, 6500, 0.96), .init(0.35, 0.060, 13000, 0.98)]
        s.steep = 1.12; s.catalyst = 1
        s.runnerLen = 0.26; s.plenum = 7; s.ductLen = 0.45; s.inLevel = 0.55; s.mechLevel = 0.16; s.gearWhine = 0.25
        s.block = [1100, 2400, 4400]
        s.shiftTime = 0.16
    }
    add("VQ35 Trumpet V6", "3.5 L V6, test pipes, Y-pipe, straight-piped") { s in
        // 60-degree V6, even-firing alternating banks; slightly uneven cast manifold runners
        s.cyl = foLayout(foEven(6), [0, 1], [0.52, 0.56, 0.60, 0.54, 0.58, 0.62])
        s.litres = 3.5; s.boreStroke = 1.17; s.compression = 10.3; s.idle = 750; s.redline = 7100; s.inertia = 0.16
        s.evo = 120; s.evc = 382; s.ivo = 340; s.ivc = 598; s.burnVar = 0.055
        s.headerDia = 0.044
        // Test pipes -> long unresonated single midpipe -> hollow megaphone tip
        s.exhaust = [.init(0.85, 0.060, 11000, 0.985), .init(1.65, 0.076, 12000, 0.99), .init(0.35, 0.105, 11000, 0.985)]
        s.crossAfter = 0; s.crossMix = 0.85       // Y-pipe merge gives it the signature brassy honk
        s.steep = 1.45; s.exNoise = 1.3; s.crackle = 0.85
        s.inLevel = 0.45; s.shiftTime = 0.20
    }
    add("2 AM Fart Can Civic", "1.6 L SOHC, cat-delete, eBay 4-inch coffee can") { s in
        // Classic 1.6 L undersquare economy four with a cheap uneven manifold
        s.cyl = foLayout(foEven(4), [0], [0.45, 0.52, 0.48, 0.55])
        s.litres = 1.6; s.boreStroke = 0.83; s.compression = 9.6; s.idle = 760; s.redline = 7200; s.inertia = 0.085
        s.evo = 122; s.evc = 380; s.ivo = 342; s.ivc = 598; s.burnVar = 0.06
        s.headerDia = 0.038
        // Long straight midpipe (no resonator) -> hollow tin-can muffler -> 4-inch megaphone tip
        s.exhaust = [.init(2.2, 0.058, 12000, 0.985), .init(0.42, 0.135, 9500, 0.98), .init(0.18, 0.102, 14000, 0.99)]
        s.steep = 1.45; s.exNoise = 1.35; s.crackle = 0.75
        s.inLevel = 0.55                          // AutoZone cone filter sucking hot engine-bay air
        s.shiftTime = 0.25
    }
    return list
}()

// MARK: - 4. The engine simulation (C++ class Engine, hold-rpm mode)

private struct FOCylinder {                  // C++ Engine::Cylinder
    var s = FOCylSpec(fireDeg: 0, bank: 0, headerLen: 0, header: -1)
    var header = 0
    var V = 0.0, P = foPATM, T = 400.0, m = 0.0, mf = 0.0   // volume, pressure, temp, mass, fresh mass
    var back = 0.0                           // burnt gas pushed back into the intake
    var Q = 0.0, xb = 0.0, burnStart = 0.0, burnDur = 50.0   // heat release
    var burning = false, fires = true
    var Ux = 0.0                             // last exhaust flow
    var trim = 1.0                           // each cylinder is a little different
    var Pcc = foPATM                         // crankcase pressure (two-stroke)
    var lastPh = 0.0
    var runner = FOPipe()
}
private struct FOHeader {                    // C++ Engine::Header
    var pipe = FOPipe(); var bank = 0; var U = 0.0, Ulast = 0.0
}
private struct FOBank {                      // C++ Engine::Bank
    var pipes: [FOPipe] = []
    var heads: [Int] = []
    var tip = FOOnePole(), n1 = FOOnePole(), n2 = FOOnePole(), air = FOOnePole()
    var flow = 0.0, fuel = 0.0, popEnv = 0.0, popTail = 0.0, popAmp = 0.0, popRise = 0.0, popTau = 0.002
    var panL = 0.7, panR = 0.7
    var pj = 0.0, fIn = 0.0
}

private struct FOEngine {
    var spec: FOSpec
    var cyls: [FOCylinder] = []
    var headers: [FOHeader] = []
    var banks: [FOBank] = []
    var duct = FOPipe()
    var ductTip = FOOnePole(), inNoise = FOOnePole()
    var rng = FORng()
    var camNoise = FORng(s: 0x94ac3721), grit = FORng()
    var cam = 0.0, seat = 0.0                // injector knock: cam load, needle closing
    var head = FOBiquad(), needle = FOBiquad()

    var cycle = 720.0, norm = 1.0            // shaft degrees per cycle; scale to 4-stroke degrees
    var Vd = 0.0, Vc = 0.0, crankR = 0.0, rodL = 0.0, pistonA = 0.0
    var Aex = 0.0, Ain = 0.0, Athr = 0.0, Vpl = 0.0

    var omega = 0.0, thetaDeg = 0.0
    var pedal = 0.0, thr = 0.0, thrLP = 0.0, idleTrim = 0.02, idleAir = 0.0, idleSpark = 1.0
    var rateLP = 0.0, lastRpm = 0.0, want = 0.0
    var pPlenum = foPATM, boost = 0.0, turbo = 0.0, exFlow = 0.0, exFlowRef = 1.0, throttleFlow = 0.0
    var plain: Bool                          // the plain mix: steady hiss, no extra knock or variation
    var loose: Double                        // how much of spec.bare is heard now
    var running = 0.0                        // pump injectors: silent (0) while cranking, else 1
    var ease = 1.0                           // 0 lets a diesel knock and hiss in full, see stepExhaust()
    var fresh = 0.0                          // 1 = the plain mix while cranking
    var air = 1.0, hush = 1.0, warm = 1.0, calm = 0.2, rush = 0.0, rushRef = 1.0
    var exDull = 1.0, exBright = 1.0, inDull = 1.0, inBright = 1.0   // flow noise, see stepExhaust()
    var heat = 0.4
    var cold = 0.0                           // warmed up (original warmStart / calibrate state)
    var coasting = 0.0, fuelCut = 0.0
    var overrun = false, spark = true
    var kOpen = 0.0, kClose = 0.0            // throttle plate speed
    var bovPhase = 0.0, bovT = 0.0, bovAmp = 0.0, lastThr = 0.0
    var phTurbo = 0.0, phBlower = 0.0, phProp = 0.0
    var bovLp = FOOnePole(), bovHp = FOOnePole(), propLp = FOOnePole(), propHp = FOOnePole(), whLp = FOOnePole()
    var wob = 0.0
    // loose flap
    var push = 0.0, gut = 0.0, tank = 1.0, flapX = -1.0, flapV = 0.0, flowWas = 0.0, leak = 0.0, flapGrip = 1.0
    var sway = FOOnePole(), soft = FOOnePole(), wet = FOOnePole()
    var cheeks = FOBiquad()
    var res = [FOBiquad(), FOBiquad(), FOBiquad()]
    var tick = 0.0, ringing = 0.0
    var tickLp = FOOnePole(), knockHp = FOOnePole(), mechLp = FOOnePole(), ringLp1 = FOOnePole(), ringLp2 = FOOnePole()
    var gEx = 1.0, gIn = 1.0, gMech = 1.0
    var muteExtras = false                   // set only on the calibration clone

    init(spec: FOSpec, calibrate: Bool) {
        self.spec = spec
        self.plain = spec.flap || spec.plain
        self.loose = spec.plain ? 1 : 0
        build()
        if calibrate { calibrateLevels() }
    }

    func rpm() -> Double { omega * 60 / (2 * foPI) }

    /// C++ Engine::step(): one 96 kHz simulation step. Crank speed is imposed
    /// (hold mode), so pedals()/gearbox()/stepCrank()/roadSound() are omitted;
    /// want = pedal, no spark cut, no limiter, starter/catch timers are 0.
    mutating func step() -> (exL: Double, exR: Double, intake: Double, mech: Double) {
        want = pedal
        controls()
        let dTheta = omega * foDT                                // crank radians this step
        thetaDeg += dTheta * (180 / foPI)
        if thetaDeg >= cycle { thetaDeg -= cycle }

        let gasSpeed = 0.86 + 0.18 * heat
        for h in headers.indices { headers[h].pipe.arrive(gasSpeed); headers[h].U = 0 }
        for b in banks.indices { for p in banks[b].pipes.indices { banks[b].pipes[p].arrive(gasSpeed) } }

        var torque = 0.0, knock = 0.0, runnerFlow = 0.0
        for i in cyls.indices {
            if spec.kind == .twoStroke { stepTwoStroke(i, dTheta, &torque, &knock, &runnerFlow) }
            else { stepFourStroke(i, dTheta, &torque, &knock, &runnerFlow) }
        }
        _ = torque                                               // only fed the omitted crank/car

        if spec.pumpInjector { running += (1.0 - running) * foDT * 24 }
        var intake = stepIntake(runnerFlow)
        var (exL, exR) = stepExhaust()
        if spec.flap { let f = flapSound(); exL = f; exR = f }
        let mech = stepMechanical(knock)                         // already scaled inside

        hush += ((overrun && !plain ? 0.3 : 1) - hush) * foDT * (thrLP > 0.05 ? 30 : 2)
        exL *= hush * gEx * spec.exLevel; exR *= hush * gEx * spec.exLevel
        intake = intake * gIn * spec.inLevel + blowerSound()
        if spec.propeller { let p = propSound(); exL += p; exR += p }
        return (exL, exR, intake, mech)
    }

    // ---- construction (C++ Engine::build) ------------------------------------
    mutating func build() {
        let n = spec.cyl.count
        cycle = spec.kind == .rotary ? 1080 : (spec.kind == .twoStroke ? 360 : 720)
        norm = spec.kind == .rotary ? 720.0 / 1080.0 : 1.0
        Vd = spec.litres * 1e-3 / Double(n)
        if spec.kind == .rotary { Vd = spec.litres * 1e-3 / (Double(n) / 3.0) }   // three faces per rotor
        Vc = Vd / (spec.compression - 1)
        let bore = pow(4 * Vd * spec.boreStroke / foPI, 1.0 / 3.0)               // std::cbrt
        pistonA = foPI * bore * bore / 4
        crankR = Vd / pistonA / 2
        rodL = crankR * 2 * spec.rodRatio
        Aex = 0.120 * pistonA * spec.breath
        Ain = 0.155 * pistonA * spec.breath
        let breathers = spec.kind == .rotary ? n / 3 : n
        // Few cylinders share a throttle poorly (their intake strokes do not overlap), so it must be larger.
        Athr = 0.085 * pistonA * Double(breathers) * spec.breath * pow(max(1.0, 4.0 / Double(breathers)), 0.7)
        if spec.kind == .twoStroke { Athr *= 1.4 }
        Vpl = spec.plenum * 1e-3

        let cEx = 575.0, rhoEx = 0.40, cIn = 345.0, rhoIn = 1.19

        var nb = 0
        for c in spec.cyl { nb = max(nb, c.bank + 1) }
        banks = [FOBank](repeating: FOBank(), count: nb)
        let Sh = foPI * spec.headerDia * spec.headerDia / 4

        cyls = [FOCylinder](repeating: FOCylinder(), count: n)
        for i in 0..<n {
            cyls[i].s = spec.cyl[i]
            cyls[i].trim = 1 + 0.012 * rng.bi()
            cyls[i].V = volume((cycle - cyls[i].s.fireDeg) * norm)
            cyls[i].m = foPATM * cyls[i].V / (foRGAS * 400)      // where the first step finds it
            let Sr = 0.28 * pistonA * spec.breath
            cyls[i].runner.initPipe(len: spec.runnerLen * (1 + 0.008 * rng.bi()), area: Sr,
                                    c: cIn, rho: rhoIn, lossHz: 6500, gain: 1.0, steepness: 0)
            var h = cyls[i].s.header
            if h < 0 { h = headers.count }
            if h >= headers.count {
                while headers.count <= h { headers.append(FOHeader()) }
                headers[h].bank = cyls[i].s.bank
                headers[h].pipe.initPipe(len: cyls[i].s.headerLen * (1 + 0.004 * rng.bi()), area: Sh,
                                         c: cEx * 1.06, rho: rhoEx, lossHz: 14000, gain: 0.985,
                                         steepness: spec.steep)
                banks[cyls[i].s.bank].heads.append(h)
            }
            cyls[i].header = h
        }
        for b in 0..<nb {
            for p in spec.exhaust {
                var pipe = FOPipe()
                // small left/right length differences keep the two tips from sounding cloned
                pipe.initPipe(len: p.len * (1 + 0.035 * Double(b) / Double(max(1, nb))),
                              area: foPI * p.dia * p.dia / 4, c: cEx * 0.95, rho: rhoEx,
                              lossHz: p.lossHz, gain: p.gain, steepness: spec.steep)
                banks[b].pipes.append(pipe)
            }
            let rTip = spec.exhaust[spec.exhaust.count - 1].dia / 2
            banks[b].tip.set(foClamp(0.18 * cEx / rTip, 800, 9000))
            banks[b].n2.set(260); banks[b].air.set(spec.airHz)
            let pan = nb == 1 ? 0 : (2.0 * Double(b) / Double(nb - 1) - 1) * 0.55
            banks[b].panL = cos((pan + 1) * foPI / 4); banks[b].panR = sin((pan + 1) * foPI / 4)
        }

        duct.initPipe(len: spec.ductLen, area: Athr * 1.7, c: cIn, rho: rhoIn,
                      lossHz: 7000, gain: 0.97, steepness: 0)
        ductTip.set(foClamp(0.18 * cIn / sqrt(Athr * 1.7 / foPI), 500, 6000))
        exDull = foLpCoef(1200); inDull = exDull; exBright = foLpCoef(3200); inBright = foLpCoef(3500)

        for i in 0..<3 { res[i].bandpass(spec.block[i], i == 0 ? 2.2 : 3.0, foSR) }
        if spec.pumpInjector { head.bandpass(690, 1.1, foSR); needle.bandpass(2150, 1.4, foSR) }
        tickLp.set(5500); knockHp.set(700); mechLp.set(9000); ringLp1.set(1000); ringLp2.set(1000)
        kOpen = foLpCoef(25); kClose = foLpCoef(spec.shiftTime < 0.1 ? 18 : 11)
        bovLp.set(5200); bovHp.set(900); propLp.set(700); propHp.set(60); whLp.set(9000)
        sway.set(2.5); soft.set(2600); wet.set(3500); cheeks.bandpass(250, 1.1, foSR)

        let perCycle = spec.kind == .twoStroke ? 2.0 : 1.0
        let shown = spec.litres * (spec.kind == .rotary ? 2 : 1)
        exFlowRef = shown * 1e-3 * perCycle * 1.1 * spec.redline / 120 * 0.42
        rushRef = exFlowRef / 0.42 * 0.7 * (1 + spec.boostBar)
        calm = plain ? 1 : 0.20
    }

    // Run on a virtual dyno for a moment and set each microphone to the same
    // level, so exLevel / inLevel / mechLevel mean the same thing for every
    // engine. (C++ Engine::calibrateLevels; gains cached per preset, the
    // procedure and numbers are unchanged.)
    private static var gainCache: [String: (Double, Double, Double)] = [:]
    mutating func calibrateLevels() {
        if let g = FOEngine.gainCache[spec.name] { gEx = g.0; gIn = g.1; gMech = g.2; return }
        var t = FOEngine(spec: spec, calibrate: false)
        t.pedal = 1; t.heat = 1; t.turbo = 1; t.cold = 0
        t.omega = spec.redline * 0.7 * 2 * foPI / 60
        var e = 0.0, i2 = 0.0, m = 0.0, k = 0
        var hL = FOOnePole(), hR = FOOnePole(), hI = FOOnePole()
        hL.set(35); hR.set(35); hI.set(35)
        let warmSteps = Int(foSR * 0.45), total = Int(foSR * 0.85)
        t.spec.exLevel = 1; t.spec.inLevel = 1; t.spec.mechLevel = 1; t.spec.intakeHiss = 1
        t.muteExtras = true
        for s in 0..<total {
            let out = t.step()
            let a = hL.hp(out.exL), b = hR.hp(out.exR), c = hI.hp(out.intake)
            if s > warmSteps { e += a * a + b * b; i2 += c * c; m += out.mech * out.mech; k += 1 }
        }
        gEx = 1 / sqrt(e / Double(k) + 1e-12)
        gIn = 1 / sqrt(i2 / Double(k) + 1e-12)
        gMech = 1 / sqrt(m / Double(k) + 1e-12)
        FOEngine.gainCache[spec.name] = (gEx, gIn, gMech)
    }

    // ---- geometry (C++ Engine::volume / opening) ------------------------------
    func volume(_ deg: Double) -> Double {
        let a = deg * foPI / 180
        if spec.kind == .rotary { return Vc + Vd * 0.5 * (1 - cos(a)) }
        let s = crankR * sin(a)
        return Vc + pistonA * (crankR + rodL - crankR * cos(a) - sqrt(rodL * rodL - s * s))
    }
    /// Opening of a valve (smooth cam) or port (quick, square-ish), 0..1.
    func opening(_ ph: Double, _ open: Double, _ close: Double) -> Double {
        let u = (ph - open) / (close - open)
        if u <= 0 || u >= 1 { return 0 }
        let s = sin(foPI * u)
        return spec.kind == .fourStroke ? s * s * (1.35 - 0.35 * s * s) : sqrt(s)
    }

    // ---- controls (C++ Engine::controls + warmUp, hold-rpm branch) ------------
    mutating func controls() {
        // warmUp(): warmed up, holdRpm, so catching = goal = 1 and it returns.
        let r = rpm()
        thrLP += (want > thrLP ? kOpen : kClose) * (want - thrLP)

        // Idle governor error (idleTrim itself only moves when not holding rpm,
        // so it stays at its 0.02 initial value, exactly as in hold()).
        let err = foClamp((spec.idle - r) / spec.idle, -1, 1)
        rateLP += ((r - lastRpm) / (foDT * spec.idle) - rateLP) * foDT * 12
        lastRpm = r
        if spec.diesel { thr = foClamp(max(thrLP, foClamp(idleTrim + 0.30 * err, 0, 0.5)), 0, 1); idleAir = 0 }
        else { thr = foClamp(thrLP, 0, 1); idleAir = foClamp(idleTrim + 0.012 * err - 0.002 * rateLP, 0, 0.12) }
        idleSpark = (r < spec.idle * 1.5 && thr < 0.05) ? foClamp(1 + 2.5 * err, 0.45, 1.25) : 1
        // plate = 1 (ignition on), no rev limiter in hold mode.

        // Overrun: most injected engines stop fuelling when you lift off.
        overrun = want < 0.02 && thrLP < 0.08 && !spec.diesel && r > spec.idle * (overrun ? 1.5 : 2.0)
        fuelCut = foClamp(fuelCut + foDT * (overrun ? 7.0 : (want > 0.02 ? -40.0 : -4.0)), 0, 1)
        coasting = plain ? 0 : (overrun || fuelCut > 0 ? coasting + foDT : 0)
        spark = true

        // Forced induction
        if spec.blown == .turbo {
            let drive = foClamp(exFlow / exFlowRef, 0, 1.6)
            let target = min(1.0, pow(drive, 0.8) * (0.25 + 0.75 * thr))
            let tau = (target > turbo ? 0.55 : 0.85) * spec.spool
            turbo += (target - turbo) * foDT / tau
            boost = spec.boostBar * 1e5 * turbo * turbo
            if lastThr - thrLP > 0.35 && boost > 0.22e5 && bovT <= 0 && spec.bov != .none {
                bovT = spec.bov == .blowOff ? 0.55 : 0.95
                bovAmp = foClamp(boost / (spec.boostBar * 1e5), 0, 1); bovPhase = 0
                if spec.bov == .blowOff { turbo *= 0.8 }
            }
            lastThr += (thrLP - lastThr) * foDT * 9
        } else if spec.blown == .roots {
            boost = spec.boostBar * 1e5 * foSmooth01(thr * 1.3) * foClamp(r / spec.redline * 1.8, 0, 1)
        }
        let load = foClamp(exFlow / exFlowRef, 0, 1)
        heat += (load - heat) * foDT * 1.2
    }

    // ---- combustion (C++ Engine::armCombustion / burnHeat) ---------------------
    /// Called once per cycle: decides how much heat this charge will release and when.
    mutating func armCombustion(_ i: Int) {
        let n = foClamp(rpm() / spec.redline, 0, 1)
        let freshShare = foClamp(cyls[i].mf / max(cyls[i].m, 1e-9), 0, 1), residual = 1 - freshShare
        let fuelMix = 2.55e6                                       // J per kg of mixture
        var eff = 1.0, late = 0.0
        cyls[i].burning = false

        if spec.diesel {
            if !cyls[i].fires { return }
            let full = cyls[i].mf * 1.75e6
            cyls[i].Q = full * min(1.0, thr) * (1 + spec.burnVar * rng.gauss()) * cyls[i].trim
            if rpm() > spec.redline * 0.97 {
                cyls[i].Q *= foClamp((spec.redline * 1.03 - rpm()) / (spec.redline * 0.06), 0, 1)
            }
            cyls[i].burnStart = -9 - 7 * n; cyls[i].burnDur = 62
            cyls[i].burning = cyls[i].Q > 0; cyls[i].xb = 0
            cyls[i].mf *= 1 - 0.9 * foClamp(cyls[i].Q / max(full, 1e-9), 0, 1)   // oxygen used up
            return
        }
        // Exhaust gas left in the cylinder slows and sometimes kills the burn -> lumpy idle.
        let dil = foClamp((residual - 0.16) / 0.40, 0, 1)
        // Combustion is steadier at full load than at idle, but no two burns are alike.
        let steady = 1 - 0.65 * foClamp(pPlenum / foPATM, 0, 1)
        let luck = foClamp(rng.gauss(), -2.5, 2.5), least = plain ? 0 : 1 - loose
        let vary = spec.kind == .rotary ? 0 : 0.14 * least        // more would stall the Rotary
        eff = 1 - 0.45 * dil + (max(vary, spec.burnVar * steady * 1.4) + 0.16 * dil + 0.10 * cold) * luck
        // tcCut = 0 and no cold-start cough in hold mode; rng call order kept.
        let fire = spark && !(rng.uni() < (dil - 0.62) * 0.9) && !(rng.uni() < 0)

        if fire && fuelCut > 0 {
            // For a second after lifting, a crackle tune fires a few cylinders very late, straight into the exhaust.
            let crackle = spec.crackle * max(0.0, 1 - coasting)
            if rng.uni() < crackle * 0.45 * fuelCut { late = 48 + 25 * rng.uni(); eff *= 0.95 }
            else if rng.uni() < fuelCut { banks[cyls[i].s.bank].fuel += cyls[i].mf * crackle * 0.6; return }
        }
        if !fire || !cyls[i].fires {
            banks[cyls[i].s.bank].fuel += cyls[i].mf * (0.25 + spec.crackle)   // unburnt mixture leaves
            return
        }
        cyls[i].Q = cyls[i].mf * fuelMix * foClamp(eff, 0.1, 1.25) * cyls[i].trim * idleSpark
        var adv = 9 + 17 * n + 6 * (1 - foClamp(pPlenum / foPATM, 0, 1)) - 6 * dil
        if spec.boostBar > 0 { adv -= 5 * boost / (spec.boostBar * 1e5) }
        cyls[i].burnStart = -adv + late - 7 * least * luck         // a weak burn is also a late one
        cyls[i].burnDur = spec.burnDur * (1 + 0.55 * dil) * (1 + 0.08 * steady * rng.gauss())
        cyls[i].burning = true; cyls[i].xb = 0
        cyls[i].mf *= 0.02                                         // burnt: no longer fresh mixture
    }

    mutating func burnHeat(_ i: Int, _ ph: Double) -> Double {     // ph: -360..360 around TDC
        if !cyls[i].burning || ph < cyls[i].burnStart { return 0 }
        let u = (ph - cyls[i].burnStart) / cyls[i].burnDur
        var x: Double
        if u >= 1 { x = 1; cyls[i].burning = false }
        else {
            x = 1 - exp(-6 * u * u * u)
            if spec.diesel {                                       // premixed "clack", then the slow burn
                let p = foClamp(u / 0.085, 0, 1)
                let share = 0.34 - 0.20 * thr
                x = share * p * p * (3 - 2 * p) + (1 - share) * (1 - exp(-4.6 * u))
            }
        }
        let dq = cyls[i].Q * max(0.0, x - cyls[i].xb)
        cyls[i].xb = max(cyls[i].xb, x)
        return dq
    }

    /// Shared by all engine types: compression/expansion, heat release, wall
    /// losses, crank torque. (C++ Engine::compress)
    mutating func compress(_ i: Int, _ Vn: Double, _ ph: Double, _ dTheta: Double, _ under: Double,
                           _ torque: inout Double, _ knock: inout Double) {
        let P0 = cyls[i].P, r = (Vn - cyls[i].V) / Vn
        cyls[i].P *= 1 - foGAM * r + 0.5 * foGAM * (foGAM - 1) * r * r
        var dq = burnHeat(i, ph)
        cyls[i].T = cyls[i].P * Vn / (cyls[i].m * foRGAS)
        let hA = 1500 * pistonA * (0.25 + cyls[i].P * 4e-7) * (0.4 + omega * 2.2e-3)
        dq -= hA * (cyls[i].T - 460) * foDT * 2.2
        cyls[i].P += (foGAM - 1) * dq / Vn
        if cyls[i].P < 3000 { cyls[i].P = 3000 }
        if dTheta > 1e-7 { torque += (0.5 * (P0 + cyls[i].P) - under) * (Vn - cyls[i].V) / dTheta }
        knock += cyls[i].P - P0
        cyls[i].V = Vn
    }

    mutating func exhaustFlow(_ i: Int, _ A: Double) {             // C++ Engine::exhaustFlow
        let h = cyls[i].header
        if A <= 1e-9 { cyls[i].Ux = 0; return }
        let Pp = foPATM + 2 * headers[h].pipe.outB + headers[h].pipe.Z * (headers[h].Ulast - cyls[i].Ux)
        let (md, up0) = foValveFlow(Pc: cyls[i].P, Tc: cyls[i].T, V: cyls[i].V, Pp0: Pp, Tp: 850,
                                    Z: headers[h].pipe.Z, A: A)
        moveMass(i, md, 850, 0)
        let Up = up0 * (1 + 0.04 * rush * spec.exNoise * rng.bi())   // turbulent jet at the valve
        cyls[i].Ux = Up; headers[h].U += Up
        exFlow += max(0.0, md) * foDT * 6
    }

    /// Move mass across a cylinder boundary (md > 0 leaves).
    /// freshShare: share of incoming gas that can burn. (C++ Engine::moveMass)
    mutating func moveMass(_ i: Int, _ md: Double, _ Tin: Double, _ freshShare: Double) {
        let dm = md * foDT
        if dm >= 0 {
            let f = min(0.5, dm / cyls[i].m)
            cyls[i].P -= foGAM * foRGAS * cyls[i].T * dm / cyls[i].V
            // Two-stroke ports aim the fresh charge away from the exhaust, so mostly burnt gas leaves first.
            let lost = spec.kind == .twoStroke ? 0.3 : 1.0
            cyls[i].m *= 1 - f; cyls[i].mf = min(cyls[i].mf * (1 - f * lost), cyls[i].m * 0.97)
        } else {
            cyls[i].P -= foGAM * foRGAS * Tin * dm / cyls[i].V
            cyls[i].m -= dm; cyls[i].mf -= dm * freshShare
        }
        cyls[i].P = max(cyls[i].P, 3000.0)
        cyls[i].T = cyls[i].P * cyls[i].V / (cyls[i].m * foRGAS)
    }

    // ---- four-stroke piston and rotary (C++ Engine::stepFourStroke) -----------
    mutating func stepFourStroke(_ i: Int, _ dTheta: Double, _ torque: inout Double,
                                 _ knock: inout Double, _ runnerFlow: inout Double) {
        var sh = thetaDeg - cyls[i].s.fireDeg
        if sh < 0 { sh += cycle }
        let a = sh * norm                                          // 0..720, 0 = firing TDC
        let ph = a > 360 ? a - 720 : a
        if cyls[i].lastPh < -75 && ph >= -75 { armCombustion(i) }
        if spec.pumpInjector && running > 0 && !muteExtras {
            // Injector follower load, then needle closure.
            if cyls[i].lastPh < -14 && ph >= -14 {
                cam += running * cyls[i].trim * (0.8 + 0.3 * camNoise.bi())
            }
            if cyls[i].lastPh < 8 && ph >= 8 && cyls[i].Q > 0 && cyls[i].burning {
                seat += running * (0.6 + 0.8 * thr) * (1 + 0.25 * camNoise.bi())
            }
        }
        valveTicks(i, a)
        cyls[i].lastPh = ph

        compress(i, volume(a), ph, dTheta, foPATM, &torque, &knock)
        exhaustFlow(i, Aex * opening(a, spec.evo, spec.evc))

        cyls[i].runner.arrive(1.0)
        var Up = 0.0
        let Aiv = Ain * opening(a, spec.ivo, spec.ivc)
        if Aiv > 1e-9 {
            let Pp = foPATM + 2 * cyls[i].runner.outB
            let (md, up) = foValveFlow(Pc: cyls[i].P, Tc: cyls[i].T, V: cyls[i].V, Pp0: Pp, Tp: 315,
                                       Z: cyls[i].runner.Z, A: Aiv)
            Up = up
            intakeMass(i, md)
        }
        finishRunner(i, Up, &runnerFlow)
    }

    mutating func intakeMass(_ i: Int, _ md: Double) {             // C++ Engine::intakeMass
        if md >= 0 { cyls[i].back += md * foDT * (1 - cyls[i].mf / cyls[i].m); moveMass(i, md, 315, 1) }
        else {
            let burnt = min(cyls[i].back, -md * foDT)              // re-breathes its own exhaust first
            cyls[i].back -= burnt
            moveMass(i, md, 315 + 250 * burnt / max(1e-12, -md * foDT),
                     1 - burnt / max(1e-12, -md * foDT))
        }
    }
    mutating func finishRunner(_ i: Int, _ Up: Double, _ runnerFlow: inout Double) {
        let plen = pPlenum - foPATM
        let inF = cyls[i].runner.outB + cyls[i].runner.Z * Up
        let inB = plen - cyls[i].runner.outF
        runnerFlow += (cyls[i].runner.outF - inB) * cyls[i].runner.Y
        cyls[i].runner.send(inF, inB)
    }

    // ---- two-stroke: ports plus crankcase pumping (C++ Engine::stepTwoStroke) --
    mutating func stepTwoStroke(_ i: Int, _ dTheta: Double, _ torque: inout Double,
                                _ knock: inout Double, _ runnerFlow: inout Double) {
        var a = thetaDeg - cyls[i].s.fireDeg
        if a < 0 { a += 360 }
        let ph = a > 180 ? a - 360 : a
        if cyls[i].lastPh < -75 && ph >= -75 { armCombustion(i) }
        cyls[i].lastPh = ph

        let Vn = volume(a)
        let Vcc = 2.5 * Vd - (Vn - Vc), VccOld = 2.5 * Vd - (cyls[i].V - Vc)
        cyls[i].Pcc *= pow(VccOld / Vcc, 1.35)
        compress(i, Vn, ph, dTheta, cyls[i].Pcc, &torque, &knock)
        exhaustFlow(i, Aex * 2.3 * opening(a, spec.evo, 360 - spec.evo))

        // transfer ports: crankcase -> cylinder
        let At = Ain * 1.9 * opening(a, spec.ivo, 360 - spec.ivo)
        if At > 1e-9 {
            let (md, _) = foValveFlow(Pc: cyls[i].P, Tc: cyls[i].T, V: cyls[i].V, Pp0: cyls[i].Pcc, Tp: 330,
                                      Z: foGAM * cyls[i].Pcc * foDT / Vcc, A: At)
            intakeMass(i, md)
            cyls[i].Pcc += foGAM * foRGAS * 330 * md * foDT / Vcc
        }
        // reed valve: intake -> crankcase, one way only
        cyls[i].runner.arrive(1.0)
        var Up = 0.0
        let Pp = foPATM + 2 * cyls[i].runner.outB
        if Pp > cyls[i].Pcc {
            let (md, up) = foValveFlow(Pc: cyls[i].Pcc, Tc: 330, V: Vcc, Pp0: Pp, Tp: 305,
                                       Z: cyls[i].runner.Z, A: Ain * 1.1)
            Up = up
            cyls[i].Pcc -= foGAM * foRGAS * 305 * md * foDT / Vcc
        }
        finishRunner(i, Up, &runnerFlow)
    }

    // ---- intake manifold, throttle and air inlet (C++ Engine::stepIntake) ------
    mutating func stepIntake(_ runnerFlow: Double) -> Double {
        duct.arrive(1.0)
        // The duct's engine end is at the throttle, its far end is the open inlet.
        let open = spec.diesel ? 1.0 : min(1.0, 0.0004 + idleAir + pow(thr, 1.7))
        let (md, Ud) = foValveFlow(Pc: pPlenum, Tc: 320, V: Vpl,
                                   Pp0: foPATM + boost + 2 * duct.outB, Tp: 310, Z: duct.Z, A: Athr * open)
        let Pup = md >= 0 ? pPlenum : foPATM + boost + 2 * duct.outB
        pPlenum += 1.4 * foDT / Vpl * (runnerFlow * pPlenum - md / max(1e-3, Pup) * foRGAS * 312 * Pup)
        if omega < 5 { pPlenum += (foPATM - pPlenum) * foDT * 3 }
        pPlenum = foClamp(pPlenum, 0.12 * foPATM, 6 * foPATM)
        throttleFlow += 0.02 * (-md - throttleFlow)

        inNoise.a = inDull + (inBright - inDull) * rush
        let hiss = inNoise.lp(rng.bi()) * abs(Ud) * duct.Z * 0.05 * rush * spec.intakeHiss
        let back = -ductTip.lp(duct.outF) * 0.96
        let inside = muteExtras || plain ? 0 : ease * (1 - loose)  // levels are set with the plain hiss
        let intake = duct.outF + back + hiss * (1 - inside)
        duct.send(duct.outB + duct.Z * Ud + hiss * inside, back)
        return intake
    }

    // ---- exhaust system (C++ Engine::stepExhaust) -------------------------------
    // Junction rule everywhere: pj = 2 * sum(Y * arriving wave) / sum(Y) is the
    // junction pressure; each pipe is then sent (pj - its own arriving wave)
    // back the way it came, which is the reflection at that joint.
    mutating func stepExhaust() -> (Double, Double) {
        var exL = 0.0, exR = 0.0
        exFlow -= exFlow * foDT * 6
        // 0 with no flow, 1 from about 70% of the redline at full load.
        fresh = 0                                                  // no cranking in hold mode
        let pull = foClamp(exFlow / rushRef, 0, 1), load = plain ? 1 : max(pull, fresh)
        if !plain { loose += (spec.bare * foClamp(2 * pull - 1, 0, 1) - loose) * foDT / 0.4 }
        // A diesel knocks and hisses in full, except rolling along with little gas (vel = 0 here).
        ease = plain ? 0 : (!spec.diesel ? 1 - fresh : 0)
        // Turbulence grows faster than the flow and gets brighter with it.
        warm = 1                                                   // warmed up in hold mode
        let least = 0.20 + 0.24 * warm
        calm += (least + (1 - least) * load * load - calm) * foDT / 0.15
        rush = load + ease * (calm - load)
        if spec.pumpInjector && !muteExtras { rush += running * (0.09 + 0.59 * pull - rush) }
        air += (1 - air) * foDT * 20
        rush *= air
        let bright = exDull + (exBright - exDull) * rush
        // An open pipe end sends the lowest notes back in. The faster the gas, the more of them escape.
        let held = (0.12 - 0.064 * ease) * (1 - load)
        let burble = 1 + ease * (1 - load) * (1 - load)            // pulses stand out more at low load
        for b in banks.indices {                                   // headers meet at the collector
            var num = banks[b].pipes[0].Y * banks[b].pipes[0].outB, den = banks[b].pipes[0].Y
            for h in banks[b].heads { num += headers[h].pipe.Y * headers[h].pipe.outF; den += headers[h].pipe.Y }
            banks[b].pj = (2 * num + afterfire(b)) / den
        }
        let np = banks[0].pipes.count
        for b in banks.indices {
            for h in banks[b].heads {
                headers[h].pipe.send(headers[h].pipe.outB + headers[h].pipe.Z * headers[h].U,
                                     banks[b].pj - headers[h].pipe.outF)
                headers[h].Ulast = headers[h].U
            }
        }
        for b in banks.indices { banks[b].fIn = banks[b].pj - banks[b].pipes[0].outB }

        for k in 0..<np {
            if k + 1 < np {
                var avg = 0.0
                for b in banks.indices {
                    let p = banks[b].pipes[k], q = banks[b].pipes[k + 1]
                    banks[b].pj = 2 * (p.Y * p.outF + q.Y * q.outB) / (p.Y + q.Y)
                    avg += banks[b].pj
                }
                avg /= Double(banks.count)
                let mix = k == spec.crossAfter ? spec.crossMix : 0
                for b in banks.indices {
                    let pj = banks[b].pj + mix * (avg - banks[b].pj)
                    let nextIn = pj - banks[b].pipes[k + 1].outB
                    banks[b].pipes[k].send(banks[b].fIn, pj - banks[b].pipes[k].outF)
                    banks[b].fIn = nextIn
                }
            } else {
                for b in banks.indices {                           // the tailpipe tip
                    let outF = banks[b].pipes[k].outF
                    let low = banks[b].tip.lp(outF), back = -low * 0.88
                    var rad = (outF - low) * burble + (0.12 - held) * low
                    let flow = abs(outF - back)
                    banks[b].flow += (flow - banks[b].flow) * foDT * 6
                    let gust = 0.8 * ease * (1 - load)
                    let puff = 1 - gust + gust * min(flow / (banks[b].flow + 1e-9), 4.0)
                    banks[b].n1.a = bright
                    var nz = banks[b].n1.lp(rng.bi()); nz -= banks[b].n2.lp(nz)
                    nz *= flow * puff * 0.022 * rush * spec.exNoise
                    let inside = muteExtras || plain ? 0 : ease * (1 - loose)
                    rad += nz * (1 - inside); banks[b].fIn += nz * inside / burble
                    banks[b].pipes[k].send(banks[b].fIn, back)
                    rad = banks[b].air.lp(rad)
                    exL += rad * banks[b].panL; exR += rad * banks[b].panR
                }
            }
        }
        return (exL, exR)
    }

    /// Unburnt mixture lighting up in the hot exhaust: the pops and bangs.
    /// (C++ Engine::afterfire)
    mutating func afterfire(_ b: Int) -> Double {
        banks[b].fuel -= banks[b].fuel * foDT * (1.6 + 40 * spec.catalyst)
        if banks[b].popEnv < 0.02 {
            let unit = Vd * 1.2
            let f = banks[b].fuel / unit
            if f > 0.15 && heat > 0.12 && rng.uni() < foDT * min(f, 6.0) * 7.0 * (0.15 + spec.crackle) {
                banks[b].popAmp = min(f, 4.0) * (0.25 + rng.uni()) * unit * 55000
                banks[b].popEnv = 1; banks[b].popTail = 1; banks[b].popRise = 0
                banks[b].popTau = 0.0010 + 0.0022 * rng.uni()
                banks[b].fuel *= 0.35
            }
        }
        if banks[b].popTail <= 1e-4 { return 0 }
        banks[b].popEnv -= banks[b].popEnv * foDT / banks[b].popTau
        banks[b].popTail -= banks[b].popTail * foDT / (banks[b].popTau * 4)
        banks[b].popRise += (1 - banks[b].popRise) * foDT / 0.00012
        // The burning pocket swells, then shrinks again as it cools: a crack, not a thud.
        let swell = (banks[b].popEnv - 0.25 * banks[b].popTail) * banks[b].popRise
        return foClamp(banks[b].popAmp * 1.25 * swell, -0.25, 0.60) * (1 + 0.5 * rng.bi())
            * (0.25 + 0.75 * warm)
            * (plain || spec.kind == .rotary ? 1 : foClamp(rpm() / spec.idle - 1, 0.3, 1))
    }

    // ---- a loose flap (C++ Engine::flapSound) -----------------------------------
    // Gas pressure pushes the flap open, the pressure drops, the flap slaps
    // shut, and again. Nothing times it: the pitch comes from its tension.
    mutating func flapSound() -> Double {
        let n = foClamp(rpm() / spec.redline, 0, 1)
        tank += foDT * (thr > 0.05 ? (0.25 - tank) / 3.0 : (1 - tank) / 1.2)
        if leak > 0 { leak -= foDT } else if thr < 0.05 && rng.uni() < foDT * 0.35 { leak = 0.05 + 0.15 * rng.uni() }
        let to = sqrt(thr) * (1.3 + 1.7 * tank) * (spark ? 1 : 0.3) + (leak > 0 ? 1.25 : 0)
        push += (to - push) * foDT / (to > push ? 0.02 : 0.25)

        let tune = (50 + 45 * n) * (0.45 + 0.35 * min(push, 3.0)) * exp(30 * sway.lp(rng.bi()))   // Hz
        let w = 2 * foPI * tune, open = 0.1 * tanh(25 * max(0.0, flapX)), flow = open * sqrt(gut)
        gut = max(0.0, gut + foDT * (90 * (push - gut) - 3500 * flow))
        let shut = flapX < 0
        flapV += foDT * (w * w * (gut - flapGrip - flapX * (shut ? 4 : 1)) - w * (shut ? 1.6 : 0.25) * flapV)
        flapX += foDT * flapV
        if !shut && flapX < 0 { flapGrip = 1 + 0.22 * rng.uni() * (rng.uni() < 0.12 * (1.6 - tank) ? 2 : 1) }

        let jet = flow * (1 + 0.10 * wet.lp(rng.bi()))             // the air is turbulent
        let y = soft.lp((jet - flowWas) * foSR / 2000); flowWas = jet
        return y + 0.7 * cheeks.run(y)
    }

    // ---- valve train and block (C++ Engine::valveTicks / stepMechanical) --------
    // Starter and gear whine omitted (neutral, engine already running).
    mutating func valveTicks(_ i: Int, _ a: Double) {
        let prev = cyls[i].lastPh < 0 ? cyls[i].lastPh + 720 : cyls[i].lastPh
        if spec.kind != .fourStroke { return }
        let n = 0.25 + rpm() / spec.redline
        let loud = spec.diesel || spec.propeller || spec.plain ? n * n : n * (1 + 0.2 * n)
        if prev < spec.ivc && a >= spec.ivc { tick += loud * (0.7 + 0.5 * rng.uni()) }
        if prev < spec.evc && a >= spec.evc && prev > 90 { tick += loud * (0.5 + 0.5 * rng.uni()) }
    }
    mutating func stepMechanical(_ knock: Double) -> Double {
        let k = knockHp.hp(knock) * 2.2e-4
        // A diesel knocks almost as hard at idle as under load, and the whole block rings with it.
        var low = 1.0, knocks = k, ring = 0.0
        if spec.diesel && !plain {
            let top = 0.7 * spec.redline
            low = 1 + (max(1.0, top / max(rpm(), 0.9 * spec.idle)) - 1) * (1 - ease * (0.2 + 0.8 * thrLP))
            let f = foClamp((low - 1) / (top / spec.idle - 1), 0, 1)   // 1 at idle, 0 at high revs
            knocks *= 1 + 3 * f
            ringing = max(ringing * (1 - foDT / 0.014), abs(k))
            ring = ringLp2.lp(ringLp1.lp(rng.bi())) * ringing * 3 * f * (1 + 3 * f) * low
        }
        let ex = (knocks + tickLp.lp(tick * (0.6 + rng.bi())) * 2.0) * low
        tick -= tick * foDT * 2600
        let y = ring + res[0].run(ex) * 1.2 + res[1].run(ex) + res[2].run(ex) * 0.8
        var mech = mechLp.lp(y) * gMech * spec.mechLevel
        if muteExtras { return mech }
        if spec.pumpInjector {
            cam -= cam * foDT / 0.007
            seat -= seat * foDT / 0.0016
            let rattle = head.run(camNoise.bi() * cam)
            let tap = needle.run(camNoise.bi() * seat)
            let speed = rpm() / spec.redline
            mech *= 1 - running * (0.48 + 0.33 * turbo)
            mech += (0.30 + 1.65 * speed + 0.45 * turbo) * (2.5 * rattle + 1.16 * tap)
        }
        return mech
    }

    // ---- turbo, blow-off valve, supercharger, propeller -------------------------
    // (C++ Engine::blowerSound / propSound)
    mutating func blowerSound() -> Double {
        if muteExtras || spec.blown == .none { return 0 }
        wob += 0.0006 * (rng.bi() - wob)
        var y = 0.0
        if spec.blown == .turbo {
            let rps = (250 + 2150 * turbo) / sqrt(spec.spool)      // turbo shaft speed
            phTurbo += rps * (1 + 0.05 * wob) * foDT; phTurbo -= floor(phTurbo)
            let lvl = pow(turbo, 1.6) * (0.35 + 0.65 * thr)
            y += (sin(2 * foPI * phTurbo) * 0.55 + 0.30 * sin(4 * foPI * phTurbo)) * lvl * 0.075 * spec.whistle
            y += whLp.lp(rng.bi()) * lvl * turbo * 0.045 * spec.whistle * spec.turboHiss
            if bovT > 0 {
                bovT -= foDT
                var nz = bovLp.lp(rng.bi()); nz = bovHp.hp(nz)
                if spec.bov == .blowOff {
                    let t = 0.55 - bovT
                    y += nz * bovAmp * exp(-t * 8.5) * (1 - exp(-t * 220)) * 0.95
                } else {                                           // compressor surge: "stu-tu-tu"
                    let t = 0.95 - bovT
                    bovPhase += (27 - 15 * t) * foDT; bovPhase -= floor(bovPhase)
                    let chop = exp(-bovPhase * 5.5) * (1 - exp(-bovPhase * 60))
                    y += nz * bovAmp * chop * exp(-t * 2.6) * 1.5
                    y += sin(2 * foPI * phTurbo * 0.5) * chop * bovAmp * exp(-t * 3) * 0.10
                }
            }
        } else {
            // Meshing rotors: pitch locked to the crank, loudness follows boost.
            phBlower += omega / (2 * foPI) * 2.15 * 6 * (1 + 0.004 * wob) * foDT; phBlower -= floor(phBlower)
            let p = 2 * foPI * phBlower
            let lvl = (0.10 + 0.9 * boost / (spec.boostBar * 1e5)) * foClamp(rpm() / spec.redline * 1.5, 0, 1)
            y += (sin(p) + 0.55 * sin(2 * p + 0.7) + 0.32 * sin(3 * p + 1.9) + 0.15 * sin(4 * p)) * lvl * 0.13 * spec.whistle
        }
        return y
    }
    mutating func propSound() -> Double {
        if muteExtras { return 0 }
        let n = rpm() / spec.redline
        phProp += omega / (2 * foPI) * spec.propGear * Double(spec.propBlades) * foDT
        if phProp >= 1 { phProp -= floor(phProp); wob = 0.18 * rng.bi() }
        let w = 0.11 - 0.05 * foClamp(n, 0, 1)                     // sharper near sonic tips
        let x = (phProp - 0.5) / w, bump = -x * exp(-0.5 * x * x)
        let swish = propHp.hp(propLp.lp(rng.bi())) * (0.35 + 1.4 * exp(-0.5 * x * x))
        return (bump * (1 + wob) + swish * 1.6) * pow(foClamp(n, 0, 1.1), 2.1) * spec.propLevel * 1.3
    }
}
