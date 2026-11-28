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
///   is what reaches the clouds: `GroundCloud` hands it to them as fresh
///   drops where they are fed, and the jets carry none. Their passage
///   through the jets is not modelled (L): in the jets' gas, about 1,000 K
///   above the air near the exits, fresh drops would last a few tens of
///   milliseconds, so the share stands for the water atomised where the
///   jets have spent their heat.
/// - **Their evaporation** is a drop's at its psychrometric temperature T_r,
///   where the heat conducted in balances the latent heat its evaporation
///   takes, with Stefan's flow on both (Spalding's transfer numbers, as
///   Abramzon and Sirignano 1989 put them, M): (K/c_pv) ln(1 + B_T) = ρ D_v
///   ln(1 + B_M), B_T = c_pv (T − T_r)/L(T_r), B_M = (Y_s − Y)/(1 − Y_s), Y
///   the vapour's mass fraction and Y_s at the surface's saturation; then
///   d(D²)/dt = −8 f ρ D_v ln(1 + B_M)/ρ_w. The film's properties are at
///   the 1/3 rule's temperature and composition, the surface's plus a third
///   of the way to the air's (Hubbard, Denny and Mills 1975; Yuen and Chen
///   1976, M): with the air's own the drops evaporated 1.17 times too fast
///   at 415 K, 1.36 at 520 K and 2.1-2.5 times at 1,000-1,250 K. It is
///   the wet bulb, solved exactly (not Rogers and Yau's eq.
///   7.18, which linearises the saturation curve about the air's
///   temperature and in the clouds' 350-400 K puts the drop at half its
///   depression), and in mass fractions (not the vapour densities at the
///   two temperatures, which overstate the surface's vapour by T/T_r, 1.13
///   across 40 K, putting the drop 1.8 K too cold and its rate about 5 %
///   high). Its root is bracketed below the boiling point, which keeps it
///   off a false root above water's critical point. f is the ventilation
///   of a drop falling at its terminal speed through the air (Pruppacher
///   and Klett 1997, eqs. 13-60 and 13-61), the same for heat (L); the
///   film's conductivity and vapour diffusivity are the air's (theirs, eqs.
///   13-18a and 13-3, extrapolated: the conductivity within 2 % of air's at
///   650 K), the steam's own in the film left out (L); the vapour's specific
///   heat JANAF's (H); the terminal speeds Gunn and Kinzer's (1949, H). In a
///   cloud of saturation ratio S above 1 they grow.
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

    /// The vapour's partial pressure in air at `t` K and `p` Pa of
    /// saturation ratio `s` over water (as `GroundCloud` takes it, against
    /// `MoistAir.saturationPressure`), at most `p`.
    static func vapourPressure(temperature t: Double, pressure p: Double, saturation s: Double) -> Double {
        min(max(s, 0) * MoistAir.saturationPressure(t), p)
    }

    /// ρ D_v, kg/(m s): moist air's density at `t` K and `p` Pa with vapour
    /// at partial pressure `e`, times the vapour's diffusivity there.
    static func densityDiffusivity(temperature t: Double, pressure p: Double, vapourPressure e: Double) -> Double {
        ((p - e) / MoistAir.dryGasConstant + e / vapourConstant) / t * diffusivity(t, pressure: p)
    }

    /// Where water boils at `p` Pa, K: e_s = p, by bisection up to its
    /// critical point (647.096 K, above which e_s holds at its critical
    /// pressure).
    public static func boilingTemperature(pressure p: Double) -> Double {
        let critical = 647.096
        var lo = 123.0, hi = critical
        guard MoistAir.saturationPressure(hi - 1e-9) > p else { return critical }
        for _ in 0..<60 {
            let m = 0.5 * (lo + hi)
            if MoistAir.saturationPressure(m) < p { lo = m } else { hi = m }
        }
        return 0.5 * (lo + hi)
    }

    /// Water vapour's ideal-gas specific heat at `t` K, J/(kg K): the NIST
    /// Chemistry WebBook's Shomate fit to JANAF (Chase 1998, H), within
    /// 0.03 % of JANAF's table from 300 to 1,000 K.
    public static func vapourHeat(_ t: Double) -> Double {
        let x = t / 1_000
        return (30.092 + 6.832514 * x + 6.793435 * x * x - 2.534480 * x * x * x + 0.082139 / (x * x)) / 0.018015
    }

    /// The vapour's mass fractions at a drop's surface at `x` K (at
    /// saturation, 1 where it boils) and in the air, and the film between
    /// them by the 1/3 rule: its temperature and its vapour's partial
    /// pressure a third of the way from the surface's to the air's.
    static func film(_ x: Double, temperature t: Double, pressure p: Double, vapourPressure e: Double)
        -> (surface: Double, air: Double, temperature: Double, vapourPressure: Double) {
        let surface = MoistAir.specificHumidity(vapourPressure: min(MoistAir.saturationPressure(x), p), pressure: p)
        let air = MoistAir.specificHumidity(vapourPressure: e, pressure: p)
        let fraction = surface + (air - surface) / 3
        return (surface, air, x + (t - x) / 3, MoistAir.vapourPressure(specificHumidity: fraction, pressure: p))
    }

    /// The balance at a drop's surface at `x` K, kg/(m s) over the drop's
    /// common transfer factor (2π r times the ventilation): the vapour the
    /// heat conducted in can evaporate, (K/c_pv) ln(1 + B_T), less what
    /// diffuses away, ρ D_v ln(1 + B_M), both with Stefan's flow and the
    /// film's properties. −∞ at boiling, where B_M is.
    static func surfaceBalance(_ x: Double, temperature t: Double, pressure p: Double,
                               vapourPressure e: Double) -> Double {
        let f = film(x, temperature: t, pressure: p, vapourPressure: e)
        guard f.surface < 1 else { return -.infinity }
        let cp = vapourHeat(f.temperature)
        return conductivity(f.temperature) / cp * log1p(cp * (t - x) / MoistAir.latentHeat(x))
            - densityDiffusivity(temperature: f.temperature, pressure: p, vapourPressure: f.vapourPressure)
            * log1p((f.surface - f.air) / (1 - f.surface))
    }

    /// A drop's psychrometric temperature, K, in air at `t` K and `p` Pa of
    /// saturation ratio `s` over water: the root of `surfaceBalance`,
    /// bracketed between 150 K, where the balance is positive, and the air's
    /// temperature or water's boiling point at `p`, whichever is lower
    /// (above the air's if it is supersaturated): Newton's method from the
    /// top, bisecting where a step leaves the bracket. The bracket keeps it
    /// off the false root above water's critical point, where e_s stops
    /// rising and L(x) = 0 near 1,330 K. With Stefan's flow the drop never
    /// reaches boiling: there the vapour it would shed is unbounded.
    public static func dropTemperature(temperature t: Double, pressure p: Double, saturation s: Double) -> Double {
        let e = vapourPressure(temperature: t, pressure: p, saturation: s)
        func balance(_ x: Double) -> Double { surfaceBalance(x, temperature: t, pressure: p, vapourPressure: e) }
        var lo = min(150.0, t)
        var hi = MoistAir.saturationPressure(t) < p && s <= 1 ? t : boilingTemperature(pressure: p)
        var x = hi, f = balance(x)
        guard f < 0, lo < hi else { return hi }
        for _ in 0..<100 {
            let h = 1e-3, a = max(x - h, lo), b = min(x + h, hi)
            let slope = (balance(b) - balance(a)) / (b - a)
            var next = slope < 0 ? x - f / slope : .nan
            if !(next > lo && next < hi) { next = 0.5 * (lo + hi) }
            let step = next - x
            x = next
            f = balance(x)
            if f == 0 || abs(step) < 1e-9 { break }
            if f > 0 { lo = x } else { hi = x }
        }
        return x
    }

    /// d(D²)/dt of a drop of diameter `d`, m²/s, in air at `t` K and `p` Pa
    /// of saturation ratio `s` over water: −8 f ρ D_v ln(1 + B_M)/ρ_w at its
    /// psychrometric temperature, the film's ρ D_v, negative while it
    /// evaporates.
    public static func squaredDiameterRate(diameter d: Double, temperature t: Double, pressure p: Double,
                                           saturation s: Double) -> Double {
        let e = vapourPressure(temperature: t, pressure: p, saturation: s)
        let f = film(dropTemperature(temperature: t, pressure: p, saturation: s), temperature: t, pressure: p,
                     vapourPressure: e)
        guard f.surface < 1 else { return -.infinity }
        return -8 * ventilation(diameter: d, temperature: t, pressure: p)
            * densityDiffusivity(temperature: f.temperature, pressure: p, vapourPressure: f.vapourPressure)
            * log1p((f.surface - f.air) / (1 - f.surface)) / waterDensity
    }

    // MARK: A cloud's spray

    /// A cloud's spray after `time` s at a fixed state (air at `t` K and `p`
    /// Pa of saturation ratio `s`): `mass` kg in `count` drops, fed fresh
    /// drops at `feedMass` kg and `feedCount` drops a second. Its drops are
    /// of every age: their count falls as the oldest are gone, N over a
    /// fresh drop's life τ (a population closure, L: fed steadily it holds
    /// 0.3 of the feed over a life, against an exact 0.4, at two thirds of
    /// the fresh diameter), and the rest evaporate at their mean diameter's
    /// rate. The count falls by exp(−dt/τ) a sub-step, the closure's own
    /// law, in sub-steps of at most a quarter of τ with the feed spread
    /// across them: above about 770 K τ is under 200 ms, four of
    /// `GroundCloud.step`'s 50 ms (the trench's cloud, at 650-730 K in its
    /// first seconds, keeps its drops 225-285 ms). A whole step's fresh
    /// drops evaporating for the
    /// whole step would leave too little, and the count thinned by 1 − h/τ
    /// at once inflated their mean diameter, leaving 1.4-33 times too much
    /// at 650-1,050 K and none above 1,100 K. Within 10 % of a step a
    /// hundred times finer (`testSprayStepMatchesAFineStep`).
    public static func advance(mass: Double, count: Double, feedMass: Double, feedCount: Double,
                               temperature t: Double, pressure p: Double, saturation s: Double,
                               time h: Double) -> (mass: Double, count: Double) {
        let fresh = diameter, freshSquare = fresh * fresh
        let rate = squaredDiameterRate(diameter: fresh, temperature: t, pressure: p, saturation: s)
        guard rate.isFinite else { return (0, 0) }
        // d(D²)/dt changes with the diameter only through the ventilation.
        let perVentilation = rate / ventilation(diameter: fresh, temperature: t, pressure: p)
        let lives = h * max(-rate, 0) / freshSquare
        let steps = lives > subStepLife ? min(Int((lives / subStepLife).rounded(.up)), 400) : 1
        let dt = h / Double(steps)
        var m = mass, n = count
        for _ in 0..<steps {
            m += feedMass * dt
            n += feedCount * dt
            if rate < 0 { n *= exp(dt * rate / freshSquare) }
            let d = diameter(mass: m, count: n)
            let d2 = d * d + perVentilation * ventilation(diameter: d, temperature: t, pressure: p) * dt
            if d > 0, d2 > 0 { m = n * self.mass(diameter: d2.squareRoot()) } else { (m, n) = (0, 0) }
        }
        return (m, n)
    }

    /// The longest sub-step of `advance`, in fresh drops' lives.
    public static let subStepLife = 0.25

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
