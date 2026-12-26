// PortEngineLab.swift
//
// A partial, line-by-line Swift port of the gas-dynamics core of EngineLab
// (https://github.com/zolaski333/EngineLab), used under the MIT License:
//
//   MIT License
//   Copyright (c) 2026 EngineLab Contributors
//   Permission is hereby granted, free of charge, to any person obtaining a
//   copy of this software and associated documentation files (the
//   "Software"), to deal in the Software without restriction, including
//   without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to
//   permit persons to whom the Software is furnished to do so, subject to
//   the following conditions: The above copyright notice and this
//   permission notice shall be included in all copies or substantial
//   portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
//   OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
//   MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
//
// WHAT IS PORTED (formulas copied from the named EngineLab sources):
//   * 0-D conservative gas cell: 4 species (O2 / inert / fuel vapour /
//     burned products), thermally perfect Cv(T) = intercept + slope*T per
//     species, temperature as the exact root of U = a*T + b*T^2/2,
//     p = n*R*T/V, gamma = 1 + R/Cv(T)
//       <- src/physics/include/enginelab/physics/ConservativeGasSystem.hpp
//       <- src/physics/src/ConservativeGasSystem.cpp (GasCell)
//   * Exact adiabatic volume change of a closed cell
//     (a*ln(T2/T1) + b*(T2-T1) = R*ln(V1/V2), Newton-refined)
//       <- ConservativeGasSystem.cpp GasCell::setVolumeAdiabatic
//   * Isentropic restriction mass flow with choked / subsonic regimes
//       <- ConservativeGasSystem.cpp massFlowKgPerSecond
//   * Combustion reaction stoichiometry and heat release
//       <- ConservativeGasSystem.cpp reactFuel / reactFuelMoles
//   * Slider-crank piston travel and chamber volume (conventional rod)
//       <- src/physics/src/MechanicalKinematics.cpp conventionalPosition
//       <- clearanceVolumeLitres (swept / (CR - 1))
//   * Valve lift profile (raised cosine), lift->Cd flow curves,
//     intake/exhaust centreline placement, continuous VVT control lag
//       <- src/foundation/src/EngineTypes.cpp valveLiftMm,
//          valveFlowCoefficient, interpolateValveControl
//       <- src/physics/src/ValveTrainModel.cpp
//   * Effective valve area: Cd * curtain area capped at a fraction of
//     valve head area; default valve diameters from bore ratios
//       <- src/simulation/src/EngineSimulator.cpp effectiveValveAreaMm2
//       <- src/foundation/include/enginelab/foundation/ValveSizing.hpp
//   * Flame model: Metghalchi-Keck laminar speed, Poulos-Heywood residual
//     dilution, turbulent speed, geometric burned fraction pi*r^2*h / V
//       <- src/physics/src/FlamePhysicsModel.cpp
//   * 1-D finite-volume duct: conservative Euler equations, HLLC Riemann
//     flux with HLLE fallback, MUSCL reconstruction with monotonised-
//     central (MC) limiter, SSP-RK2 (Heun) time stepping with rejected-
//     substep halving, quasi-1-D area-change wall-pressure source,
//     Darcy/Haaland wall-friction source with Sutherland viscosity
//       <- src/gas-dynamics/src/FiniteVolumeDuct.cpp
//   * Open-end (tailpipe) characteristic boundary: exit-plane pressure
//     pinned to ambient, velocity from the outgoing Riemann invariant
//     u + 2c/(gamma-1), so a compression reflects as a rarefaction
//       <- src/gas-dynamics/src/ExhaustGasNetwork.cpp
//          openEndBoundaryPrimitive (outflow branch)
//   * Throttle area law: bypass + plateArea * throttle^throttleGamma
//       <- src/simulation/src/EngineSimulator.cpp
//   * Firing phase offsets: orderIndex * 720 / cylinderCount
//       <- src/foundation/src/EngineTypes.cpp makeEngine
//   * Engine / camshaft / exhaust parameters, copied value-for-value from
//     engines/*.engine.yaml and parts/camshafts.yaml, parts/exhausts.yaml,
//     parts/fuels.yaml (see each preset).
//
// WHAT IS *NOT* PORTED (EngineLab is ~8 MB of source; this is the core):
//   * Burned-gas dissociation equilibrium, end-gas knock, compression
//     ignition, two-stroke / rotary cycles, carburettor.
//   * Turbocharger / supercharger shaft dynamics, wastegate, blow-off:
//     boost is a static pressure-ratio ramp toward the yaml value only.
//   * 1-D intake runners and airbox acoustics: the intake is the 0-D
//     plenum alone. Fuel injection is a stoichiometric charge latched at
//     intake-valve closing, not the port-injection / ECU model.
//   * The exhaust *graph* solver (junctions, X-pipe crossover, turbine,
//     catalyst substrate, perforated muffler packing / Delany-Bazley
//     absorption, duct wall heat transfer): each exhaust path here is
//     per-cylinder primary ducts merging into one variable-area duct
//     (collector -> midpipe -> expansion chamber -> tailpipe). The LS3
//     graph route lengths are used, but its X-pipe coupling is not.
//   * The whole acoustic chain (AcousticExhaustNetwork, muffler / jet /
//     structural radiation, listening room, convolution IRs): the output
//     sample is a free-field monopole from the tailpipe volume-velocity
//     derivative at the yaml observer distance, soft-clipped. That
//     radiation law and the output gain are ours, not EngineLab's.
//   * Thermal model (coolant/oil), cylinder wall heat transfer,
//     transmission / vehicle / dyno, ECU, scripting, GUI, rendering.
//   * MUSCL-Hancock predictor variant of the duct residual (the network
//     path); FiniteVolumeDuct::advance's Heun form is ported instead.
//   * Valve-boundary coupling inside ExhaustGasNetwork: the exhaust valve
//     drives its primary duct through a boundary flux built from the
//     isentropic orifice mass flow (operator-split per audio sample).
//
// No sine-wave synthesis anywhere: every sample is the tailpipe state of
// the simulated gas column.

import Foundation

// MARK: - Small vector for the 4 gas species (O2, inert, fuel, burned)

/// Species order matches EngineLab's GasMixture / GasSpecies enum:
/// oxygen = 0, inert = 1, fuel = 2, burned = 3
/// (src/gas-dynamics/include/enginelab/gasdynamics/FiniteVolumeDuct.hpp).
private struct Species4 {
    var o2: Double = 0
    var inert: Double = 0
    var fuel: Double = 0
    var burned: Double = 0

    static func + (a: Species4, b: Species4) -> Species4 {
        Species4(o2: a.o2 + b.o2, inert: a.inert + b.inert,
                 fuel: a.fuel + b.fuel, burned: a.burned + b.burned)
    }
    static func - (a: Species4, b: Species4) -> Species4 {
        Species4(o2: a.o2 - b.o2, inert: a.inert - b.inert,
                 fuel: a.fuel - b.fuel, burned: a.burned - b.burned)
    }
    static func * (a: Species4, s: Double) -> Species4 {
        Species4(o2: a.o2 * s, inert: a.inert * s,
                 fuel: a.fuel * s, burned: a.burned * s)
    }
    var sum: Double { o2 + inert + fuel + burned }
    var isFinite: Bool { o2.isFinite && inert.isFinite && fuel.isFinite && burned.isFinite }
}

private func clampd(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
    min(max(v, lo), hi)
}

// MARK: - Thermally perfect species constants
// ConservativeGasSystem.hpp (GasCell statics). Cv(T) = intercept + slope*T
// in J/(mol*K), JANAF fits over 300-2600 K.

private enum GasConst {
    static let r = 8.31446261815324                       // universalGasConstant
    static let molarCv = 20.7861565454                    // 5/2 * R
    static let o2CvSlope = 0.005292
    static let inertCvSlope = 0.003980
    static let burnedCvSlope = 0.008630
    static let o2CvIntercept = molarCv - 300.0 * o2CvSlope
    static let inertCvIntercept = molarCv - 300.0 * inertCvSlope
    static let burnedCvIntercept = 29.536
    static let fuelCv = 145.0                             // fuelVapourCvJPerMolK
    static let o2MolarMass = 0.0319988                    // kg/mol
    static let inertMolarMass = 0.0280134
    static let fuelMolarMass = 0.11423                    // gasoline surrogate
    // (gasolineMolarMassKg + 12.5 * oxygenMolarMassKg) / 17.0
    static let burnedMolarMass = (0.11423 + 12.5 * 0.0319988) / 17.0
    static let gasolineEnergyJPerKg = 44_000_000.0
    static let ambientPressurePa = 101_325.0              // 101.325 kPa default
    static let ambientTemperatureK = 22.0 + 273.15        // ambientTemperatureC
}

// MARK: - 0-D conservative gas cell (GasCell, frozen-gas path)

/// Port of enginelab::GasCell without dissociation / momentum vector.
/// State: species moles + internal energy + volume; T and p are derived.
private struct GasCell {
    var moles = Species4()
    var internalEnergyJ: Double = 0
    var volumeM3: Double = 1e-4

    var totalMoles: Double { moles.sum }
    var massKg: Double {
        moles.o2 * GasConst.o2MolarMass + moles.inert * GasConst.inertMolarMass
            + moles.fuel * GasConst.fuelMolarMass + moles.burned * GasConst.burnedMolarMass
    }

    /// heatCapacityCoefficients(): U(T) = intercept*T + slope*T^2/2.
    var cvCoefficients: (intercept: Double, slope: Double) {
        (moles.o2 * GasConst.o2CvIntercept + moles.inert * GasConst.inertCvIntercept
            + moles.fuel * GasConst.fuelCv + moles.burned * GasConst.burnedCvIntercept,
         moles.o2 * GasConst.o2CvSlope + moles.inert * GasConst.inertCvSlope
            + moles.burned * GasConst.burnedCvSlope)
    }

    /// temperatureForEnergy(): positive root of a*T + b*T^2/2 = U.
    var temperatureK: Double {
        let c = cvCoefficients
        guard c.intercept > 0, internalEnergyJ > 0 else { return 0 }
        return 2.0 * internalEnergyJ
            / (c.intercept + (c.intercept * c.intercept
                              + 2.0 * c.slope * internalEnergyJ).squareRoot())
    }

    /// pressureKpa() * 1000, frozen path: p = n*R*T/V.
    var pressurePa: Double {
        let n = totalMoles
        guard n > 1e-15, volumeM3 > 1e-8 else { return 0 }
        return n * GasConst.r * temperatureK / volumeM3
    }

    /// heatCapacityRatioEffective(): gamma = 1 + R/Cv(T), clamped.
    var gamma: Double {
        let n = totalMoles
        guard n > 1e-15 else { return 1.4 }
        let c = cvCoefficients
        let cv = clampd((c.intercept + c.slope * temperatureK) / n,
                        0.5 * GasConst.molarCv, GasConst.fuelCv)
        return clampd(1.0 + GasConst.r / cv, 1.05, 1.67)
    }

    /// Specific gas constant of the mixture, J/(kg*K).
    var specificR: Double {
        let m = massKg
        guard m > 1e-15 else { return 287.05 }
        return totalMoles * GasConst.r / m
    }

    /// Mass fractions in species order (for duct boundary fluxes).
    var massFractions: Species4 {
        let m = massKg
        guard m > 1e-15 else { return Species4(o2: 0, inert: 1, fuel: 0, burned: 0) }
        return Species4(o2: moles.o2 * GasConst.o2MolarMass / m,
                        inert: moles.inert * GasConst.inertMolarMass / m,
                        fuel: moles.fuel * GasConst.fuelMolarMass / m,
                        burned: moles.burned * GasConst.burnedMolarMass / m)
    }

    /// Stagnation enthalpy per mole carried by an outflow: h = u + R*T
    /// (ConservativeGasSystem::transfer).
    var enthalpyPerMole: Double {
        let n = totalMoles
        guard n > 1e-15 else { return 0 }
        return internalEnergyJ / n + GasConst.r * temperatureK
    }

    /// initialise(): atmospheric composition 0.21 O2 / 0.79 inert by mole
    /// unless a composition is given (scaled to p*V/(R*T) moles).
    mutating func initialise(pressurePa: Double, volumeM3 newVolume: Double,
                             temperatureK: Double, composition: Species4? = nil) {
        volumeM3 = max(1e-8, newVolume)
        let p = max(10.0, pressurePa)
        let t = clampd(temperatureK, 80.0, 5000.0)
        let requested = p * volumeM3 / (GasConst.r * t)
        if let composition, composition.sum > 1e-12 {
            moles = composition * (requested / composition.sum)
        } else {
            moles = Species4(o2: requested * 0.21, inert: requested * 0.79,
                             fuel: 0, burned: 0)
        }
        let c = cvCoefficients
        internalEnergyJ = t * (c.intercept + 0.5 * c.slope * t)
    }

    /// setVolumeAdiabatic(): exact finite adiabatic volume change.
    /// a*ln(T2/T1) + b*(T2-T1) = R*ln(V1/V2), Newton from frozen-gamma guess.
    mutating func setVolumeAdiabatic(_ newVolumeM3: Double) {
        let newVolume = max(1e-8, newVolumeM3)
        if abs(newVolume - volumeM3) <= Double.ulpOfOne { return }
        let n = totalMoles
        guard n > 1e-15, internalEnergyJ > 0 else {
            volumeM3 = newVolume
            return
        }
        let c = cvCoefficients
        let a = c.intercept / n
        let b = c.slope / n
        let t1 = temperatureK
        let logRatio = log(volumeM3 / newVolume)
        var temperature = t1 * exp(GasConst.r * logRatio / (a + b * t1))
        if b != 0 {
            for _ in 0..<3 {
                let residual = a * log(temperature / t1)
                    + b * (temperature - t1) - GasConst.r * logRatio
                temperature -= residual / (a / temperature + b)
            }
        }
        internalEnergyJ = max(0.0, temperature
                              * (c.intercept + 0.5 * c.slope * temperature))
        volumeM3 = newVolume
    }

    /// injectFuelMoles().
    mutating func injectFuel(moles added: Double, temperatureK: Double = 293.15) {
        let amount = max(0.0, added)
        moles.fuel += amount
        internalEnergyJ += amount * GasConst.fuelCv
            * clampd(temperatureK, 80.0, 5000.0)
    }
}

/// massFlowKgPerSecond() from ConservativeGasSystem.cpp: isentropic
/// restriction flow, choked below the critical pressure ratio.
/// `areaM2` must already carry the discharge coefficient when the caller
/// uses effectiveValveAreaMm2 (which folds Cd in), exactly as upstream.
private func isentropicMassFlow(upstreamPa: Double, downstreamPa: Double,
                                temperatureK: Double, areaM2: Double,
                                coefficient: Double, gamma: Double,
                                specificR: Double) -> Double {
    guard upstreamPa > downstreamPa, areaM2 > 0, coefficient > 0 else { return 0 }
    let ratio = clampd(downstreamPa / upstreamPa, 0.0, 1.0)
    let critical = pow(2.0 / (gamma + 1.0), gamma / (gamma - 1.0))
    let flowFunction: Double
    if ratio <= critical {
        flowFunction = gamma.squareRoot()
            * pow(2.0 / (gamma + 1.0), (gamma + 1.0) / (2.0 * (gamma - 1.0)))
    } else {
        let term = 2.0 * gamma / (gamma - 1.0)
            * (pow(ratio, 2.0 / gamma) - pow(ratio, (gamma + 1.0) / gamma))
        flowFunction = max(0.0, term).squareRoot()
    }
    return coefficient * areaM2 * upstreamPa
        / (specificR * max(80.0, temperatureK)).squareRoot() * flowFunction
}

/// Move gas between two 0-D cells through an effective area (already
/// Cd-weighted). Direction follows the pressure gradient; the transfer
/// carries species proportionally and stagnation enthalpy per mole.
/// Returns signed mass flow (kg/s), positive from `a` to `b`.
/// (Simplified transaction of ConservativeGasSystem::flowBetweenCells:
/// no momentum vector, transfer capped at 30% of upstream moles per step
/// instead of the equilibrium bisection.)
@discardableResult
private func transferBetweenCells(_ a: inout GasCell, _ b: inout GasCell,
                                  effectiveAreaM2: Double, dt: Double) -> Double {
    guard effectiveAreaM2 > 0, dt > 0 else { return 0 }
    let pa = a.pressurePa
    let pb = b.pressurePa
    if pa == pb { return 0 }
    let forward = pa > pb
    let upstream = forward ? a : b
    let mdot = isentropicMassFlow(
        upstreamPa: max(pa, pb), downstreamPa: min(pa, pb),
        temperatureK: upstream.temperatureK, areaM2: effectiveAreaM2,
        coefficient: 1.0, gamma: upstream.gamma, specificR: upstream.specificR)
    guard mdot > 0, upstream.massKg > 1e-15 else { return 0 }
    var movedMoles = mdot * dt / (upstream.massKg / upstream.totalMoles)
    movedMoles = min(movedMoles, 0.30 * upstream.totalMoles)
    let fraction = movedMoles / upstream.totalMoles
    let movedSpecies = upstream.moles * fraction
    let movedEnergy = movedMoles * upstream.enthalpyPerMole
    if forward {
        a.moles = a.moles - movedSpecies
        a.internalEnergyJ = max(0.0, a.internalEnergyJ - movedEnergy)
        b.moles = b.moles + movedSpecies
        b.internalEnergyJ += movedEnergy
        return mdot
    } else {
        b.moles = b.moles - movedSpecies
        b.internalEnergyJ = max(0.0, b.internalEnergyJ - movedEnergy)
        a.moles = a.moles + movedSpecies
        a.internalEnergyJ += movedEnergy
        return -mdot
    }
}

// MARK: - Valve train (ValveTrainModel.cpp / EngineTypes.cpp / ValveSizing.hpp)

/// valveLiftMm(): raised-cosine lift profile.
private func valveLiftMm(phaseDeg: Double, centerlineDeg: Double,
                         durationDeg: Double, maxLiftMm: Double) -> Double {
    var wrapped = (phaseDeg - centerlineDeg).truncatingRemainder(dividingBy: 720.0)
    if wrapped > 360.0 { wrapped -= 720.0 }
    if wrapped < -360.0 { wrapped += 720.0 }
    let halfDuration = max(1.0, durationDeg * 0.5)
    if abs(wrapped) >= halfDuration { return 0 }
    let phase = (wrapped + halfDuration) / durationDeg
    return max(0.0, maxLiftMm * 0.5 * (1.0 - cos(phase * 2.0 * Double.pi)))
}

/// valveFlowCoefficient(): piecewise-linear lift -> Cd curve.
private func valveFlowCoefficient(liftMm: Double, fallback: Double,
                                  curve: [(lift: Double, cd: Double)]) -> Double {
    if curve.isEmpty { return max(0.0, fallback) }
    if liftMm <= curve[0].lift { return max(0.0, curve[0].cd) }
    if liftMm >= curve[curve.count - 1].lift {
        return max(0.0, curve[curve.count - 1].cd)
    }
    for i in 1..<curve.count where liftMm <= curve[i].lift {
        let span = max(1e-12, curve[i].lift - curve[i - 1].lift)
        let amount = clampd((liftMm - curve[i - 1].lift) / span, 0.0, 1.0)
        return max(0.0, curve[i - 1].cd + (curve[i].cd - curve[i - 1].cd) * amount)
    }
    return max(0.0, fallback)
}

/// defaultValveBoreRatio() / multiValveShare() from ValveSizing.hpp.
private func defaultValveDiameterMm(boreMm: Double, valvesPerSide: Int,
                                    intake: Bool) -> Double {
    let ratio: Double
    if valvesPerSide == 1 {
        ratio = intake ? 0.50 : 0.41
    } else {
        let pair = intake ? 0.40 : 0.34
        ratio = valvesPerSide <= 2 ? pair
            : pair * (2.0 / Double(valvesPerSide)).squareRoot()
    }
    return clampd(boreMm * ratio, 12.0, 80.0)
}

/// effectiveValveAreaMm2() from EngineSimulator.cpp: Cd * curtain area,
/// capped at maximumHeadAreaFraction of total valve head area.
/// Intake cap 0.58, exhaust cap 0.51 (or the cam's authored fraction).
private func effectiveValveAreaM2(boreMm: Double, liftMm: Double,
                                  valveCount: Int, configuredDiameterMm: Double,
                                  dischargeCoefficient: Double, intake: Bool,
                                  maximumHeadAreaFraction: Double) -> Double {
    let count = Double(clampd(Double(valveCount), 1, 4))
    let diameterMm = configuredDiameterMm > 0
        ? configuredDiameterMm
        : defaultValveDiameterMm(boreMm: boreMm, valvesPerSide: valveCount,
                                 intake: intake)
    let coefficient = max(0.0, dischargeCoefficient)
    let curtainAreaMm2 = count * Double.pi * diameterMm * max(0.0, liftMm)
    let headAreaMm2 = count * Double.pi * diameterMm * diameterMm * 0.25
    return min(coefficient * curtainAreaMm2,
               maximumHeadAreaFraction * headAreaMm2) * 1e-6
}

// MARK: - Flame model (FlamePhysicsModel.cpp)

private struct FlameEvent {
    var active = false
    var radialTravelM = 0.0
    var axialTravelM = 0.0
    var burnedFraction = 0.0
    var initialBurnableFuelMoles = 0.0
    var unburnedBurnedProductFraction = 0.0
    var lastChamberVolumeM3 = 0.0
    var efficiency = 0.97
}

/// laminarFlameSpeedMps(): Metghalchi-Keck correlation. Fuel calibration
/// is the yaml laminar speed over the 0.305 m/s reference maximum.
private func laminarFlameSpeed(equivalenceRatio: Double, temperatureK: Double,
                               pressurePa: Double, fuelLaminarMps: Double) -> Double {
    let phi = clampd(equivalenceRatio, 0.45, 1.75)
    let phiMaximum = 1.21
    let bMaximum = 0.305
    let bPhi = -0.549
    let alpha = 2.4 - 0.271 * pow(phi, 3.51)
    let beta = -0.357 + 0.14 * pow(phi, 2.77)
    let referenceSpeed = max(0.015, bMaximum + bPhi * (phi - phiMaximum) * (phi - phiMaximum))
    let temperatureRatio = clampd(temperatureK / 298.0, 0.45, 8.0)
    let pressureRatio = clampd(pressurePa / 101_325.0, 0.08, 80.0)
    let fuelCalibration = clampd(fuelLaminarMps / bMaximum, 0.25, 3.0)
    return clampd(referenceSpeed * pow(temperatureRatio, alpha)
                  * pow(pressureRatio, beta) * fuelCalibration, 0.01, 8.0)
}

/// residualDilutionFactor(): Poulos & Heywood (SAE 830334 eq. 25).
private func residualDilutionFactor(burnedProductFraction: Double) -> Double {
    // products = 17, oxygen = 12.5 for the gasoline surrogate (fuels.yaml)
    let residual = clampd(burnedProductFraction, 0.0, 1.0)
        * (17.0 + 3.7619 * 12.5) / 17.0
    let f = clampd(residual, 0.0, 0.43)
    return 1.0 - 4.062 * f + 4.706 * f * f
}

/// turbulentFlameSpeedMps().
private func turbulentFlameSpeed(equivalenceRatio: Double, temperatureK: Double,
                                 pressurePa: Double, meanPistonSpeedMps: Double,
                                 burnedGasFraction: Double,
                                 chamberTurbulenceRatio: Double,
                                 fuelLaminarMps: Double,
                                 turbulenceGain: Double) -> Double {
    let laminar = laminarFlameSpeed(equivalenceRatio: equivalenceRatio,
                                    temperatureK: temperatureK,
                                    pressurePa: pressurePa,
                                    fuelLaminarMps: fuelLaminarMps)
    let turbulence = max(0.0, meanPistonSpeedMps)
        * clampd(chamberTurbulenceRatio, 0.1, 4.0)
        * clampd(turbulenceGain, 0.0, 8.0)
    let laminarDilution = residualDilutionFactor(burnedProductFraction: burnedGasFraction)
    let turbulentDilution = pow(laminarDilution * laminarDilution, 1.0 / 3.0)
    let turbulentContribution = turbulence * 1.29
    let acousticSpeed = (1.35 * 287.05
                         * clampd(temperatureK, 250.0, 3500.0)).squareRoot()
    let maximumFlameSpeed = 0.18 * acousticSpeed
    return clampd(laminar * laminarDilution
                  + turbulentContribution * turbulentDilution,
                  laminar * 0.25, maximumFlameSpeed)
}

// MARK: - 1-D finite-volume duct (FiniteVolumeDuct.cpp)

/// ConservativeState: species mass densities, momentum density, total
/// energy density (per unit volume).
private struct ConservativeState {
    var species = Species4()          // kg/m^3
    var momentum: Double = 0          // kg/(m^2 s)
    var energy: Double = 0            // J/m^3

    static func + (a: ConservativeState, b: ConservativeState) -> ConservativeState {
        ConservativeState(species: a.species + b.species,
                          momentum: a.momentum + b.momentum,
                          energy: a.energy + b.energy)
    }
    static func - (a: ConservativeState, b: ConservativeState) -> ConservativeState {
        ConservativeState(species: a.species - b.species,
                          momentum: a.momentum - b.momentum,
                          energy: a.energy - b.energy)
    }
    func scaled(_ s: Double) -> ConservativeState {
        ConservativeState(species: species * s, momentum: momentum * s,
                          energy: energy * s)
    }
    var density: Double { species.sum }
    var isFinite: Bool { species.isFinite && momentum.isFinite && energy.isFinite }
}

/// PrimitiveState recovered from a conservative state.
private struct PrimitiveState {
    var density = 0.0
    var velocity = 0.0
    var pressure = 0.0
    var temperature = 0.0
    var gamma = 1.4
    var soundSpeed = 340.0
    var massFractions = Species4(o2: 0, inert: 1, fuel: 0, burned: 0)
}

/// EulerFlux through a unit face area, positive left-to-right.
private struct EulerFlux {
    var species = Species4()          // kg/(m^2 s)
    var momentum: Double = 0          // Pa
    var energy: Double = 0            // W/m^2
}

/// Species thermodynamics for the duct mixture: standardCombustionGas(),
/// the same Cv laws as GasCell (FiniteVolumeDuct.cpp).
private enum DuctGas {
    static let molarMass = Species4(o2: GasConst.o2MolarMass,
                                    inert: GasConst.inertMolarMass,
                                    fuel: GasConst.fuelMolarMass,
                                    burned: GasConst.burnedMolarMass)
    static let cvIntercept = Species4(o2: GasConst.o2CvIntercept,
                                      inert: GasConst.inertCvIntercept,
                                      fuel: GasConst.fuelCv,
                                      burned: GasConst.burnedCvIntercept)
    static let cvSlope = Species4(o2: GasConst.o2CvSlope,
                                  inert: GasConst.inertCvSlope,
                                  fuel: 0,
                                  burned: GasConst.burnedCvSlope)

    /// conservativeFromPressureTemperature() for dry air
    /// (GasComposition::dryAir mass fractions from 0.21/0.79 mole split),
    /// or for a given mass-fraction composition.
    static func conservative(pressurePa: Double, temperatureK: Double,
                             velocity: Double = 0,
                             massFractions: Species4? = nil) -> ConservativeState {
        let fractions: Species4
        if let massFractions {
            fractions = massFractions
        } else {
            let o2Mass = 0.21 * GasConst.o2MolarMass
            let inertMass = 0.79 * GasConst.inertMolarMass
            fractions = Species4(o2: o2Mass / (o2Mass + inertMass),
                                 inert: inertMass / (o2Mass + inertMass),
                                 fuel: 0, burned: 0)
        }
        let molesPerKg = fractions.o2 / molarMass.o2 + fractions.inert / molarMass.inert
            + fractions.fuel / molarMass.fuel + fractions.burned / molarMass.burned
        let density = pressurePa / (molesPerKg * GasConst.r * temperatureK)
        let species = fractions * density
        // Internal energy density: T * (a + b*T/2) summed over species.
        let a = species.o2 / molarMass.o2 * cvIntercept.o2
            + species.inert / molarMass.inert * cvIntercept.inert
            + species.fuel / molarMass.fuel * cvIntercept.fuel
            + species.burned / molarMass.burned * cvIntercept.burned
        let b = species.o2 / molarMass.o2 * cvSlope.o2
            + species.inert / molarMass.inert * cvSlope.inert
            + species.burned / molarMass.burned * cvSlope.burned
        let internalEnergy = temperatureK * (a + 0.5 * b * temperatureK)
        return ConservativeState(
            species: species,
            momentum: density * velocity,
            energy: internalEnergy + 0.5 * density * velocity * velocity)
    }

    /// recoverPrimitive(): exact thermally-perfect temperature root.
    static func primitive(_ state: ConservativeState) -> PrimitiveState? {
        let density = state.density
        guard density > 1e-12, state.isFinite,
              state.species.o2 >= 0, state.species.inert >= 0,
              state.species.fuel >= 0, state.species.burned >= 0 else { return nil }
        let molarDensity = state.species.o2 / molarMass.o2
            + state.species.inert / molarMass.inert
            + state.species.fuel / molarMass.fuel
            + state.species.burned / molarMass.burned
        let a = state.species.o2 / molarMass.o2 * cvIntercept.o2
            + state.species.inert / molarMass.inert * cvIntercept.inert
            + state.species.fuel / molarMass.fuel * cvIntercept.fuel
            + state.species.burned / molarMass.burned * cvIntercept.burned
        let b = state.species.o2 / molarMass.o2 * cvSlope.o2
            + state.species.inert / molarMass.inert * cvSlope.inert
            + state.species.burned / molarMass.burned * cvSlope.burned
        guard molarDensity > 0, a > 0 else { return nil }
        let velocity = state.momentum / density
        let internalEnergy = state.energy - 0.5 * density * velocity * velocity
        guard internalEnergy > 1e-9 else { return nil }
        let temperature = 2.0 * internalEnergy
            / (a + (a * a + 2.0 * b * internalEnergy).squareRoot())
        let pressure = molarDensity * GasConst.r * temperature
        let gamma = 1.0 + molarDensity * GasConst.r / (a + b * temperature)
        let soundSpeedSquared = gamma * pressure / density
        guard temperature > 0, pressure > 0, gamma > 1, soundSpeedSquared > 0
        else { return nil }
        return PrimitiveState(
            density: density, velocity: velocity, pressure: pressure,
            temperature: temperature, gamma: gamma,
            soundSpeed: soundSpeedSquared.squareRoot(),
            massFractions: state.species * (1.0 / density))
    }

    /// physicalFluxPrepared().
    static func physicalFlux(_ state: ConservativeState,
                             _ primitive: PrimitiveState) -> EulerFlux {
        EulerFlux(species: state.species * primitive.velocity,
                  momentum: state.momentum * primitive.velocity + primitive.pressure,
                  energy: (state.energy + primitive.pressure) * primitive.velocity)
    }

    /// hlleFlux() safety fallback.
    static func hlleFlux(left: ConservativeState, right: ConservativeState,
                         lp: PrimitiveState, rp: PrimitiveState,
                         leftFlux: EulerFlux, rightFlux: EulerFlux) -> EulerFlux {
        let leftWave = min(lp.velocity - lp.soundSpeed, rp.velocity - rp.soundSpeed)
        let rightWave = max(lp.velocity + lp.soundSpeed, rp.velocity + rp.soundSpeed)
        if leftWave >= 0 { return leftFlux }
        if rightWave <= 0 { return rightFlux }
        let denominator = rightWave - leftWave
        guard denominator > 1e-12 else {
            return EulerFlux(
                species: (leftFlux.species + rightFlux.species) * 0.5,
                momentum: 0.5 * (leftFlux.momentum + rightFlux.momentum),
                energy: 0.5 * (leftFlux.energy + rightFlux.energy))
        }
        let species = (rightFlux.species * 0
                       + leftFlux.species * rightWave
                       - rightFlux.species * leftWave
                       + (right.species - left.species) * (leftWave * rightWave))
            * (1.0 / denominator)
        return EulerFlux(
            species: species,
            momentum: (rightWave * leftFlux.momentum - leftWave * rightFlux.momentum
                       + leftWave * rightWave * (right.momentum - left.momentum))
                / denominator,
            energy: (rightWave * leftFlux.energy - leftWave * rightFlux.energy
                     + leftWave * rightWave * (right.energy - left.energy))
                / denominator)
    }

    /// riemannFluxPrepared(): HLLC contact-resolving flux.
    static func riemannFlux(left: ConservativeState, lp: PrimitiveState,
                            right: ConservativeState, rp: PrimitiveState) -> EulerFlux {
        let leftFlux = physicalFlux(left, lp)
        let rightFlux = physicalFlux(right, rp)
        let leftWave = min(lp.velocity - lp.soundSpeed, rp.velocity - rp.soundSpeed)
        let rightWave = max(lp.velocity + lp.soundSpeed, rp.velocity + rp.soundSpeed)
        if leftWave >= 0 { return leftFlux }
        if rightWave <= 0 { return rightFlux }
        let denominator = lp.density * (leftWave - lp.velocity)
            - rp.density * (rightWave - rp.velocity)
        guard abs(denominator) > 1e-12, denominator.isFinite else {
            return hlleFlux(left: left, right: right, lp: lp, rp: rp,
                            leftFlux: leftFlux, rightFlux: rightFlux)
        }
        let contactWave = (rp.pressure - lp.pressure
                           + lp.density * lp.velocity * (leftWave - lp.velocity)
                           - rp.density * rp.velocity * (rightWave - rp.velocity))
            / denominator
        let leftStarPressure = lp.pressure
            + lp.density * (leftWave - lp.velocity) * (contactWave - lp.velocity)
        let rightStarPressure = rp.pressure
            + rp.density * (rightWave - rp.velocity) * (contactWave - rp.velocity)
        let starPressure = 0.5 * (leftStarPressure + rightStarPressure)
        guard contactWave.isFinite, starPressure.isFinite, starPressure > 0 else {
            return hlleFlux(left: left, right: right, lp: lp, rp: rp,
                            leftFlux: leftFlux, rightFlux: rightFlux)
        }
        func starState(_ state: ConservativeState, _ p: PrimitiveState,
                       outerWave: Double) -> ConservativeState? {
            let starDenominator = outerWave - contactWave
            guard abs(starDenominator) > 1e-12 else { return nil }
            let scale = (outerWave - p.velocity) / starDenominator
            guard scale > 0, scale.isFinite else { return nil }
            return ConservativeState(
                species: state.species * scale,
                momentum: p.density * scale * contactWave,
                energy: ((outerWave - p.velocity) * state.energy
                         - p.pressure * p.velocity
                         + starPressure * contactWave) / starDenominator)
        }
        func fluxDifference(_ flux: EulerFlux, _ first: ConservativeState,
                            _ second: ConservativeState,
                            waveSpeed: Double) -> EulerFlux {
            EulerFlux(species: flux.species
                        + (first.species - second.species) * waveSpeed,
                      momentum: flux.momentum
                        + waveSpeed * (first.momentum - second.momentum),
                      energy: flux.energy
                        + waveSpeed * (first.energy - second.energy))
        }
        if contactWave >= 0 {
            if let star = starState(left, lp, outerWave: leftWave),
               primitive(star) != nil {
                return fluxDifference(leftFlux, star, left, waveSpeed: leftWave)
            }
        } else {
            if let star = starState(right, rp, outerWave: rightWave),
               primitive(star) != nil {
                return fluxDifference(rightFlux, star, right, waveSpeed: rightWave)
            }
        }
        return hlleFlux(left: left, right: right, lp: lp, rp: rp,
                        leftFlux: leftFlux, rightFlux: rightFlux)
    }
}

/// minmod() and monotonisedCentralSlope() (MC limiter, bias 1.5).
private func minmod(_ a: Double, _ b: Double, _ c: Double) -> Double {
    if a > 0 && b > 0 && c > 0 { return min(min(a, b), c) }
    if a < 0 && b < 0 && c < 0 { return max(max(a, b), c) }
    return 0
}

private func mcSlope(previous: ConservativeState, current: ConservativeState,
                     next: ConservativeState) -> ConservativeState {
    let backward = current - previous
    let centred = next - previous
    let forward = next - current
    func limit(_ back: Double, _ cent: Double, _ fwd: Double) -> Double {
        minmod(1.5 * back, 0.5 * cent, 1.5 * fwd)
    }
    return ConservativeState(
        species: Species4(
            o2: limit(backward.species.o2, centred.species.o2, forward.species.o2),
            inert: limit(backward.species.inert, centred.species.inert, forward.species.inert),
            fuel: limit(backward.species.fuel, centred.species.fuel, forward.species.fuel),
            burned: limit(backward.species.burned, centred.species.burned, forward.species.burned)),
        momentum: limit(backward.momentum, centred.momentum, forward.momentum),
        energy: limit(backward.energy, centred.energy, forward.energy))
}

/// One variable-area duct: a chain of segments, each subdivided into
/// finite-volume cells. Face areas step at segment junctions; the
/// quasi-1-D wall-pressure source p*(A_right - A_left)/V is applied
/// exactly as in FiniteVolumeDuct::computeResidual.
private struct Duct {
    var cells: [ConservativeState]
    var faceAreas: [Double]        // count + 1
    var cellVolumes: [Double]
    var cellDiameters: [Double]
    var cellLengths: [Double]
    var localLossPerCell: [Double] // concentrated loss K spread over segment
    // 2.3.0 零分配 scratch：residual/advance 每采样复用，不再新建数组。
    // LS3 有 58 格、10 条管，旧版每采样约 160 次数组分配/拷贝，音频回调
    // 超时被系统丢缓冲 = 实测没声音。数值与旧版逐位相同，只是存储复用。
    var scratchPrimitives: [PrimitiveState]
    var scratchReconLeft: [ConservativeState]
    var scratchReconRight: [ConservativeState]
    var scratchReconLeftP: [PrimitiveState]
    var scratchReconRightP: [PrimitiveState]
    var scratchFaceFluxes: [EulerFlux]
    var scratchResult: [ConservativeState]
    var scratchStage: [ConservativeState]
    var scratchCandidate: [ConservativeState]

    init(segments: [(lengthM: Double, diameterM: Double, localLoss: Double)],
         initialState: ConservativeState, targetCellLengthM: Double = 0.18) {
        var cells: [ConservativeState] = []
        var faceAreas: [Double] = []
        var volumes: [Double] = []
        var diameters: [Double] = []
        var lengths: [Double] = []
        var losses: [Double] = []
        for segment in segments where segment.lengthM > 0.001 {
            let count = max(1, Int((segment.lengthM / targetCellLengthM).rounded()))
            let dx = segment.lengthM / Double(count)
            let area = Double.pi * segment.diameterM * segment.diameterM * 0.25
            for _ in 0..<count {
                if faceAreas.isEmpty { faceAreas.append(area) }
                faceAreas.append(area)
                cells.append(initialState)
                volumes.append(area * dx)
                diameters.append(segment.diameterM)
                lengths.append(dx)
                losses.append(segment.localLoss / Double(count))
            }
        }
        if cells.isEmpty {  // degenerate guard, should not happen
            let area = Double.pi * 0.05 * 0.05 * 0.25
            cells = [initialState]
            faceAreas = [area, area]
            volumes = [area * 0.1]
            diameters = [0.05]
            lengths = [0.1]
            losses = [0]
        }
        self.cells = cells
        self.faceAreas = faceAreas
        self.cellVolumes = volumes
        self.cellDiameters = diameters
        self.cellLengths = lengths
        self.localLossPerCell = losses
        self.scratchPrimitives = [PrimitiveState](repeating: PrimitiveState(), count: cells.count)
        self.scratchReconLeft = cells
        self.scratchReconRight = cells
        self.scratchReconLeftP = self.scratchPrimitives
        self.scratchReconRightP = self.scratchPrimitives
        self.scratchFaceFluxes = [EulerFlux](repeating: EulerFlux(), count: cells.count + 1)
        self.scratchResult = cells
        self.scratchStage = cells
        self.scratchCandidate = cells
    }

    var inletArea: Double { faceAreas[0] }
    var outletArea: Double { faceAreas[faceAreas.count - 1] }
    var firstPrimitive: PrimitiveState? { DuctGas.primitive(cells[0]) }
    var lastPrimitive: PrimitiveState? { DuctGas.primitive(cells[cells.count - 1]) }

    /// Wall-friction source term (prepareStateCache): Sutherland
    /// viscosity, laminar 64/Re, Haaland turbulent friction factor.
    private func frictionSource(index: Int, primitive: PrimitiveState) -> Double {
        guard abs(primitive.velocity) > 1e-9 else { return 0 }
        let referenceViscosity = 1.716e-5
        let referenceTemperature = 273.15
        let sutherland = 110.4
        let temperatureRatio = primitive.temperature / referenceTemperature
        let viscosity = referenceViscosity * temperatureRatio
            * temperatureRatio.squareRoot()
            * (referenceTemperature + sutherland)
            / (primitive.temperature + sutherland)
        let diameter = cellDiameters[index]
        let reynolds = primitive.density * abs(primitive.velocity) * diameter
            / max(1e-12, viscosity)
        var frictionFactor = 0.0
        if reynolds > 1.0 {
            if reynolds < 2300.0 {
                frictionFactor = 64.0 / reynolds
            } else {
                // absoluteRoughnessM default 1.5e-6 (DuctGeometry)
                let roughnessTerm = pow(1.5e-6 / diameter / 3.7, 1.11)
                let inverseRoot = -1.8 * log10(roughnessTerm + 6.9 / reynolds)
                frictionFactor = 1.0 / (inverseRoot * inverseRoot)
            }
        }
        let lossGradient = frictionFactor / diameter
            + localLossPerCell[index] / cellLengths[index]
        return -0.5 * lossGradient * primitive.density
            * primitive.velocity * abs(primitive.velocity)
    }

    /// computeResidual() with externally supplied boundary fluxes
    /// (ExhaustGasNetwork owns the endpoints in the original too).
    /// 结果写进 scratchResult；任一格非法返回 false（调用方减半步长重试）。
    private mutating func residual(states: [ConservativeState],
                                   leftFlux: EulerFlux,
                                   rightFlux: EulerFlux) -> Bool {
        let count = states.count
        for i in 0..<count {
            guard let p = DuctGas.primitive(states[i]) else { return false }
            scratchPrimitives[i] = p
        }
        // MUSCL reconstruction with MC slopes; end cells zero slope.
        for i in 0..<count {
            scratchReconLeft[i] = states[i]
            scratchReconRight[i] = states[i]
            scratchReconLeftP[i] = scratchPrimitives[i]
            scratchReconRightP[i] = scratchPrimitives[i]
        }
        if count > 2 {
            for i in 1..<(count - 1) {
                let slope = mcSlope(previous: states[i - 1], current: states[i],
                                    next: states[i + 1])
                let left = states[i] - slope.scaled(0.5)
                if let p = DuctGas.primitive(left) {
                    scratchReconLeft[i] = left
                    scratchReconLeftP[i] = p
                }
                let right = states[i] + slope.scaled(0.5)
                if let p = DuctGas.primitive(right) {
                    scratchReconRight[i] = right
                    scratchReconRightP[i] = p
                }
            }
        }
        scratchFaceFluxes[0] = leftFlux
        for face in 1..<count {
            scratchFaceFluxes[face] = DuctGas.riemannFlux(
                left: scratchReconRight[face - 1], lp: scratchReconRightP[face - 1],
                right: scratchReconLeft[face], rp: scratchReconLeftP[face])
        }
        scratchFaceFluxes[count] = rightFlux

        for i in 0..<count {
            let leftArea = faceAreas[i]
            let rightArea = faceAreas[i + 1]
            let inverseVolume = 1.0 / cellVolumes[i]
            let species = (scratchFaceFluxes[i].species * leftArea
                           - scratchFaceFluxes[i + 1].species * rightArea) * inverseVolume
            var momentum = -inverseVolume
                * (rightArea * scratchFaceFluxes[i + 1].momentum
                   - leftArea * scratchFaceFluxes[i].momentum)
                + scratchPrimitives[i].pressure * (rightArea - leftArea) * inverseVolume
            momentum += frictionSource(index: i, primitive: scratchPrimitives[i])
            let energy = -inverseVolume
                * (rightArea * scratchFaceFluxes[i + 1].energy
                   - leftArea * scratchFaceFluxes[i].energy)
            scratchResult[i] = ConservativeState(species: species,
                                                 momentum: momentum, energy: energy)
        }
        return true
    }

    /// FiniteVolumeDuct::advance(): SSP-RK2 (Heun) with rejected-substep
    /// halving. Boundary fluxes are held fixed over the step
    /// (operator splitting at audio rate; CFL number here is ~0.1).
    mutating func advance(dt: Double, leftFlux: EulerFlux, rightFlux: EulerFlux) {
        advance(dt: dt, leftFlux: leftFlux, rightFlux: rightFlux, depth: 0)
    }

    private mutating func advance(dt: Double, leftFlux: EulerFlux,
                                  rightFlux: EulerFlux, depth: Int) {
        guard dt > 0, depth < 6 else { return }
        // scratch 在递归重试间复用是安全的：重试返回后外层不再用旧 scratch。
        // 快照用后立即释放，否则与 cells/scratchStage 共享缓冲，
        // 递归或写回时触发 COW 整数组拷贝，零分配改造就白做了。
        var cellsSnapshot: [ConservativeState]? = cells
        let firstOK = residual(states: cellsSnapshot!, leftFlux: leftFlux,
                               rightFlux: rightFlux)
        cellsSnapshot = nil
        guard firstOK else {
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            return
        }
        for i in cells.indices { scratchStage[i] = cells[i] + scratchResult[i].scaled(dt) }
        var stageSnapshot: [ConservativeState]? = scratchStage
        let stageOK = residual(states: stageSnapshot!, leftFlux: leftFlux,
                               rightFlux: rightFlux)
        stageSnapshot = nil
        guard stageOK else {
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            return
        }
        for i in cells.indices {
            let forwardEuler = scratchStage[i] + scratchResult[i].scaled(dt)
            scratchCandidate[i] = cells[i] + (forwardEuler - cells[i]).scaled(0.5)
        }
        // 索引循环而非迭代器：迭代器会持有 scratchCandidate 缓冲，
        // 递归写它时触发 COW 拷贝。数值与旧版逐位相同。
        var candidateBad = false
        for i in scratchCandidate.indices where DuctGas.primitive(scratchCandidate[i]) == nil {
            candidateBad = true
            break
        }
        if candidateBad {
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            advance(dt: dt * 0.5, leftFlux: leftFlux, rightFlux: rightFlux,
                    depth: depth + 1)
            return
        }
        for i in cells.indices { cells[i] = scratchCandidate[i] }
    }
}

/// openEndBoundaryPrimitive() outflow branch (ExhaustGasNetwork.cpp):
/// exit pressure pinned to ambient, density isentropic along the
/// interior entropy, velocity from u + 2c/(gamma-1) invariant.
/// Backflow uses the ambient reservoir state as ghost (the original's
/// Newton inflow matching is not ported).
private func openEndBoundary(interior: PrimitiveState)
    -> (ghost: ConservativeState, exitVelocity: Double) {
    let ambient = DuctGas.conservative(pressurePa: GasConst.ambientPressurePa,
                                       temperatureK: GasConst.ambientTemperatureK)
    guard interior.velocity < interior.soundSpeed else {
        // Sonic outflow: interior state stands unchanged.
        let state = DuctGas.conservative(
            pressurePa: interior.pressure, temperatureK: interior.temperature,
            velocity: interior.velocity, massFractions: interior.massFractions)
        return (state, interior.velocity)
    }
    let gamma = interior.gamma
    let boundaryDensity = interior.density
        * pow(GasConst.ambientPressurePa / interior.pressure, 1.0 / gamma)
    let boundarySoundSpeed = (gamma * GasConst.ambientPressurePa
                              / boundaryDensity).squareRoot()
    let boundaryVelocity = interior.velocity
        + 2.0 * (interior.soundSpeed - boundarySoundSpeed) / (gamma - 1.0)
    if boundaryVelocity < 0 {
        return (ambient, boundaryVelocity)
    }
    // Temperature from p = rho * R_specific * T on the interior mixture.
    let molesPerKg = interior.massFractions.o2 / GasConst.o2MolarMass
        + interior.massFractions.inert / GasConst.inertMolarMass
        + interior.massFractions.fuel / GasConst.fuelMolarMass
        + interior.massFractions.burned / GasConst.burnedMolarMass
    let boundaryTemperature = GasConst.ambientPressurePa
        / (boundaryDensity * molesPerKg * GasConst.r)
    let ghost = DuctGas.conservative(
        pressurePa: GasConst.ambientPressurePa,
        temperatureK: boundaryTemperature, velocity: boundaryVelocity,
        massFractions: interior.massFractions)
    return (ghost, boundaryVelocity)
}

// MARK: - Presets (engines/*.engine.yaml + parts/*.yaml, values copied)

public struct PortEngineLabPreset {
    public let name: String
    public let cylinderCount: Int
    public let firingOrder: [Int]
    public let boreMm: Double
    public let strokeMm: Double
    public let connectingRodMm: Double
    public let compressionRatio: Double
    public let idleRpm: Double
    public let redlineRpm: Double
    // Valves per side / configured diameters (0 = ValveSizing default)
    let intakeValveCount: Int
    let exhaustValveCount: Int
    let intakeValveDiameterMm: Double
    let exhaustValveDiameterMm: Double
    // Camshaft (parts/camshafts.yaml)
    let intakeDurationDeg: Double
    let exhaustDurationDeg: Double
    let intakeLiftMm: Double
    let exhaustLiftMm: Double
    let intakeCenterlineDeg: Double
    let exhaustCenterlineDeg: Double
    let intakeFlowCurve: [(lift: Double, cd: Double)]
    let exhaustFlowCurve: [(lift: Double, cd: Double)]
    let exhaustPortHeadAreaFraction: Double   // 0 -> 0.51 production figure
    // Variable profile (VTEC) + continuous control, where authored
    let variableProfile: Bool
    let switchRpm: Double
    let switchThrottle: Double
    let highIntakeDurationDeg: Double
    let highExhaustDurationDeg: Double
    let highIntakeLiftMm: Double
    let highExhaustLiftMm: Double
    let continuousControl: [(rpm: Double, load: Double, intakeAdvance: Double,
                             exhaustAdvance: Double, liftMultiplier: Double)]
    // Intake (engine yaml intake:)
    let plenumVolumeL: Double
    let throttleDiameterMm: Double
    let throttleDischargeCoefficient: Double
    let idleBypassAreaMm2: Double
    let throttleGamma: Double
    // Ignition timing curve (engine yaml ignition.timing_curve)
    let timingCurve: [(rpm: Double, advanceDeg: Double)]
    // Forced induction (static ramp only; shaft dynamics not ported)
    let boostPressureRatio: Double            // 1 = naturally aspirated
    let fullBoostRpm: Double
    let chargeTemperatureRiseC: Double
    // Exhaust (parts/exhausts.yaml scalar geometry, or LS3 graph route)
    let primaryLengthMm: Double
    let primaryDiameterMm: Double
    let collectorDiameterMm: Double
    let downstreamSegments: [(lengthMm: Double, diameterMm: Double)]
    let mufflerRestriction: Double
    let outletDiameterMm: Double
    /// Cylinder ids (1-based) per exhaust path; one path = single system.
    let exhaustPaths: [[Int]]
    let observerDistanceM: Double
    let chamberTurbulenceRatio: Double
    let fuelLaminarMps: Double
    let fuelTurbulenceGain: Double
    let fuelLowerHeatingValueJPerKg: Double
}

public struct PortEngineLabSynth {
    public static let presets: [PortEngineLabPreset] = [
        // engines/01_honda_k20a_like.engine.yaml, camshafts sport_na,
        // exhausts equal_length_header, fuels premium_gasoline_98.
        PortEngineLabPreset(
            name: "K20A-like 2.0 I4 VTEC", cylinderCount: 4,
            firingOrder: [1, 3, 4, 2], boreMm: 86.0, strokeMm: 86.0,
            connectingRodMm: 139.0, compressionRatio: 11.5,
            idleRpm: 950, redlineRpm: 8600,
            intakeValveCount: 2, exhaustValveCount: 2,
            intakeValveDiameterMm: 0, exhaustValveDiameterMm: 0,
            intakeDurationDeg: 268, exhaustDurationDeg: 264,
            intakeLiftMm: 12.2, exhaustLiftMm: 11.8,
            intakeCenterlineDeg: 108, exhaustCenterlineDeg: 110,
            intakeFlowCurve: [(0, 0), (2.0, 0.34), (5.0, 0.55), (9.0, 0.68), (13.2, 0.72)],
            exhaustFlowCurve: [(0, 0), (2.0, 0.31), (6.0, 0.57), (12.4, 0.69)],
            exhaustPortHeadAreaFraction: 0,
            variableProfile: true, switchRpm: 5800, switchThrottle: 0.55,
            highIntakeDurationDeg: 292, highExhaustDurationDeg: 286,
            highIntakeLiftMm: 13.2, highExhaustLiftMm: 12.4,
            continuousControl: [(900, 0.15, 0, 0, 0.88), (3000, 0.55, 18, 6, 0.98),
                                (6000, 1.0, 28, 12, 1.10), (8500, 1.0, 12, 5, 1.16)],
            plenumVolumeL: 2.6, throttleDiameterMm: 64,
            throttleDischargeCoefficient: 0.84, idleBypassAreaMm2: 24,
            throttleGamma: 1.35,
            timingCurve: [(0, 8), (1200, 13), (3500, 29), (6200, 34), (8700, 27)],
            boostPressureRatio: 1, fullBoostRpm: 0, chargeTemperatureRiseC: 0,
            primaryLengthMm: 760, primaryDiameterMm: 45, collectorDiameterMm: 63,
            downstreamSegments: [(120, 63), (2200, 63), (300, 114), (180, 70)],
            mufflerRestriction: 0.25, outletDiameterMm: 70,
            exhaustPaths: [[1, 2, 3, 4]], observerDistanceM: 4.0,
            chamberTurbulenceRatio: 1.0, fuelLaminarMps: 0.39,
            fuelTurbulenceGain: 1.60, fuelLowerHeatingValueJPerKg: 43_200_000),
        // engines/02_toyota_2jz_gte_like.engine.yaml, camshafts
        // toyota_2jz_gte, exhausts turbo_downpipe. Fuel: engine default
        // (43.0 MJ/kg, laminar 0.38, gain 1.55 from EngineTypes.hpp).
        PortEngineLabPreset(
            name: "2JZ-GTE-like 3.0 I6 Turbo", cylinderCount: 6,
            firingOrder: [1, 5, 3, 6, 2, 4], boreMm: 86.0, strokeMm: 86.0,
            connectingRodMm: 142.0, compressionRatio: 8.7,
            idleRpm: 760, redlineRpm: 7200,
            intakeValveCount: 2, exhaustValveCount: 2,
            intakeValveDiameterMm: 33.5, exhaustValveDiameterMm: 29.0,
            intakeDurationDeg: 233, exhaustDurationDeg: 233,
            intakeLiftMm: 8.25, exhaustLiftMm: 8.25,
            intakeCenterlineDeg: 112, exhaustCenterlineDeg: 116,
            intakeFlowCurve: [(0, 0), (1.27, 0.737), (2.54, 0.753), (3.81, 0.753),
                              (5.08, 0.688), (6.35, 0.622), (7.62, 0.560), (10.16, 0.461)],
            exhaustFlowCurve: [(0, 0), (1.27, 0.700), (2.54, 0.709), (3.81, 0.668),
                               (5.08, 0.577), (6.35, 0.514), (7.62, 0.447), (10.16, 0.357)],
            exhaustPortHeadAreaFraction: 0,
            variableProfile: false, switchRpm: 0, switchThrottle: 0,
            highIntakeDurationDeg: 0, highExhaustDurationDeg: 0,
            highIntakeLiftMm: 0, highExhaustLiftMm: 0,
            continuousControl: [],
            plenumVolumeL: 4.2, throttleDiameterMm: 74,
            throttleDischargeCoefficient: 0.72, idleBypassAreaMm2: 33,
            throttleGamma: 1.45,
            timingCurve: [(0, 7), (1200, 12), (2400, 18), (3600, 15),
                          (5200, 18), (7000, 16)],
            boostPressureRatio: 1.92, fullBoostRpm: 3600,
            chargeTemperatureRiseC: 42,
            primaryLengthMm: 430, primaryDiameterMm: 40, collectorDiameterMm: 64,
            downstreamSegments: [(120, 64), (2200, 64), (470, 132), (180, 76)],
            mufflerRestriction: 0.46, outletDiameterMm: 76,
            exhaustPaths: [[1, 2, 3, 4, 5, 6]], observerDistanceM: 5.0,
            chamberTurbulenceRatio: 1.0, fuelLaminarMps: 0.38,
            fuelTurbulenceGain: 1.55, fuelLowerHeatingValueJPerKg: 43_000_000),
        // engines/03_gm_ls3_like.engine.yaml, camshafts gm_ls3. Exhaust
        // route lengths/diameters from the yaml graph (merge 620/76,
        // 140/80, 1070/80, muffler 400 long, 6.3 L -> 142 mm chamber,
        // outlet 80/82); X-pipe coupling not ported, banks separate.
        PortEngineLabPreset(
            name: "LS3-like 6.2 Crossplane V8", cylinderCount: 8,
            firingOrder: [1, 8, 7, 2, 6, 5, 4, 3], boreMm: 103.25,
            strokeMm: 92.0, connectingRodMm: 155.0, compressionRatio: 10.7,
            idleRpm: 720, redlineRpm: 6600,
            intakeValveCount: 1, exhaustValveCount: 1,
            intakeValveDiameterMm: 55.0, exhaustValveDiameterMm: 40.4,
            intakeDurationDeg: 254, exhaustDurationDeg: 260,
            intakeLiftMm: 14.0, exhaustLiftMm: 13.3,
            intakeCenterlineDeg: 117, exhaustCenterlineDeg: 117,
            intakeFlowCurve: [(0, 0), (2.54, 0.70), (5.08, 0.78), (7.62, 0.68),
                              (10.16, 0.69), (12.7, 0.565), (15.24, 0.53)],
            exhaustFlowCurve: [(0, 0), (2.54, 0.72), (5.08, 0.81), (7.62, 0.67),
                               (10.16, 0.62), (12.7, 0.52), (15.24, 0.43)],
            exhaustPortHeadAreaFraction: 0.65,
            variableProfile: false, switchRpm: 0, switchThrottle: 0,
            highIntakeDurationDeg: 0, highExhaustDurationDeg: 0,
            highIntakeLiftMm: 0, highExhaustLiftMm: 0,
            continuousControl: [],
            plenumVolumeL: 6.0, throttleDiameterMm: 90,
            throttleDischargeCoefficient: 0.72, idleBypassAreaMm2: 60,
            throttleGamma: 1.35,
            timingCurve: [(0, 8), (1200, 14), (2500, 22), (4200, 27),
                          (5800, 33), (6700, 30)],
            boostPressureRatio: 1, fullBoostRpm: 0, chargeTemperatureRiseC: 0,
            primaryLengthMm: 690, primaryDiameterMm: 48, collectorDiameterMm: 76,
            downstreamSegments: [(620, 76), (140, 80), (1070, 80),
                                 (400, 142), (80, 82)],
            mufflerRestriction: 0.30, outletDiameterMm: 82,
            exhaustPaths: [[1, 3, 5, 7], [2, 4, 6, 8]],
            observerDistanceM: 4.0,
            chamberTurbulenceRatio: 1.0, fuelLaminarMps: 0.38,
            fuelTurbulenceGain: 1.55, fuelLowerHeatingValueJPerKg: 43_000_000),
        // engines/04_subaru_ej25_like.engine.yaml, camshafts turbo_street,
        // exhausts compact_sport, combustion_calibration turbulence 1.68.
        PortEngineLabPreset(
            name: "EJ25-like 2.5 Flat-4 Turbo", cylinderCount: 4,
            firingOrder: [1, 3, 2, 4], boreMm: 99.5, strokeMm: 79.0,
            connectingRodMm: 130.5, compressionRatio: 8.4,
            idleRpm: 820, redlineRpm: 6800,
            intakeValveCount: 2, exhaustValveCount: 2,
            intakeValveDiameterMm: 0, exhaustValveDiameterMm: 0,
            intakeDurationDeg: 248, exhaustDurationDeg: 244,
            intakeLiftMm: 10.4, exhaustLiftMm: 9.8,
            intakeCenterlineDeg: 112, exhaustCenterlineDeg: 116,
            intakeFlowCurve: [(0, 0), (3.0, 0.42), (7.0, 0.61), (10.4, 0.68)],
            exhaustFlowCurve: [(0, 0), (3.0, 0.40), (7.0, 0.60), (9.8, 0.66)],
            exhaustPortHeadAreaFraction: 0,
            variableProfile: false, switchRpm: 0, switchThrottle: 0,
            highIntakeDurationDeg: 0, highExhaustDurationDeg: 0,
            highIntakeLiftMm: 0, highExhaustLiftMm: 0,
            continuousControl: [],
            plenumVolumeL: 3.2, throttleDiameterMm: 65,
            throttleDischargeCoefficient: 0.72, idleBypassAreaMm2: 40,
            throttleGamma: 1.50,
            timingCurve: [(0, 7), (1200, 12), (2400, 16), (3400, 15),
                          (5200, 20), (6800, 18)],
            boostPressureRatio: 2.10, fullBoostRpm: 3000,
            chargeTemperatureRiseC: 46,
            primaryLengthMm: 520, primaryDiameterMm: 42, collectorDiameterMm: 58,
            downstreamSegments: [(120, 58), (2200, 58), (330, 112), (180, 63)],
            mufflerRestriction: 0.34, outletDiameterMm: 63,
            exhaustPaths: [[1, 2, 3, 4]], observerDistanceM: 4.0,
            chamberTurbulenceRatio: 1.68, fuelLaminarMps: 0.38,
            fuelTurbulenceGain: 1.55, fuelLowerHeatingValueJPerKg: 43_000_000),
        // engines/08_merlin_v12_like.engine.yaml, camshafts v12_aircraft
        // (no flow curves -> fallback Cd 0.62/0.62, EngineTypes defaults),
        // exhausts aircraft_manifold (open stacks, no muffler/midpipe),
        // fuels avgas_100ll (43.5 MJ/kg, laminar 0.40, gain 1.45),
        // boost from the supercharger block.
        PortEngineLabPreset(
            name: "Merlin-like 19.8 V12 Scaled", cylinderCount: 12,
            firingOrder: [1, 8, 5, 10, 3, 7, 6, 11, 2, 9, 4, 12],
            boreMm: 120.0, strokeMm: 146.0, connectingRodMm: 255.0,
            compressionRatio: 6.0, idleRpm: 800, redlineRpm: 3800,
            intakeValveCount: 2, exhaustValveCount: 2,
            intakeValveDiameterMm: 0, exhaustValveDiameterMm: 0,
            intakeDurationDeg: 258, exhaustDurationDeg: 262,
            intakeLiftMm: 12.0, exhaustLiftMm: 11.6,
            intakeCenterlineDeg: 108, exhaustCenterlineDeg: 110,
            intakeFlowCurve: [], exhaustFlowCurve: [],
            exhaustPortHeadAreaFraction: 0,
            variableProfile: false, switchRpm: 0, switchThrottle: 0,
            highIntakeDurationDeg: 0, highExhaustDurationDeg: 0,
            highIntakeLiftMm: 0, highExhaustLiftMm: 0,
            continuousControl: [],
            plenumVolumeL: 18.0, throttleDiameterMm: 120,
            throttleDischargeCoefficient: 0.72, idleBypassAreaMm2: 140,
            throttleGamma: 1.30,
            timingCurve: [(0, 4), (900, 9), (1600, 14), (2400, 18), (3200, 16)],
            boostPressureRatio: 1.72, fullBoostRpm: 2300,
            chargeTemperatureRiseC: 48,
            primaryLengthMm: 150, primaryDiameterMm: 52,
            collectorDiameterMm: 130,
            downstreamSegments: [(120, 130), (450, 130), (180, 140)],
            mufflerRestriction: 0.02, outletDiameterMm: 140,
            exhaustPaths: [[1, 3, 5, 7, 9, 11], [2, 4, 6, 8, 10, 12]],
            observerDistanceM: 24.0,
            chamberTurbulenceRatio: 1.0, fuelLaminarMps: 0.40,
            fuelTurbulenceGain: 1.45, fuelLowerHeatingValueJPerKg: 43_500_000),
    ]

    public let preset: PortEngineLabPreset

    // Cylinder state
    private var cylinders: [GasCell]
    private var flames: [FlameEvent]
    private var previousPhaseDeg: [Double]
    private var plenum = GasCell()
    // Exhaust: one primary duct per cylinder, one downstream duct per path
    private var primaries: [Duct]
    private var downstream: [Duct]
    private var pathOfCylinder: [Int]

    private var crankAngleDeg = 0.0
    // ValveTrainState (continuous control actuators)
    private var intakeAdvanceDeg = 0.0
    private var exhaustAdvanceDeg = 0.0
    private var liftMultiplier = 1.0
    private var previousVolumeVelocity = 0.0   // sum of outlet Q, m^3/s
    // 2.3.0 零分配 scratch 通量数组（每采样复用，数值不变）
    private var scratchPrimaryInletFlux: [EulerFlux]
    private var scratchPrimaryOutletFlux: [EulerFlux]
    private var scratchDownstreamInletFlux: [EulerFlux]
    private var scratchDownstreamOutletFlux: [EulerFlux]

    public init(presetIndex: Int) {
        let index = clampd(Double(presetIndex), 0,
                           Double(Self.presets.count - 1))
        let preset = Self.presets[Int(index)]
        self.preset = preset

        // Cylinders start at ambient; ducts start as hot burned gas so the
        // first exhaust pulses meet a plausible column (initialisation
        // shortcut, not an EngineLab state).
        let sweptM3 = Double.pi * pow(preset.boreMm * 0.001, 2) * 0.25
            * preset.strokeMm * 0.001
        let clearanceM3 = sweptM3 / max(1.0, preset.compressionRatio - 1.0)
        var cylinders: [GasCell] = []
        for _ in 0..<preset.cylinderCount {
            var cell = GasCell()
            cell.initialise(pressurePa: GasConst.ambientPressurePa,
                            volumeM3: clearanceM3 + sweptM3,
                            temperatureK: GasConst.ambientTemperatureK)
            cylinders.append(cell)
        }
        self.cylinders = cylinders
        self.flames = [FlameEvent](repeating: FlameEvent(),
                                   count: preset.cylinderCount)
        self.previousPhaseDeg = [Double](repeating: 0,
                                         count: preset.cylinderCount)
        var plenumCell = GasCell()
        plenumCell.initialise(pressurePa: GasConst.ambientPressurePa,
                              volumeM3: preset.plenumVolumeL * 0.001,
                              temperatureK: GasConst.ambientTemperatureK)
        self.plenum = plenumCell

        let hotBurned = DuctGas.conservative(
            pressurePa: GasConst.ambientPressurePa, temperatureK: 800,
            massFractions: Species4(o2: 0.02, inert: 0.73, fuel: 0, burned: 0.25))
        var primaries: [Duct] = []
        for _ in 0..<preset.cylinderCount {
            primaries.append(Duct(
                segments: [(preset.primaryLengthMm * 0.001,
                            preset.primaryDiameterMm * 0.001, 0)],
                initialState: hotBurned))
        }
        self.primaries = primaries
        var downstream: [Duct] = []
        for _ in preset.exhaustPaths {
            // Muffler restriction as a distributed local loss on the
            // widest (chamber) segment; the original routes it through
            // the graph junction loss model, which is not ported.
            let widest = preset.downstreamSegments
                .map { $0.diameterMm }.max() ?? 0
            let segments = preset.downstreamSegments.map { segment in
                (lengthM: segment.lengthMm * 0.001,
                 diameterM: segment.diameterMm * 0.001,
                 localLoss: segment.diameterMm == widest
                    ? preset.mufflerRestriction : 0)
            }
            downstream.append(Duct(segments: segments, initialState: hotBurned))
        }
        self.downstream = downstream
        var pathOfCylinder = [Int](repeating: 0, count: preset.cylinderCount)
        for (pathIndex, ids) in preset.exhaustPaths.enumerated() {
            for id in ids where id >= 1 && id <= preset.cylinderCount {
                pathOfCylinder[id - 1] = pathIndex
            }
        }
        self.pathOfCylinder = pathOfCylinder
        self.scratchPrimaryInletFlux = [EulerFlux](repeating: EulerFlux(), count: preset.cylinderCount)
        self.scratchPrimaryOutletFlux = [EulerFlux](repeating: EulerFlux(), count: preset.cylinderCount)
        self.scratchDownstreamInletFlux = [EulerFlux](repeating: EulerFlux(), count: downstream.count)
        self.scratchDownstreamOutletFlux = [EulerFlux](repeating: EulerFlux(), count: downstream.count)
    }

    /// Firing phase offset of a cylinder: orderIndex * 720 / count
    /// (EngineTypes.cpp makeEngine). Phase 0 = firing TDC.
    private func phaseOffsetDeg(cylinderId: Int) -> Double {
        guard let orderIndex = preset.firingOrder.firstIndex(of: cylinderId)
        else { return 0 }
        return Double(orderIndex) * 720.0 / Double(preset.cylinderCount)
    }

    /// Chamber volume from slider-crank geometry
    /// (MechanicalKinematics conventionalPosition, bank angle folded into
    /// the firing offset as in makeEngine's journal placement).
    private func chamberVolumeM3(phaseDeg: Double) -> Double {
        let boreM = preset.boreMm * 0.001
        let areaM2 = Double.pi * boreM * boreM * 0.25
        let sweptM3 = areaM2 * preset.strokeMm * 0.001
        let clearanceM3 = sweptM3 / max(1.0, preset.compressionRatio - 1.0)
        let radiusMm = preset.strokeMm * 0.5
        let rodMm = preset.connectingRodMm
        let theta = phaseDeg * Double.pi / 180.0
        // Piston axis position: r*cos(theta) + sqrt(L^2 - (r*sin(theta))^2)
        // measured from crank centre; travel = top position - position.
        let topMm = radiusMm + rodMm
        let lateralMm = radiusMm * sin(theta)
        let positionMm = radiusMm * cos(theta)
            + max(0.0, rodMm * rodMm - lateralMm * lateralMm).squareRoot()
        let travelMm = max(0.0, topMm - positionMm)
        return clearanceM3 + areaM2 * travelMm * 0.001
    }

    /// Ignition advance from the yaml timing curve (linear interpolation;
    /// load / knock corrections not ported).
    private func ignitionAdvanceDeg(rpm: Double) -> Double {
        let curve = preset.timingCurve
        guard let first = curve.first else { return 10 }
        if rpm <= first.rpm { return first.advanceDeg }
        for i in 1..<curve.count where rpm <= curve[i].rpm {
            let span = max(1.0, curve[i].rpm - curve[i - 1].rpm)
            let t = (rpm - curve[i - 1].rpm) / span
            return curve[i - 1].advanceDeg
                + (curve[i].advanceDeg - curve[i - 1].advanceDeg) * t
        }
        return curve[curve.count - 1].advanceDeg
    }

    /// interpolateValveControl() reduced to bilinear interpolation over
    /// the authored samples (they form a monotone rpm/load ladder).
    private func valveControlTarget(rpm: Double, load: Double)
        -> (intakeAdvance: Double, exhaustAdvance: Double, liftMultiplier: Double) {
        let samples = preset.continuousControl
        guard !samples.isEmpty else { return (0, 0, 1) }
        // Nearest-sample blend along the ladder by normalised distance.
        var weightSum = 0.0
        var intake = 0.0
        var exhaust = 0.0
        var lift = 0.0
        for sample in samples {
            let dr = (rpm - sample.rpm) / 3000.0
            let dl = (load - sample.load) / 0.5
            let weight = 1.0 / (0.05 + dr * dr + dl * dl)
            weightSum += weight
            intake += weight * sample.intakeAdvance
            exhaust += weight * sample.exhaustAdvance
            lift += weight * sample.liftMultiplier
        }
        return (intake / weightSum, exhaust / weightSum, lift / weightSum)
    }

    /// Advance the whole engine by one audio sample and return the
    /// tailpipe monopole pressure, soft-clipped to roughly [-1, 1].
    public mutating func render(rpm: Double, throttle: Double,
                                sampleRate: Double) -> Double {
        let dt = 1.0 / max(1000.0, sampleRate)
        let speed = clampd(rpm, 0, preset.redlineRpm * 1.15)
        let load = clampd(throttle, 0, 1)
        crankAngleDeg += speed * 360.0 / 60.0 * dt
        if crankAngleDeg >= 720.0 {
            crankAngleDeg -= 720.0 * (crankAngleDeg / 720.0).rounded(.down)
        }

        // --- Continuous valve control actuators (ValveTrainModel) ---
        // response = 1 - exp(-dt * 2pi * responseFrequencyHz), 10 Hz authored
        if !preset.continuousControl.isEmpty {
            let target = valveControlTarget(rpm: speed, load: load)
            let response = 1.0 - exp(-dt * 2.0 * Double.pi * 10.0)
            intakeAdvanceDeg += (target.intakeAdvance - intakeAdvanceDeg) * response
            exhaustAdvanceDeg += (target.exhaustAdvance - exhaustAdvanceDeg) * response
            liftMultiplier += (target.liftMultiplier - liftMultiplier) * response
        }
        let highProfile = preset.variableProfile
            && speed >= preset.switchRpm && load >= preset.switchThrottle
        let intakeDuration = highProfile ? preset.highIntakeDurationDeg
            : preset.intakeDurationDeg
        let exhaustDuration = highProfile ? preset.highExhaustDurationDeg
            : preset.exhaustDurationDeg
        let intakeMaxLift = (highProfile ? preset.highIntakeLiftMm
                             : preset.intakeLiftMm) * liftMultiplier
        let exhaustMaxLift = (highProfile ? preset.highExhaustLiftMm
                              : preset.exhaustLiftMm) * liftMultiplier
        // Centreline placement (ValveTrainModel::evaluate):
        // gas-exchange TDC is half the cycle (360 deg).
        let intakeCenter = 360.0 + preset.intakeCenterlineDeg - intakeAdvanceDeg
        let exhaustCenter = 360.0 - preset.exhaustCenterlineDeg - exhaustAdvanceDeg
        let exhaustHeadFraction = preset.exhaustPortHeadAreaFraction > 0
            ? preset.exhaustPortHeadAreaFraction : 0.51

        // --- Throttle -> plenum (EngineSimulator throttle area law) ---
        // Upstream reservoir: ambient, or boosted (static ramp only).
        var reservoirPressure = GasConst.ambientPressurePa
        var reservoirTemperature = GasConst.ambientTemperatureK
        if preset.boostPressureRatio > 1 {
            let ramp = clampd(speed / max(1.0, preset.fullBoostRpm), 0, 1)
            let ratio = 1.0 + (preset.boostPressureRatio - 1.0)
                * ramp * clampd(load * 1.6, 0, 1)
            reservoirPressure = GasConst.ambientPressurePa * ratio
            reservoirTemperature += preset.chargeTemperatureRiseC * ramp
        }
        let plateAreaM2 = Double.pi * pow(preset.throttleDiameterMm * 0.001, 2) * 0.25
        let throttleAreaM2 = preset.idleBypassAreaMm2 * 1e-6
            + plateAreaM2 * pow(load, preset.throttleGamma)
        var reservoir = GasCell()
        reservoir.initialise(pressurePa: reservoirPressure, volumeM3: 1.0,
                             temperatureK: reservoirTemperature)
        transferBetweenCells(&reservoir, &plenum,
                             effectiveAreaM2: throttleAreaM2
                                * preset.throttleDischargeCoefficient,
                             dt: dt)

        // --- Cylinders: volume, valves, flame ---
        // Exhaust boundary flux per primary inlet, filled below.
        // 通量 scratch 直接写本体：先拷到局部变量再写会因 COW 每采样
        // 整数组拷贝一次（4 个数组），零分配就只剩名义。
        for i in scratchPrimaryInletFlux.indices { scratchPrimaryInletFlux[i] = EulerFlux() }
        let advance = ignitionAdvanceDeg(rpm: speed)
        let meanPistonSpeed = 2.0 * preset.strokeMm * 0.001 * speed / 60.0

        for index in 0..<preset.cylinderCount {
            let cylinderId = index + 1
            var phase = crankAngleDeg - phaseOffsetDeg(cylinderId: cylinderId)
            phase = phase.truncatingRemainder(dividingBy: 720.0)
            if phase < 0 { phase += 720.0 }
            let previousPhase = previousPhaseDeg[index]
            previousPhaseDeg[index] = phase

            // Piston motion: exact adiabatic volume change.
            cylinders[index].setVolumeAdiabatic(chamberVolumeM3(phaseDeg: phase))

            // Valve lifts and effective areas.
            let intakeLift = valveLiftMm(phaseDeg: phase,
                                         centerlineDeg: intakeCenter,
                                         durationDeg: intakeDuration,
                                         maxLiftMm: intakeMaxLift)
            let exhaustLift = valveLiftMm(phaseDeg: phase,
                                          centerlineDeg: exhaustCenter,
                                          durationDeg: exhaustDuration,
                                          maxLiftMm: exhaustMaxLift)
            let intakeArea = effectiveValveAreaM2(
                boreMm: preset.boreMm, liftMm: intakeLift,
                valveCount: preset.intakeValveCount,
                configuredDiameterMm: preset.intakeValveDiameterMm,
                dischargeCoefficient: valveFlowCoefficient(
                    liftMm: intakeLift, fallback: 0.62,
                    curve: preset.intakeFlowCurve),
                intake: true, maximumHeadAreaFraction: 0.58)
            let exhaustArea = effectiveValveAreaM2(
                boreMm: preset.boreMm, liftMm: exhaustLift,
                valveCount: preset.exhaustValveCount,
                configuredDiameterMm: preset.exhaustValveDiameterMm,
                dischargeCoefficient: valveFlowCoefficient(
                    liftMm: exhaustLift, fallback: 0.62,
                    curve: preset.exhaustFlowCurve),
                intake: false, maximumHeadAreaFraction: exhaustHeadFraction)

            // Intake flow plenum <-> cylinder (overlap sees both valves
            // from the same starting state approximately: intake first,
            // then exhaust, as a per-sample operator split).
            if intakeArea > 0 {
                transferBetweenCells(&plenum, &cylinders[index],
                                     effectiveAreaM2: intakeArea, dt: dt)
            }

            // Fuel latch at intake-valve closing: stoichiometric charge
            // for the trapped oxygen (injection model not ported).
            let intakeClosePhase = intakeCenter + intakeDuration * 0.5
            if previousPhase < intakeClosePhase && phase >= intakeClosePhase {
                let wantedFuel = cylinders[index].moles.o2 / 12.5
                let add = wantedFuel - cylinders[index].moles.fuel
                if add > 0 { cylinders[index].injectFuel(moles: add) }
            }

            // Ignition at -advance degrees (phase 720 - advance).
            let sparkPhase = 720.0 - advance
            if previousPhase < sparkPhase && phase >= sparkPhase
                && !flames[index].active {
                let cell = cylinders[index]
                let burnable = min(cell.moles.fuel, cell.moles.o2 / 12.5)
                if burnable > 1e-15 {
                    var flame = FlameEvent()
                    flame.active = true
                    flame.radialTravelM = 0.00045   // kernelRadiusM
                    flame.axialTravelM = 0.00045
                    flame.lastChamberVolumeM3 = cell.volumeM3
                    flame.initialBurnableFuelMoles = burnable
                    flame.unburnedBurnedProductFraction = cell.totalMoles > 0
                        ? cell.moles.burned / cell.totalMoles : 0
                    flame.efficiency = 0.97         // combustionEfficiency, 4-stroke
                    flames[index] = flame
                }
            }

            // Flame advance + reaction (FlamePhysicsModel::advance,
            // ConservativeGasSystem::reactFuelMoles).
            if flames[index].active {
                var flame = flames[index]
                let cell = cylinders[index]
                let pistonAreaM2 = Double.pi * pow(preset.boreMm * 0.001, 2) * 0.25
                let radialLimit = max(0.0005, preset.boreMm * 0.001 * 0.5)
                let axialLimit = max(0.0005, cell.volumeM3 / pistonAreaM2)
                if flame.lastChamberVolumeM3 > 1e-12 {
                    let expansion = cell.volumeM3 / flame.lastChamberVolumeM3
                    flame.axialTravelM = clampd(flame.axialTravelM * expansion,
                                                0, axialLimit)
                }
                let phi = cell.moles.o2 > 1e-15
                    ? cell.moles.fuel * 12.5 / cell.moles.o2 : 0
                let flameSpeed = turbulentFlameSpeed(
                    equivalenceRatio: phi, temperatureK: cell.temperatureK,
                    pressurePa: cell.pressurePa,
                    meanPistonSpeedMps: meanPistonSpeed,
                    burnedGasFraction: flame.unburnedBurnedProductFraction,
                    chamberTurbulenceRatio: preset.chamberTurbulenceRatio,
                    fuelLaminarMps: preset.fuelLaminarMps,
                    turbulenceGain: preset.fuelTurbulenceGain)
                let travel = flameSpeed * dt
                flame.radialTravelM = min(radialLimit, flame.radialTravelM + travel)
                flame.axialTravelM = min(axialLimit, flame.axialTravelM + travel)
                flame.lastChamberVolumeM3 = cell.volumeM3
                let burnedVolume = Double.pi * flame.radialTravelM
                    * flame.radialTravelM * flame.axialTravelM
                let geometric = clampd(burnedVolume / max(1e-12, cell.volumeM3),
                                       0, 1)
                let previousFraction = flame.burnedFraction
                flame.burnedFraction = max(previousFraction, geometric)
                if flame.burnedFraction >= 0.999
                    || (flame.radialTravelM >= radialLimit
                        && flame.axialTravelM >= axialLimit) {
                    flame.burnedFraction = 1.0
                    flame.active = false
                }
                flames[index] = flame
                let deltaFraction = max(0.0, flame.burnedFraction - previousFraction)
                if deltaFraction > 0 {
                    // reactFuelMoles: efficiency leaves fuel unreacted;
                    // each reacted mole releases the full heating value.
                    let requested = flame.initialBurnableFuelMoles * deltaFraction
                    let chemicallyReacting = max(0.0, requested)
                        * clampd(flame.efficiency, 0, 1)
                    let burned = min(cylinders[index].moles.fuel,
                                     cylinders[index].moles.o2 / 12.5,
                                     chemicallyReacting)
                    if burned > 1e-15 {
                        cylinders[index].moles.fuel -= burned
                        cylinders[index].moles.o2 -= burned * 12.5
                        cylinders[index].moles.burned += burned * 17.0
                        cylinders[index].internalEnergyJ += burned
                            * GasConst.fuelMolarMass
                            * clampd(preset.fuelLowerHeatingValueJPerKg,
                                     10_000_000, 60_000_000)
                    }
                }
            }

            // Exhaust valve -> primary duct boundary flux.
            let primary = primaries[index]
            guard let firstCell = primary.firstPrimitive else { continue }
            if exhaustArea > 0 {
                let cell = cylinders[index]
                let cylinderPressure = cell.pressurePa
                if cylinderPressure > firstCell.pressure {
                    // Blowdown / displacement outflow.
                    let mdot = isentropicMassFlow(
                        upstreamPa: cylinderPressure,
                        downstreamPa: firstCell.pressure,
                        temperatureK: cell.temperatureK, areaM2: exhaustArea,
                        coefficient: 1.0, gamma: cell.gamma,
                        specificR: cell.specificR)
                    let movedMoles = min(mdot * dt
                                         / max(1e-12, cell.massKg / cell.totalMoles),
                                         0.30 * cell.totalMoles)
                    let fraction = cell.totalMoles > 0
                        ? movedMoles / cell.totalMoles : 0
                    let enthalpyPerKg = cell.massKg > 0
                        ? cell.enthalpyPerMole
                            / (cell.massKg / cell.totalMoles) : 0
                    let jetVelocity = min(
                        mdot / max(1e-9, exhaustArea
                                   * (cell.pressurePa
                                      / (cell.specificR
                                         * max(80.0, cell.temperatureK)))),
                        (cell.gamma * cell.specificR
                         * max(80.0, cell.temperatureK)).squareRoot())
                    scratchPrimaryInletFlux[index] = EulerFlux(
                        species: cell.massFractions * (mdot / primary.inletArea),
                        momentum: firstCell.pressure
                            + mdot * jetVelocity / primary.inletArea,
                        energy: mdot * enthalpyPerKg / primary.inletArea)
                    cylinders[index].moles = cell.moles - cell.moles * fraction
                    cylinders[index].internalEnergyJ = max(
                        0.0, cell.internalEnergyJ
                            - movedMoles * cell.enthalpyPerMole)
                } else {
                    // Backflow: duct gas re-enters the cylinder.
                    let ductGamma = firstCell.gamma
                    let ductR = firstCell.pressure
                        / max(1e-9, firstCell.density * firstCell.temperature)
                    let mdot = isentropicMassFlow(
                        upstreamPa: firstCell.pressure,
                        downstreamPa: cylinderPressure,
                        temperatureK: firstCell.temperature, areaM2: exhaustArea,
                        coefficient: 1.0, gamma: ductGamma, specificR: ductR)
                    let enthalpyPerKg = ductGamma / (ductGamma - 1.0)
                        * ductR * firstCell.temperature
                    scratchPrimaryInletFlux[index] = EulerFlux(
                        species: firstCell.massFractions
                            * (-mdot / primary.inletArea),
                        momentum: firstCell.pressure,
                        energy: -mdot * enthalpyPerKg / primary.inletArea)
                    // Cylinder gains the backflowed gas.
                    let molarMass = 1.0 / max(1e-9,
                        firstCell.massFractions.o2 / GasConst.o2MolarMass
                        + firstCell.massFractions.inert / GasConst.inertMolarMass
                        + firstCell.massFractions.fuel / GasConst.fuelMolarMass
                        + firstCell.massFractions.burned / GasConst.burnedMolarMass)
                    let gainedMoles = mdot * dt / molarMass
                    let gained = Species4(
                        o2: gainedMoles * firstCell.massFractions.o2
                            * molarMass / GasConst.o2MolarMass,
                        inert: gainedMoles * firstCell.massFractions.inert
                            * molarMass / GasConst.inertMolarMass,
                        fuel: gainedMoles * firstCell.massFractions.fuel
                            * molarMass / GasConst.fuelMolarMass,
                        burned: gainedMoles * firstCell.massFractions.burned
                            * molarMass / GasConst.burnedMolarMass)
                    cylinders[index].moles = cylinders[index].moles + gained
                    cylinders[index].internalEnergyJ += mdot * dt * enthalpyPerKg
                        - gainedMoles * GasConst.r * firstCell.temperature
                }
            } else {
                // Closed valve: reflective boundary (mirrored ghost).
                let mirrored = ConservativeState(
                    species: primary.cells[0].species,
                    momentum: -primary.cells[0].momentum,
                    energy: primary.cells[0].energy)
                var mirroredP = firstCell
                mirroredP.velocity = -firstCell.velocity
                scratchPrimaryInletFlux[index] = DuctGas.riemannFlux(
                    left: mirrored, lp: mirroredP,
                    right: primary.cells[0], rp: firstCell)
            }
        }

        // --- Exhaust network: primaries merge into downstream duct ---
        // Primary outlet flux: Riemann solve against the downstream
        // duct's first cell; downstream inlet receives the summed
        // transfer (conservative merge, junction volume not modelled).
        for i in scratchPrimaryOutletFlux.indices { scratchPrimaryOutletFlux[i] = EulerFlux() }
        for i in scratchDownstreamInletFlux.indices { scratchDownstreamInletFlux[i] = EulerFlux() }
        for path in downstream.indices {
            if let firstP = downstream[path].firstPrimitive {
                scratchDownstreamInletFlux[path].momentum = firstP.pressure
            }
        }
        for index in 0..<preset.cylinderCount {
            let path = pathOfCylinder[index]
            let primary = primaries[index]
            guard let lastP = primary.lastPrimitive,
                  let downFirstP = downstream[path].firstPrimitive
            else { continue }
            let flux = DuctGas.riemannFlux(
                left: primary.cells[primary.cells.count - 1], lp: lastP,
                right: downstream[path].cells[0], rp: downFirstP)
            scratchPrimaryOutletFlux[index] = flux
            let areaRatio = primary.outletArea / downstream[path].inletArea
            scratchDownstreamInletFlux[path].species = scratchDownstreamInletFlux[path].species
                + flux.species * areaRatio
            // Momentum: only the dynamic part (flux - p) transfers
            // through the merge; the pressure force on the area change
            // is borne by the collector walls, so a uniform-pressure
            // state stays in equilibrium instead of summing p*A_i/A.
            scratchDownstreamInletFlux[path].momentum +=
                (flux.momentum - downFirstP.pressure) * areaRatio
            scratchDownstreamInletFlux[path].energy += flux.energy * areaRatio
        }

        // Tailpipe boundary per path + volume velocity for radiation.
        var volumeVelocity = 0.0
        for i in scratchDownstreamOutletFlux.indices { scratchDownstreamOutletFlux[i] = EulerFlux() }
        for path in downstream.indices {
            let duct = downstream[path]
            guard let lastP = duct.lastPrimitive else { continue }
            let boundary = openEndBoundary(interior: lastP)
            guard let ghostP = DuctGas.primitive(boundary.ghost) else { continue }
            scratchDownstreamOutletFlux[path] = DuctGas.riemannFlux(
                left: duct.cells[duct.cells.count - 1], lp: lastP,
                right: boundary.ghost, rp: ghostP)
            volumeVelocity += boundary.exitVelocity * duct.outletArea
        }

        // Advance all ducts one sample (boundary fluxes fixed: split).
        for index in 0..<preset.cylinderCount {
            primaries[index].advance(dt: dt,
                                     leftFlux: scratchPrimaryInletFlux[index],
                                     rightFlux: scratchPrimaryOutletFlux[index])
        }
        for path in downstream.indices {
            downstream[path].advance(dt: dt,
                                     leftFlux: scratchDownstreamInletFlux[path],
                                     rightFlux: scratchDownstreamOutletFlux[path])
        }

        // --- Radiation (ours, not EngineLab's acoustic chain) ---
        // Free-field monopole: p = rho0 / (4*pi*r) * dQ/dt at the yaml
        // observer distance, then a soft clip for audio headroom.
        let rhoAmbient = GasConst.ambientPressurePa
            / (287.05 * GasConst.ambientTemperatureK)
        let dQdt = (volumeVelocity - previousVolumeVelocity) / dt
        previousVolumeVelocity = volumeVelocity
        let pressure = rhoAmbient
            / (4.0 * Double.pi * preset.observerDistanceM) * dQdt
        let sample = tanh(pressure / 12.0)
        return sample.isFinite ? sample : 0
    }
}
