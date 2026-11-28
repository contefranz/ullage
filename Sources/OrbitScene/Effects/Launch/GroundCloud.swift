import Foundation
import OrbitCore

/// The launch's ground cloud, sized from its physics: what the S-IC's
/// exhaust and the pad's water put into the air under the vehicle, the two
/// jets the flame deflector turns it into, north and south out of the flame
/// trench, and the buoyant cloud each jet feeds, rising and growing as it
/// entrains the air (`LaunchEffects` fills them with particles). Site frame
/// (`LC39A`): x north, y west, z up from the ML deck, m.
///
/// Sources, each instant, from the core: the F-1s' flow ṁ and thrust (the
/// terminal count's before first motion, the scene's after), the shares of
/// the exhaust that reach the ground down the opening and onto the deck
/// with the climb (`PadExhaust.shares`), and the deluge's water.
///
/// - Heat: each kilogram of exhaust brings its stagnation enthalpy above
///   the air's, c_p (T_c − T_a) at the chamber's temperature (CEA: c_p from
///   the exit's γ and molar mass, `ApolloExhaust.f1`), and the heat of
///   burning its CO and H2 in the air it mixes with (CEA's exit fractions:
///   the trench's afterburning flames), 11.7 MJ/kg in all. The sooty flames
///   radiate a share away (`radiantFraction`, L); the water takes what heats
///   it to boiling and boils it. The rest is the clouds' heat Q, and their
///   buoyancy flux F = g Q / (ρ_a c_pa T_a) (Boussinesq): about 3 × 10⁶
///   m⁴/s³ at full thrust, a large wildfire's hundred-fold.
/// - Momentum: the deflector turns the trench's share of the thrust into two
///   horizontal jets, each keeping what an inviscid jet keeps on striking the
///   wedge's face and turning along the trench's floor (`deflectorMomentum`).
/// - The jets are round momentum jets from the deflector (Fischer et al.
///   1979, Table 9.1): centreline speed 7.0 √(M/ρ) / x, half-width 0.107 x,
///   volume flux 0.25 √(M/ρ) x, x from the deflector. The trench's half
///   length (68.6 m) then leaves them 7.3 m in half-width at the exits, the
///   exits' own size, at about 270 m/s. Their fronts run at half the
///   centreline speed (a starting jet, Turner 1962) along the ground, out to
///   where buoyancy lifts them, `jetRunout` jet lengths l_M = (M/ρ)^¾ / F^½
///   (the length over which a buoyant jet forgets its momentum).
/// - The deck: once the plume outgrows the ML's opening, what strikes the
///   deck turns into a radial wall jet with all the momentum it brings (a
///   jet on a plate), from the pad's axis: a third cloud, over the pad, fed
///   as the vehicle climbs. The jets' buoyancy slows them on the way down,
///   a fountain's (`PadExhaust.momentumReaching`): half their momentum is
///   left from 400 m, none from 500 m. Its layer is P2's, half-thickness δ = R(h)/2 + 0.087 ρ
///   (`PadExhaust.wallThickness`), at the speed that keeps its momentum in
///   it (`GroundCloudField.wallSpeed`); its front runs at half that speed,
///   and its cloud is fed with the layer's own volume flux, 2πρδu0 ∫p.
/// - The clouds: one Morton-Taylor-Turner (1956) thermal per jet, fed at
///   its jet's end with the jet's volume and buoyancy (the deck's centred
///   on the pad, its wall jet all round it): dV/dt = 4π R² α |w| +
///   Q_jet, d(V w)/dt = B, dB/dt = F − N² V w, α the thermal's 0.25 and N²
///   the sounding's stability, drifting on the wind at its height. Resting
///   on the ground until it lifts: its centre no lower than its radius.
///
/// - What each cloud carries, for its medium (`GroundCloudField`): the
///   exhaust, the water it boiled, the soot (LR5's `KeroseneSoot` at the deck's
///   pressure, `LaunchCloudOptics.sootYield`),
///   the air it entrained and that air's vapour (the launch day's humidity,
///   `LaunchHumidity`: TM X-64796's surface value, the day's IGRA v2
///   sounding aloft, decision 11), and
///   the jet's fluxes at the last step, so that the medium is built from
///   the state alone.
/// - The F-1s' start (`startSmoke`): from each engine's start command to
///   its ignition its gas generator's fuel-rich turbine exhaust, 2.9 % of its
///   rated flow at 887 K (`ApolloExhaust.f1`'s film), falls into the trench
///   and leaves it: half up through the ML's opening round the vehicle, a
///   quarter out of each exit (`LaunchEffects`'s split, L). Each share feeds
///   a small thermal of its own, buoyant with its heat. All three are
///   integrated apart throughout, so that the trench's lobes (and P4's
///   sprites) are as they were; the medium takes them into the trench's
///   clouds as the jets run (`GroundCloudField.sweptBy`).
///
/// Apollo 10's and 16's clouds are the plausibility check, not a fit
/// (NASA CR-61326, Fig. E-9; TM X-2935, Figs. 3 and 4): two lobes from the
/// trench, the cloud some 750 m across at 15 s and 1.2 km at 30 s, its top
/// near 0.5 km at 30 s and 1 km at 60 s, stabilising near 2 km
/// (`GroundCloudTests`).
///
/// The state is integrated on a fixed grid from the first engine's start
/// command (`step`), so frames and a rebuilt history agree.
public struct GroundCloud: Equatable {
    // MARK: Constants

    /// Round momentum jets (Fischer et al. 1979, Table 9.1; H for the law).
    public static let jetVelocity = 7.0
    public static let jetSpread = 0.107
    public static let jetVolume = 0.25
    /// A starting jet's front moves at about half its centreline speed
    /// (Turner 1962, M).
    public static let jetFront = 0.5
    /// The jets run along the ground for this many jet lengths before
    /// buoyancy lifts them into their clouds (L: a wall jet's lift-off).
    public static let jetRunout = 3.0
    /// The entrainment coefficient of a thermal (Morton, Taylor and Turner
    /// 1956; Scorer's laboratory thermals: 0.25, M).
    public static let thermalEntrainment = 0.25
    /// The flame deflector's two-way wedge, 12 m high over its 23 m length
    /// (LC39A datasheet §8, MOON p. 537): each face 46° from the horizontal.
    /// A vertical jet striking it keeps its momentum along the face, sin θ
    /// of it; turned along the trench's floor, cos θ of that (inviscid,
    /// derived, L): half of it.
    public static let deflectorFaceAngle = atan(12.0 / 11.5)
    public static var deflectorMomentum: Double { sin(deflectorFaceAngle) * cos(deflectorFaceAngle) }
    /// The share of the heat the sooty flames radiate away (L: a kerosene
    /// pool fire's 0.2-0.35).
    public static let radiantFraction = 0.25
    /// The F-1's exhaust at its exit (CEA row F-1, tools/data/
    /// cea_apollo_exhaust.csv, H for the run): mole fractions of CO and H2,
    /// and the heats of burning them to CO2 and water vapour, J/mol.
    public static let exhaustCO = 0.34563, exhaustH2 = 0.10308, exhaustH2O = 0.33704
    public static let combustionCO = 283_000.0, combustionH2 = 241_800.0
    /// Air's specific heat, J/(kg K); water's, its latent heat at 373 K.
    public static let airHeat = 1_005.0
    public static let waterHeat = 4_186.0, waterLatent = 2_257_000.0
    /// A US gallon of water, kg, and a minute, s: the deluge's gpm.
    public static let gallon = 3.785411784, minute = 60.0
    /// The cloud's grid step, s.
    public static let step = 0.05
    /// The start smoke's share up through the ML's opening (the rest out of
    /// the two exits, half each): `LaunchEffects`'s split (L).
    public static let chimneyShare = 0.5
    /// The gas generators' turbine exhaust: its temperature after the heat
    /// exchanger (`ApolloExhaust.f1`'s film, M) and its soot, 2 % of it (L,
    /// `LaunchMaterials.generatorSootYield`).
    public static var smokeTemperature: Double { ApolloExhaust.f1.spec.film?.temperature ?? 887 }
    public static let smokeSootYield = 0.02
    /// The F-1 exhaust's specific heat at its exit's γ and molar mass
    /// (CEA), J/(kg K): the start smoke's too (L, the same gas less burnt).
    public static var exhaustSpecificHeat: Double {
        let spec = ApolloExhaust.f1.spec
        let r = 8.314462618 / spec.molarMass
        return spec.exitGamma * r / (spec.exitGamma - 1)
    }

    /// The heat a kilogram of F-1 exhaust brings to the air at `ambient` K,
    /// J/kg: its stagnation enthalpy above the air's and its afterburning.
    public static func exhaustHeat(ambient: Double) -> Double {
        let spec = ApolloExhaust.f1.spec
        let burning = (exhaustCO * combustionCO + exhaustH2 * combustionH2) / spec.molarMass
        return exhaustSpecificHeat * (spec.chamberTemperature - ambient) + burning
    }

    // MARK: Sources

    /// What the pad puts into the air at an instant.
    public struct Sources: Equatable {
        /// The S-IC's exhaust, kg/s, and its thrust, N.
        public var exhaust: Double
        public var thrust: Double
        /// The shares of it reaching the trench and the deck.
        public var trench: Double
        public var deck: Double
        /// The deluge's water on the exhaust, kg/s: the trench's and the deck's.
        public var trenchWater: Double
        public var deckWater: Double
        /// The gas generators' turbine exhaust of the engines starting, kg/s
        /// (each from its start command to its ignition).
        public var startSmoke: Double
        /// Where the deck's wall jet starts, m from the pad's axis: the jets'
        /// footprint on the deck (`PadExhaust.footprint`), at least the ML's
        /// opening.
        public var deckRadius: Double
        /// The exits' height above the deck (site z): the wall jet's
        /// thickness follows the jets' radius there (`PadExhaust.wallThickness`).
        public var exitHeight: Double
        /// The soot the exhaust leaves where it reaches the pad, kg a
        /// kilogram of it (`LaunchCloudOptics.sootYield`: LR5's model at the
        /// deck's pressure, the frame's exit soot).
        public var soot: Double

        public init(exhaust: Double, thrust: Double, trench: Double, deck: Double, trenchWater: Double,
                    deckWater: Double, startSmoke: Double = 0, deckRadius: Double = PadExhaust.openingHalf,
                    exitHeight: Double = PadExhaust.exitHeightOnPad,
                    soot: Double = LaunchCloudOptics.seaLevelSootYield) {
            self.exhaust = exhaust
            self.thrust = thrust
            self.trench = trench
            self.deck = deck
            self.trenchWater = trenchWater
            self.deckWater = deckWater
            self.startSmoke = startSmoke
            self.deckRadius = deckRadius
            self.exitHeight = exitHeight
            self.soot = soot
        }

        public static let none = Sources(exhaust: 0, thrust: 0, trench: 0, deck: 0, trenchWater: 0, deckWater: 0)
    }

    /// What a cloud is fed a second: its jet's kinematic momentum flux
    /// (m⁴/s²), its buoyancy flux (m⁴/s³) and heat (W); the exhaust, the
    /// water boiled, the start smoke and the soot it carries (kg/s); and the
    /// volume of hot gas it brings with no jet (the start smoke's, m³/s).
    public struct Flux: Equatable {
        public var momentum = 0.0
        public var buoyancy = 0.0
        public var heat = 0.0
        public var exhaust = 0.0
        public var water = 0.0
        public var smoke = 0.0
        public var soot = 0.0
        public var volume = 0.0
        /// The deluge's water atomised into drops (`SprayDrops`), kg/s, and
        /// the drops a second.
        public var spray = 0.0
        public var drops = 0.0
        /// The exits' height above the deck then (site z; `Sources.exitHeight`).
        public var exitHeight = PadExhaust.exitHeightOnPad

        public init() {}

        public static let none = Flux()
    }

    /// One cloud's fluxes from `s`, in air of density `rho` at `ambient` K.
    /// Each trench jet takes half the trench's share and its water; the deck
    /// lobe the deck's share, the plume striking the deck turned into a
    /// radial wall jet with all the momentum it brings (a jet on a plate,
    /// inviscid; what the fountain leaves it, `PadExhaust.momentumReaching`),
    /// and the deck's water in that share. The water boils as far as the
    /// heat goes. The soot is the sources' `soot` of the exhaust.
    /// A start smoke lobe takes its share of the gas generators' gas, hot at
    /// `smokeTemperature` (its heat c_p ΔT above the air's, at the air's
    /// pressure and the air's molar mass: L), with no momentum.
    public static func fluxes(_ s: Sources, lobe: Lobe.Kind, density rho: Double, ambient: Double) -> Flux {
        var f = Flux()
        let (share, water, momentum): (Double, Double, Double)
        // What the fountain leaves of the jets' momentum where they meet
        // the deck (the trench's few metres further down ignored: under 0.5 %
        // while it takes a share worth having).
        let kept = s.exhaust > 0
            ? PadExhaust.momentumReaching(height: s.exitHeight, flowFraction: s.exhaust / LiftoffRise.flow) : 0
        switch lobe {
        case .trench:
            share = 0.5 * s.trench
            water = s.trench > 0 ? 0.5 * s.trenchWater : 0
            momentum = 0.5 * s.thrust * s.trench * deflectorMomentum / rho * kept
        case .deck:
            share = s.deck
            water = s.deckWater * min(1, s.deck)
            momentum = s.thrust * s.deck / rho * kept
        case .startSmoke(let outlet):
            let gas = s.startSmoke * (outlet == 0 ? chimneyShare : 0.5 * (1 - chimneyShare))
            guard gas > 0 else { return f }
            let t = smokeTemperature
            f.smoke = gas
            f.soot = smokeSootYield * gas
            f.heat = gas * exhaustSpecificHeat * max(0, t - ambient)
            f.buoyancy = 9.80665 * f.heat / (rho * airHeat * ambient)
            f.volume = gas / (rho * ambient / t)
            return f
        }
        guard share > 0, s.exhaust > 0 else { return f }
        let exhaust = s.exhaust * share
        let heat = exhaust * exhaustHeat(ambient: ambient) * (1 - radiantFraction)
        let perKg = waterHeat * max(0, 373.15 - ambient) + waterLatent
        // Part of the water is atomised into drops the cloud carries; of the
        // rest, either the water takes all the heat, or all of it boils:
        // explicitly, so that no rounding residue is left as heat.
        let atomised = SprayDrops.atomisedShare * water, boilable = water - atomised
        let boiled = heat <= boilable * perKg ? heat / perKg : boilable
        let left = heat <= boilable * perKg ? 0 : heat - boilable * perKg
        f.spray = atomised
        f.drops = atomised / SprayDrops.mass(diameter: SprayDrops.diameter)
        f.momentum = momentum
        f.buoyancy = 9.80665 * left / (rho * airHeat * ambient)
        f.heat = left
        f.exhaust = exhaust
        f.water = boiled
        f.soot = s.soot * exhaust
        return f
    }

    /// A trench jet's fluxes (`fluxes(_:lobe:density:ambient:)`).
    public static func side(_ s: Sources, density rho: Double, ambient: Double) -> Flux {
        fluxes(s, lobe: .trench(1), density: rho, ambient: ambient)
    }

    /// A lobe's jet's speed `x` m out (from the deflector, or the pad's axis
    /// for the deck) with kinematic momentum flux `momentum`, the exits
    /// `exitHeight` m above the deck: a trench's round jet's centreline
    /// speed; the deck's layer's, the speed that keeps its momentum in it,
    /// the law the medium's wall jet carries its fluid at
    /// (`GroundCloudField.wallSpeed`). Its front runs at `jetFront` of it.
    public static func jetSpeed(_ kind: Lobe.Kind, momentum: Double, at x: Double, exitHeight: Double) -> Double {
        guard momentum > 0, x > 0 else { return 0 }
        switch kind {
        case .deck:
            return GroundCloudField.wallSpeed(momentum: momentum, rho: x,
                                              thickness: PadExhaust.wallThickness(rho: x, height: exitHeight))
        case .trench: return jetVelocity * momentum.squareRoot() / x
        case .startSmoke: return 0
        }
    }

    /// The volume a lobe's jet carries a second `x` m out (`jetSpeed`'s
    /// terms), m³/s: a trench's round jet Fischer's 0.25 √(M/ρ) x; the deck's
    /// wall jet its layer's own, 2πρδu0 ∫p.
    public static func jetFeed(_ kind: Lobe.Kind, momentum: Double, at x: Double, exitHeight: Double) -> Double {
        guard momentum > 0, x > 0 else { return 0 }
        switch kind {
        case .deck:
            let delta = PadExhaust.wallThickness(rho: x, height: exitHeight)
            return 2 * .pi * x * delta * GroundCloudField.wallProfileIntegral
                * GroundCloudField.wallSpeed(momentum: momentum, rho: x, thickness: delta)
        case .trench: return jetVolume * momentum.squareRoot() * x
        case .startSmoke: return 0
        }
    }

    // MARK: State

    /// One jet and its cloud.
    public struct Lobe: Equatable {
        public enum Kind: Equatable {
            /// A trench jet: +1 north, −1 south, the exit it leaves by.
            case trench(Double)
            /// The deck's radial wall jet, under the vehicle once its plume
            /// outgrows the ML's opening.
            case deck
            /// The gas generators' start smoke: 0 up through the ML's opening
            /// round the vehicle, +1 and −1 out of the north and south exits.
            case startSmoke(Double)
        }
        public var kind: Kind
        /// The jet's front, m from where it starts: the deflector (along
        /// x), or the pad's axis (radially).
        public var front: Double
        /// The cloud: its centre (site frame), volume (m³), V w (m⁴/s) and
        /// buoyancy V g′ (m⁴/s²); and the exhaust and water in it, kg.
        public var centre: Vec3
        public var volume = 0.0
        public var momentum = 0.0
        public var buoyancy = 0.0
        public var exhaust = 0.0
        public var water = 0.0
        /// The start smoke, the soot, the air it entrained (with its vapour)
        /// and that air's vapour, kg.
        public var smoke = 0.0
        public var soot = 0.0
        public var air = 0.0
        public var vapour = 0.0
        /// The deluge's spray it carries (`SprayDrops`): kg of liquid water,
        /// and how many drops.
        public var spray = 0.0
        public var drops = 0.0
        /// The jet's last fluxes: its momentum flux and buoyancy flux.
        public var jet: (momentum: Double, buoyancy: Double) = (0, 0)
        /// Everything it was fed at the last step (`fluxes`).
        public var feed = Flux.none
        /// Where its jet starts at the last step: the deflector's distance
        /// to the exit for a trench jet, the deck's wall jet's radius
        /// (`Sources.deckRadius`), m.
        public var start = 0.0
        /// How far the wind has carried it, site frame (horizontal).
        public var drift = Vec3.zero
        /// Its centre's velocity at the last step, site frame: the wind at
        /// its height and its rise (m/s).
        public var velocity = Vec3.zero

        public var radius: Double { cbrt(3 * volume / (4 * .pi)) }
        public var rise: Double { volume > 0 ? momentum / volume : 0 }
        /// Its top, m above the deck.
        public var top: Double { centre.z + radius }
        /// Its spray's mass-mean diameter, m.
        public var sprayDiameter: Double { SprayDrops.diameter(mass: spray, count: drops) }
        /// What it carries scaled by `k`: its exhaust, water, smoke, soot,
        /// air, vapour, spray and buoyancy (its shape and motion kept).
        public mutating func scale(_ k: Double) {
            exhaust *= k
            water *= k
            smoke *= k
            soot *= k
            air *= k
            vapour *= k
            spray *= k
            drops *= k
            buoyancy *= k
        }

        /// Its heat above the air round it (J), in air of density `rho` at
        /// `ambient` K: ρ c_p T B / g, its buoyancy's (Boussinesq).
        public func heat(density rho: Double, ambient: Double) -> Double {
            rho * GroundCloud.airHeat * ambient * buoyancy / 9.80665
        }

        public static func == (a: Lobe, b: Lobe) -> Bool {
            a.kind == b.kind && a.front == b.front && a.centre == b.centre && a.volume == b.volume
                && a.momentum == b.momentum && a.buoyancy == b.buoyancy && a.exhaust == b.exhaust
                && a.water == b.water && a.smoke == b.smoke && a.soot == b.soot && a.air == b.air
                && a.vapour == b.vapour && a.spray == b.spray && a.drops == b.drops
                && a.jet.momentum == b.jet.momentum && a.jet.buoyancy == b.jet.buoyancy
                && a.feed == b.feed && a.start == b.start && a.drift == b.drift && a.velocity == b.velocity
        }
    }

    /// The trench's half length: the jets' distance from the deflector at the exits.
    public static var exitDistance: Double { abs(PadExhaust.trenchExits[0].position.x) }

    public private(set) var lobes: [Lobe]
    /// The grid's origin and the time the state is at.
    public let origin: Epoch
    public private(set) var time: Epoch
    /// The lobes every `sampleInterval` s of the grid from the origin: what
    /// a rebuilt history fills the clouds by.
    public private(set) var samples: [[Lobe]] = []
    public static let sampleInterval = 0.5

    /// The lobes as they were at `epoch` (`state(at:)`).
    public func lobes(at epoch: Epoch) -> [Lobe] { state(at: epoch).lobes }

    /// The lobes as they were at `epoch`, and the epoch they are of: the
    /// present ones from the state's time on, before it the last sample at
    /// or before `epoch` (the first before the first).
    public func state(at epoch: Epoch) -> (time: Epoch, lobes: [Lobe]) {
        guard epoch < time, !samples.isEmpty else { return (time, lobes) }
        let k = Int(((epoch - origin) / Self.sampleInterval).rounded(.down))
        let j = min(samples.count - 1, max(0, k))
        return (origin + Double(j) * Self.sampleInterval, samples[j])
    }

    /// Nothing out yet at `origin` (the first engine's start command).
    public init(origin: Epoch) {
        self.origin = origin
        time = origin
        let x = Self.exitDistance
        lobes = [1.0, -1.0].map { Lobe(kind: .trench($0), front: x, centre: Vec3($0 * x, 0, 0)) }
            + [Lobe(kind: .deck, front: PadExhaust.openingHalf, centre: .zero)]
            + [Lobe(kind: .startSmoke(0), front: 0, centre: .zero)]
            + [1.0, -1.0].map { Lobe(kind: .startSmoke($0), front: x, centre: Vec3($0 * x, 0, 0)) }
    }

    /// Integrates on to the last grid point at or before `epoch`, with the
    /// sources at each step's middle and the air of `air` (the sounding,
    /// nil for the standard 288 K at the deck) at `deckHeight` above sea
    /// level, its winds turned into the site frame by `siteFromEastNorth`,
    /// its vapour `humidity`'s.
    public mutating func advance(to epoch: Epoch, sources: (Epoch) -> Sources, air: AirProfile?,
                                 deckHeight: Double, humidity: LaunchHumidity = .as506,
                                 siteFromEastNorth: (Double, Double) -> Vec3) {
        let n = Int(((epoch - origin) / Self.step + 1e-9).rounded(.down))
        var k = Int(((time - origin) / Self.step).rounded())
        let every = Int((Self.sampleInterval / Self.step).rounded())
        while k < n {
            if k % every == 0, samples.count == k / every { samples.append(lobes) }
            let mid = origin + (Double(k) + 0.5) * Self.step
            step(sources(mid), air: air, deckHeight: deckHeight, humidity: humidity, wind: siteFromEastNorth)
            k += 1
            time = origin + Double(k) * Self.step
        }
    }

    /// The air at `z` m above the deck: density, temperature, stability N²
    /// (s⁻²), wind (site frame) and pressure (Pa).
    static func air(_ profile: AirProfile?, at z: Double, deckHeight: Double, wind: (Double, Double) -> Vec3)
        -> (rho: Double, temperature: Double, n2: Double, wind: Vec3, pressure: Double) {
        guard let p = profile else { return (1.225, 288.15, 0, .zero, 101_325) }
        let h = deckHeight + max(0, z)
        let a = p.sample(altitude: h), above = p.sample(altitude: h + 50)
        // The potential temperature's gradient: N² = (g / θ) dθ/dz.
        let theta = a.temperature * pow(100_000 / a.pressure, ParticlePhysics.adiabaticExponent)
        let thetaAbove = above.temperature * pow(100_000 / above.pressure, ParticlePhysics.adiabaticExponent)
        let n2 = 9.80665 / theta * (thetaAbove - theta) / 50
        return (a.density, a.temperature, n2, wind(a.windEast, a.windNorth), a.pressure)
    }

    mutating func step(_ s: Sources, air profile: AirProfile?, deckHeight: Double, humidity: LaunchHumidity = .as506,
                       wind: (Double, Double) -> Vec3) {
        let h = Self.step, alpha = Self.thermalEntrainment
        let ground = Self.air(profile, at: 0, deckHeight: deckHeight, wind: wind)
        let vapour = humidity.profile(profile, surfaceHeight: deckHeight)
        let groundVapour = vapour.specificHumidity(height: 0, temperature: ground.temperature, pressure: ground.pressure)
        for k in lobes.indices {
            var l = lobes[k]
            var f = Self.fluxes(s, lobe: l.kind, density: ground.rho, ambient: ground.temperature)
            f.exitHeight = s.exitHeight
            l.jet = (f.momentum, f.buoyancy)
            l.feed = f
            // The jet's front, at half its centreline speed, out to its runout.
            let m = f.momentum.squareRoot()
            let runout = f.buoyancy > 0 ? Self.jetRunout * pow(f.momentum, 0.75) / f.buoyancy.squareRoot() : .infinity
            let start = l.kind == .deck ? PadExhaust.openingHalf : Self.exitDistance
            let end = max(start, min(runout, 1e5))
            if m > 0, l.front < end {
                let speed = Self.jetSpeed(l.kind, momentum: f.momentum, at: l.front, exitHeight: s.exitHeight)
                l.front = min(end, l.front + Self.jetFront * speed * h)
            }
            switch l.kind {
            case .trench: l.start = Self.exitDistance
            case .deck: l.start = s.deckRadius
            case .startSmoke: l.start = 0
            }
            // The cloud, fed at the jet's end with the jet's volume flux.
            let feed = Self.jetFeed(l.kind, momentum: f.momentum, at: l.front, exitHeight: s.exitHeight)
            let air = Self.air(profile, at: l.centre.z, deckHeight: deckHeight, wind: wind)
            let r = l.radius, w = l.rise
            let entrained = 4 * .pi * r * r * alpha * abs(w)
            l.volume += (entrained + feed + f.volume) * h
            l.buoyancy += (f.buoyancy - air.n2 * l.volume * w) * h
            l.momentum += l.buoyancy * h
            l.exhaust += f.exhaust * h
            l.water += f.water * h
            l.smoke += f.smoke * h
            l.soot += f.soot * h
            l.spray += f.spray * h
            l.drops += f.drops * h
            // Its spray evaporates (or grows) at the cloud's mean state: its
            // heat over its volume above the air, its vapour (the boiled
            // water, the exhaust's own, its air's) against saturation there.
            // What evaporates is its water's; the heat it takes, its
            // buoyancy's. Its drops, fed fresh, are of every age: their
            // count falls as the oldest are gone, N over a fresh drop's
            // life (a population closure, L: fed steadily it holds 0.3 of
            // the feed over a life, against an exact 0.4, at two thirds of
            // the fresh diameter), and the rest evaporate at their mean
            // diameter's rate.
            if l.spray > 0, l.drops > 0, l.volume > 0 {
                let a = Self.air(profile, at: l.centre.z, deckHeight: deckHeight, wind: wind)
                let t = a.temperature + l.heat(density: a.rho, ambient: a.temperature)
                    / (a.rho * GroundCloud.airHeat * l.volume)
                let vapour = (l.water + LaunchCloudOptics.exhaustWater * l.exhaust + l.vapour) / l.volume
                let s = vapour * SprayDrops.vapourConstant * t / MoistAir.saturationPressure(t)
                let fresh = SprayDrops.diameter
                let shrink = -SprayDrops.squaredDiameterRate(diameter: fresh, temperature: t, pressure: a.pressure,
                                                             saturation: s)
                if shrink > 0 { l.drops *= max(0, 1 - h * shrink / (fresh * fresh)) }
                let d = SprayDrops.evolve(diameter: l.sprayDiameter, temperature: t, pressure: a.pressure, saturation: s,
                                          time: h)
                let after = d > 0 ? l.drops * SprayDrops.mass(diameter: d) : 0
                let gone = l.spray - after
                l.spray = after
                if d <= 0 { l.drops = 0 }
                l.water += gone
                l.buoyancy -= 9.80665 * MoistAir.latentHeat(t) * gone / (a.rho * GroundCloud.airHeat * a.temperature)
            }
            // The air it takes in, and its vapour: round it at its height, and
            // at the ground where the jet entrains it.
            let q = vapour.specificHumidity(height: l.centre.z, temperature: air.temperature, pressure: air.pressure)
            l.air += (air.rho * entrained + ground.rho * feed) * h
            l.vapour += (q * air.rho * entrained + groundVapour * ground.rho * feed) * h
            // Over the jet's end, drifting on the wind; resting on the ground
            // (it cannot sink) until it lifts.
            l.drift += Vec3(air.wind.x, air.wind.y, 0) * h
            var z = l.centre.z + l.rise * h
            let radius = l.radius
            if z < radius {
                z = radius
                if l.momentum < 0 { l.momentum = 0 }
            }
            let was = l.centre
            switch l.kind {
            case .trench(let side):
                l.centre = Vec3(side * l.front + l.drift.x, l.drift.y, z)
            case .startSmoke(let side) where side != 0:
                l.centre = Vec3(side * l.front + l.drift.x, l.drift.y, z)
            case .deck, .startSmoke:
                l.centre = Vec3(l.drift.x, l.drift.y, z)
            }
            l.velocity = (l.centre - was) * (1 / h)
            lobes[k] = l
        }
    }
}
