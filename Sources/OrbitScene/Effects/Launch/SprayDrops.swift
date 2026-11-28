import Foundation
import OrbitCore

/// The deluge's spray (look round 2, decision 10): water the exhaust
/// atomises into drops that the clouds carry, evaporating at their own rate,
/// so that the cloud near the pad holds liquid water from the start.
/// `GroundCloud` feeds and evaporates them; `GroundCloudField` carries them.
///
/// - **Their size** as atomised is 100 µm in diameter: the S-IC test stand's
///   deluge spray in its pre-firing flow tests at MTF (NASA CR-61357, §XV:
///   "of the order of 100 microns mean diameter", M), taken as the drops'
///   mass-mean diameter (L: the report gives no distribution). The
///   exhaust's impingement makes them smaller, it notes. The Shuttle's
///   atomised fallout drops, 200 µm in mode and 300 µm in mass mean (NASA
///   TP-2258), bound them above.
/// - **The share atomised** into drops that reach the clouds, the rest
///   boiled where the exhaust strikes it, has no source: L, a half.
///   CR-61357 records that test stand personnel held that part of the water
///   was atomised and did not enter the cloud, and assumes it all vaporised
///   for its mass balance; TP-2258 calls the division between the cloud's
///   water, its vapour and the near field's fallout "under study". The share
///   is what reaches the clouds: the jets carry none (in their gas, about
///   1,000 K above the air near the exits, a 100 µm drop lasts milliseconds).
/// - **Their evaporation** is a drop's at its psychrometric temperature T_r,
///   where the heat conducted in balances the latent heat its evaporation
///   takes: K_a (T − T_r) = L(T_r) D_v (ρ_vs(T_r) − ρ_v), solved by Newton's
///   method (the wet bulb, not Rogers and Yau's eq. 7.18, which linearises
///   the saturation curve about the air's temperature and in the clouds'
///   350-400 K puts the drop at half its depression below it); then d(D²)/dt
///   = 8 f D_v (ρ_v − ρ_vs(T_r))/ρ_w. f is the ventilation of a drop falling
///   at its terminal speed (Pruppacher and Klett 1997, eqs. 13-60 and
///   13-61), the same for heat (L); the air's conductivity and vapour
///   diffusivity are theirs (eqs. 13-18a and 13-3) at the air's temperature
///   (L: not the film's, nor Stefan's flow, about 10 % on the lives); the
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
    /// The drops' diameter as atomised (their mass-mean), m.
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

    /// A drop's psychrometric temperature, K, in air at `t` K and `p` Pa of
    /// saturation ratio `s` over water: where K_a (T − T_r) = L(T_r) D_v
    /// (ρ_vs(T_r) − ρ_v), ρ_vs = e_s/(R_v T) and ρ_v = S e_s(T)/(R_v T), by
    /// Newton's method from the air's temperature (as `MoistAir.adjust`).
    public static func dropTemperature(temperature t: Double, pressure p: Double, saturation s: Double) -> Double {
        let rv = vapourConstant, k = conductivity(t), dv = diffusivity(t, pressure: p)
        let vapour = s * MoistAir.saturationPressure(t) / (rv * t)
        func balance(_ x: Double) -> Double {
            k * (t - x) - MoistAir.latentHeat(x) * dv * (MoistAir.saturationPressure(x) / (rv * x) - vapour)
        }
        var x = t
        for _ in 0..<50 {
            let h = 1e-3, slope = (balance(x + h) - balance(x - h)) / (2 * h)
            guard slope != 0 else { break }
            let step = balance(x) / slope
            x -= step
            if abs(step) < 1e-9 { break }
        }
        return x
    }

    /// d(D²)/dt of a drop of diameter `d`, m²/s, in air at `t` K and `p` Pa
    /// of saturation ratio `s` over water: 8 f D_v (ρ_v − ρ_vs(T_r))/ρ_w at
    /// its psychrometric temperature, negative while it evaporates.
    public static func squaredDiameterRate(diameter d: Double, temperature t: Double, pressure p: Double,
                                           saturation s: Double) -> Double {
        let rv = vapourConstant, tr = dropTemperature(temperature: t, pressure: p, saturation: s)
        let vapour = s * MoistAir.saturationPressure(t) / (rv * t)
        let surface = MoistAir.saturationPressure(tr) / (rv * tr)
        return 8 * ventilation(diameter: d, temperature: t, pressure: p) * diffusivity(t, pressure: p)
            * (vapour - surface) / waterDensity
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
