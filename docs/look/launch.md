# The launch on the pad (M1.6 launch sequence)

How LC-39A and P4's launch effects follow the live terminal count, and how
the ground cloud is sized from its physics. The count itself, the hold-down
and the launch window are the core's (`docs/AS506-datasheet.md` §18). Grades
as in the datasheets: H high, M medium, L low.

## The pad runs on the count

- The pad scenarios (`as506-pad`, `apollo8-pad`, the Earth-orbit return,
  Apollo 13, the engine-out) open running in a hold of the count at T−35 s,
  the F-1s off. Space resumes it (`Simulation.stage`); the pilot decides
  when to launch. Apollo 7's deorbit opens running too. No scenario opens
  paused.
- `Scenario.firstMotion` keeps the stack placed at first motion with the
  F-1s at full thrust (`as506-first-motion`, `apollo8-first-motion`, not in
  the app's list): the other tracks' tests and shot specs that drew the
  firing stack at first motion use them, unchanged. Their count is
  released at the historic 0.30 s (`VesselLibrary.releasedCount`) and drives
  nothing.
- The scene carries the count (`RenderScene.launch`, a
  `TerminalCount.Record`) and LC-39A's countdown on it
  (`RenderScene.Site.countdown`, `LC39A.Countdown(_:at:)`): the arms'
  timings of the historic launch nearest the planned range zero, with the
  count's own range zero (while it holds, range time stands at the hold),
  release, first motion and liftoff switches. The vessel and shadow passes
  place the moving elements on it.

**What was broken.** The site's moving elements were placed on a historic
countdown, the launch nearest the epoch (`LaunchCountdown.nearest`), and the
scenarios opened paused at first motion. So the preflight arms (1 and 2)
and the hold-down links were only ever seen already retracted or released,
and any launch off the historic second would have moved them at the
historic times: a count held or resumed late would have shown arms 1 and 2
swinging, the hold-down links releasing and the in-flight arms and tail
service masts retracting while the stack still stood, or long after. The
app's frames themselves did place the elements each frame (flown in the app
on main and on this branch, scratch harness): nothing else was wrong with
the drawing. Now the elements move on the count: arm 1 from its T−30 s
command, arm 2 from T−16.2 s, the hold-down links at the release, the
in-flight arms and the masts at the liftoff switches the count finds (0.20
s after the release, the controlled release's rise, against the 0.16 s
estimated before). The count finds them, and first motion, at the end of the
step that crossed them, so a frame's record holds what its last step did;
until it has, the countdown has them infinitely far, never at the historic
estimate (which is earlier: an umbilical burst there would come twice).

**A scrub.** An engine lost before T−0 scrubs the launch: nothing more
moves, and the pad's exhaust effects run their windows from the cutoff
instead of first motion, so the clouds stop being integrated and filled 480
s after it (and a reset later rebuilds nothing). The stack stands loaded, so
its LOX tank's fog and the umbilicals' trickle stream on, as in a hold. An
engine lost before its start command never starts: no smoke, no flash from
it; one lost after its command smokes until it stopped. The count records a
loss at the step's start whoever made it, the IU's failures (F+digit, a
script's `fail`) too, which it applies after the count's update
(`TerminalCount.programmed`).

**Left on the rods.** An engine lost after commit does not stop the
release, and the rest may not lift the stack against its weight and the
rods' 3.2 MN (four F-1s do after about 39 s, three after about 140 s, two
after about 340 s; one alone never). While it stands released, the count
records each F-1 that stops burning there at the step's start, as the
journal records its cutoff: lost, run dry, or shut down by the throttle (the
pilot's X, a script's `throttle:0`; `TerminalCount.programmed`, after the
throttles). The record keeps it stopped if the throttle lights it again, as
an F-1 could not restart. The trench and the clouds are fed what burns: the
count's thrust up to the release, the emitters' flow after it (on a rebuilt
history the journal's cutoffs, none from an engine lost by the release), so
a throttle cut leaves only the F-1s' 0.66 s tail-off. The pad's windows stay
open while an F-1 burns on the rods, and run from where the last stopped
once none does, until first motion is found.

## Effects on the core's thrust

- Before first motion each F-1's thrust is the count's (`TerminalCount`):
  the plumes read it through the thrusters (P2's volumes only through
  thruster levels), and P4 through the scene's record
  (`LaunchEffects.Ignition`) up to the release (the emitters' after it, on
  the rods too), which also rebuilds a history the frames did not see. The 1-2-2 start shows: engine 5 lights at T−3.05 s, 1 and 3 at
  −2.75 s, 4 at −2.65 s, 2 at −2.55 s (FER-506 Table 2-2 and Figure 5-2).
- **Start smoke** (`LaunchEffects.startSmoke`): from each engine's start
  command its gas generator's fuel-rich turbine exhaust, 2.9 % of its
  rated flow at 887 K (`ApolloExhaust.f1`'s film, R-3896-1: M), leaves the
  nozzle before the chamber lights. It falls into the trench and leaves it
  hot, half up through the ML's opening around the vehicle (a chimney:
  √(g h ΔT/T)), half out of the trench's exits (the split L). Its soot,
  2 % of the gas (L), at the medium's 10 m²/g makes it optically thick
  (about 190 across a 3 m eddy), at the medium's soot albedo, 0.25. Dark kerosene smoke rising round the base from T−6.4
  s.
- **Ignition flash** (`LaunchEffects.ignitionFlashes`): at each engine's
  ignition the TEA-TEB igniter burns with the LOX, its boron green (BO₂'s
  bands about 545 nm), for a fraction of a second: a held flash of 16
  emissive puffs at the nozzle exit, from the count's ignition epochs.
  Above 10× a flash is held into the frame after it ended (P3's rule), so it
  is requested up to a frame's interval past its life. Brightness and
  duration are L.
- The LOX tank's fog and the umbilicals' trickle stream while the count
  holds, as they did on the pad.

## The trail (`ExhaustTrail`)

The S-IC's exhaust left in the air below 40 km, carrying on P2's far field
where the plume hands it over (look round 2, LR5 PR1; PR2's `TrailColumn`
replaces the puffs).

- **The column handed over** (`PlumeAirflow.Column`, `trailHandover`): the
  cluster's merged far field at the hand-over, as P2's march has it there
  (beyond 1.15 of its merge), unfaded and without its turbulence, projected
  side-on: τ through the axis, the cross-section C = ∫ τ dy, its soot's and
  its scattering's shares, P2's g; and λ = ṁ/V_air, the F-1s' flow over
  the airspeed (at least 1 m/s). Held to a march across P2's own field
  within 3 % (`ExhaustTrailTests`).
- **The puffs** carry it on: a line of P3's puffs, each (1 − ρ²/R²)² in
  depth, has the column (16/15)(R/s) τ0 (1 − y²/R²)^(5/2); its radius is the
  column's C/((5π/16) τ), its spacing s = (16/15) R τ0/τ at most half a
  radius, τ0 the deepest of a palette's rows (0.1 to 3.2 by factors of two)
  that allows it; its albedo is laid between the palette's two columns
  either side of the column's (0.2 to 0.95). A line's half-maximum width is
  within 10 % of the field's.
- **Stratified:** one lattice of strata, `spacing` long, runs along the
  path from piece to piece; each puff starts in its own stratum where the
  path was at its age (a source velocity along the chord), at rest in the
  air. No step from a puff to the next exceeds 2.6 strata (random places
  along a line, as before, left gaps of five to eight). A stratum still
  within the fade when laid gets its own request, its puff at the
  stratum's newer end, so it spawns faded out rather than jittered up to a
  stratum into the fade. The spacing is per metre of ground path, so the
  line's depth in the air is the column's times |V_ground| / |V_air| (the
  wind's share; PR2's nodes are per metre of air).
- **The fade:** P3's puffs fade in linearly with age, and P2's plume fades
  out linearly over the window x ± w (it was a smoothstep). The puffs are
  laid at x − w and fade in over the time T a puff at rest in the air takes
  to recede the window's 2w while the airspeed V grows at A (V T − ½ A T² =
  2w), so the one crossing it now is wholly in; the lifetime is one value
  (480 s) so that the share is a clock, at most 20 s at the pad. The two
  would sum to one for point puffs at a steady airspeed. As drawn they do
  not: each puff's billboard spreads its depth ±R along the axis (R about
  1.3-1.6 w), and the airspeed still rises while the puffs cross. Seen
  side-on, P2's faded field and the laid puffs together, over P2's unfaded
  field across the window, judged over 8 seed realisations of the puffs
  (`ExhaustTrailTests.testJointsAxialProfile`; one seed's extremes move by
  several per cent with the order of the pad's requests): the lowest value
  averages 0.983 ± 0.018 at T+15 s, 0.996 ± 0.018 at 30 s, 0.806 ± 0.056
  at 60 s and 0.938 ± 0.027 at 120 s, the highest 1.07-1.13. At T+60 s the
  puffs fall 16-19 % short of P2's field at the joint (a stated bound of
  0.78 on the mean). PR2's Gaussian nodes, fading by the distance each has
  gone, make it exact (its own test within 1.1 % at T+60 s).
- **A rebuild** models the column at each piece's height, airspeed and
  flow (`ExhaustTrail.modelColumn`: the F-1s as the scene gives them,
  along their axes in the air there, each at its own flow from
  `LaunchEffects.engineCutoffs`, the journal's cutoffs and any engine the
  count lost by the release), in 250 m bins: within 5 % of the frames'
  along the flight. A frame at warp does the same away from the vehicle.
  After an engine out the rebuild lays the frames' extinction per
  kilometre of height within 6 %.
- **Along AS-506's flight** the column goes from depth 1.9 and 36 m wide
  (T+3 s) through 1.2 and 56 m (T+60 s) to 0.37 and 219 m (T+120 s); its
  albedo is 0.58 (P2's soot at 0.25 and its condensate at 0.8) until the
  afterburning fades.
- **What P2's column does not hold:** it keeps its cross-section from the
  exit to the hand-over (σ ∝ (r_e/r)²), while the exhaust slows from the
  jet's 2.6 km/s to the air, so λ grows by u_j/V_air: about 10 at T+60 s.
  Its soot then implies 0.008 % of the exhaust at T+60 s (at 7.5 m²/g),
  where at its exit it is 0.39 %, 0.096 % past the afterburning (the
  study's "P2's implied 0.07 %" estimated this). Those take P2's depth as
  7.5 m²/g of extinction; the launch cloud's optics take Bond and
  Bergstrom's 7.5 m²/g as absorption, 10 m²/g of extinction at P2's albedo
  0.25, and read the same depth as 0.29 % and 0.072 %. Decision 12 replaces
  both with LR5's `KeroseneSoot`. PR2's extinction from
  mass takes λ.

## The ground cloud (`GroundCloud`)

The F-1s' exhaust and the pad's water, the flame deflector's two jets out of
the trench, the deck's wall jet once the plume outgrows the ML's opening,
and the buoyant cloud each feeds:

| item | value | source | grade |
|---|---|---|---|
| exhaust heat | 11.7 MJ/kg: c_p (T_c − T_a) at 3,616 K (c_p from the exit's γ 1.233 and 23.04 g/mol) and the afterburning of its CO (34.6 %) and H2 (10.3 %) | CEA row F-1 | H (the run) |
| radiated by the sooty flames | 25 % | a kerosene pool fire's 20-35 % | L |
| water | the trench-side nozzles' 8,000 gpm while the exhaust reaches the trench; the deck's 29 nozzles' 50,000 gpm for 30 s from liftoff, then 20,000, in the deck's share; boiled as far as the heat goes. Apollo 16's report gives 8,000 into the trench and 20,000 onto the ML, pad and trench, 28,000 in all (TM X-2935, p. 18), and SA-501's caption 28,000 "to cool the flame deflector and trench": P4 had 28,000 in the trench and 50,000 on the deck, counting the 20,000 twice | AS-506's press kit (NASA 69-83K, pp. 167-168) | H |
| buoyancy flux at full thrust | about 3.1 × 10⁶ m⁴/s³ (g Q / (ρ c_p T)) | derived | — |
| deflector | each face 46° (12 m over 11.5 m); an inviscid jet keeps sin θ cos θ, half its momentum, on each side | LC39A datasheet §8 (MOON) | L |
| jets | round momentum jets from the deflector: u = 7.0 √(M/ρ)/x, b = 0.107 x, Q = 0.25 √(M/ρ) x; at the exits (68.6 m) about 270 m/s and 7.3 m in half-width, the trench's own size | Fischer et al. 1979, Table 9.1 | H (the law) |
| jet front | half the centreline speed (a starting jet) | Turner 1962 | M |
| runout | 3 jet lengths l_M = (M/ρ)^¾ / F^½ (about 280 m beyond the exits) before buoyancy lifts the jet | a wall jet's lift-off | L |
| deck | the plume striking the deck turned radial with all the momentum it brings | a jet on a plate, inviscid | M |
| the jets' fall (look round 2) | their buoyancy slows them on the way down, a forced fountain's jet: dM/dz = −F Q/M with Fischer's Q = 0.25 √M z, so M(h)/M0 = (1 − (h/z0)²)^⅔, z0 = √(16/3) M^¾ F^−½, about 500 m at the rated flow; 0.89 left at 200 m, half at z_m. The deck lobe and the trench's take what is left (the trench's few metres further down ignored, under 0.5 %) | Fischer et al. 1979; the fountain's fluxes as in the reach | M |
| the split (look round 2) | P2's per-jet geometry, one model with P2's wall jet: each F-1 jet's cross-section where its axis meets the deck, P1's R(h), against the ML opening's square; the rest goes down the opening. At T+8 s (65 m of climb) a third meets the deck | `PlumeImpingement`, P1 | M |
| the reach (look round 2) | the jets' penetration as a fountain: z_m = 1.85 M^¾ F^−½ with the physical fluxes (Turner's constant; 2.46 r0 Fr0 with the fluxes per π), M = thrust/ρ, F the jets' own buoyancy flux, GroundCloud's (3.2 × 10⁶ m⁴/s³); all of the exhaust reaches the pad below z_m, none from z0 = √(16/3) M^¾ F^−½ (about 1.25 z_m), where the jets' momentum is spent on the way down (the jets' fall, below), smoothly between, so that what reaches the pad always brings momentum (Turner's initial overshoot to about 1.5 z_m left out: L). About 400 m at the rated flow, gone by 500 m (Seban et al.'s 2.35 r0 Fr0 for heated air jets aimed down: 381 m). In standard sea-level air, as P2's members see it. It replaces P4's fade of half at 45 m of climb (L) | Turner 1966, J. Fluid Mech. 26, 779, as Cooper and Hunt 2004 and Huang, Burridge and van Reeuwijk 2023 state its fluxes; Seban, Behnia and Abreu 1978 | M (the convention from those) |
| one model's limit | P4's sources put the cluster on the pad's axis with its jets straight down (a rebuilt history rises straight up); P2's members see the tower-clearance yaw (1.25° from T1+1 to T1+8.75 s, back to 0 by T1+10 s). During it the jets tilt toward the tower while the vehicle drifts away, so their hit points move only about 3 m by T1+8 s; after it nothing nulls the drift's 2.1 m/s, and they are 10-13 m off by T1+11-12 s. So P2's deck share is up to about 15 % above P4's from T1+7.5 to T1+11 s, the two converging by about T1+12 s as the jets outgrow the opening | the fix-check's replica of AS-506's yaw program | — |
| clouds | Morton-Taylor-Turner thermals, α 0.25, fed at their jets' ends with the jets' volume and buoyancy, on the launch day's sounding (its stability N² and winds) | MTT 1956 | M |

Plausibility, not a fit (`GroundCloudTests`):
- the jets 250 m beyond the exits by T+5 s, and the clouds past the tower
  within seconds;
- at 15 s the cloud is 952 m across (Apollo 16: 750 m);
- at 30 s it is 1.08 km across (Apollo 10 and 16: 1.2-1.3 km), its top at
  0.74 km (Apollo 16's south lobe: 0.5 km);
- the south trench cloud's top is at 1.18 km at 60 s, 1.76 km at 120 s and
  2.14 km at 180 s (Apollo 16's south plume: 0.8, 1.65 and 2.2 km); the
  deck's cloud is 1.05 km at 60 s and 2.21 km at 180 s.

Sources: TM X-2935 Figs. 3 and 4; Apollo 10's plume in CR-61326 (Dumbauld
et al.'s handbook) Fig. E-9.

Apollo 16's cloud stabilised with its centre line at about 2.2 km by
T+2.5 min, some 800 m deep, under a subsidence inversion at about 2 km (TM
X-2910). The model's clouds are about as deep, 900 m. Their volume-weighted
centre at T+2.5 min, though, is 1.5 km, 30 % lower, still rising at
5.5 m/s and slowing; AS-506's sounding has no such inversion. That is
another vehicle (AS-511) and another day (16 April 1972), and the model's
clouds rise too little. By T+240 s the clouds hold 287 t of exhaust: 155 t
from the trench, 132 t from the deck. Nothing in the model was adjusted to
these.

**Filling them.** P3's particles are parcels that entrain and drag on their
own; a crowd of small ones would rise as small thermals, far slower than
the one cloud they make. So the particles are eddies riding the flows'
similarity solutions (`LaunchMaterials.eddy`): an eddy of a share s of the
flow's radius grows by s α per metre through the air and drags with
C_d = (8/3) s α, which makes P3's drag, (3 C_d / 8)(ρ_a/ρ_p) u²/r, the
flow's own deceleration (u ∝ 1/x for a jet or a thermal at the air's
density; a hot, light one faster, as a light jet's near field is).

- The jets' eddies (`p4 pad exhaust`) are born at the exits with the jet's
  speed, 0.7 of its half-width, and the temperature its heat gives the
  volume it carries (the trench's and the deck's alike: the heat their
  clouds get, once their water has boiled); as many as fill 30 % of that
  volume (L, the look's density). Each carries its share of what the jet
  carries out a second (sprite v2, below). The deck's take their speed and
  volume from GroundCloud's deck lobe, its layer's (`GroundCloud.jetSpeed`,
  `jetFeed`).
- The clouds' eddies (`p4 ground cloud`) are born inside the thermals,
  a fifth of their radius, with the cloud's rise and the wind and its
  growth, living 20-32 s; as many as keep 3 × its volume covered (L), each
  its share of what the lobe holds, so a thin cloud's eddies are faint, not
  few. A stem of eddies rises from each jet's end into its cloud while it
  is fed, each the jet's fluid at its front.
- The clouds' eddies are born moving with their lobe: placed back along its
  motion by their ages (`sourceVelocity`), nothing added on.
- A rebuilt history (a snapshot, a reset) integrates the clouds from the
  first start command on the same 0.05 s grid and fills each slice from the
  lobe as it was then (`GroundCloud.state(at:)`, its 0.5 s samples): its
  centre carried on to now along its motion then, its radius, eddies and
  rise; so frames and rebuilds agree (`LaunchSequenceSceneTests`: the eddies'
  mean size within 10 %).
- A rebuilt climb off the pad is `LiftoffRise`'s, with the live count's
  controlled release in closed form over its stroke (the first-motion stands
  have none): what it puts the live climb behind the stands' is the core's
  within 5 % (0.7, 1.9 and 4.0 m at 2, 5 and 10 s after first motion).

Seeds: every request takes a fresh seed from its key and the producer's
running serial (`LaunchEffects.nextSeed`, `ParticleRandom`), and the
continuous emitters' counts carry their fractions, so neither the emission
nor the noise repeats; the eddies' ages are stratified within each slice,
their positions and radii drawn per particle.

## Sprite v2 (look round 2, LR4's A0)

P4's pad exhaust, ground cloud, start smoke, ignition flash and cold vapour
are Gaussian sprites (`ParticleSprite.gaussian`, `GaussianSprite`; P3's
other smoke keeps its billboards). They draw the pad's cloud until
`LaunchCloudPass` lands, and at the tiers that do not march it after.

- **Optical depth from mass.** Each puff carries its extinction
  cross-section (`EmitRequest.crossSection`): its soot at the medium's 10
  m²/g and the condensate the saturation adjustment of its mixture leaves
  on 10 µm droplets (`GroundCloudField.carried`, `LaunchCloudOptics.puff`),
  the medium's own content. A jet's eddy takes its share of what the jet
  carries out a second, mixed into the volume it brings; a cloud's eddy its
  share of what its lobe holds, its mixture's mean and the deluge's spray
  it carries (`SprayDrops`, geometric at the drops' mass-mean diameter,
  scattering with the droplets' phase: L, 0.87 against 0.85); a stem's the
  jet's fluid at its front (the jets carry no spray); the start smoke's its
  share of the gas generators' soot. The cross-section is kept as the puff grows. P4's old rule (all
  the water condensed, 0.5 % soot, a fixed 30 through a cloud eddy, fewer
  eddies as a cloud thins: L) is gone.
- **Its albedo** is its content's: the droplets' share of its extinction
  (`EmitRequest.dropletShare`, a byte of the particle) between the soot's
  0.25 (P2's, warm-tinted: L) and the droplets' 1, the asymmetry weighted
  by the scattering (`LaunchCloudOptics.optics`' rule).
- **Its shape** is an isotropic Gaussian, σ a third of its radius (which
  holds 97 % of its mass). Its column at impact b is the closed-form line
  integral K/(2πσ²) e^(−b²/2σ²), with no sphere normal, drawn out to where
  it falls to 0.01 (at most twice its radius), softened to nothing over the
  last 15 % of that (L, the overdraw).
- **Soft depth.** The near plane and the scene (the texel's footprint's
  farthest depth, LR0) cut the ray exactly: the column in front of them is
  the Gaussian's error function (`orbit_erf`). From its far side, its
  centre's view depth plus its extent, no scene cuts it: its clip code.
- **Light**, at one shading point: where light falling as e^(−x) from the
  visible entry is centred, −ln((1 + e^(−τ))/2) deep (placed on the
  Gaussian by the logistic inverse of its distribution). There:
  - the Sun's single scattering through the puff's own closed-form column
    to the point, which lights its sunward side and shadows the other with
    no normal;
  - its many scatterings, LR5's two-stream (`SmokeScattering`) of the chord
    to the Sun through the centre, taken at three depths per puff and
    interpolated by the point's;
  - the sky's SH9 along its dominant axis and the plume lights (each a
    line of isotropic elements, R2's), through the centre;
  - any glow.

  One point and the centre's chord are L: the cost of a sprite against a
  march. A first version shaded four of the header's segments each by the
  whole source function; it cost 11 times P3's billboards at T+8 s.

**Cost** (`LaunchEffectsCostTests`, 60 rounds at 3024×1964, High, P4's share
with R6's slots running anyway), against P3's billboards:

| phase | billboards | Gaussian sprites | puffs drawn |
|---|---|---|---|
| pad, T+0.3-2.8 s | 0.17 ms | 0.43 ms | 1,070 |
| T+4-6.5 s | 0.27 ms | 0.47 ms | 3,680 |
| T+8-10.5 s | 2.19 ms | 4.15 ms | 25,600 |
| T+15-17.5 s | 0.78 ms | 1.20 ms | 1,480 |
| T+30-32.5 s | 0.08 ms | 0.05 ms | 4 |

At T+8 s up to the scene's cut it costs 1.9 ms (under the billboards' whole
2.2); the self-shadowing at the shading point about 1 ms more, and the 3-D
noise sample about 1.2 ms (2.9 ms without it). Moving the quad's edge from
1/255 to 0.01 saved about 0.1 ms. After `LaunchCloudPass` the pad cloud's
puffs are drawn only where it is not marched.
- **Noise.** Its depth is modulated by the volume noise sampled in 3-D at
  the shading point, in the world's axes about the puff: it turns with
  neither the camera nor the view (P3's depth of modulation, L).
- **The Medium tier** (`particle_gaussian_fragment_medium`) draws the same
  puffs: the same column, cut the same way, from the same mass. It shades
  each at its centre (the Sun through half its central column, its many
  scatterings there) with no noise. High's shading point, self-shadow and
  3-D noise cost about as much again as the column, so Medium costs about
  what P3's billboards did, LR4 Medium's "about 0 net" (§3 of
  `look-round-2.md`). A sunlit puff is about a tenth brighter there,
  unshadowed by its own column (`testGaussianSpriteDrawsItsColumn`). It is
  drawn at `ParticleQuality.medium`.
- **The static fallback on the pad** (look round 2, decision 2: "LR4 runs
  at Medium on the pad when the measured frame has no room"). At High the
  sprites take the Medium tier while the exits are 17.5-43 m above the deck
  (`LaunchEffects.gaussianShading`).
  - That band is where LR0's ledger has the ML-base frame, P2's 62 m view,
    over the pad's 13.0 ms: AS-506's T+4.9-7 s, where P2's plumes march
    for 6.8-7.2 ms. In the live count it runs from T+4.90 to 6.95 s.
  - Each end cross-fades over about half a second at the climb's speed
    (13-17.5 m in, 43-50.5 m out). High's shader blends its noise and
    shading point to Medium's, reaching it exactly at 0, so the puffs do
    not pop (`testGaussianSpritesFallBackWhileTheExitsPassTheMLBase`).
  - It is keyed on the exits' height, not timed: the same run to run, in
    snapshots and goldens, and for every vehicle. `p4-pad-ignition` (T+0.3
    s) and `p4-liftoff` (T+8 s) are drawn at High.
  - A dynamic frame governor is R7's.

`GaussianSpriteTests` and `ParticleRenderTests.testGaussianSpriteDrawsItsColumn`
hold it: a glowing puff's light summed over the image is E ∫(1 − e^−τ) dA
within 1 % (thick, and one cross-section at two radii). R6's OIT layer
loses fragments of coverage under about 0.002 at 30 m to its half floats
(a thin puff of central depth 0.008 lost a quarter of its light), billboards
and Gaussian sprites alike: for R6.

What the sprites now show is the medium's physics, with #115's soot and
spray. Near the pad there is no condensate, and the clouds are the soot's
grey, as the S-IC static firings' "dark gray":
- **The trench's clouds** have an albedo of about 0.27. The spray is 2-6 %
  of their extinction, and the soot's depth through them is 4-5.
- **The deck's cloud** is lighter while the deluge's spray is in it. The
  drops are about half of its extinction at T+8 s and an eighth at
  T+20 s, and its albedo goes from 0.59 at T+8 s through 0.52 at T+10 s
  and 0.42 at T+15 s to 0.35 at T+20 s.
- **The trench jets' stems** turn to droplets once the deluge takes the
  jets' heat: up to 0.98 of a puff's extinction from T+20 s.
- **From T+25 s** the spray is gone, and both clouds are the soot's 0.25
  until they condense aloft.

## The launch cloud's medium (look round 2, LR4)

Look round 2 makes the pad's cloud a medium (`docs/m16/look-round-2.md` §3,
decision 3): the trench jets, the deck's wall jet, the clouds and the start
smoke are marched, not drawn as puffs. This first part is the scene's side,
pure Swift in OrbitScene. The pass that marches it, and sprite v2 for the
flash, the cold vapour and Low, come after LR0's reconstruction. Until then
P4's sprites still draw the cloud.

**What the clouds carry** (`GroundCloud`, extended). Each lobe also counts
the soot it carries (`LaunchCloudOptics.sootYield`), the air it entrained
with that air's vapour, and its last step's feed. The F-1s' start smoke,
the gas generators' 2.9 % at 887 K from each start command to its
ignition, feeds three small thermals of its own: half up through the ML's
opening, a quarter out of each exit (P4's split, L). All three are
integrated apart, so P4's sprites still see the lobes they did. As the
trench's jets run, the field takes all three into the trench's clouds:
the exits' smoke through which the jets run, and the chimney's, round the
vehicle over the opening, taken in by the jets down it, half to each. The
share swept rises smoothly with the exhaust the trench has carried, over
its first two seconds of full flow (L), the rest staying where it was. No
start smoke lingers round the vehicle.

Every jet's front runs at half its jet's speed (a starting jet, Turner
1962): the trench's at the round jet's centreline speed, and the deck's,
since round 2, at its own wall layer's. The deck's cloud is fed its wall
jet's own volume flux, 2πρδu0 ∫p, four to six times Fischer's round-jet
0.25 √(M/ρ) x that the trench's clouds take. The water takes all the heat
it can, or all the water boils, branched explicitly, so no rounding
residue is left as heat.

**The field** (`GroundCloudField`). It is built from GroundCloud's state
alone, so a rebuilt field is the frames' to the bit. It holds at most 12
similarity primitives, each with a closed-form shape whose integral is one:

| primitive | law | source | grade |
|---|---|---|---|
| trench jets | round momentum jets from the deflector: the concentration's e-folding radius λ 0.107 x, λ = 1.19; mass per unit length (1 + λ²) x / (7.0 √M) per kg/s; along the ground at the exits' mid-depth, mirrored in the grade | Fischer et al. 1979, Table 9.1 | H (the law) |
| deck wall jet | P2's continued from where P2's ends (`WallJetHandover`), or from the jets' footprint if that is beyond: its half-thickness there, growing 0.087 a metre, P2's top-hat profile across it; the speed that keeps all its momentum in that layer. It carries P2's own flux of exhaust where P2's ends, within 1 % (the members' flow times their deck shares, one model with PadExhaust) | Poreh, Tsuei and Cermak 1967; P2 | M |
| clouds | ring thermals: a Gaussian torus about the cloud's vertical axis (ring 0.35 R, core 0.5 R, stretched 1.2 upward), mirrored in the deck's level, which GroundCloud rests them on | the look of Scorer's thermals | L |
| stems | pure plumes from each trench jet's end up into its cloud, top-hat α 0.117; faded in over the cloud's lift-off (half its radius) and as the jet's buoyancy flux rises past 5 % of a trench jet's at full thrust (L) | MTT 1956, List 1982 | M |
| start smoke | its three thermals, as the clouds, taken into the trench's clouds as their jets run | — | L |

A lobe's exhaust, water, smoke, soot and heat are shared between its jet
and stem and its cloud. The jet and stem get what flows in them at the
feed's steady flow: the flow over the speed that carries it, out to the
front.
- The deck's front runs at half its layer's speed, slower than its fluid
  (0.87 of the layer's), so its wall jet holds less than has flowed in and
  its cloud keeps the rest.
- A trench's front runs at half its round jet's centreline speed, but the
  jet carries its concentration at u_c/(1 + λ²), 0.41 of it. The steady jet
  out to the front would hold about 1.2 times what has flowed in, so the
  trench's cloud, the starting jet's head, keeps at least half of each
  thing its lobe holds (L, `headShare`), and the jet and stem take at most
  the rest. That is the head's length: the jet is drawn at its steady
  density out to where the exhaust the cloud can give runs out, and the
  head holds the rest. At steady full flow that is 0.64 of the way to its
  front far from the exits, about 0.7 with the exits' 68.6 m and its taper
  (0.69-0.99 from T−2 to T+8 s, further as the climb cuts the trench's
  flow). Its stem, from there, takes what the cloud has left to give, at
  most its steady content: none while the head binds.

The share is taken for each thing apart, none richer in the jet and stem
than the exhaust. With the trench's head share no thing is driven to
nothing in its cloud; the deck's head share is 0, so a thing that bound
there would empty the deck's cloud of it (in the runs so far its wall jet
never binds). The spray is no such thing: the jets carry none, and the
clouds keep all of it (below).

The deck's wall jet, as far as P2 draws it, is P2's (`inPlume`). So the
field's totals are the clouds' to rounding, and integrated over space they
are within 1 % (`GroundCloudFieldTests`). The exhaust's own water is part
of its mass; the vapour budget adds what its hydrogen makes burning.

**Condensate.** It is not carried. At each point, the mixture of what the
primitives bring there with the air (the cloud's own entrained air, blended
to the ambient air at its edge) is saturation-adjusted: c_p (T − T*) =
L(T) q_c (`MoistAir.adjust`). Saturation over water is Wagner and Pruss's
(IAPWS-95 within 0.01 %, H), Murphy and Koop's below the triple point. This
replaces P4's "all of the water condensed" (L).

**The spray** (`SprayDrops`, decision 10). Half the deluge's water (L: the
atomised share, unsourced) is
atomised into drops that the clouds carry; the rest boils where the
exhaust strikes it, as far as the heat goes.
- Their size as atomised is 100 µm in diameter: the S-IC test stand's
  deluge spray in its pre-firing flow tests at MTF (CR-61357 §XV: "of the
  order of 100 microns mean diameter", M), taken as their mass-mean (L:
  the report gives no distribution). The exhaust's impingement makes them
  smaller, it notes. The
  Shuttle's atomised fallout drops (TP-2258: 200 µm mode, 300 µm mass
  mean) bound them above.
- The atomised share has no source. CR-61357 records that test stand
  personnel held that part of the water was atomised and did not enter the
  cloud, and assumes it all vaporised; TP-2258 calls the division "under
  study". It is the share that reaches the clouds, handed to them as
  fresh drops where they are fed; the jets carry none, and the drops'
  passage through them is not modelled (L). In the jets' gas, about
  1,000 K above the air near the exits, fresh drops would last a few tens
  of milliseconds, so the share stands for the water atomised where the
  jets have spent their heat. So the clouds keep all of the spray, and
  none sits in P2's stretch of the wall jet, which nothing draws
  (`testCloudsKeepTheirSpray`).
- They evaporate at each cloud's mean state (its heat over its volume, its
  vapour against saturation), each drop at its psychrometric temperature,
  where the heat conducted in balances its evaporation's latent heat,
  solved exactly (not Rogers and Yau's eq. 7.18, which linearises the
  saturation curve about the air's temperature: in the clouds' 350-400 K
  it put the drop at half its depression and its life 1.7-2 times too
  long). The vapour's driving force is in mass fractions, ρ D_v (Y_s − Y);
  the vapour densities at the two temperatures would overstate the
  surface's vapour by T/T_r (1.13 across 40 K), putting the drop 1.8 K too
  cold and its rate about 5 % high. The root is bracketed below the
  boiling point, which keeps it off a false root above water's critical
  point, which the trench's cloud passes in its first seconds
  (`testDropStaysBelowBoilingInHotAir`). Stefan's flow is on both
  the heat and the vapour, (K/c_pv) ln(1 + B_T) = ρ D_v ln(1 + B_M)
  (Spalding's transfer numbers, as Abramzon and Sirignano 1989 put them),
  and the film's properties are at the 1/3 rule's temperature and
  composition (Hubbard, Denny and Mills 1975), M: with the air's own the
  drops evaporated 1.17 times too fast at 415 K, 1.36 at 520 K and
  2.1-2.5 times at 1,000-1,250 K. The film's conductivity and
  diffusivity are the air's, extrapolated, the steam's own left out (L);
  the vapour's specific heat JANAF's. The rate is ventilated as they fall
  at their terminal speed (Pruppacher and Klett 1997; Gunn and Kinzer
  1949). The drop sits 1.0-1.15 K below ASHRAE's thermodynamic wet bulb
  at 70-80 °C, the Lewis number's share: its heat diffuses a little slower
  than its vapour, which the adiabatic saturation leaves out
  (`testDropSitsAtItsWetBulb`). What evaporates becomes the cloud's vapour
  and takes its latent heat from the cloud's buoyancy. A cloud's drops
  are of every age: their count falls as the oldest are gone, N over a
  fresh drop's life (a population closure, L). Where a fresh drop lasts
  less than four of `GroundCloud`'s 50 ms steps, as above about 770 K, the
  spray takes sub-steps of a quarter of its life with the feed spread
  across them, within 10 % of a step a hundred times finer
  (`testSprayStepMatchesAFineStep`); one step thinned too far there,
  leaving 1.4-33 times too much at 650-1,050 K and none above 1,100 K.
- Their extinction is geometric, 30 m²/kg at 100 µm; albedo 1, a large
  drop's asymmetry, 0.87 (Hansen and Travis 1974).
- They fall at 0.27 m/s, far slower than the clouds rise: no fallout (L).

The check: CR-61357's own reckoning, that at 300 K and 50 % humidity a
100 µm drop "will evaporate before it falls 3.048 meters". The model's falls
1.95 m in 14.8 s.

What it shows (`testTheVeil`): in clouds tens of kelvin above the air,
100 µm drops are gone in two or three seconds. The near-pad clouds hold
liquid water from the start, as a veil that is faint in the trench's clouds
and deeper in the deck's:
- the trench's north cloud is born dense where the exhaust first meets
  the deluge's water: a chord through it is about 6 deep in spray at
  T−2.5 s, while it is 11 m across and at 415-520 K, where the drops last
  half a second or more. As it grows and its gas passes 650 K (to
  730 K), where they last about 225-285 ms, it thins: 1.0 at T−2 s, 0.33 at T−1.5 s, 0.19 at T+0.
  From T+0 to T+22.5 s it is 0.13-0.19 deep;
- the deck's cloud, small while the deck's 50,000 gpm feed it, is 2.8 deep
  at T+7 s, 2.3 at T+10 s, 1.7 at T+15 s and 0.9 at T+20 s, and holds a
  veil from T+6 to T+21 s.

The depth goes as the atomised share times the diameter, so an opaque veil
in the trench's clouds would take the Shuttle's 300 µm drops with all the
water atomised, or the steam left unmixed with the exhaust's heat (not
modelled). Before #115's review these were about 0.1 and at most 0.6: the
deck's spray sat in its wall jet, which drew it thinly, or in P2's stretch,
which nothing draws, the linearised rate made the drops last longer, and
above water's critical point a false root evaporated them at once. The
film's properties and Stefan's flow, then the spray's sub-steps, made
them deeper again.

**Humidity** (`LaunchHumidity`, decisions 6 and 11).
- At the surface, TM X-64796's observation for AS-506 (Table 1, seq. 145):
  29.4 °C and 73 % at 10.203 N/cm². That gives 18.8 g/kg and a dew point of
  24.0 °C (M). Lifted, this air saturates at 0.65 km. That matches the
  launch's 1/10 cumulus, whose base FER-506's Appendix A gives at 0.7 km.
- Aloft, the day's own sounding: the Cape Kennedy radiosonde of 16 July
  1969, nominally 14 UTC (its release time not recorded), the nearest of the day's
  four, from NOAA's IGRA v2 (station USM00074794, H;
  `tools/data/igra2_usm00074794_1969071614.csv`, `tools/extract_igra_sounding.py`,
  its source and checksum in `tools/data/README.md`). It holds the mandatory
  levels only: 73 % at 1000 hPa (177 m), 66 % at 850 hPa (1.6 km) and 33 %
  at 500 hPa (5.9 km). 700 hPa's humidity (3.2 km) is missing; it is
  interpolated in log-pressure between 850 and 500 hPa, 53.9 % (L, the
  method), and the humidity is linear in height between the levels. Its surface, 29.8 °C and 73 % at 1020 hPa, agrees with
  TM X-64796's.
- Above 500 hPa the file's 400-200 hPa humidities are used as given (1969's
  sondes read humidity poorly in the cold; the clouds stop below 3 km);
  above 200 hPa, where the file has none, 200 hPa's holds (L).

The sounding is a little drier aloft than July's means at Cape Canaveral
(the 1983 Range Reference Atmosphere, which stood in before it was
fetched): 68.9 % at 1 km against 72.4 %, 63.0 % at 2 km against 65.1 %,
55.6 % at 3 km against 57.5 %.

**The look: grey near the pad, condensing aloft.** The model boils all of
the deluge's water that the exhaust's heat can boil, and that heat is about
ten times what the water can take. So the mixture is far from saturation:
about 55-100 K above the air at T+10 s, 15-50 K at T+30 s and 7-12 K at
T+60 s.

With the day's humidity aloft, the clouds hold no condensate for the first
four and a half minutes: a chord through a cloud first reaches a condensate
depth of 1 at T+275 s, in the deck's cloud at 2.02 km (in 5 s steps). The
day's sounding, drier aloft, puts that 25 s later and 60 m higher than
July's means (T+250 s at 1.95 km). The trench jets' steam is white from
T+20 s either way (`testCondensateIsTheSaturationAdjustments`). They show their soot: at
LR5's 0.0145 % near the pad (decision 12), with the start smoke's, an
optical depth of about 7 through a trench cloud at T+10 s and 3 at T+30 s,
a grey smoke (about 15 and a few at P2's 0.072 %, before).

**The soot, not only the water, bounds the whiteness.** Even with all of the
pad's water condensed on 10 µm droplets (the deluge's 58,000 gpm and the
exhaust's own, 0.62 kg a kilogram of exhaust), a cloud is white (thick-cloud
reflectance about 0.6, single-scattering albedo 0.99) only with at most
0.013 % soot (0.008 % in a trench cloud, which gets only the trench's
8,000 gpm). At P2's 0.072 % it was mid-grey: reflectance about 0.31. At
LR5's 0.0145 % near the pad (decision 12) it is nearly white: about 0.58.

What the sources say of the soot left near the ground:
- Nothing measures it in an RP-1 ground cloud.
- MSFC's own F-1 table (TM X-2935 Table II) lists 0.0575 % particulates at
  the exit, mainly from the turbine exhaust, and keeps them after mixing
  with the air.
- The global models' kerosene engines give 2-2.5 % black carbon at the
  exit (Ross and Sheaffer 2014; the National Academies' CSVEM, 2021; Barker,
  Marais and McDowell 2024). Their afterburning leaves 4 % of it at low
  altitude (CSVEM, Barker: 0.09-0.1 %), or none at sea level (Maloney et
  al. 2022).
- P2's exit value, 0.29 %, is a fit to the flame's opacity. Its 25 %
  survival (`burntSoot`) has no source. P2's exit with CSVEM's 4 % survival
  would be 0.012 %, white with all the water condensed.

Decision 12 settles it: the soot is LR5's one model (`KeroseneSoot`), read
at the deck's pressure with the frame's exit soot (`PlumeSettings.sootExit`,
so the pad cloud switches with P2's plume and the trail). CSVEM's 2.2 % at
the exit and its fit carried on down (LR5's), 0.0145 % of the exhaust near
the pad.

The white part is a trench jet from T+20 s. By then the climb has carried
most of the jets onto the deck while the trench's water still runs, so the
little exhaust left there boils it, and its steam condenses.

This is what the S-IC static firings at NASA's Mississippi Test Facility
showed (Forbes, Smith and Farrell 1972, NASA CR-2049), with about four
times LC-39's water:
- the LOX/RP-1 exhaust was "dark gray";
- the white, condensing part was "delineated from the gray non-condensible
  exhaust" and first condensed at about 1,740 m;
- aircraft psychrometers read up to about 125 % in the cloud.

A sensitivity study found the onset unmoved by any listed L input: the
boiled share, the radiant fraction (0.25-0.5), the afterburning (none to
complete), the entrainment (0.15-0.35), the exhaust's own water and the
humidity aloft. It moves only with ten times the water. Decision 5 keeps
the physics. Whether to model the deluge's spray drops, which the film's
white near the pad may be, is Franz's call.

**Turbulence** (`LaunchTurbulence`).
- The eddies and their lifetimes are LR3's `TurbulenceSpectrum`'s: the
  largest cell 0.45 of the flow's size, halving, drawn in full from 4 pixel
  footprints and none below 1.5 (at most 8 octaves at High, 4 at Medium);
  the largest living the size over the flow's speed, no slower than w* =
  1.5 m/s (L), octave k 2^(−2k/3) of that.
- The boundary: a fractal of D = 7/3 (Sreenivasan and Meneveau 1986, H). Its
  level sets are displaced by octaves of gain 2^(−k(3 − D)), the whole
  cascade's rms 0.25 of the flow's size (L).
- The noise: P2's flow noise, in P2's bands of lifetimes, carried in each
  flow's own coordinates. Each octave is averaged over the exposure as P2
  averages it, u/L integral lengths a second. The wall jet's noise is laid
  out in its local eddies every way, round the deck on a circle, out along
  it in ∫dρ/δ.
- The mass is kept. Displacing a convex profile's level sets by a zero-mean
  amount raises its integral on average: a ring thermal's by a third with
  every octave drawn, a jet's by a quarter. So each displaced density is
  divided by that expected gain, tabled by shape against the displacement's
  rms (`GroundCloudField.DisplacementGain`; `EffectMedium.gains` for the
  shader). A drawn thermal then holds its mass within 3 % (1.5 % close up,
  0.1 % far).
- Measured: the structure function's slope is 1.32 against 4/3, and a
  frame's change at T+15 s is 1.3 % of the boundary's rms.

**Optics** (`LaunchCloudOptics`).
- Extinction from mass: droplets of 10 µm (L) at 150 m²/kg; soot absorbing
  7.5 m²/g (fresh black carbon's mass absorption cross-section, Bond and
  Bergstrom 2006, M) at P2's single-scattering albedo, 0.25, so its
  extinction is 10 m²/g.
- The soot yield: LR5's `KeroseneSoot` at the deck's pressure and the
  frame's exit soot (decision 12; `LaunchCloudOptics.sootYield`), 0.0145 %
  at the default 2.2 % exit. It replaced P2's implied 0.072 % (its depth
  across an F-1 exit over this extinction, less its flame's `burntSoot`,
  both L).
- The phase: C2's approximate Mie at 20 µm, blended with soot's
  Henyey-Greenstein at 0.4 (L).
- Multiple scattering: LR5's shared two-stream (`SmokeScattering.streams`,
  below), C2's exactly at albedo 1.
- Emission: hot soot's blackbody.

`EffectMedium` packs the primitives into Float records for the pass, with
the box the far field's grids cover (at T+8 s, 1,360 × 685 × 541 m: High's
cells are 5-11 m) and the air's humidity by `AirProfile` level.

**Open, for the pass:**
- The condensate's latent heat warms the adjusted mixture but is not fed
  back into GroundCloud's buoyancy.
- Beyond the ML, the wall jet runs on at the deck's level.

The deluge steam material, which nothing emitted, is deleted, and with it
its lifetimes and PadExhaust's steam rates.

## Smoke media (`GaussianMedium`, `SmokeScattering`)

Look round 2's shared smoke (track LR5's header): the trail (LR5), the
launch cloud (LR4) and the plumes' far field (LR3) take their primitives
and their light from it. `OrbitScene/Effects/GaussianMedium.swift` is the
reference; the shader header `GaussianMediumCommon` (`.gaussianMedium`,
after `.sphericalHarmonics`) mirrors it line for line.

- **The primitive** is a 3-D Gaussian of extinction, σ0 = κ M / ((2π)^1.5
  σu σv σw) from its mass, cut off at its 3σ box (99.19 % of the mass).
  Along a ray it is a 1-D Gaussian, so its optical depth over any segment is
  closed form, erf by Abramowitz and Stegun 7.1.26 (|ε| ≤ 1.5e-7; MSL has
  no erf), and so is its inverse (Giles's erfinv, two Newton steps).
- **Its light:** a chord is shaded in segments 0.25 deep from its entry,
  at most 16; past depth 3.75 the first 12 stay 0.25 deep and the last 4
  split the rest evenly (`segments`, `segmentBoundary`, the boundaries by
  `time(atDepth:)`), since light from behind leaves every depth about
  alike. Each segment has one source (Condor et al. 2025) at the depth
  midway between the ones exact for light falling as e^(−τ) from its entry
  (front-lit) and rising as e^(τ) (back-lit); below depth 0.05 their
  mean's series. Against the quadrature of ∫ J σ e^(−τ) dt at line depths
  2 to 100, condensed and sooty:
  - front-lit within 0.5 %;
  - side-lit within 2 % for rays through the centre. A ray 1σ to 1.5σ off
    the centre away from the Sun crosses the shadowed half, where J
    changes within a segment faster than one source follows: up to 9 %
    bright condensed, up to 35 % dark sooty (where it is under a tenth of
    the brightest source), under 3.5 % of the brightest source's either
    way. Any layout of 16 gives the same; J at the boundaries,
    interpolated log-linearly, is worse (5-7 % dark through the centre);
  - back-lit within 1.5 % (condensed at any depth, sooty to depth 6).
    Thicker sooty smoke lit from behind sends only T e^(−T) of its source's
    light, from every depth alike, which the last segments cannot hold:
    its error is under 5e-4 of the brightest source's.

  (One source at the σ-weighted mean was off by 35 % to 2.4× at depth 5.)
- **The source function J** (per unit extinction) has one g for every part
  and C2's two-stream for all the light scattered many times:
  - *the Sun:* its beam enters the chord towards it face-on; the streams
    there, seen in the eye's direction as C2 sees its own, with the direct
    beam's share swapped for its single scattering (Henyey-Greenstein,
    through the optical depth to the Sun);
  - *the ambient:* R3's SH9 as two fluxes along its dominant axis (E/π
    facing each way), each entering the chord along the axis from its own
    side, so a sky lights a column from above and the ground from below as
    C2's `skyDiffuse` lights its decks; the unscattered light the streams
    show, each side's flux times ½ (1 ± cos) of the view on the axis, is
    swapped for SH9's in-scatter by the same phase (Funk and Hecke), shared
    between the sides in that proportion and carried through from each.
    The column along the axis is the primitive's own, scaled by its aspect
    there, min σ over its σ along the axis, where under 1 (`ambientColumn`):
    an elongated body along the axis (the trail climbing) takes its
    skylight through its sides (on its centre line, the chord across it),
    and the scale depends on the body's shape alone, not on the point or
    on which of equal axes is labelled first.
  - At ω = 1 the streams are C2's exactly; an isotropic ambient gives
    J = L at any depth; a thick column's skylit base and top are C2's seen
    from any angle (to 1e-12 where the in-scatter is C2's own blend; 0.571
    and 0.429 at τ 10 and g 0.85, 0.308 and 0.692 at 30, seen straight up
    and down); a thin smoke scatters the Sun and the sky with its phase, as
    P2's does.
- **Absorption** in the streams takes Elsasser's diffusivity 5/3 (the mean
  slant of a diffuse field), the scattering C2's unit one (so ω = 1 stays
  C2's): Meador and Weaver's two-stream of a beam with γ1 = D(1 − ω) + ω b,
  γ2 = ω b, γ3 = b, b = (1 − g)/2, in closed form, its resonance at k = 1
  (ω 0.49 for g 0.35) cancelled analytically. Against a Monte Carlo slab
  lit face-on, its diffuse transmission is within 5 % for P2's kerosene
  smoke (ω 0.58, g 0.35; unit diffusivity was 18 % to 150 % over) and
  26 % for a condensed column (ω 0.93) at τ 1 to 5; its reflectance stays
  up to 41 % high, C2's backscatter being too large for a beam entering
  face-on.
- **Checks** (`GaussianMediumTests`, `GaussianMediumRenderTests`): the depth
  and its inverse against Simpson's rule, the mass back from the depths over
  a plane of rays (2 g of soot at 7.5 m²/g), the box; the streams against
  C2's at ω = 1, their own equations (through the series' switch and the
  resonance), R + T + A = 1, the deep reflectance, the Monte Carlo; the
  ambient's isotropic, thin and thick limits; the chord's segments against
  quadrature; the GPU against the Swift to Float's reach.
  `ShaderModule.gaussianMediumCheck` is in `ShaderModule.all`, so a broken
  header fails the compile tests before it disables the passes that include
  it.

## Shots

`docs/look/shots/launch.json` (scene goldens, report only): the live count at
T−10, T−5, T−0, T+3, T+8 and T+15 s, resumed at once (T−0 at Apollo 11's
range zero), clouds off.
