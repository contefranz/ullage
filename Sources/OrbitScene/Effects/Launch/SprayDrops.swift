import Foundation
import OrbitCore

/// The deluge's spray (look round 2, decision 10): water the exhaust
/// atomises into drops that the clouds carry, evaporating at their own rate,
/// so that the cloud near the pad holds liquid water from the start.
/// `GroundCloud` feeds and evaporates them; `GroundCloudField` carries them.
///
/// - **Their size** as atomised is 100 µm in mass-mean diameter: the S-IC
///   test stand's deluge spray in its pre-firing flow tests at MTF (NASA
///   CR-61357, §XV: "of the order of 100 microns mean diameter", M). The
///   exhaust's impingement makes them smaller, it notes. The Shuttle's
///   atomised fallout drops, 200 µm in mode and 300 µm in mass mean (NASA
///   TP-2258), bound them above.
/// - **The share atomised** into drops that reach the clouds, the rest
///   boiled where the exhaust strikes it, has no source: L, a half.
///   CR-61357 records that test stand personnel held that part of the water
///   was atomised and did not enter the cloud, and assumes it all vaporised
///   for its mass balance; TP-2258 calls the division between the cloud's
///   water, its vapour and the near field's fallout "under study".
/// - **Their evaporation** is the psychrometric rate of a drop at its
///   equilibrium temperature (Rogers and Yau 1989, eq. 7.18): r dr/dt =
///   (S − 1)/(F_k + F_d), F_k = (L/(R_v T) − 1) L ρ_w/(K_a T) its heat's
///   conduction and F_d = ρ_w R_v T/(D_v e_s(T)) its vapour's diffusion,
///   times the ventilation of a drop falling at its terminal speed
///   (Pruppacher and Klett 1997, eqs. 13-60 and 13-61), the air's
///   conductivity and vapour diffusivity theirs (eqs. 13-18a and 13-3), the
///   terminal speeds Gunn and Kinzer's (1949, H). In a cloud of saturation
///   ratio S above 1 they grow.
/// - **Their extinction** is geometric (Q = 2): 3/(ρ_w D) a kilogram, 30
///   m²/kg at 100 µm; their albedo 1, their asymmetry a large drop's, 0.87
///   (Hansen and Travis 1974, M).
/// - They fall far slower than the clouds rise (0.27 m/s at 100 µm): they
///   stay in them until they evaporate (L: no fallout).
public enum SprayDrops {
    /// Liquid water's density, kg/m³.
    public static let waterDensity = 997.0
    /// The drops' mass-mean diameter as atomised, m.
    public static let diameter = 100e-6
    /// The share of the deluge's water atomised into drops (L).
    public static let atomisedShare = 0.5
    /// A large drop's asymmetry.
    public static let asymmetry = 0.87
    /// Water vapour's gas constant, J/(kg K).
    public static var vapourConstant: Double { MoistAir.vapourGasConstant }

    /// A drop's mass, kg.
    public static func mass(diameter d: Double) -> Double { waterDensity * .pi * d * d * d / 6 }
    /// The mass-mean diameter of `count` drops holding `mass` kg, m.
    public static func diameter(mass m: Double, count n: Double) -> Double {
        n > 0 && m > 0 ? cbrt(6 * m / (waterDensity * .pi * n)) : 0
    }
    /// Their extinction, m² a kilogram.
    public static func massExtinction(diameter d: Double) -> Double { d > 0 ? 3 / (waterDensity * d) : 0 }

    // MARK: Evaporation

    /// The air's thermal conductivity, W/(m K) (Pruppacher and Klett eq. 13-18a).
    public static func conductivity(_ t: Double) -> Double { 4.1868e-3 * (5.69 + 0.017 * (t - 273.15)) }
    /// Water vapour's diffusivity in air, m²/s (Pruppacher and Klett eq. 13-3).
    public static func diffusivity(_ t: Double, pressure p: Double) -> Double {
        2.11e-5 * pow(t / 273.15, 1.94) * 101_325 / p
    }
    /// The air's dynamic viscosity, Pa s (Sutherland's law).
    public static func viscosity(_ t: Double) -> Double { 1.458e-6 * pow(t, 1.5) / (t + 110.4) }

    /// Gunn and Kinzer's (1949) terminal speeds of water drops in still air
    /// at 1013 hPa and 20 °C: diameter (mm) and speed (m/s).
    public static let gunnKinzer: [(diameter: Double, speed: Double)] = [
        (0.1, 0.27), (0.2, 0.72), (0.3, 1.17), (0.4, 1.62), (0.5, 2.06), (0.6, 2.47), (0.7, 2.87), (0.8, 3.27),
        (0.9, 3.67), (1.0, 4.03),
    ]

    /// A drop's terminal speed, m/s: Gunn and Kinzer's, interpolated; below
    /// 0.1 mm Stokes's law, as D², through their 0.1 mm value; above 1 mm,
    /// their last.
    public static func terminalSpeed(diameter d: Double) -> Double {
        let mm = d * 1_000
        let table = gunnKinzer
        if mm <= table[0].diameter { return table[0].speed * (mm / table[0].diameter) * (mm / table[0].diameter) }
        for (a, b) in zip(table, table.dropFirst()) where mm <= b.diameter {
            return a.speed + (b.speed - a.speed) * (mm - a.diameter) / (b.diameter - a.diameter)
        }
        return table.last!.speed
    }

    /// The ventilation of a drop of diameter `d` falling at its terminal
    /// speed through air at `t` K and `p` Pa (Pruppacher and Klett eqs.
    /// 13-60, 13-61): 1 + 0.108 X² below X = 1.4, else 0.78 + 0.308 X, X =
    /// Sc^⅓ Re^½.
    public static func ventilation(diameter d: Double, temperature t: Double, pressure p: Double) -> Double {
        let rho = p / (MoistAir.dryGasConstant * t), mu = viscosity(t)
        let re = rho * terminalSpeed(diameter: d) * d / mu
        let sc = mu / (rho * diffusivity(t, pressure: p))
        let x = cbrt(sc) * re.squareRoot()
        return x < 1.4 ? 1 + 0.108 * x * x : 0.78 + 0.308 * x
    }

    /// d(D²)/dt of a drop of diameter `d`, m²/s, in air at `t` K and `p` Pa
    /// of saturation ratio `s` over water: 8 f (S − 1)/(F_k + F_d)
    /// (Rogers and Yau eq. 7.18 for r, times 4 for D²), negative while it
    /// evaporates.
    public static func squaredDiameterRate(diameter d: Double, temperature t: Double, pressure p: Double,
                                           saturation s: Double) -> Double {
        let l = MoistAir.latentHeat(t), rv = vapourConstant
        let fk = (l / (rv * t) - 1) * l * waterDensity / (conductivity(t) * t)
        let fd = waterDensity * rv * t / (diffusivity(t, pressure: p) * MoistAir.saturationPressure(t))
        return 8 * ventilation(diameter: d, temperature: t, pressure: p) * (s - 1) / (fk + fd)
    }

    /// Drops of mass-mean diameter `d` evaporated (or grown) for `dt` s in
    /// air at `t` K and `p` Pa of saturation ratio `s`: their diameter after,
    /// 0 once gone (the ventilation taken at the start).
    public static func evolve(diameter d: Double, temperature t: Double, pressure p: Double, saturation s: Double,
                              time dt: Double) -> Double {
        guard d > 0 else { return 0 }
        let d2 = d * d + squaredDiameterRate(diameter: d, temperature: t, pressure: p, saturation: s) * dt
        return d2 > 0 ? d2.squareRoot() : 0
    }
}
