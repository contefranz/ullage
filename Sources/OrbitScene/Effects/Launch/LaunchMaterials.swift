import Foundation
import OrbitCore

/// P4's particle materials, every name prefixed "p4 " (the table is keyed by
/// name across the effect tracks). The motion is P3's physics with
/// physical densities; the pad's jets and clouds ride their flows'
/// similarity solutions (`eddy`), sized by `GroundCloud`. Colours and
/// optical depths are the look (L) where they say so: P4 tuned them against
/// the AS-506 and AS-503 liftoff photographs (S69-39961, S68-56050), a
/// photographic fit, flagged; the ground cloud's albedo follows its water
/// and soot.
public enum LaunchMaterials {
    /// An eddy of a jet or a cloud, of `share` of the flow's own radius,
    /// riding the flow's similarity solution: it grows by `share` of the
    /// flow's spreading rate α per metre through the air, and its drag
    /// coefficient, (8/3) share α, slows it as the flow's entrainment slows
    /// the flow (u ∝ 1/x for a round jet or a thermal at the air's density;
    /// a hot, light one faster, as a light jet's near field does). Derived
    /// from P3's drag on a parcel, (3 C_d / 8)(ρ_a / ρ_p) u² / r.
    static func eddy(_ m: inout ParticleMaterial, share: Double, spreading alpha: Double) {
        m.entrainment = share * alpha
        m.dragCoefficient = 8.0 / 3.0 * share * alpha
    }

    /// The pad cloud's puffs are Gaussian sprites (sprite v2, look round 2's
    /// A0) whose optical depth is what each carries (`LaunchEffects`' requests
    /// give their soot's and condensate's cross-section and the droplets'
    /// share of it): the material is their soot's, the medium's albedo
    /// (P2's 0.25, `LaunchCloudOptics.sootAlbedo`, warm-tinted, L) and
    /// asymmetry, their droplets the medium's (albedo 1, C2's asymmetry).
    static func carries(_ m: inout ParticleMaterial) {
        m.sprite = .gaussian
        m.albedo = sootColour
        m.phaseG = LaunchCloudOptics.sootAsymmetry
        m.dropletAlbedo = 1
        m.dropletPhaseG = LaunchCloudOptics.dropletAsymmetry
    }
    public static var sootColour: ParticleColor {
        let a = LaunchCloudOptics.sootAlbedo
        return ParticleColor(a * 1.07, a, a * 0.93)
    }

    /// The exhaust out of the flame trench and across the deck: kerosene
    /// combustion products and the deluge's steam mixed, a warm grey with a
    /// little of the soot's brown (L), hot from the trench's afterburning,
    /// glowing orange while it is (L, the look). Eddies of half the jets'
    /// half-width (`GroundCloud`, `LaunchEffects.jetEddy`).
    public static var padExhaust: ParticleMaterial {
        var m = ParticleMaterial(name: "p4 pad exhaust", renderClass: .smoke)
        m.emission = ParticleColor(1, 0.5, 0.18) * 4e4
        m.emissionTemperature = 1_400
        m.opticalDepth = jetOpticalDepth
        carries(&m)
        m.fadeIn = 0.02
        m.fadeOut = 0.4
        eddy(&m, share: LaunchEffects.jetEddy, spreading: GroundCloud.jetSpread)
        m.spreadRate = 0.35
        return m
    }

    /// What a puff carries, as the medium has it (`LaunchCloudOptics`): its
    /// soot at the medium's extinction (Bond and Bergstrom's 7.5 m²/g of
    /// absorption at P2's albedo 0.25: 10 m²/g, M) and the condensate the
    /// saturation adjustment of its mixture leaves, on 10 µm droplets (150
    /// m²/kg). `LaunchEffects` gives each request what its puffs carry
    /// (`LaunchCloudOptics.puff`); these optical depths through an eddy's
    /// centre at its spawn are the materials' own, for a request that gives
    /// none (a look-dev burst):
    /// - a trench jet's, out of the exit at full thrust, hot and dry: its
    ///   soot (P2's 0.072 % of the exhaust) in the jet's 0.25 √(M/ρ) x of
    ///   volume a second, across an eddy's diameter: about 10;
    /// - a cloud eddy's, 30 (L);
    /// - the start smoke's: the gas generator's fuel-rich gas at 887 K, its
    ///   soot 2 % of it (`GroundCloud.smokeSootYield`, L), across 3 m: about
    ///   190.
    /// Each falls as (r0 / r)² as the eddy grows (P3), the soot and water
    /// conserved.
    public static var jetOpticalDepth: Double {
        let s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 1, deck: 0,
                                    trenchWater: 0, deckWater: 0)
        let f = GroundCloud.side(s, density: 1.17, ambient: 300)
        let x = GroundCloud.exitDistance
        let volume = GroundCloud.jetVolume * f.momentum.squareRoot() * x
        let eddy = LaunchEffects.jetEddy * GroundCloud.jetSpread * x
        return LaunchCloudOptics.puff(condensate: 0, soot: f.soot).crossSection / volume * 2 * eddy
    }
    public static let cloudOpticalDepth = 30.0
    public static var startSmokeOpticalDepth: Double {
        let gas = 101_325 / (8.314462618 / ApolloExhaust.f1.spec.molarMass * 887)
        return LaunchCloudOptics.sootExtinction * GroundCloud.smokeSootYield * gas * 2 * LaunchEffects.startSmokeEddy
    }

    /// The ground cloud's eddies (`LaunchEffects.groundCloud`): what their
    /// lobe holds, its soot and the condensate its mixture leaves, at the
    /// air's temperature, for they follow the cloud's own rise
    /// (`GroundCloud`): eddies of a fifth of its radius riding its thermal.
    public static var groundCloud: ParticleMaterial {
        var m = ParticleMaterial(name: "p4 ground cloud", renderClass: .smoke)
        m.opticalDepth = cloudOpticalDepth
        carries(&m)
        m.fadeIn = 0.15
        m.fadeOut = 0.4
        eddy(&m, share: LaunchEffects.cloudEddy, spreading: GroundCloud.thermalEntrainment)
        m.spreadRate = 0.3
        return m
    }

    /// The F-1's start: its gas generator's fuel-rich turbine exhaust,
    /// kerosene soot at 887 K, before the chamber lights.
    public static var startSmoke: ParticleMaterial {
        var m = ParticleMaterial(name: "p4 start smoke", renderClass: .smoke)
        m.opticalDepth = startSmokeOpticalDepth
        carries(&m)
        m.fadeIn = 0.05
        m.fadeOut = 0.45
        m.dragCoefficient = 0.5
        m.entrainment = 0.1
        m.spreadRate = 0.3
        return m
    }

    /// The TEA-TEB igniter's green flash: boron burning (BO₂'s bands about
    /// 545 nm: chromaticity about (0.27, 0.70), green in Rec. 709), bright
    /// for the fraction of a second it burns, held at time warp.
    public static var ignitionFlash: ParticleMaterial {
        var m = ParticleMaterial(name: "p4 ignition flash", renderClass: .smoke)
        m.albedo = .black
        m.emission = ParticleColor(0.15, 1, 0.2) * 3e6
        m.opticalDepth = 0.6
        m.fadeIn = 0
        m.fadeOut = 0.6
        m.density = 0
        m.buoyancy = 0
        m.dragCoefficient = 0.5
        m.isFlash = true
        m.killedAtGround = false
        m.sprite = .gaussian
        return m
    }

    /// Fog off the frosted LOX tank and out of the umbilicals: air chilled
    /// by the cryogenic skin and lines (and the vented vapour), denser than
    /// the air round it, so it sinks along the vehicle and evaporates within
    /// seconds.
    public static var coldVapour: ParticleMaterial {
        var m = ParticleMaterial(name: "p4 cold vapour", renderClass: .smoke)
        m.albedo = ParticleColor(gray: 0.95)
        m.opticalDepth = 1.2
        m.phaseG = 0.7
        m.fadeIn = 0.1
        m.fadeOut = 0.6
        m.dragCoefficient = 0.6
        m.entrainment = 0.08
        m.spreadRate = 0.3
        m.coolingTime = 6
        m.sprite = .gaussian
        return m
    }

    /// A frost flake (1-5 mm, FrostShedding's): P3's, glinting in the Sun
    /// above 40 km as a "firefly".
    public static var iceFlake: ParticleMaterial {
        var m = ParticleMaterial.iceFlake
        m.name = "p4 ice flake"
        return m
    }

    /// An ice slab (2-30 cm): P3's tumbling plate.
    public static var iceSlab: ParticleMaterial {
        var m = ParticleMaterial.iceSlab
        m.name = "p4 ice slab"
        return m
    }

    /// The exhaust trail: soot and condensate left in the air, drifting on
    /// the wind and spreading over minutes. A palette (`ExhaustTrail.palette`,
    /// row-major): rows of optical depth through a puff's centre
    /// (`ExhaustTrail.depthLevels`), columns of albedo
    /// (`ExhaustTrail.albedoLevels`), so a piece of trail takes the column
    /// P2's far field hands over, its depth by spacing and its albedo
    /// between two columns (`ExhaustTrail.puffs`); grey, P2's kerosene
    /// smoke's g. Of a life of minutes: a puff fades in over the plume's
    /// fade past the joint at the airspeed (`ExhaustTrail.fadeIn`, set each
    /// frame).
    public static func trail(_ index: Int) -> ParticleMaterial {
        let k = ExhaustTrail.albedoLevels.count
        let depth = ExhaustTrail.depthLevels[index / k], albedo = ExhaustTrail.albedoLevels[index % k]
        var m = ParticleMaterial(name: String(format: "p4 trail %.1f %.2f", depth, albedo), renderClass: .smoke)
        m.albedo = ParticleColor(gray: albedo)
        m.opticalDepth = depth
        m.phaseG = PlumeLook.Optics.phaseG(.kerosene)
        m.fadeIn = 0.0002
        m.fadeOut = 0.55
        m.dragCoefficient = 0.5
        m.spreadRate = 0.25
        m.coolingTime = 10
        return m
    }

    /// Every P4 material, in the order `LaunchEffects` registers them.
    public static var all: [ParticleMaterial] {
        [padExhaust, coldVapour, iceFlake, iceSlab] + (0..<ExhaustTrail.palette).map(trail)
            + [groundCloud, startSmoke, ignitionFlash]
    }
}
