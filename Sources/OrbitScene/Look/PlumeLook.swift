import Foundation
import OrbitCore

/// An exhaust's family as the plume's look sees it.
public enum PlumeFamily: Int, CaseIterable {
    /// LOX/RP-1 (the F-1): sooty, an afterburning flame in air, the dark
    /// turbine-exhaust sheath under the exit.
    case kerosene
    /// LOX/LH2 (the J-2): clear gas; a Mach disk only where one forms, a
    /// faint condensate cone in sunlight.
    case hydrogen
    /// N2O4 and a hydrazine (SPS, SM and CM RCS, the S-IVB's APS): nearly
    /// invisible in vacuum.
    case hypergolic
    /// Solid motors (the LES's, the retros, the ullage motors): an
    /// incandescent aluminium-oxide core in white smoke.
    case solid
    /// Cold gas: nothing visible.
    case coldGas

    public init(_ f: ExhaustSpec.Family) {
        switch f {
        case .keroseneLOX: self = .kerosene
        case .hydrogenLOX: self = .hydrogen
        case .hypergolic: self = .hypergolic
        case .solidAluminized, .solidOther: self = .solid
        case .coldGas: self = .coldGas
        }
    }

    public init(_ s: PlumeStyle) {
        switch s {
        case .kerosene: self = .kerosene
        case .hydrogen: self = .hydrogen
        case .hypergolic: self = .hypergolic
        case .solid: self = .solid
        }
    }
}

/// One engine's plume as the ray march draws it: where it is, and the
/// parameters of its field of absorption, scattering and temperature in
/// its own coordinates, x along the exhaust from the exit plane and r off
/// the axis (m). Everything comes from P1's `PlumeState` where P1 gives the
/// number (the boundary's angle, the jet's diameter, the potential core,
/// the far field, afterburning, the flame front, shock cells, the Mach
/// disk); the optical constants are visual grade (L), in one place
/// (`PlumeLook.Optics`). The shader (PlumeShaders) evaluates the same field
/// as `sample(x:r:)`.
public struct PlumeMember: Equatable {
    // Placement.
    /// Camera-relative centre of the exit, m, and the unit exhaust direction.
    public var exit: Vec3
    public var axis: Vec3
    /// The drawn exit's radius, m.
    public var exitRadius: Double
    public var family: PlumeFamily
    /// An attitude or ullage jet (impostor unless the camera is close).
    public var isJet = false
    /// The scene vessel it belongs to (nil for look-dev engines).
    public var vesselID: UUID?
    /// Its flow over its family's rated flow (the thrust fraction for the
    /// legacy look): what a cluster's merged far field weighs it by.
    public var flowFraction = 1.0
    /// An identifier its maker gives it (the renderer's key for its look,
    /// kept across frames), carried through the clusters.
    public var tag = 0

    // The airflow (`PlumeAirflow`).
    /// The air's velocity relative to the vessel (world axes, m/s): the
    /// stream the jet issues into; zero in vacuum.
    public var relativeWind = Vec3.zero
    /// P1's fully expanded jet: its speed (m/s) and momentum-equivalent
    /// diameter (m); 0 where it does not mix with air.
    public var jetVelocity = 0.0
    public var momentumDiameter = 0.0
    /// Its centreline bent into the stream (none in vacuum or still air).
    public var bend = PlumeBend.none
    /// Where it starts to fade out to its length (m), its end's softening;
    /// nil for the last 30 % of its length, none at its length.
    public var fadeStart: Double?
    /// Where it is handed over to P4's trail, the window about the joint
    /// it fades out over too, linearly (m along the axis; nil for none): set
    /// by its cluster, the same whatever its length (`PlumeClusters.cluster`).
    public var handoverFade: ClosedRange<Double>?
    /// Its length as built, before the exposure's trim (m): what the
    /// hand-over to the trail is reckoned from, the same at any exposure.
    public var builtLength = 0.0
    /// How far it reaches downstream and upstream of the exit (the base
    /// glow), m: the proxy's extent.
    public var length = 0.0
    public var upstream = 0.0

    // Shape: R(x) = re + growth (1 - e^(-x/ℓ)) + spread max(0, x - xc).
    public var radiusGrowth = 0.0
    /// Added to R(x), and the factor on every coefficient: a cluster's
    /// merged far field stands for its members (`PlumeClusters`), wider by
    /// their offsets and as dense as all of them together (N, by mass).
    public var radiusOffset = 0.0
    public var densityScale = 1.0
    public var shapeLength = 1.0
    public var farSpread = 0.0
    /// The potential core's length (m); effectively infinite without
    /// mixing (vacuum).
    public var coreLength = 1e9
    /// 0 a continuum jet in its boundary, 1 Simons' free expansion.
    public var vacuumBlend = 0.0
    /// Simons' exponent 2/(γ-1), the limiting angle (rad) and the virtual
    /// source's distance upstream of the exit (m).
    public var simonsExponent = 8.0
    public var limitingAngle = 1.5
    public var sourceOffset = 1.0
    /// The share of the axis's density at which the free expansion's cone
    /// is cut (`extent`): 1 % unless the frame's exposure shows less
    /// (`PlumeLook.trim`).
    public var extentFraction = 0.01
    /// Only its glow shows at the frame's exposure (a readable plume in
    /// vacuum, or one in the Earth's shadow).
    public var glowOnly = false
    /// How far out it can show at the frame's exposure (`PlumeLook.trim`):
    /// the radius at `visibleStations` stations, x = length (i/(n-1))²,
    /// beyond which its light and opacity cannot; the proxy holds no more.
    /// Empty: the field's extent alone.
    public var visibleExtents: [Double] = []
    /// The length the stations span (m): the member's when they were found.
    public var visibleExtentsLength = 0.0
    public static let visibleStations = 12
    /// How far the air confines the free expansion to the jet's boundary
    /// (P1's structure visibility in air, 0 in vacuum): the Simons field
    /// is cut beyond R(x) as much.
    public var confinement = 0.0

    // The gas (soot in it): absorption at the exit (1/m), scattering albedo.
    public var gasExtinction = 0.0
    public var gasAlbedo = 0.0
    /// Where the afterburning flame begins to burn the soot out (m; 0
    /// never): the gas thins to `Optics.burntSoot` of itself over half that
    /// again (by the flame's tip), as much as the flame burns, leaving the
    /// condensate's white trail.
    public var sootBurnout = 0.0
    /// The core's temperature at the exit (K) and the exponent of its
    /// cooling on the free expansion's dilution (γ - 1 in vacuum, 0 bounded).
    public var coreTemperature = 0.0
    /// Its total temperature (K): the chamber's, which a wall stopping the
    /// jet recovers (`PlumeImpingement`).
    public var totalTemperature = 0.0
    public var expansionCooling = 0.0
    /// The afterburning flame's temperature (0 for none), where it starts
    /// (m), the ambient temperature (K) and its strength (0-1).
    public var flameTemperature = 0.0
    public var flameStart = 0.0
    public var ambientTemperature = 250.0
    public var afterburning = 0.0
    /// The afterburning flame's length (m), P1's (Delichatsios's jet
    /// flame): it holds its temperature to its tip and beyond falls as the
    /// mixture fraction does, Ta + (Tf - Ta) min(1, L_f / x).
    public var flameLength = 0.0
    /// The flame brush's spread, dR/dx from the flame's start.
    public var flameSpread = 0.0

    // The fuel-rich film (the F-1's turbine exhaust): absorption (1/m), its
    // thickness over R, how far it runs (m), its temperature (K).
    public var sheathExtinction = 0.0
    public var sheathThickness = 0.15
    public var sheathLength = 0.0
    public var sheathTemperature = 0.0

    // Particles (alumina in solids, condensate in hydrogen and hypergols):
    // extinction at the exit (1/m), albedo, temperature at the exit (K, 0
    // cold), the radiative cooling length (m), their cone's half-angle
    // (rad) and virtual source (m), where they appear (m).
    public var particleExtinction = 0.0
    public var particleAlbedo = 0.9
    public var particleTemperature = 0.0
    public var particleCooling = 1e9
    public var particleAngle = 0.3
    public var particleOffset = 1.0
    public var particleOnset = 0.0
    /// Henyey-Greenstein asymmetry of the scattering.
    public var phaseG = 0.4
    /// Ice frozen from the exhaust's water as it expands (hydrogen,
    /// hypergols; `PlumeLook.Ice`): the gas's density over the exit's below
    /// which the water has saturated over ice and begun to condense (0:
    /// none; it has all frozen by a fourth of it), and the ice's scattering
    /// per channel over green's. The particles' extinction is then the
    /// ice's at the exit's density, following the gas.
    public var condensationDensity = 0.0
    public var iceTint = Photometry.RGB(1, 1, 1)
    /// The ground it meets, spreading along it (the ML's deck at liftoff;
    /// `PlumeImpingement`); nil for none.
    public var impingement: PlumeImpingement?

    // Structure.
    public var shockCellLength = 0.0
    public var shockCellCount = 0.0
    public var shockStrength = 0.0
    /// The base's recirculating gas (absorption, 1/m) and its temperature (K).
    public var baseExtinction = 0.0
    public var baseTemperature = 0.0
    public var machDiskDistance = 0.0
    public var machDiskRadius = 0.0
    public var machDiskExtinction = 0.0
    public var machDiskTemperature = 0.0

    // Turbulence (`PlumeTurbulence`): the eddies' size at the lip (m) and
    // its growth downstream (dℓ/dx, the mixing layer's), the exhaust's
    // speed relative to the nozzle that carries them (m/s: the fully
    // expanded jet's in air, the limiting speed in vacuum), and the share
    // of the measured fluctuations drawn (`JetFluctuations`, 0-1: as much
    // as the air bounds the jet, none in vacuum).
    public var eddySize = 1.0
    public var eddyGrowth = 0.0
    public var exhaustSpeed = 2_500.0
    public var turbulence = 0.0
    /// The thruster's name and a seed from its part and name, stable from
    /// run to run: its cluster's noise is seeded by the first by name.
    public var name = ""
    public var noiseSeed: UInt32 = 0

    /// How much of the stream bounds the jet: P1's structure visibility
    /// (the air a continuum about it, 1 at Kn ≤ 0.01, none in free-molecular
    /// flow, where the rarefied stream passes through the exhaust; the
    /// legacy look's √(p/p0)).
    public var coflowShare = 1.0
    /// The stream's speed along the jet (m/s, downstream positive) as much
    /// as it bounds it: the coflow that carries its eddies.
    public var coflow: Double { relativeWind.dot(axis) * coflowShare }

    /// An emission-only glow, cd/m² seen through the axis (the readable
    /// floor, the legacy look, the near-exit light), fading to nothing at
    /// `glowLength` m.
    public var glow = Photometry.RGB(0, 0, 0)
    public var glowLength = 0.0

    public init(exit: Vec3, axis: Vec3, exitRadius: Double, family: PlumeFamily) {
        self.exit = exit
        self.axis = axis
        self.exitRadius = exitRadius
        self.family = family
    }

    public var exitDiameter: Double { 2 * exitRadius }

    /// The jet's radius at x (m).
    public func radius(atX x: Double) -> Double {
        let xp = max(x, 0)
        let r = exitRadius + radiusOffset + radiusGrowth * (1 - exp(-xp / max(shapeLength, 1e-6)))
            + farSpread * max(0, xp - coreLength) + flameSpread * max(0, xp - flameStart)
        return max(r, 0.2 * exitRadius)
    }

    /// The half-angle (rad) about the virtual source where Simons' profile
    /// cos^k(πθ / 2θ_lim) falls to `fraction` of the axis's.
    public func simonsAngle(fraction: Double) -> Double {
        let c = pow(fraction, 1 / max(simonsExponent, 1e-3))
        return min(limitingAngle, 2 * limitingAngle / Double.pi * acos(min(1, c)))
    }

    /// The radius (m) beyond which the field is negligible at x: what the
    /// proxy holds and the shader rejects beyond (the fluctuations stay
    /// within the mean field, `JetFluctuations`); for a member only its glow
    /// shows, the glow's.
    public func extent(atX x: Double) -> Double {
        if x < 0 { return baseExtinction > 0 && x >= -upstream ? 1.6 * exitRadius : exitRadius }
        // Only the glow shows: it lies within the jet.
        if glowOnly { return radius(atX: x) }
        let e = fieldExtent(atX: x)
        let span = visibleExtentsLength > 0 ? visibleExtentsLength : length
        guard visibleExtents.count == PlumeMember.visibleStations, span > 0 else { return e }
        // Between the stations (x = span t²), linearly in t.
        let t = min(max((x / span).squareRoot(), 0), 1) * Double(PlumeMember.visibleStations - 1)
        let i = min(Int(t), PlumeMember.visibleStations - 2), f = t - Double(i)
        return min(e, visibleExtents[i] + (visibleExtents[i + 1] - visibleExtents[i]) * f)
    }

    /// The radius (m) beyond which the field itself is negligible at x
    /// (x ≥ 0), however bright the frame shows it.
    public func fieldExtent(atX x: Double) -> Double {
        // The jet's edge, out to 1.5 R in the far field, with a margin.
        var e = 1.55 * radius(atX: x)
        if vacuumBlend > 0.02 && confinement < 0.98 {
            let theta = min(simonsAngle(fraction: extentFraction), 85 * Double.pi / 180)
            e = max(e, (x + sourceOffset) * tan(theta))
        }
        if particleExtinction > 0 && vacuumBlend > 0.02 && confinement < 0.98 {
            e = max(e, (x + particleOffset) * tan(min(particleAngle, 85 * Double.pi / 180)))
        }
        if machDiskExtinction > 0 && abs(x - machDiskDistance) < machDiskRadius + exitDiameter {
            e = max(e, 1.1 * machDiskRadius)
        }
        return e
    }

    /// What the field holds at one point.
    public struct Sample: Equatable {
        /// Absorption and scattering coefficients, 1/m.
        public var absorption = 0.0
        public var scattering = 0.0
        /// Emitted luminance per metre of path, cd/m³ (absorption times
        /// the blackbody's at each phase's temperature, plus the glow).
        public var emission = Photometry.RGB(0, 0, 0)
        /// The scattering per channel (1/m): `scattering` times each
        /// phase's tint (ice scatters blue more than red; the rest grey).
        public var tintedScattering = Photometry.RGB(0, 0, 0)

        public var extinction: Double { absorption + scattering }

        /// Every coefficient times `k`.
        public func scaled(by k: Double) -> Sample {
            Sample(absorption: absorption * k, scattering: scattering * k, emission: emission.scaled(by: k),
                   tintedScattering: tintedScattering.scaled(by: k))
        }

        public static func + (a: Sample, b: Sample) -> Sample {
            Sample(absorption: a.absorption + b.absorption, scattering: a.scattering + b.scattering,
                   emission: Photometry.RGB(a.emission.r + b.emission.r, a.emission.g + b.emission.g,
                                            a.emission.b + b.emission.b),
                   tintedScattering: Photometry.RGB(a.tintedScattering.r + b.tintedScattering.r,
                                                    a.tintedScattering.g + b.tintedScattering.g,
                                                    a.tintedScattering.b + b.tintedScattering.b))
        }
    }

    public static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The field at x along the axis and r off it (m): its mean without
    /// `noise`, else fluctuating on it (`JetFluctuations`); the shader's
    /// `plume_member`, line by line.
    public func sample(x: Double, r: Double, noise: JetFluctuations.Noise? = nil) -> Sample {
        var s = Sample()
        let de = exitDiameter, re = exitRadius
        func add(_ sigma0: Double, albedo: Double, temperature: Double, tint: Photometry.RGB = Photometry.RGB(1, 1, 1),
                 light k: Photometry.RGB = Photometry.RGB(1, 1, 1)) {
            let sigma = sigma0 * densityScale
            guard sigma > 0 else { return }
            let a = sigma * (1 - albedo)
            s.absorption += a
            s.scattering += sigma * albedo
            s.tintedScattering = Photometry.RGB(s.tintedScattering.r + sigma * albedo * tint.r,
                                                s.tintedScattering.g + sigma * albedo * tint.g,
                                                s.tintedScattering.b + sigma * albedo * tint.b)
            if temperature > 0 {
                let b = PlumeLook.blackbody(temperature)
                s.emission = Photometry.RGB(s.emission.r + a * b.r * k.r, s.emission.g + a * b.g * k.g,
                                            s.emission.b + a * b.b * k.b)
            }
        }
        // The base's recirculation, upstream of the exit too.
        if baseExtinction > 0 && x > -upstream && x < 0.4 * de {
            let m = (1 - Self.smoothstep(0.6, 1.0, r / (1.6 * re))) * Self.smoothstep(-upstream, -0.5 * upstream, x)
                * (1 - Self.smoothstep(0, 0.4 * de, x))
            add(baseExtinction * m, albedo: 0, temperature: baseTemperature)
        }
        guard x >= 0, x <= length else { return s }
        let rx = radius(atX: x), q = r / rx
        let w = min(max(0.06 + 0.45 * x / (x + 6 * de), 0.06), 0.5)
        let pc = 1 - Self.smoothstep(1 - w, 1 + w, q)
        let theta = atan2(r, x + sourceOffset)
        let v = vacuumBlend
        // The free expansion's field is cut at the jet's boundary as much as
        // the air confines it.
        let cut = Self.smoothstep(1, 1.5, q)
        var confine = 1 - confinement * cut
        let meanConfine = confine
        // The fluctuations (`JetFluctuations`): the jet's mixed fluid by its
        // factor, a ballooned plume's boundary billowing; nothing in the
        // potential core or the free expansion within the boundary.
        var jet = 1.0, spread = 0.0, jetStrength = 0.0, jetThreshold = 0.0
        if let n = noise, turbulence > 0, n.weight > 0 {
            let drawn = turbulence * n.weight
            if v < 0.95 {
                let a = drawn * JetFluctuations.mixedness(self, x: x, r: r, radius: rx) * JetFluctuations.jetShare(v)
                if a > 0 {
                    jetThreshold = JetFluctuations.threshold(meanShare: pc)
                    jetStrength = a
                    jet = JetFluctuations.factor(noise: n.value, threshold: jetThreshold, strength: a)
                    spread = a * JetFluctuations.spread(meanShare: pc)
                }
            }
            if v > 0 && confinement > 0 && JetFluctuations.billows(self) && cut > 0 && cut < 1 {
                // The expansion's gas is there the boundary's share of the time.
                let gamma = 1 - cut
                confine = 1 - confinement + confinement * gamma
                    * JetFluctuations.factor(noise: n.value, threshold: JetFluctuations.threshold(presence: gamma),
                                             strength: drawn)
            }
        }
        let simons = theta < limitingAngle ? pow(cos(0.5 * Double.pi * theta / limitingAngle), simonsExponent) : 0
        let pv = simons * confine
        let pcf = pc * jet
        let profile = pcf + (pv - pcf) * v
        let meanProfile = pc + (simons * meanConfine - pc) * v
        let d2 = (x + sourceOffset) * (x + sourceOffset) + r * r
        let dilution = (re / rx) * (re / rx) * (1 - v) + sourceOffset * sourceOffset / max(d2, 1e-9) * v
        // Everything fades out over the last 30 % of the length (or from
        // `fadeStart`), and over the window where it is handed over to the
        // trail, linearly there, as the trail's puffs fade in (LR5), so that
        // the two sum to one.
        let start = fadeStart ?? 0.7 * length
        var fade = start < length ? 1 - Self.smoothstep(start, length, x) : 1
        if let w = handoverFade {
            fade *= 1 - min(max((x - w.lowerBound) / max(w.upperBound - w.lowerBound, 1e-6), 0), 1)
        }
        let rho = profile * dilution * fade
        let mixing = x > coreLength ? coreLength / x : 1
        var cells = 1.0
        if shockCellLength > 0 && x < shockCellCount * shockCellLength {
            cells += shockStrength * cos(2 * Double.pi * x / shockCellLength)
                * exp(-x / max(shockCellCount * shockCellLength, 1e-6))
        }
        // The gas: the core, and the afterburning flame in the mixing
        // layer, which eats into the core down to its end.
        if gasExtinction > 0 {
            let tCore = ambientTemperature + (coreTemperature - ambientTemperature) * mixing
                * pow(max(dilution, 1e-12), expansionCooling)
            var t = tCore * cells
            // How much of the heat is the burning flame's own (its
            // temperature, not the mixture's), to its tip and fading beyond.
            var burning = 0.0
            if flameTemperature > 0 && afterburning > 0 {
                let fx = Self.smoothstep(flameStart - 0.25 * de, flameStart + 0.25 * de, x)
                let qf = 0.85 * max(0, 1 - x / max(coreLength, de))
                let fr = Self.smoothstep(qf - 0.15, qf + 0.05, q)
                let hold = x > flameLength ? flameLength / x : 1
                let tFlame = ambientTemperature + (flameTemperature - ambientTemperature) * hold
                t += (max(t, tFlame) - t) * afterburning * fx * fr
                burning = afterburning * fx * fr * hold
            }
            var burnt = 1.0
            if sootBurnout > 0 {
                burnt -= (1 - PlumeLook.Optics.burntSoot) * afterburning
                    * Self.smoothstep(sootBurnout, 1.5 * sootBurnout, x)
            }
            // The mixed heat's excess over the air follows the exhaust's
            // share in the jet's own gas, pc jet (1 − v) of the profile, its
            // light's mean kept over the jet's factor
            // (`JetFluctuations.heatLight`); the free expansion's, its
            // billows included, takes the mean light B(t), so the two
            // shares' means add to the mean field's.
            var light = Photometry.RGB(1, 1, 1)
            if spread > 0 && profile > 0 {
                let h = JetFluctuations.heatLight(temperature: t, excess: (1 - burning) * max(t - ambientTemperature, 0),
                                                  hottest: max(t, coreTemperature, flameTemperature),
                                                  strength: jetStrength, threshold: jetThreshold, spread: spread,
                                                  share: 1 - v, delta: jet - 1)
                let wj = pcf * (1 - v) / profile
                light = Photometry.RGB(1 + wj * (h.light.r - 1), 1 + wj * (h.light.g - 1), 1 + wj * (h.light.b - 1))
            }
            add(gasExtinction * rho * cells * burnt, albedo: gasAlbedo, temperature: t, light: light)
        }
        // The film, a dark band at the edge until it burns.
        if sheathExtinction > 0 && x < sheathLength + 0.5 * de {
            let t = sheathThickness
            let band = Self.smoothstep(1 - t - 0.06, 1 - t + 0.04, q) * (1 - Self.smoothstep(1 + 0.4 * t, 1 + t, q))
            let along = 1 - Self.smoothstep(sheathLength - 0.3 * de, sheathLength + 0.3 * de, x)
            add(sheathExtinction * band * along * min(1, dilution) * fade * jet, albedo: gasAlbedo,
                temperature: sheathTemperature)
        }
        // Ice frozen from the exhaust's water: as dense as the gas, where it
        // has expanded past saturation.
        if particleExtinction > 0 && condensationDensity > 0 {
            // Frozen where the mean has expanded past saturation.
            let mean = meanProfile * dilution
            let on = 1 - Self.smoothstep(condensationDensity / PlumeLook.Ice.ramp, condensationDensity, mean)
            add(particleExtinction * profile * dilution * on * fade, albedo: particleAlbedo, temperature: 0,
                tint: iceTint)
        } else if particleExtinction > 0 {
            // Particles: alumina, or condensate.
            let tp = atan2(r, x + particleOffset)
            let ppv = tp < particleAngle ? pow(cos(0.5 * Double.pi * tp / particleAngle), 2) * confine : 0
            let pp = pcf + (ppv - pcf) * v
            let dp2 = (x + particleOffset) * (x + particleOffset) + r * r
            let dil = (re / rx) * (re / rx) * (1 - v) + particleOffset * particleOffset / max(dp2, 1e-9) * v
            let on = particleOnset > 0 ? Self.smoothstep(0.5 * particleOnset, particleOnset, x) : 1
            let temp = particleTemperature > 0 ? particleTemperature * pow(1 + 3 * x / particleCooling, -1.0 / 3) : 0
            // Hot alumina absorbs (and so glows) more than its white smoke.
            let albedo = particleAlbedo + (PlumeLook.Optics.hotAluminaAlbedo - particleAlbedo)
                * Self.smoothstep(1_400, 2_000, temp)
            add(particleExtinction * pp * dil * on * fade, albedo: albedo, temperature: temp)
        }
        // The Mach disk: a lens of shocked, hot gas.
        if machDiskExtinction > 0 {
            let dx = (x - machDiskDistance) / (0.25 * machDiskRadius + 0.05 * de)
            let m = exp(-dx * dx) * (1 - Self.smoothstep(0.8, 1.1, r / max(machDiskRadius, 1e-6)))
            add(machDiskExtinction * m, albedo: 0, temperature: machDiskTemperature)
        }
        // The glow, emission only.
        if glowLength > 0 {
            let along = pow(max(1 - x / glowLength, 0), 1.6) * Self.smoothstep(0, 0.03 * glowLength, x)
            let k = along * (1 - Self.smoothstep(0.7, 1.0, q)) / (2 * rx) * densityScale
            s.emission = Photometry.RGB(s.emission.r + glow.r * k, s.emission.g + glow.g * k,
                                        s.emission.b + glow.b * k)
        }
        return s
    }

    /// The plume's width at x for an estimate of its light seen side-on:
    /// the jet's, or where the expansion is free the half-mass cone's.
    public func visibleWidth(atX x: Double) -> Double {
        let r = radius(atX: x)
        guard vacuumBlend > 0.5 else { return 2 * r }
        return 2 * min(r, (x + sourceOffset) * tan(simonsAngle(fraction: 0.5)))
    }

    /// The radius about the axis at x within which most of the field lies
    /// (m): the jet's, or where the expansion is free the half-mass cone's
    /// (or the particles' cone, if wider), whichever is less: half of it is
    /// the scale the march's equiangular steps crowd into (PlumeShaders).
    public func denseRadius(atX x: Double) -> Double {
        let xp = max(x, 0)
        var dense = exitRadius + radiusGrowth * (1 - exp(-xp / max(shapeLength, 1e-6)))
            + farSpread * max(0, xp - coreLength)
        if vacuumBlend > 0.02 {
            let half = 2 * limitingAngle / Double.pi * acos(pow(0.5, 1 / max(simonsExponent, 1e-3)))
            var cone = (xp + sourceOffset) * tan(min(half, 1.4))
            if particleExtinction > 0 { cone = max(cone, (xp + particleOffset) * tan(min(particleAngle, 1.4))) }
            dense = min(dense, cone)
        }
        return max(dense, exitRadius)
    }

    /// Where the ice begins on the axis (m from the exit; nil without
    /// ice): where the gas's density there falls to `condensationDensity`
    /// of the exit's, through the free expansion's dilution and the jet's,
    /// mixed as the field mixes them.
    public var condensationOnset: Double? {
        guard condensationDensity > 0, condensationDensity < 1, particleExtinction > 0 else { return nil }
        func density(_ x: Double) -> Double {
            let rx = radius(atX: x), so = sourceOffset
            return (exitRadius / rx) * (exitRadius / rx) * (1 - vacuumBlend) + so * so / ((x + so) * (x + so)) * vacuumBlend
        }
        var lo = 0.0, hi = 1.0
        while density(hi) > condensationDensity && hi < 1e6 { hi *= 2 }
        guard hi < 1e6 else { return nil }
        for _ in 0..<60 {
            let mid = 0.5 * (lo + hi)
            if density(mid) > condensationDensity { lo = mid } else { hi = mid }
        }
        return hi
    }

    /// The centreline's camera-relative point at x along the axis: the
    /// exit's along the axis, bent into the stream.
    public func centre(atX x: Double) -> Vec3 {
        exit + axis * x + bend.direction * bend.offset(atX: x)
    }

    /// The field at a camera-relative point: x along the nozzle's axis, r
    /// from the bent centreline there; in the wall jet along the ground it
    /// meets, the equivalent free jet's, times the ground's share of the
    /// flow.
    /// The columns this member adds at p for its smoke's light (the
    /// shader's, plume_member_t's): its extinction there over a uniform
    /// column's chords through p, times 0.7 (P2's self-shadow, L): towards
    /// the Sun, to its edge and the whole line; along the vertical, to its
    /// up side and the whole line, scaled by the column's aspect (the chord
    /// across it in the vertical's plane). The free jet's geometry.
    public func columns(at p: Vec3, extinction: Double, sun: Vec3, vertical: Vec3)
        -> (sunDepth: Double, sunChord: Double, ambientDepth: Double, ambientChord: Double) {
        let x = (p - exit).dot(axis), radial = p - centre(atX: x), r = radial.length
        let big = radius(atX: max(x, 0)), qq = min(r / big, 1), unit = 0.7 * extinction * big
        let lp = sun - axis * sun.dot(axis), sa = lp.length
        let c = r > 1e-6 && sa > 1e-6 ? radial.dot(lp) / (r * sa) : 0
        let across = max(1 - qq * qq * (1 - c * c), 0).squareRoot(), slant = unit / max(sa, 0.15)
        let la = vertical - axis * vertical.dot(axis), horizontal = la.length > 1e-6 ? la.normalized : Vec3.zero
        let ca = r > 1e-6 ? radial.dot(horizontal) / r : 0
        let acrossA = max(1 - qq * qq * (1 - ca * ca), 0).squareRoot()
        return (slant * (across - qq * c), slant * 2 * across, unit * (acrossA - qq * ca), unit * 2 * acrossA)
    }

    public func sample(at p: Vec3, noise: JetFluctuations.Noise? = nil) -> Sample {
        if let i = impingement, let w = i.wallJet(self, at: p) {
            var hot = self
            hot.coreTemperature = PlumeImpingement.recovered(static: coreTemperature, total: totalTemperature)
            return hot.sample(x: w.x, r: w.r, noise: noise).scaled(by: i.deckShare * w.dilution)
        }
        let d = p - exit, x = d.dot(axis)
        let r = (d - axis * x - bend.direction * bend.offset(atX: x)).length
        return sample(x: x, r: r, noise: noise)
    }
}

/// The plumes' look (track P2): `PlumeMember`s from the scene's emitters
/// and P1's plume model, the legacy look, the readable floor, the
/// blackbody the shader uses and a reference march for the tests.
public enum PlumeLook {
    /// The visual constants (L, calibrated to photographs; see
    /// docs/look/plumes.md): optical depths across the exit at the rated
    /// flow, albedos, phase asymmetries.
    public enum Optics {
        /// Soot's optical depth straight across an F-1's exit at the rated
        /// flow, per unit of the spec's soot index: thick, as the photos'
        /// opaque yellow flame.
        public static let sootDepth = 8.0
        /// Soot's single-scattering albedo, and the clear gases' (none).
        public static let sootAlbedo = 0.25
        /// The film's optical depth through its thickness (0.15 of the
        /// jet's radius), and that thickness.
        public static let sheathDepth = 1.5, sheathThickness = 0.15
        /// A solid's alumina: the particles' extinction efficiency (the
        /// large-particle limit, H), their density (corundum, kg/m³, H) and
        /// diameter (m; a few µm in small motors, L), albedo; the gas
        /// phase's depth (HCl, soot).
        public static let aluminaExtinctionEfficiency = 2.0, aluminaDensity = 3_950.0, aluminaDiameter = 3e-6
        public static let aluminaAlbedo = 0.9, solidGasDepth = 0.4
        /// The F-1's exhaust condensing (water ice in the expansion, water in
        /// the humid air beyond the flame): optical depth across the exit,
        /// albedo (greyed by soot). The white cloud of the ALOTS frames at
        /// staging (S69-39957) and the white column below the flame at
        /// liftoff (S68-56050).
        public static let keroseneCondensate = 3.0, keroseneCondensateAlbedo = 0.8
        /// What is left of the soot once the afterburning flame has burnt it.
        public static let burntSoot = 0.25
        /// Alumina's albedo while incandescent (above about 2,000 K).
        public static let hotAluminaAlbedo = 0.5
        /// Water vapour's absorption in the visible, per atm of water and
        /// metre, weighted by the eye (its emission per metre is this times
        /// the partial pressure and the blackbody's luminance): the J-2's
        /// chamber gas (3,373 K, 34 atm of water, 0.5 m) gives 3×10³ cd/m²
        /// from HITRAN 2020's lines and about four times that with the hot
        /// bands HITRAN lacks, 1.2×10⁴ (L-M: a line sum, no measured
        /// luminance found). The clear exhausts' gas absorbs and glows as
        /// this, so a J-2's plume past its exit (1,194 K, 0.1 atm of water)
        /// is dark.
        public static let waterVisibleAbsorption = 9e-6
        /// Henyey-Greenstein g by family.
        public static func phaseG(_ f: PlumeFamily) -> Double {
            switch f {
            case .kerosene: 0.35
            case .solid: 0.6
            case .hydrogen, .hypergolic: Ice.optics.asymmetry
            case .coldGas: 0.5
            }
        }
        /// The base's recirculation, kerosene at high n: optical depth over
        /// an exit diameter and temperature (L).
        public static let baseDepth = 1.5, baseTemperature = 1_750.0
        /// The Mach disk's emissivity by family.
        public static func machDiskEmissivity(_ f: PlumeFamily) -> Double {
            switch f {
            case .kerosene, .solid: 0.5
            case .hydrogen: 0.02
            case .hypergolic: 0.05
            case .coldGas: 0
            }
        }
        /// A round turbulent jet's spread beyond its core, dR/dx: the
        /// half-velocity radius's 0.094 (Hussein, Capp and George 1994,
        /// LDA; Panchapakesan and Lumley 1993 0.096), H; R is the field's
        /// half-value radius. M1.6's first look had 0.06 (L).
        public static let farSpread = 0.094
        /// The shock cells' modulation of the core's temperature and density.
        public static let shockStrength = 0.3
    }

    /// M1.5's readable floor (decision 19): 0.3 of a white surface facing
    /// the Sun at 1 AU, cd/m² (E⊙/π).
    public static let readableFloor = 0.3 * Photometry.solarIlluminanceAt1AU / Double.pi

    /// The family's colour at a luminance of 1 (M1.5's look table).
    public static func color(_ f: PlumeFamily) -> Photometry.RGB {
        let c: Photometry.RGB
        switch f {
        case .kerosene: c = Photometry.RGB(1.0, 0.52, 0.16)
        case .hydrogen: c = Photometry.RGB(0.55, 0.62, 1.0)
        case .solid: c = Photometry.RGB(1.0, 0.82, 0.58)
        case .hypergolic, .coldGas: c = Photometry.RGB(1.0, 0.5, 0.4)
        }
        return c.scaled(by: 1 / c.luminance)
    }

    // MARK: Members

    /// The member of one emitter: from P1's model for an engine the exhaust
    /// library knows (`physical`), else M1.5's look (`legacy`); nil when it
    /// gives no flow.
    public static func member(_ e: RenderScene.Emitter, settings: PlumeSettings) -> PlumeMember? {
        guard e.thrustFraction > 0.005 || e.flowFraction > 0.005, e.exitRadius > 0 else { return nil }
        var m: PlumeMember
        if settings.model == .physical, let engine = ApolloExhaust.engine(thruster: e.name, part: e.part) {
            // The stream along the jet (the airspeed, a coflow) and across
            // it lengthen and shorten its flame (P1).
            let along = e.relativeWind.dot(e.axis), across = (e.relativeWind - e.axis * along).length
            let state = PlumeModel.state(engine.spec, flowFraction: e.flowFraction, ambient: e.ambient,
                                         streamAlong: along, streamAcross: across)
            guard state.regime != .off else { return nil }
            m = member(engine.spec, state: state, exit: e.exit, axis: e.axis, exitRadius: e.exitRadius,
                       ambient: e.ambient, streamAlong: along, sootScale: settings.sootScale)
        } else {
            m = legacy(exit: e.exit, axis: e.axis, radius: e.exitRadius, family: PlumeFamily(e.style),
                       fraction: e.thrustFraction, pressureRatio: e.pressureRatio, jet: e.isJet)
        }
        m.isJet = e.isJet
        m.vesselID = e.vesselID
        m.relativeWind = e.relativeWind
        m.name = e.name
        m.noiseSeed = PlumeTurbulence.seed(e.part + "|" + e.name)
        if settings.readable { applyReadableFloor(&m, flowFraction: max(e.flowFraction, e.thrustFraction)) }
        return m
    }

    /// A look-dev engine's members (one, or a ring and its centre).
    public static func members(_ t: PlumeTestEngine, in frame: EffectTargetFrame,
                               settings: PlumeSettings) -> [PlumeMember] {
        guard let engine = ApolloExhaust.byTableRow[t.engine] else { return [] }
        var air = USStandardAtmosphere1976().state(altitude: t.altitude)
        if let p = t.pressure {
            air = p > 0 ? RenderScene.Emitter.air(pressureRatio: p / 101_325) : .vacuum
        }
        let axis = frame.direction(t.axis), centre = frame.point(t.position)
        // The stream, world axes.
        let speed = (t.stream.count == 3 ? Vec3(t.stream[0], t.stream[1], t.stream[2]) : .zero).length
        let wind = speed > 0 ? frame.direction(t.stream) * speed : .zero
        let along = wind.dot(axis), across = (wind - axis * along).length
        let state = PlumeModel.state(engine.spec, flowFraction: t.flowFraction, ambient: air, streamAlong: along,
                                     streamAcross: across)
        guard state.regime != .off else { return [] }
        var exits: [Vec3] = t.centre || t.ring == 0 ? [centre] : []
        if t.ring > 0 {
            let u = VisualShape.defaultReference(for: axis).normalized, v = axis.cross(u).normalized
            let w = u.cross(axis).normalized
            for i in 0..<t.ring {
                let a = 2 * Double.pi * (Double(i) + 0.5) / Double(t.ring)
                exits.append(centre + w * (t.ringRadius * cos(a)) + v * (t.ringRadius * sin(a)))
            }
        }
        return exits.enumerated().map { i, exit in
            var m = settings.model == .physical
                ? member(engine.spec, state: state, exit: exit, axis: axis, exitRadius: engine.spec.exitRadius,
                         ambient: air, streamAlong: along, sootScale: settings.sootScale)
                : legacy(exit: exit, axis: axis, radius: engine.spec.exitRadius,
                         family: PlumeFamily(engine.spec.family), fraction: t.flowFraction,
                         pressureRatio: air.pressure / 101_325, jet: false)
            if settings.readable { applyReadableFloor(&m, flowFraction: t.flowFraction) }
            m.relativeWind = wind
            m.name = "\(t.engine) \(i)"
            m.noiseSeed = PlumeTurbulence.seed("test|" + m.name + "|\(t.position)")
            return m
        }
    }

    /// The member of an engine of `spec` in `state`, its exit (drawn) at
    /// `exit` of `exitRadius`, exhausting along `axis`, in `ambient`; a
    /// kerosene engine's soot `sootScale` times P2's (`PlumeSettings.sootScale`).
    public static func member(_ spec: ExhaustSpec, state s: PlumeState, exit: Vec3, axis: Vec3, exitRadius re: Double,
                              ambient: AtmosphereState, streamAlong along: Double = 0,
                              sootScale: Double = 1) -> PlumeMember {
        let family = PlumeFamily(spec.family)
        var m = PlumeMember(exit: exit, axis: axis, exitRadius: re, family: family)
        let de = 2 * re, f = min(max(s.flowFraction, 0), 1.25)
        m.flowFraction = s.flowFraction
        m.jetVelocity = s.jetVelocity
        m.momentumDiameter = s.momentumDiameter
        let n = s.pressureRatio, w = s.structureVisibility
        let inAir = s.ambientPressure > 0 && n.isFinite
        // How far the plume is from a bounded jet: by the pressure ratio,
        // and wholly free where the air is too thin for a boundary.
        var v = inAir ? min(max(log10(max(n, 1)) / 3.5, 0), 1) : 1
        v = max(v, 1 - w)
        // A jet the air confines and that has not yet ballooned: no free
        // expansion's field at all (and none of its cost), faded in from
        // v 0.15 to 0.25 and visibility 0.99 to 0.97 so that nothing jumps.
        if inAir {
            v *= 1 - PlumeMember.smoothstep(0.97, 0.99, w) * (1 - PlumeMember.smoothstep(0.15, 0.25, v))
        }
        m.vacuumBlend = v
        m.confinement = inAir ? w : 0
        m.coflowShare = m.confinement
        m.simonsExponent = 2 / (s.gamma - 1)
        m.limitingAngle = max(0.2, s.limitingAngle)
        let half = m.simonsAngle(fraction: 0.5)
        m.sourceOffset = re / tan(max(half, 0.05))
        m.ambientTemperature = inAir ? max(ambient.temperature, 150) : 0

        // The boundary: from the lip at δ0 towards the fully expanded jet,
        // which a strongly underexpanded jet overshoots.
        let slope = tan(min(max(s.boundaryAngle, -0.5), 80 * Double.pi / 180))
        // (Free-molecular air bounds nothing: the vacuum's shape.)
        if inAir && s.jetDiameter.isFinite && w > 0.02 {
            let overshoot = n > 1 ? 1 + 0.2 * min(1, log10(n) / 2) : 1
            let growth = 0.5 * s.jetDiameter * overshoot - re
            m.radiusGrowth = abs(growth) < 1e-3 * re ? 0 : growth
            m.shapeLength = m.radiusGrowth * slope > 0 ? min(max(m.radiusGrowth / slope, 0.2 * re), 200 * de) : de
        } else {
            // Free expansion: the half-mass cone.
            m.radiusGrowth = 1e5
            m.shapeLength = 1e5 / tan(max(half, 0.05))
        }
        // Beyond the potential core the jet spreads as it mixes; a strongly
        // underexpanded one, whose core runs kilometres, from a few of its
        // boundary's lengths on (the billowing plume of S69-39957).
        m.coreLength = s.potentialCoreLength > 0 ? min(s.potentialCoreLength, max(3 * m.shapeLength, 10 * de))
            : 1e9
        m.farSpread = s.potentialCoreLength > 0 ? Optics.farSpread * w : 0

        // The gas.
        let tj = inAir && s.jetMach.isFinite
            ? spec.chamberTemperature * NozzleFlow.temperatureRatio(mach: s.jetMach, gamma: s.gamma) : 0
        // The mixing layer between the jet and the stream: its vorticity
        // thickness's growth (`PlumeTurbulence.shearGrowth`), compressible.
        m.exhaustSpeed = s.jetVelocity > 0 ? s.jetVelocity : s.limitingVelocity
        var shear = 0.0
        if inAir && tj > 0 && ambient.density > 0 {
            let rhoJ = s.ambientPressure * spec.molarMass / (8.314462618 * tj)
            let aj = (s.gamma * 8.314462618 * tj / spec.molarMass).squareRoot()
            let aa = (1.4 * 287.05 * max(ambient.temperature, 150)).squareRoot()
            let mc = PlumeTurbulence.convectiveMach(jetSpeed: m.exhaustSpeed, streamSpeed: along, jetSound: aj,
                                                    streamSound: aa)
            shear = PlumeTurbulence.shearGrowth(velocityRatio: along / max(m.exhaustSpeed, 1),
                                                densityRatio: ambient.density / max(rhoJ, 1e-9), convectiveMach: mc)
        }
        m.coreTemperature = n < 1 ? max(s.exitTemperature, tj) : s.exitTemperature
        m.totalTemperature = spec.chamberTemperature
        m.expansionCooling = v * (s.gamma - 1)
        m.gasAlbedo = family == .kerosene ? Optics.sootAlbedo : (family == .solid ? 0.5 : 0)
        let gasDepth: Double
        switch family {
        case .kerosene: gasDepth = Optics.sootDepth * spec.sootIndex * max(sootScale, 0)
        case .solid: gasDepth = Optics.solidGasDepth
        case .hydrogen, .hypergolic, .coldGas: gasDepth = 0
        }
        m.gasExtinction = gasDepth / de * f
        if family == .hydrogen || family == .hypergolic {
            // The water's own visible absorption (and so its glow) at the
            // exit's pressure, falling with the gas's density.
            m.gasExtinction = Optics.waterVisibleAbsorption * spec.waterFraction * s.exitPressure / 101_325
        }
        if s.afterburning > 0 && spec.fuelRichFraction > 0 {
            m.afterburning = min(1, s.afterburning / spec.fuelRichFraction)
            m.flameTemperature = PlumeModel.flameTemperature
            m.flameStart = s.flameFrontDistance ?? (family == .kerosene ? 0.75 * de : 0.25 * de)
            m.flameLength = max(s.flameLength, m.flameStart + de)
            // The flame brush grows with the mixing layer's outer half, where
            // the fuel-rich exhaust meets the air and burns.
            m.flameSpread = 0.5 * shear * m.afterburning * w * (1 - v)
        }
        // The film.
        if let film = spec.film {
            m.sheathExtinction = Optics.sheathDepth / (Optics.sheathThickness * re) * f * (1 - 0.7 * v)
            m.sheathThickness = Optics.sheathThickness
            // The flame front while it afterburns, else 3 De: mixed by the
            // afterburning's strength, so the band does not jump as it fades.
            m.sheathLength = 0.75 * de + 2.25 * de * (1 - m.afterburning)
            m.sheathTemperature = film.temperature
        }
        // Particles.
        switch family {
        case .solid where spec.aluminaFraction > 0:
            // Particles much larger than the light's wavelength extinguish
            // twice their cross-section: σ = 3 Q Y ρe / (2 ρp d), Q = 2, at
            // the alumina's mass fraction Y of the exit's density (CEA's
            // molar mass holds the condensed phase), which follows the flow.
            m.particleExtinction = 1.5 * Optics.aluminaExtinctionEfficiency * spec.aluminaFraction * s.exitDensity
                / (Optics.aluminaDensity * Optics.aluminaDiameter)
            m.particleAlbedo = Optics.aluminaAlbedo
            // They leave hotter than the gas (thermal lag), and cool by
            // radiation: τ = ρ c d / (6 ε σ T³) at ε 0.3.
            let tp = s.exitTemperature + 0.5 * (spec.chamberTemperature - s.exitTemperature)
            m.particleTemperature = tp
            let tau = Optics.aluminaDensity * 1_300 * Optics.aluminaDiameter / (6 * 0.3 * 5.670374e-8 * tp * tp * tp)
            m.particleCooling = max(s.exitVelocity * tau, de)
            m.particleAngle = spec.lipHalfAngle + 5 * Double.pi / 180
        case .hydrogen, .hypergolic:
            // The water freezing as the free expansion cools it (`Ice`).
            m.particleAngle = half
            if let ice = Ice.condensation(spec, state: s) {
                m.particleExtinction = ice.extinction * v
                m.particleAlbedo = 1
                m.condensationDensity = ice.onset
                m.iceTint = Ice.optics.tint
            }
        case .kerosene:
            m.particleExtinction = Optics.keroseneCondensate / de * f
            m.particleAlbedo = Optics.keroseneCondensateAlbedo
            m.particleAngle = half
            // In the expansion it condenses a few diameters out; in dense
            // air beyond the flame's tip (the inert jet's core as the
            // afterburning fades), as the exhaust mixes and cools.
            let core = s.potentialCoreLength
            let reach = core + (max(core, s.flameLength) - core) * m.afterburning
            m.particleOnset = 3 * de + (max(reach, 3 * de) - 3 * de) * (1 - v)
        default:
            break
        }
        // The soot burns out by the flame's tip, as the visible flame
        // ends there (Delichatsios's length is the visible flame's).
        if family == .kerosene && m.afterburning > 0 {
            m.sootBurnout = m.flameLength / 1.5
        }
        m.particleOffset = re / tan(max(m.particleAngle * 0.5, 0.05))
        m.phaseG = Optics.phaseG(family)

        // Structure.
        // P1 gives cells for n from 0.3 to 5, a Mach disk above 2: faded in
        // and out at those bounds, so that neither jumps.
        if s.shockCellLength > 0 {
            m.shockCellLength = s.shockCellLength
            m.shockCellCount = s.shockCellCount
            m.shockStrength = Optics.shockStrength * w * PlumeMember.smoothstep(0.3, 0.36, n)
                * (1 - PlumeMember.smoothstep(4, 5, n))
        }
        if family == .kerosene && inAir {
            let b = PlumeMember.smoothstep(0.5, 2, log10(max(n, 1)))
            if b > 0 {
                m.baseExtinction = b * Optics.baseDepth / de * f
                m.baseTemperature = Optics.baseTemperature + 250 * m.afterburning
                m.upstream = 1.0 * de
            }
        }
        if let disk = s.machDisk, disk.luminosity > 0 {
            m.machDiskDistance = disk.distance
            m.machDiskRadius = max(disk.radius, 0.3 * re)
            // The shocked gas is as dense as the expanded jet there: a disk
            // far downstream in thin air is there but faint.
            let dilution = min(1, 4 * pow(m.sourceOffset / (disk.distance + m.sourceOffset), 2))
            m.machDiskExtinction = Optics.machDiskEmissivity(family) * disk.luminosity * dilution
                / (0.3 * m.machDiskRadius) * PlumeMember.smoothstep(2, 3, n)
            m.machDiskTemperature = 0.85 * spec.chamberTemperature
        }

        // Turbulence: the jet's mixing with the air, as much as the air
        // bounds it (a free expansion has no mixing layer to make eddies:
        // still in vacuum; `JetFluctuations` keeps the ballooned plume's
        // interior still and billows its boundary). The eddies at the lip,
        // growing with the mixing layer between the jet and the stream (in
        // vacuum with half the free expansion's cone), carried at the jet's
        // speed (`PlumeTurbulence`).
        m.turbulence = inAir ? w : 0
        m.eddySize = PlumeTurbulence.lipEddy * re
        m.eddyGrowth = shear * (1 - v) + 0.5 * tan(max(half, 0.05)) * v

        // In air the glowing jet and a stretch of its smoke (P4's trail
        // carries the rest); in vacuum what still shows, within 150
        // diameters; the two mixed as the jet balloons.
        let vacuumCap = 150 * de
        var cap = vacuumCap
        if inAir {
            let airCap = max(1.2 * s.luminousLength, 30 * de)
            cap = airCap + (vacuumCap - airCap) * PlumeMember.smoothstep(0.3, 0.7, v)
        }
        m.length = min(visibleLength(m), cap, 1_500)
        m.builtLength = m.length
        return m
    }

    /// How far downstream the member's field still shows (m): where its
    /// column across has an optical depth under `opaque` and the light it
    /// gives (its own, and up to `sun` lux scattered at the forward peak)
    /// is under `faintest` cd/m², searched outward in 4 % steps (the last
    /// crossing found between two of them, in log, so that the length moves
    /// smoothly with the plume), at most 3 km; at least the Mach disk's and
    /// the glow's reach.
    public static func visibleLength(_ m: PlumeMember, faintest: Double = 3, opaque: Double = 3e-3,
                                     sun: Double = 0) -> Double {
        let forward = henyeyGreenstein(1, m.phaseG)
        var probe = m
        probe.length = 1e9
        let de = m.exitDiameter
        var x = 0.5 * de, last = 0.0
        var previous: (x: Double, ratio: Double)?
        // Ice forms only past saturation: search beyond twice its onset.
        let ice = m.condensationOnset.map { 2 * $0 } ?? 0
        while x < 3_000 {
            let s = probe.sample(x: x, r: 0)
            let chord = probe.visibleWidth(atX: x)
            let tau = s.extinction * chord
            let light = (s.emission.luminance + s.scattering * sun * forward) * chord
            let ratio = max(tau / opaque, light / faintest)
            if ratio > 1 {
                last = x
            } else {
                if let p = previous, p.ratio > 1 {
                    let t = ratio > 0 ? log(p.ratio) / (log(p.ratio) - log(ratio)) : 1
                    last = p.x * pow(x / p.x, min(max(t, 0), 1))
                }
                if x > 4 * max(last, 0.5 * de) + 10 * de && x > ice { break }
            }
            previous = (x, ratio)
            x *= 1.04
        }
        if m.machDiskExtinction > 0 { last = max(last, m.machDiskDistance + m.machDiskRadius) }
        return max(last * 1.15, m.glowLength, 2 * de)
    }

    /// Trims `m` to what can show at an exposure where `faintest` cd/m² is
    /// the least light seen, the Sun's `sun` lux on it: false when nothing
    /// of it can (a J-2's or the SPS's plume in vacuum, unless readable).
    /// Its light at a few stations near the exit, thin and lit at the
    /// forward peak (an upper bound), sets how much of the free expansion's
    /// cone can show; its length ends where neither its light nor its
    /// opacity (2 % against a bright background) can.
    /// The Sun's lux on `m` weighted by its phase towards the camera over the
    /// forward peak's: what `trim` and the visible extents light it with.
    public static func sunAtPhase(_ m: PlumeMember, sun: Double, sunDirection: Vec3?) -> Double {
        let view = (m.exit + m.axis * (0.25 * m.length)).normalized
        return sun * henyeyGreenstein(sunDirection.map { view.dot($0) } ?? 1, m.phaseG) / henyeyGreenstein(1, m.phaseG)
    }

    /// `trim`, and its visible extents unless `extents` is false (the
    /// renderer finds them through a cache of its own).
    public static func trim(_ m: inout PlumeMember, faintest: Double, sun: Double,
                            sunDirection: Vec3? = nil, extents: Bool = true) -> Bool {
        // The phase towards the camera (at the origin), or the forward peak.
        let view = (m.exit + m.axis * (0.25 * m.length)).normalized
        let forward = henyeyGreenstein(sunDirection.map { view.dot($0) } ?? 1, m.phaseG)
        // What shows besides the glow (the readable floor's, the near-exit
        // light's), which lives in the near field and sets neither the
        // cone nor the length.
        var bare = m
        bare.glow = Photometry.RGB(0, 0, 0)
        bare.glowLength = 0
        func peak(_ p: PlumeMember) -> Double {
            var best = 0.0
            // Near the exit, and past where ice forms (it is all frozen by
            // twice its onset's distance).
            let stations = [0.5, 2, 8].map { $0 * p.exitDiameter } + (p.condensationOnset.map { [1.5 * $0, 3 * $0] } ?? [])
            for x in stations where x < p.length {
                let s = p.sample(x: x, r: 0)
                let chord = p.visibleWidth(atX: x)
                best = max(best, (s.emission.luminance + s.scattering * sun * forward) * chord,
                           s.extinction * chord > 0.02 ? 1e30 : 0)
            }
            // A film's band (kerosene's turbine exhaust, the legacy look's
            // dark core) off the axis: opaque enough, it shows against the
            // background, so the member is never only its glow.
            if p.sheathExtinction > 0 {
                let band = 2 * p.sheathThickness * p.radius(atX: min(0.5 * p.exitDiameter, p.sheathLength))
                if p.sheathExtinction * band > 0.02 { best = 1e30 }
            }
            // The base's glow and the Mach disk off the stations: their
            // light through their thickness, thin.
            if p.baseExtinction > 0 {
                best = max(best, p.baseExtinction * blackbody(p.baseTemperature).luminance * 3.2 * p.exitRadius)
            }
            if p.machDiskExtinction > 0 {
                best = max(best, p.machDiskExtinction * blackbody(p.machDiskTemperature).luminance
                           * (0.5 * p.machDiskRadius + 0.1 * p.exitDiameter))
            }
            return best
        }
        let field = peak(bare)
        guard field >= faintest || peak(m) >= faintest else { return false }
        let sunAtPhase = sun * forward / henyeyGreenstein(1, m.phaseG)
        if field >= faintest {
            m.extentFraction = min(max(faintest / field, 0.01), 0.3)
            m.length = min(m.length, max(visibleLength(bare, faintest: faintest, opaque: 0.02, sun: sunAtPhase),
                                         m.glowLength))
            if extents {
                m.visibleExtents = visibleExtents(m, faintest: faintest, sun: sunAtPhase)
                m.visibleExtentsLength = m.length
            }
        } else {
            // The glow alone: within the jet, over its own length.
            m.glowOnly = true
            m.extentFraction = 0.5
            m.length = min(m.length, max(m.glowLength, 2 * m.exitDiameter))
        }
        return true
    }

    /// How far out `m` can show at each of its visible stations: from the
    /// field's extent inwards in 10 % steps, the first radius where the
    /// column across the field there, lit by `sun` lux at the forward peak,
    /// gives half of `faintest` or 2 % opacity (the light there times the
    /// chord, an upper bound, first; then the column marched); with 15 % to
    /// spare for the eddies; at least half the exit's radius. Under its own
    /// fade, which is final but for a kerosene plume in a stream: its
    /// cluster may hand it over to P4's trail (`PlumeClusters.cluster`),
    /// fading it over a window of its own, so it is bounded unfaded.
    public static func visibleExtents(_ m: PlumeMember, faintest: Double, sun: Double) -> [Double] {
        let forward = henyeyGreenstein(1, m.phaseG)
        var field = m
        field.visibleExtents = []
        if m.family == .kerosene && m.relativeWind.length > 1e-3 {
            // Its cluster may hand it over to the trail, fading it over a
            // window its own fade does not bound: unfaded.
            field.length = 1e9
            field.fadeStart = nil
            field.handoverFade = nil
        }
        let u = perpendicular(m.axis), across = m.axis.cross(u).normalized
        let white = Photometry.RGB(sun, sun, sun)
        let n = PlumeMember.visibleStations
        return (0..<n).map { i in
            let t = Double(i) / Double(n - 1), x = m.length * t * t
            let e = field.fieldExtent(atX: x)
            let dense = field.denseRadius(atX: x)
            var r = e
            while r > 0.25 * m.exitRadius {
                let s = field.sample(x: x, r: r)
                let half = max(e * e - r * r, 0).squareRoot()
                let bound = (s.emission.luminance + s.scattering * sun * forward) * 2 * half
                if bound > 0.5 * faintest || s.extinction * 2 * half > 0.02 {
                    let from = m.centre(atX: x) + u * r - across * half
                    let seen = march([field], from: from, direction: across, range: 0...(2 * half), steps: 16,
                                     sun: (across, white), around: (half, max(r, 0.5 * dense)))
                    if seen.radiance.luminance > 0.5 * faintest || seen.transmittance < 0.98 {
                        return min(e, max(1.15 * r, 0.5 * m.exitRadius))
                    }
                }
                r *= 0.9
            }
            return min(e, 0.5 * m.exitRadius)
        }
    }

    /// M1.5's look, through the march: today's colour, intensity, length and
    /// half-angle (Plumes.Look in M1.5), mixed from sea level to vacuum by
    /// √(p/p0), as an emission-only glow in today's units (E⊙/π cd/m²),
    /// with kerosene's dark core. The stub the switch-over was checked
    /// against, and the look of engines the exhaust library does not know.
    public static func legacy(exit: Vec3, axis: Vec3, radius re: Double, family: PlumeFamily, fraction: Double,
                              pressureRatio: Double, jet: Bool) -> PlumeMember {
        let table: (sl: (Double, Double, Double), vac: (Double, Double, Double), core: Double)
        switch family {
        case .kerosene: table = ((0.75, 24, 3), (0.5, 10, 28), 0.75)
        case .hydrogen: table = ((0.5, 14, 3), (0.35, 12, 30), 0)
        case .solid: table = ((1.0, 20, 4), (0.85, 24, 14), 0)
        case .hypergolic, .coldGas: table = ((0.55, 8, 8), (0.4, 8, 32), 0)
        }
        let k = min(max(pressureRatio, 0), 1).squareRoot()
        func mix(_ vac: Double, _ sl: Double) -> Double { vac + (sl - vac) * k }
        let intensity = max(0.3, mix(table.vac.0, table.sl.0)) * min(1, fraction)
        var length = mix(table.vac.1, table.sl.1) * re * (0.5 + 0.5 * min(1, fraction))
        if jet { length = max(0.6, length) }
        let halfAngle = mix(table.vac.2, table.sl.2) * Double.pi / 180
        var m = PlumeMember(exit: exit, axis: axis, exitRadius: re, family: family)
        m.flowFraction = fraction
        // The cone's tail reached over a length of 2ℓ.
        let tail = re + length * tan(halfAngle)
        m.radiusGrowth = (tail - re) / (1 - exp(-2))
        m.shapeLength = length / 2
        m.glow = color(family).scaled(by: intensity * Photometry.solarIlluminanceAt1AU / Double.pi)
        m.glowLength = length
        m.length = length
        if table.core > 0 {
            m.sheathExtinction = table.core * 2 / re
            m.sheathThickness = 0.6
            m.sheathLength = 0.15 * length
        }
        m.turbulence = k
        m.eddySize = PlumeTurbulence.lipEddy * re
        m.eddyGrowth = 0.05
        m.coflowShare = k
        return m
    }

    /// Readable plumes: a member whose light through its axis near the exit
    /// is under `readableFloor` gets a glow making up the difference, in its
    /// family's colour, over M1.5's vacuum length; at `flowFraction` of its
    /// rated flow, as M1.5 did, the floor times it (at most 1) and the
    /// length times 0.5 + 0.5 of it.
    public static func applyReadableFloor(_ m: inout PlumeMember, flowFraction: Double = 1) {
        let f = min(max(flowFraction, 0), 1)
        let x = min(m.exitRadius, 0.25 * m.length)
        let seen = march([m], from: m.exit + m.axis * x - perpendicular(m.axis) * (4 * m.radius(atX: x)),
                         direction: perpendicular(m.axis), range: 0...(8 * m.radius(atX: x)), steps: 64)
        let missing = readableFloor * f - seen.radiance.luminance
        guard missing > 0 else { return }
        let vacuumLength: Double
        switch m.family {
        case .kerosene: vacuumLength = 10
        case .hydrogen: vacuumLength = 12
        case .solid: vacuumLength = 24
        case .hypergolic, .coldGas: vacuumLength = 8
        }
        // The glow's own response there per unit of it (its profile across
        // and its fall along), so the floor is met where it is measured.
        var unit = m
        unit.glow = Photometry.RGB(1, 1, 1)
        unit.glowLength = max(m.glowLength, vacuumLength * m.exitRadius * (0.5 + 0.5 * f), m.isJet ? 0.6 : 0)
        unit.length = max(m.length, unit.glowLength)
        var bare = unit
        bare.glow = Photometry.RGB(0, 0, 0)
        let probe = (from: m.exit + m.axis * x - perpendicular(m.axis) * (4 * m.radius(atX: x)),
                     direction: perpendicular(m.axis), range: 0...(8 * m.radius(atX: x)))
        let response = march([unit], from: probe.from, direction: probe.direction, range: probe.range, steps: 64)
            .radiance.luminance
            - march([bare], from: probe.from, direction: probe.direction, range: probe.range, steps: 64)
            .radiance.luminance
        let extra = color(m.family).scaled(by: missing / max(response, 1e-6))
        m.glow = Photometry.RGB(m.glow.r + extra.r, m.glow.g + extra.g, m.glow.b + extra.b)
        m.glowLength = unit.glowLength
        m.length = unit.length
    }

    /// A unit vector across `axis`.
    public static func perpendicular(_ axis: Vec3) -> Vec3 {
        axis.cross(VisualShape.defaultReference(for: axis)).normalized
    }

    // MARK: Blackbody

    /// A full radiator's luminance in linear Rec. 709, cd/m², as the shader
    /// evaluates it: per channel exp(c0 + c1/T + c2/T²), Wien's law with a
    /// correction, fitted by least squares in log to `Photometry.blackbody`
    /// over 1,100-3,600 K (blue over 1,950-3,600 K, below which Rec. 709
    /// clips it): luminance within a few per cent (PlumeLookTests).
    public static func blackbody(_ kelvin: Double) -> Photometry.RGB {
        guard kelvin > 300 else { return Photometry.RGB(0, 0, 0) }
        let c = wien, u = 1 / kelvin
        func ch(_ i: Int) -> Double { exp(c[i].0 + c[i].1 * u + c[i].2 * u * u) }
        return Photometry.RGB(ch(0), ch(1), ch(2))
    }

    /// The fit's coefficients (c0, c1, c2) for red, green and blue.
    public static let wien: [(Double, Double, Double)] = {
        func rgb(_ t: Double) -> Photometry.RGB {
            let b = Photometry.blackbody(t)
            return b.color.scaled(by: b.luminance)
        }
        /// Least squares of log y against (1, u, u²).
        func fit(_ samples: [(u: Double, y: Double)]) -> (Double, Double, Double) {
            var a = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3), b = [0.0, 0, 0]
            for s in samples where s.y > 0 {
                let x = [1, s.u, s.u * s.u], l = log(s.y)
                for i in 0..<3 {
                    for k in 0..<3 { a[i][k] += x[i] * x[k] }
                    b[i] += x[i] * l
                }
            }
            // Gaussian elimination, 3 × 3.
            for i in 0..<3 {
                let p = a[i][i]
                for k in 0..<3 { a[i][k] /= p }
                b[i] /= p
                for r in 0..<3 where r != i {
                    let f = a[r][i]
                    for k in 0..<3 { a[r][k] -= f * a[i][k] }
                    b[r] -= f * b[i]
                }
            }
            return (b[0], b[1], b[2])
        }
        let warm = stride(from: 1_100.0, through: 3_600, by: 50).map { ($0, rgb($0)) }
        let blue = warm.filter { $0.0 >= 1_950 }
        return [fit(warm.map { (1 / $0.0, $0.1.r) }), fit(warm.map { (1 / $0.0, $0.1.g) }),
                fit(blue.map { (1 / $0.0, $0.1.b) })]
    }()

    // MARK: Reference march

    /// The light a ray picks up through `members` (no turbulence): from
    /// `origin` along unit `direction` over `range` (m), in `steps` equal
    /// steps at their middles, with Hillaire's energy-conserving step; the
    /// scattering lit by `sun` (lux, the unit direction to it, unshadowed)
    /// and an isotropic `ambient` (lux: 4π times a mean radiance), the
    /// Sun's phase taken along `phaseDirection` (the view ray's; the march's
    /// own direction when nil); `ambientResponse` is the radiance it adds per
    /// cd/m² of mean ambient radiance (its scattering seen through it). With
    /// `around`, the steps are equiangular
    /// about the ray's point at `around.t` (Kulla and Fajardo 2012), as
    /// dense as 1 / (h² + (t - around.t)²), as the shader steps across a
    /// small dense core. With `noise`, the field fluctuates on the noise it
    /// gives at each point (`JetFluctuations`). With `smoke` (the table, the
    /// local vertical), a mixing jet's smoke (its members' asymmetry the
    /// table's) is lit as the shader's march lights it (`plume_smokeLight`):
    /// the columns each member adds, the two-stream through them, faded into
    /// the single scattering over v 0.85-0.95, the ambient's response its
    /// light per unit of an isotropic ambient; so the impostors light as
    /// the march does. The shader's march without its jitter and the
    /// vessel's and the clouds' shadows.
    public static func march(_ members: [PlumeMember], from origin: Vec3, direction: Vec3,
                             range: ClosedRange<Double>, steps: Int,
                             sun: (direction: Vec3, illuminance: Photometry.RGB)? = nil,
                             ambient: Photometry.RGB = Photometry.RGB(0, 0, 0), phaseDirection: Vec3? = nil,
                             around: (t: Double, h: Double)? = nil,
                             noise: ((Vec3) -> JetFluctuations.Noise?)? = nil,
                             smoke: (table: SmokeStreamsTable, vertical: Vec3)? = nil)
        -> (radiance: Photometry.RGB, transmittance: Double, ambientResponse: Double) {
        // The two-stream's share: a mixing jet's smoke, faded out as it
        // balloons (the shader's smokeShare).
        let smokeShare = smoke.flatMap { sm in
            members.first.map { abs($0.phaseG - sm.table.asymmetry) < 1e-3 ? 1 - PlumeMember.smoothstep(0.85, 0.95, $0.vacuumBlend) : 0 }
        } ?? 0
        let view = phaseDirection ?? direction
        let n = max(steps, 1)
        let uniform = (range.upperBound - range.lowerBound) / Double(n)
        let a = around.map { atan((range.lowerBound - $0.t) / max($0.h, 1e-9)) } ?? 0
        let dphi = around.map { (atan((range.upperBound - $0.t) / max($0.h, 1e-9)) - a) / Double(n) } ?? 0
        let cosPhase = sun.map { (phaseDirection ?? direction).dot($0.direction) } ?? 0
        var t = 1.0, l = Photometry.RGB(0, 0, 0), response = 0.0
        for i in 0..<n {
            var at = range.lowerBound + (Double(i) + 0.5) * uniform, ds = uniform
            if let around {
                let phi = a + (Double(i) + 0.5) * dphi, c = cos(phi), h = max(around.h, 1e-9)
                at = around.t + h * tan(phi)
                ds = h * dphi / (c * c)
            }
            let p = origin + direction * at
            var s = PlumeMember.Sample(), phase = 0.0, weight = 0.0
            var columns = (sunDepth: 0.0, sunChord: 0.0, ambientDepth: 0.0, ambientChord: 0.0)
            let n = noise?(p)
            for m in members {
                let x = m.sample(at: p, noise: n)
                s = s + x
                weight += x.scattering
                if sun != nil { phase += x.scattering * henyeyGreenstein(cosPhase, m.phaseG) }
                if smokeShare > 0, let smoke, x.extinction > 0 {
                    let c = m.columns(at: p, extinction: x.extinction, sun: sun?.direction ?? smoke.vertical,
                                      vertical: smoke.vertical)
                    columns = (columns.sunDepth + c.sunDepth, columns.sunChord + c.sunChord,
                               columns.ambientDepth + c.ambientDepth, columns.ambientChord + c.ambientChord)
                }
            }
            let sigma = s.extinction
            guard sigma > 0 || s.emission.luminance > 0 else { continue }
            var source = s.emission
            // The Sun's light and the ambient's per unit of its radiance, per
            // unit of scattering: single scattering, or the two-stream's share
            // through the columns.
            var sunLight = 0.0, ambientLight = 1.0
            if weight > 0 {
                let p = phase / weight, t = s.tintedScattering
                sunLight = p
                if smokeShare > 0, let smoke {
                    let w = t.g / max(sigma, 1e-30)
                    let one = Spectrum3(1, 1, 1)
                    let lit = SmokeScattering.Light(sun: one, ambient: .zero, ambientUp: .zero, ambientDown: .zero,
                                                    cosView: cosPhase, cosAxis: view.dot(smoke.vertical),
                                                    sunDepth: columns.sunDepth, sunChord: columns.sunChord,
                                                    ambientDepth: columns.ambientDepth, ambientChord: columns.ambientChord)
                    var sky = lit
                    sky.sun = .zero
                    sky.ambient = one
                    sky.ambientUp = one
                    sky.ambientDown = one
                    let single = p * exp(-columns.sunDepth)
                    let viaSun = sun == nil ? 0 : smoke.table.source(albedo: w, light: lit).g / max(w, 1e-30)
                    let viaSky = smoke.table.source(albedo: w, light: sky).g / max(w, 1e-30)
                    sunLight = single + smokeShare * (viaSun - single)
                    ambientLight = 1 + smokeShare * (viaSky - 1)
                }
                if let sun {
                    source = Photometry.RGB(source.r + t.r * sun.illuminance.r * sunLight,
                                            source.g + t.g * sun.illuminance.g * sunLight,
                                            source.b + t.b * sun.illuminance.b * sunLight)
                }
                let a = ambientLight / (4 * Double.pi)
                source = Photometry.RGB(source.r + a * t.r * ambient.r, source.g + a * t.g * ambient.g,
                                        source.b + a * t.b * ambient.b)
            }
            let step = exp(-sigma * ds)
            let k = sigma > 1e-9 ? (1 - step) / sigma : ds
            l = Photometry.RGB(l.r + t * source.r * k, l.g + t * source.g * k, l.b + t * source.b * k)
            response += t * s.scattering * k * ambientLight
            t *= step
        }
        return (l, t, response)
    }

    /// Henyey-Greenstein's phase, normalised over the sphere (1/sr).
    public static func henyeyGreenstein(_ cosTheta: Double, _ g: Double) -> Double {
        let d = 1 + g * g - 2 * g * cosTheta
        return (1 - g * g) / (4 * Double.pi * d * d.squareRoot())
    }
}

extension PlumeLook {
    /// The exhaust's water freezing as it expands into vacuum (hydrogen and
    /// the hypergols): the free expansion cools the gas isentropically, T =
    /// Te (ρ/ρe)^(γ-1), until its water saturates over ice (Murphy and Koop
    /// 2005); a share of it then condenses into small ice spheres that
    /// scatter sunlight (Mie). The ice follows the gas, so it lies where the
    /// expansion has thinned it past saturation: first in the plume's thin
    /// outer layer, a conical shell, then through the core further out. The
    /// J-2's in vacuum: saturation about 50 m out on the axis (Wu 1975: onset
    /// 41-55 m from the S-IVB's nozzle).
    public enum Ice {
        /// The share of the exhaust's water that condenses: Kung, Cianciolo
        /// and Myer (1975) found 5-10 % for Apollo 8's S-IVB at TLI; Wu
        /// (1975) 10.5 %, Bernhardt 12.2 % (CONF-7906180 §2.5), M.
        public static let condensedWater = 0.10
        /// The ice spheres' radius (m): SP-201's photometry of Apollo 8's
        /// TLI cloud (as bright as the full Moon, scattering isotropically)
        /// bounds it at 0.1 µm and needs particles near that bound for its
        /// brightness. L: Kung et al.'s 7-10 nm would scatter a thousand
        /// times less per kilogram.
        public static let radius = 0.1e-6
        /// Ice's density (kg/m³) and refractive index in the visible (H).
        public static let density = 917.0, index = 1.31
        /// The water has all frozen by this factor of density past
        /// saturation (twice the distance: nucleation and growth), L.
        public static let ramp = 4.0
        /// The wavelengths the channels stand for (m): Rec. 709's
        /// primaries' dominant wavelengths.
        public static let wavelengths = (red: 612e-9, green: 549e-9, blue: 465e-9)

        /// The ice's scattering per kilogram at green's wavelength (m²/kg),
        /// per channel over green's, and its asymmetry.
        public struct Optics: Equatable {
            public var massScattering: Double
            public var tint: Photometry.RGB
            public var asymmetry: Double
        }

        /// Mie's, for spheres of `radius` (no absorption).
        public static let optics: Optics = {
            func at(_ lambda: Double) -> (kappa: Double, g: Double) {
                let q = Mie.efficiencies(sizeParameter: 2 * Double.pi * radius / lambda, index: index)
                return (3 * q.scattering / (4 * density * radius), q.asymmetry)
            }
            let r = at(wavelengths.red), g = at(wavelengths.green), b = at(wavelengths.blue)
            return Optics(massScattering: g.kappa, tint: Photometry.RGB(r.kappa / g.kappa, 1, b.kappa / g.kappa),
                          asymmetry: g.g)
        }()

        /// Water's saturation pressure over ice (Pa) at `t` K: Murphy and
        /// Koop (2005) eq. 7, for T above 110 K, H.
        public static func saturationPressure(_ t: Double) -> Double {
            exp(9.550426 - 5_723.265 / t + 3.53068 * log(t) - 0.00728332 * t)
        }

        /// The gas's density over the exit's at which the free expansion's
        /// water saturates over ice: x pe δ^γ = p_ice(Te δ^(γ-1)); nil for
        /// an exhaust without water.
        public static func onsetDensity(waterFraction x: Double, exitPressure pe: Double, exitTemperature te: Double,
                                        gamma g: Double) -> Double? {
            guard x > 0, pe > 0, te > 0, g > 1 else { return nil }
            func excess(_ lnd: Double) -> Double {
                let t = te * exp((g - 1) * lnd)
                return log(x * pe) + g * lnd - log(saturationPressure(t))
            }
            // Saturated at the exit already: at once.
            if excess(0) >= 0 { return 1 }
            // Down to where the expansion reaches the fit's 110 K.
            var lo = te > 110 ? log(110 / te) / (g - 1) : 0, hi = 0.0
            guard excess(lo) > 0 else { return nil }
            for _ in 0..<80 {
                let mid = 0.5 * (lo + hi)
                if excess(mid) > 0 { lo = mid } else { hi = mid }
            }
            return exp(0.5 * (lo + hi))
        }

        /// The ice of an engine of `spec` in `state`: its extinction at the
        /// exit's density (1/m, green; the share of the water condensed, as
        /// dense as the gas) and the density over the exit's where it begins.
        public static func condensation(_ spec: ExhaustSpec, state s: PlumeState)
            -> (extinction: Double, onset: Double)? {
            guard let onset = onsetDensity(waterFraction: spec.waterFraction, exitPressure: s.exitPressure,
                                           exitTemperature: s.exitTemperature, gamma: s.gamma),
                  s.exitDensity > 0 else { return nil }
            let waterMass = spec.waterFraction * 0.018015 / spec.molarMass
            return (optics.massScattering * condensedWater * waterMass * s.exitDensity, onset)
        }
    }
}
