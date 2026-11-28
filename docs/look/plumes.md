# Plumes (M1.6 track P2)

How the engine plumes are drawn, where each number comes from, and what was
calibrated against which photograph. The physics is P1's
(`Sources/OrbitCore/Effects/PlumeModel.swift`, `docs/exhaust-datasheet.md`);
this page is the look on top of it. Grades as in the datasheets: H high, M
medium, L low (visual, calibrated or assumed).

## The pipeline

1. **Members** (`OrbitScene/Look/PlumeLook.swift`). Each emitter (a thruster
   delivering thrust) becomes a `PlumeMember`: P1's `PlumeState` for its
   engine family (`ApolloExhaust`), at its flow over the family's rated
   flow (P1: the chamber pressure follows the flow, so start and shutdown
   transients shrink the plume), in the air the simulation flies through
   (AS-506's launch-day sounding at the pad). Engines the exhaust library
   does not know (the M0 test vehicles) take M1.5's look table
   (`PlumeLook.legacy`), which is also the stub the switch-over was checked
   against (`"model": "legacy"`).
2. **Clusters** (`OrbitScene/Look/PlumeClusters.swift`). Members of one
   family on one vessel whose axes agree within 12° and whose exits are
   within three of their summed radii join, up to eight: the S-IC's five
   F-1s and the S-II's five J-2s are one cluster each, the S-IC retros
   four (their pairs, side by side in their fairings).
   Each cluster gets a convex proxy: the upper concave hull of every
   member's extent (sampled cross-sections at their offsets and tilts, the
   jet's edge to 1.55 R: the fluctuations stay within the mean field, which
   the old ragged boundary carried out 15 % more), with a 4 % margin,
   reduced to at most eight rings.
3. **Visibility and detail.** Each member is first trimmed to what can
   show at the frame's exposure (`PlumeLook.trim`; the least light drawn
   is 0.002 pre-exposed): its light near the exit (its own, and the Sun's
   at the phase towards the camera) decides whether it is drawn at all, how
   far out the free expansion's cone is cut, and how long it is. A J-2's,
   the SPS's or an RCS jet's physical plume in vacuum is therefore not
   drawn, at no cost. The trim also finds, at twelve stations along the
   member, how far out it can show (the column across it marched where an
   upper bound says it might, half the least light or 2 % opacity, 15 %
   spare): the proxy holds no more. Without it a strongly underexpanded
   jet's proxy (a retro's at 65 km, P1's boundary some 27 m out) is many
   times its visible alumina cone. The Sun counted is the member's
   vessel's sunlight, so in the Earth's shadow only the glow can show. Then by the cluster's size
   on screen at its nearest point: marched from 48 px, an impostor from
   6 px, nothing below (the vessel's far point carries it). A plume only
   its glow shows (readable in vacuum, or in the Earth's shadow; not one
   with an opaque film band, as the legacy kerosene look's) is marched too
   when it is that large, so that it lies in R6's volumes layer with the
   clouds and keeps its form seen end on: with its proxy held to the glow
   (R), at a quarter of the steps for one member (equiangular) and
   half for several. Solid motors' clusters, small dense cores the
   equiangular steps resolve, march at half the steps (at least 16). Attitude jets are impostors beyond 20 m. Low draws only
   impostors; Off, or `enabled: false`, nothing. The looks, trims and light
   profiles are kept across frames, keyed on their inputs to 0.25 % (flow,
   the air) and 1 % (the exposure, the Sun). Beyond where a cluster's
   plumes have run together (a member's jet as wide as the furthest
   member's offset) one merged member stands for them: the member of the
   most flow, its radius widened by their RMS offset, its density times
   the members' flow over its own (N when alike), so a centre engine
   shutting down neither carries nor empties it.
4. **The march** (`OrbitRender/Passes/PlumePass.swift`, `Shaders/PlumeShaders`),
   at R6's half resolution into the volumes layer: one instanced draw of
   every proxy's back faces; each fragment intersects its ray with the
   proxy analytically (the slab between its end rings and one cone per
   edge: `PlumeCluster.interval` is the Swift mirror), clamps it at the
   scene, and marches 16/32/48 steps (Medium/High/Ultra), half of them in
   the near field (ten exit diameters), jittered by interleaved gradient
   noise, Hillaire's energy-conserving step, stopping under 2 %
   transmittance; the fluctuations (`JetFluctuations`) are drawn until the
   plume in front is 90 % opaque, and a cluster that cannot fluctuate is
   drawn by a variant of the march compiled without them (three: none,
   the billows alone, all). A cluster seen more than 30° off its axis is stepped
   equiangularly about its axis instead (Kulla and Fajardo 2012: the steps
   as dense as 1/(h² + d²) along the ray, h the ray's closest approach or
   half the members' spread about the axis and their dense radius), so a
   small dense core (a retro's alumina, or a pair of them) is not stepped
   over. A clear exhaust's ice in vacuum is stepped equiangularly about
   its free expansion's virtual source instead (its density falls as 1/d²
   off that point) whenever the ray spans more than four of its closest
   approaches to the source (no less than an exit radius), and whenever it
   is seen across (more than 30° off the axis): ice never takes the axis's
   steps, which crowd into the empty core. h, which sets the spacing, is
   that closest approach but no less than the onset surface's distance
   from the source at the ray's angle to the axis (the ice is nil inside
   it: 72 m along a J-2's axis, 41 m at 35°, under a metre across). So the
   steps follow the ice, not the empty core, as a camera orbits or closes
   in: the bright condensing shell near the nozzle is stepped finely and
   the jitter leaves no pattern there. A ray that passes far from the
   source (a quarter of its span or more) keeps the near and far halves
   unless the axis's steps took it: within 30° of the axis, and more than
   30° off it too where it also passes far from the axis (the axis's own
   gate, its span over four of its closest approach, fails).
   Look-dev: `p2-j2-ice-behind` (250 m behind five J-2s, 10° off their
   axis), `p2-j2-ice-oblique` (100 m, 40° off) and `p2-j2-ice-31` (120 m,
   31° off), h at the onset's distance; about half of the oblique and 31°
   shots' plume pixels are on these steps, the rest, far from both the
   source and the axis, on the halves. The marched clusters blend far to
   near. The field is `PlumeMember.sample`, line by line, plus the
   turbulence. `PlumeRenderTests` checks the GPU against the CPU reference
   through the same rays (within 1 % on average; the test allows 10 %).
5. **Lighting of the plume:** its own emission (absorption times the
   blackbody at each phase's temperature); the Sun and the ambient, by
   single scattering (Henyey-Greenstein, the Sun through the plume's depth
   towards it) for every cluster but a mixing jet's. A mixing jet's smoke
   (the F-1s in air, kerosene: its far field becomes LR5's trail and LR4's
   launch cloud) takes them through LR5's smoke scattering function, the
   trail's and the launch cloud's (`SmokeScattering`; docs/look/launch.md,
   "Smoke media"): the single scattering of both, and C2's two-stream
   (absorption on Elsasser's diffusivity) for the light of the Sun and of
   the ambient scattered many times, through four columns at each step.
   Each member adds its extinction there over a uniform column's chords
   through the point, times 0.7 (P2's self-shadow factor; L: the trail's
   Gaussians feed their exact columns, so at the hand-over the two differ
   by up to that factor): towards the Sun, to the member's edge and the
   whole line; along the ambient's axis, to its up side and the whole
   line, scaled by the column's aspect as `GaussianMedium.ambientColumn`
   scales a Gaussian's, which leaves the chord across the column in the
   axis' plane (a plume climbing under the sky takes its skylight through
   its sides).
   - **The ambient's axis is the local vertical** (L), where
     SmokeScattering takes SH9's dominant direction: its sky above and the
     ground below, each side's E/π its own from SH9, per step. Each
     member's horizontal (the vertical across its axis) is set on the CPU.
     The two lines lie 49° apart at the ML base at T+5.5 s, SH9's axis
     leaning to the sunlit sky, and 3° at max-Q, where it points down to
     the bright ground and clouds (`PlumeSmokeRenderTests`). It spares
     the march the axis' projection per member and SH9's fluxes held
     through it.
   - **The table** (`SmokeStreamsTable`, LR3 PR1b): `SmokeScattering.streams`
     for the kerosene smoke's asymmetry on the CPU, 32 × 32 depths (t and
     what lies below it, mapped t/(t + 2)) × 16 values of the streams' k
     (5/3 at albedo 0 to 0 at 1), each over its fall with depth, about
     e^(−min(1, k) t) (the beam's or the diffuse field's, smoothed over 0.2
     about k = 1, the streams' resonance); a 3-D RG16Float texture the
     march samples three times a step, the Sun's and each side's of the
     ambient, the fall multiplied back at the query's own k. The header's
     `orbit_smokeStreamRadiance` and phase put them together as
     `orbit_smokeSource` does (`plume_smokeLight`). Evaluated per step, the
     streams' three float3 calls of a dozen exponentials each cost 1.5 ms
     at max-Q (PR1's measurement). With the relative error floored at a
     thousandth of the flux in (or of the brightest light), the table
     holds the streams within 2.6 % and the source within 1.7 %, the
     shaded side too (the Sun 4-14 deep), and the GPU's light within
     1.7 % of `SmokeScattering.source` (`SmokeStreamsTableTests`,
     `PlumeSmokeRenderTests`, which checks the columns too). The fluxes
     themselves tabulated were off by 30 % to ×2 deep in a column.
   - Where both chords are under 0.01 it is the single scattering of both.
   - **It fades into the single scattering as the plume balloons**, v
     0.85-0.95 (L), as the jet's fluctuations do, so that it is none by
     the time a kerosene cluster leaves the jet variant (every member's v
     at 0.95, about 61 km): across it the S-IC's F-1s' light moves 0.25 %
     (18.8 % without the fade).
   - A mixing jet's cluster takes this whether the turbulence is drawn or
     not (the march's jet variant, `Plumes.variant`);
     `PlumeSettings.smokeScattering` turns it off (look-dev).
   - **The impostors** (far plumes, `PlumeLook.march` along each station)
     take it too, through the same columns on the CPU, so the two-stream
     adds no pop of its own where the march hands over: the S-IC's F-1s
     4 km off, the impostors over the march move −1.6 % with it (the march
     +1.8 %, the impostors +0.2 %). The impostors are 35 % over the march
     there on main too, their own approximations.
   The Sun's illuminance (R4's shadow at eight points spread
   evenly over the part of the ray its own vessel's shadow can cover,
   interpolated, and
   lit outside it: the vessel a capsule from its round shapes' extents
   along and about its axis, swept away from the Sun. Each step takes the
   shadow's mean over its stratum, weighted as the step samples it (in φ
   for equiangular steps, in closed form), not its value at its jittered
   point,
   so the vessel's shadow through its sunlit ice or smoke is one steady
   column, neither copies at fixed points nor a stipple; R4 read at every
   step cost about 2 ms more at max-Q; and C2's cloud shadow); the
   ambient: R3's probe's SH9 (`orbit_sh9InScatter` by the step's phase,
   `plume_sh9InScatter`, and E/π along and against its dominant axis,
   `orbit_smokeAmbient`; the Earth and the sky the probe draws, in air and
   in vacuum alike) while the probe is drawn, else a fallback in every
   direction (A2's sky irradiance with the camera below the air's top, the
   earthshine stand-in above it); the cluster's own light on its smoke
   outside the luminous column, single scattering. The impostors carry
   each station's response to the ambient and add the same in-scatter in
   their fragment, so they light as the march's single scattering does
   (`PlumeLook.march`, the impostors' and the tests' reference: the mixing
   jets' smoke through the two-stream too, given the table).
6. **Air and clouds:** A2's froxels at the plume's light-weighted depth dim
   it and add their light (L·T + a·S). C2's layer and depth codes are read
   texel for texel where they are the march's size, else the nearest of
   the four depth codes (never filtered across the no-depth code). C2's clouds: the march keeps a
   second accumulation dimmed by the cloud layer's opacity from its entry
   on; when the plume's front lies before the clouds' it is composited over
   them carrying that dimming, else the clouds lie over it.
7. **Impostors** (small plumes): camera-facing strips along each member,
   coloured at ten stations by the reference march through the axis from
   the camera's side (lit by the Sun at the view ray's phase and the
   ambient as the march takes it, stepped equiangularly), and M1.5's disc
   over the exit carrying the plume seen end on, as wide as the jet near
   its exit (two exit radii at most), weighed in from about 35° off the
   axis; premultiplied over the scene, hazed. `PlumeRenderTests` checks
   the stations against the reference along the camera's own ray, the Sun
   ahead and behind.
8. **Plume lights** (`OrbitScene/Look/PlumeLights.swift`): one line light
   per cluster that glows (kerosene, solids), from the exits to where
   nine-tenths of its light is reached; its intensity is the members'
   side-on luminance times their width, summed (the members' bins summed
   on one grid along the axis, the end found within the cell that crosses
   it, so that it moves smoothly). P2 writes them into the lighting uniforms in P0,
   with lightCount.y = 1 to say it ran (the vessel pass then takes them
   however many, and builds its own only without P2); R2's vessel pass
   shades the vehicle, the pad and the deck with them, each segment clipped
   to the receiving surface's horizon (Karis 2013), so the jet below the
   deck lights it from the part above.
9. **The SPS extension's glow** (`NozzleGlow`): the SPS's drawn bell drawn
   again, emissive, added over the vessel pass.

## The look by family

| Item | Value | Source, grade |
|---|---|---|
| Kerosene soot, optical depth across the exit at rated flow | 8 × soot index | L: the opaque yellow flame of S68-56050, S69-39961 |
| Soot albedo | 0.25 | L, soot aggregates |
| Afterburning flame | 2,300 K, from P1's flame front (0.75 De) to P1's flame length, beyond it Ta + (Tf − Ta) L_f/x (the mixture fraction's 1/x); fading 28-40 km | P1 (D5-15796-1 §4.1.1) |
| Flame length | P1's: Delichatsios's jet flame into still air, L_f = L* Dj √(ρj/ρa)/f_s on the fully expanded jet, L* about 23 (momentum-dominated: Fr 96 at the pad, 28 at 40 km), f_s the stoichiometric mixture fraction of CEA's exhaust (its CO and H2, diluted by its CO2, H2O and N2: 0.426 for the F-1): 51.5 m at the pad, 105 m at 13 km, 381 m at 30 km | M (Delichatsios 1993, as Turns and arXiv:2008.12209 Table 6 quote it; docs/exhaust-datasheet.md §3) |
| Flame brush spread | half the compressible mixing layer's growth (`PlumeTurbulence.shearGrowth`: Brown and Roshko's 0.181 in Brown's form, Dimotakis's Langley fit) from the front, times the afterburning: 0.038 at the pad, 0.022 at max-Q | M (it was 0.035, L, fitted to the five flames merging within 15-20 m; 0.038 keeps that) |
| Far-field spread | 0.094 dR/dx beyond the core (or 3 boundary lengths), the half-value radius's | H: a round jet's half-velocity radius, Hussein, Capp and George 1994 (Panchapakesan and Lumley 0.096); it was 0.06 (L) |
| The film (turbine exhaust) | optical depth 1.5 through 0.15 R, 887 K, to the flame front | P1's film (R-3896-1, M); band L |
| Soot burnt by the flame | to 25 % by the flame's tip, from 2/3 of its length, as much as the flame burns | the tip: Delichatsios's length is the visible flame's; 25 % L: the white-grey column below the flame (S68-56050) |
| Kerosene condensate | depth 3 across the exit, albedo 0.8; from 3 De in the free expansion, beyond the flame's tip (the core as the afterburning fades) in dense air | L: the white cloud at staging (S69-39957), the white column at liftoff; the onset P1's |
| Base recirculation at high n | depth 1.5 over an exit diameter, 1,750-2,000 K, from n ≈ 3 | L: the base glow at altitude |
| Hydrogen and hypergolic gas | water's visible absorption, 9×10⁻⁶ per atm·m (luminance-weighted) times its partial pressure: dark past the exit | L-M: HITRAN 2020's line sum with the hot bands (next section) |
| Their ice | 10 % of the exhaust's water (CEA's x_h2o) frozen where the free expansion saturates it over ice; 0.1 µm spheres, Mie: 1,063 m²/kg at 549 nm, (0.70, 1, 1.65) by channel, g 0.24 | the share M (Kung et al. 1975), the onset H (Murphy and Koop 2005), the radius L (SP-201's photometry) |
| The J-2's chamber through its throat | the chamber gas's water emission, κ x_w p_c B(T_c) per metre of path, drawn on the drawn chamber behind the throat: about 1.2×10⁴ cd/m² through 0.5 m at the rated flow, orange | L-M (HITRAN 2020 line sum; the blue continuum not counted) |
| Mach disk | P1's distance and radius; 0.85 Tc; emissivity 0.5 soot/alumina, 0.02 hydrogen, 0.05 hypergols; diluted as the free expansion there; faded in from n 2 to 3 | L |
| Shock cells | P1's length and count; ±30 % of temperature and density, times P1's structure visibility; faded in from n 0.30 to 0.36 and out from 4 to 5 (P1's bounds) | L |
| Alumina | extinction 3 Q Y ρe/(2 ρp d): Q 2 (particles much larger than the light's wavelength), Y the alumina's mass fraction, ρe P1's exit density, ρp 3,950 kg/m³, d 3 µm (3.0 across the S-IC retro's exit, 1.5 across the TJM's); leaves at Te + (Tc − Te)/2; cools by radiation (ε 0.3); cone lip + 5°; albedo 0.5 hot, 0.9 cold | H the optics and density, P1 the exit; L the diameter, the lag, ε, the albedos |
| Turbulence | Flow noise (next section): eddies 0.25 re at the lip, growing with the compressible mixing layer, carried at the jet's mean speed, decaying as a jet's turbulence (T_L 1.7 L/u' at u'/ΔU 0.18 by the core, 0.55 L/u' at 0.28 in the far field), averaged over a 180° shutter; never repeating. Faded out where the eddies are under 1.5-4 half-resolution texels (`TurbulenceSpectrum`) | the growth, intensity and decay M-H (below); the lip's eddies, the shutter and the fade L |
| Fluctuations | The exhaust's share as a rectified Gaussian of the noise about its mean (`JetFluctuations`): none in the potential core or within a ballooned plume's boundary; 0.237 of the mean on the axis, rising to an intermittent edge where the mean is thin; the mean field kept; the mixed heat's excess over the air following it, the light's mean kept, its log-contrast held to 1 a standard deviation | the r.m.s. H (Dowling and Dimotakis 1990), the front checked M (Corrsin and Kistler 1955); the core's and the layer's ramps and the contrast's hold L |
| Blackbody | per channel exp(c0 + c1/T + c2/T²), fitted to `Photometry.blackbody` | within 6 % in luminance over 1,200-3,500 K |
| SPS extension | 1,480 K at the 6:1 top, T ∝ r^-0.45, ε 0.8, 4 s heating, 12 s cooling | L (AOH: columbium, radiation-cooled) |
| Readable floor | 0.3 E⊙/π near the exit, the family's colour, times the flow fraction (at most 1), over M1.5's length times 0.5 + 0.5 of it; B in the app | decision 19 (M1.5) |

## References used (NASA, public domain; viewed, not stored)

- **S68-56050** (Apollo 8 at about T+10 s, sun 7° up): one merged white
  column the width of the S-IC base, blown out for some 35-40 m, orange at
  the nozzles, then a white-grey turbulent column to the pad.
- **6901001** and **S69-39961** (Apollo 11 at liftoff): the flame into the
  deck, the deck and tower lit from below.
- **KSC-69PC-413** (Apollo 11 climbing, deep blue sky): a long luminous
  yellow-orange flame many vehicle lengths, widening, mottled, ragged
  orange edges.
- **S69-39957** (ALOTS, near S-IC cutoff, about 60 km): a huge white
  billowing sunlit plume with a glowing cone at the base.
- **S69-39958** (ALOTS, at separation): the S-II's J-2s nearly invisible,
  only faint lines at the plume's edges.

## The flame as the air thins

Two things happen at once, both P1's. The flame lengthens as √(ρj/ρa)
(Delichatsios: the jet's momentum carries the exhaust further before it
has entrained enough air to burn), and from 28 to 40 km the afterburning
fades (D5-15796-1's films: luminous to 25-28 km, greying from 28 to 40,
grey above). The look takes the length from the first and the strength
from the second: the flame's temperature excess over the jet's, and how
much of its soot it burns, both scale with `afterburning`. So above 28 km
the flame grows longer while it dims and greys (its soot unburnt, cooler),
and at 40 km it is gone, leaving the inert jet; nowhere is a several
hundred metre flame at full brightness where the films show grey.

The correlation is for a jet into still air. The vehicle's airspeed is a
coflow that cuts the entrainment and lengthens the flame, an angle of
attack or a wind is a crossflow that shortens it, and a stream against the
jet (a retro's) shortens it to the jet's penetration: P1 lengthens the still
air's flame by `JetPath.flameLengthening` (next section). At max-Q (480
m/s against a 3,060 m/s jet at 13 km) the F-1's 104 m flame becomes 184 m.
Above 30 km, where the airspeed nears half the jet's, the flame would run
for kilometres, but the afterburning has faded by then.

## The plume in the airflow

The far field turns into the relative wind and slows to it; the near
field stays on the nozzle, gimbal and all.

- **The model** (`OrbitCore/Effects/JetPath.swift`, Linux-tested): a round
  turbulent jet in a moving stream as an integral top-hat entrainment
  model (Morton, Taylor and Turner 1956's hypothesis, as Hoult, Fay and
  Forney 1969 and Lee and Cheung 1990 apply it to jets in a current).
  - Shear entrainment: α1 = 0.0757 (the Gaussian jet's 0.0535, Fischer
    et al. 1979, times √2) on the difference between the jet's speed and
    the stream's along it, either way (Lee and Cheung's |u − U cos θ|): a
    jet turned back, or slower than the stream's component along it,
    still shears against it.
  - Forced entrainment: α2 = 0.6 on the stream across it.
  - The fluid taken in brings the stream's momentum, so the jet turns into
    the stream, slows to it and dilutes.
  - The source is the jet's momentum-equivalent one, Thring and Newby's
    Dj √(ρj/ρa) at the fully expanded jet's speed; a cluster's jets are
    one of their summed momentum.
- **Checks** (`JetPathTests`):
  - the transverse jet follows Pratte and Baines's (1967) z/(rd) = 2.05
    (x/(rd))^0.28 within 25 % for r 5 to 20 (experiments spread A over
    1.2-2.6 and B over 0.28-0.34; Margason 1993);
  - the coflowing jet's excess speed falls as s^(-2/3) and its width grows
    as s^(1/3) far out, the weak jet's (Tennekes and Lumley 1972);
  - a still jet runs straight, its speed falling as 1/s;
  - straight into an opposing stream it penetrates about 2 r d for r 5 to
    20, linear in the velocity ratio as measured (Lam and Chan 1997; the
    measured coefficient not checked), then turns back.
- **Validity.** A rocket's jet in flight runs nearly with the stream (an
  angle of attack of a few degrees) at velocity ratios of 2 to 10: at the
  edge of the transverse data and outside them. The coflow's lengthening
  of the flame follows from the same model, where the jet has diluted as
  much as the still-air flame at its tip, or where the stream has turned
  it back, if sooner (what is swept back lies behind the flame's front);
  no published turbulent coflowing-flame correlation was found to test it
  against. So a counterflow shortens the flame, to the jet's penetration,
  and so does a weak crossflow for every Apollo exhaust (`JetPathTests`);
  the factor moves continuously with the stream. For a stoichiometric
  mixture fraction under about 0.3 (none of Apollo's) a jet no faster
  than a crossflow would be lengthened slightly: the top-hat model's
  bent-over jet nearly stops entraining.
- **The bend** (`PlumeAirflow`, `PlumeBend`): each cluster's path, as the
  offsets of its centreline from the nozzles' axis towards the stream at
  eight stations. The field, its turbulence and the proxies are sheared
  onto the bent centreline: x stays along the axis, r is from the bent
  line. That is exact while the bend is moderate (an angle of attack, a
  wind). Where the path turns more than 70° from the axis (a retro firing
  into the oncoming air, straight into it too) the plume ends.
- **The hand-over to P4's trail.** A kerosene cluster's exhaust counts as
  at rest in the air where its speed relative to the air is down to 2 % of
  what it left the nozzle with (about 160 momentum diameters out in still
  air), at most 85 % of its built length. The jet's speed, stream and kind
  are the member's of the most flow, so an engine shutting down does not
  lead the cluster.
  - The plume fades out linearly over 15 % of that distance on either side
    of it and ends at the window's end: every member and the merged far field
    (`PlumeMember.handoverFade`, its own pair of numbers in the shader), so
    the fade does not move with the exposure or a member's length. Where
    the exposure's trim (or an engine's own shorter plume) cuts a member
    short of the window's end, the cut stays, with its own soft end
    narrowing to none as the cut reaches the window's end: continuous in
    the cut, and nothing marched beyond what can show (the S-IC's
    ballooned plume at staging). The F-1's smoke holds 2 % opacity to its
    built length in every state checked from 0.1 to 38 km (faintest light
    10^-4 to 10^7 cd/m², in sunlight and the dark), so no exposure cuts it
    short of the trail, which ends at 40 km. The visible extents, which size the proxy, are found on the
    field unfaded, so they hold it under any fade.
  - P4's trail takes the exhaust over on the bent path there
    (`PlumeAirflow.trailHandover`: the firing F-1s' members through
    `PlumeAirflow.airflow`, the function the cluster uses, so the two
    agree through an engine's shutdown). The hand-over carries the merged
    far field's column there, projected side-on and unfaded (its depth,
    cross-section, soot and albedo), and λ = ṁ/V_air; the trail's puffs
    carry it on, laid from the window's start and fading in as the plume
    fades out, both linearly over the same window, at the rate they recede
    at (`ExhaustTrail.fadeIn`). The puffs' size and the rising airspeed
    leave the two within about 13 % of one across the window, side-on
    (docs/look/launch.md, the trail); LR5's PR2 makes it exact.
- **Continuity** (`PlumeAirflowTests`): sweeps through the angle of attack
  (-10° to 10° every quarter degree), the airspeed to beyond max-Q (every
  5 m/s) and AS-506's ascent (every half second). Each step moves the far
  end, the length and the hand-over by under 5 %, and through the
  afterburning's end (37 km) by under 25 % a half second, under 1 % a
  frame.

## The turbulence

The volume noise (P3's 128³ texture) is laid into each cluster as flow
noise (`OrbitScene/Look/PlumeTurbulence.swift`, the shader's `plume_noise`),
so the plume's mottling is the jet's own and never repeats. M1.6's first
noise slid one tile down the axis at a visual 10 re/s, so it looped every
tile over that speed (1.28 s for the F-1).

- **Eddies grow with the mixing layer.** Born at the lip at 0.25 re (L),
  growing as the shear layer's vorticity thickness, dδω/dx = C (1 − r)(1 +
  √s)/(2(1 + r√s)) Φ(Mc): Brown and Roshko's C = 0.181 in Brown's form
  (Pantano and Sarkar 2002), r the stream's speed over the jet's, s the
  air's density over the jet's, and Dimotakis's (1991) fit to the Langley
  curve, Φ = 0.2 + 0.8 exp(−3 Mc²) (as Padnos et al. 2018 quote it), on the
  convective Mach number (U1 − U2)/(a1 + a2) (Papamoschou and Roshko 1988).
  In vacuum, half the free expansion's cone. The stream counts as much as
  the air bounds the jet (P1's structure visibility, 1 at Kn ≤ 0.01): in
  free-molecular flow the rarefied air the S-II and S-IVB fly through at
  3-7.8 km/s passes through the exhaust and carries nothing. The F-1 at the pad: 0.44 m at
  the lip, 0.076 per metre (12 m eddies 150 m out); at max-Q the airspeed's
  coflow slows the growth to 0.045. Along the axis the noise is laid out in
  eddies, ∫dx/ℓ, across it in ℓ.
- **Carried at the mean speed.** The stream along the jet plus the jet's
  excess, constant through the potential core and falling as 1/x beyond it;
  across the jet a Gaussian of half-width R/2 (exp(−ln2 (r/r½)²), the round
  jet's) outside the core's shrinking top hat; uniform in a free expansion.
  Each layer's pattern is laid out where the flow carried each point from
  since the layer's birth (one midpoint step back along the decelerating
  jet), so it rides the flow: on the axis 0.99 m against the flow's 1.10 m over 3 ms at 110 m, half-way out 0.43 m against 0.55 m (24 seeds; `PlumeTurbulenceTests`).
  It is carried at most half-way back to the exit by the end of the
  layer's life, the limit growing with its age (`carryLimit` times its
  phase, L). Where the flow would carry it further, its pattern moves
  downstream at half the distance a life, never frozen. A ballooned plume's
  layers, carried at the whole exhaust speed for a life longer than their
  transit, reached the exit and drew its small cells far downstream as thin
  plates across the jet (`p2-f1-billow` before the limit); its billows and
  the retros' and ullage motors' now move at the limit's pace. A jet's
  layers reach it in its near field, where the flow carries them more than
  half the distance from the exit in a life (on the axis and in the inner
  shear layer out to about 50 m for the F-1): there they move at the
  limit's pace too, slower than the flow. Beyond, they ride the flow.
  Half-way back, where the cells grow as x, they are the local ones.
- **Decaying as a jet's turbulence.** Each octave band of lifetimes (0.12
  ms to 64 s) holds two layers, cross-faded half a life apart and re-seeded
  at each birth with an offset hashed from the band's cycle and the
  cluster's seed (flow noise, Neyret 2003); a sample blends the two bands
  about its own lifetime and keeps the noise's variance (Heitz and Neyret
  2018), so nothing pulses. A layer lives λ × 0.39 / 0.389 ℓ/u': the
  cross-fade's own Lagrangian integral time is 0.389 of a life and the
  noise's integral length 0.39 of its cell (both integrated in the tests),
  so the field's Lagrangian integral time is λ L/u'. Both from where the
  eddies are, by x over the potential core's length (a core of about 5 D):
  u' is 0.18 of the centreline's excess speed through the core, the shear
  layer's peak about it (⟨u²⟩/ΔU² ≈ 0.032, Bell and Mehta 1990, as Rogers
  and Moser 1994 compile it, M), rising linearly to the self-similar
  centreline's 0.28 by four core lengths, 20 D (Hussein, Capp and George
  1994, as Pope 2000 fits it, H; the ramp L); λ is 1/(T_E/T_L) on the axis,
  1.67, 0.63, 0.67, 0.56 at 15, 25, 35 and 45 D (Viggiano et al. 2021,
  Table 2, T_E = L/σ_u, M), held before and beyond (L). So the F-1's near
  field at the pad renews about 4.7 times more slowly than the far field's
  constants would have it.
- **The shutter.** The camera sees the field averaged over a 180° shutter
  at 60 frames a second (1/120 s of turbulence time, L): at a point it
  holds for an Eulerian time T_E, 1/T_E = u/L + 1/T_L, so the average keeps
  1/√(1 + Δ/2T_E) of the depth, at each point's own speed (the camera rides
  with the vessel, so the coflow counts); and it streaks along the flow by
  what the self-similar mixing layer carries past in the exposure or a
  Lagrangian time, per band, the same down the whole jet (a streak varying
  with x would warp the noise's axial coordinate: the pattern rode the flow
  at two-thirds of its speed when it did).
  The F-1's near field, renewed every few milliseconds, is smooth and
  streaked, its slower edges ragged, its far field billowing.
- **One flow through a cluster.** At each point the jet whose bent axis
  passes nearest, of those the point lies along (0 ≤ x ≤ length), carries
  the noise (in a cluster of like engines the strongest there, the largest
  share of its excess speed; found from the exits and axes alone, then that
  one member's flow); where that one does not reach the point, the member
  asking for the noise does (on the CPU, the first that reaches), as when
  an engine tails off among full ones. The merged far field's flow takes
  over across the merge's window as its field does, so the field is
  continuous where jets meet (in a cluster of like engines) and across the
  merge: across the S-IC at 20 m, where engine 1's reach covers the centre
  engine's axis, the flow's speed changes by under 1 % of the exhaust's
  from one centimetre to the next (`PlumeTurbulenceTests`).
- **Seeds and determinism.** A cluster's seed is its first engine's by
  name (FNV-1a of part and thruster), so an engine shutting down does not
  re-seed its neighbours. The layers' phases and cycles come from the
  turbulence clock (real time × min(warp, 4), reset with the scene) in
  double precision, unwrapped; a snapshot's first frame is the clock's
  start.
- **Checks** (`PlumeTurbulenceTests`, `PlumeTurbulenceRenderTests`): the
  mixing layer's constants; the mean speed; carried at it; the Lagrangian
  integral time; no pulsing; the shutter's average, the edge smoothed less;
  deterministic and seeded; the field's correlation with itself under 0.2
  at 261 lags to ten minutes (whole numbers of the old loop, of the tile
  carried at the flow's speed and of every band's life, and lags at
  random); the GPU's field against the reference, the cluster's flow and
  its merged far field included (the unit-variance noise: mean difference
  0.003, the shutter's depth exact); the flow
  continuous across the S-IC; and on screen, frames whole numbers of the
  old loop apart differ as much as frames ten seconds apart (2.2-2.5 against
  2.5, mean |Δ| per pixel), a frame a millisecond on by 0.14, while the same
  frames on a clock made to loop at that period match exactly: the check
  sees a loop when there is one.
- **Other animations checked for loops.** The Mach disk, the shock cells
  and the base glow are steady fields (they move only with the state); the
  SPS's glow follows its heat in simulation time; the march's jitter turns
  every frame by design. None repeats.

## The fluctuations

What the noise does to the field (`OrbitScene/Look/JetFluctuations.swift`,
the shader's `plume_member`; look round 2, LR3). Until it, the noise
perturbed every phase's density by ±70 % and the absolute temperature by
±5 % everywhere, the unmixed core included: at the flame's 2,300 K that is
a factor of 5-8 in light between neighbouring eddies, the core's mottling.

- **The core is still.** The potential core holds the exhaust as it left
  the nozzle; no air has reached it, so nothing fluctuates and the noise is
  not read there. The mixedness rises across the mixing layer's inner half
  from the core's shrinking top hat (re (1 − x/core) out to R; L), and on
  the axis from the core's end to the self-similar far field (four core
  lengths; linearly, L). A ballooned plume's free expansion is a laminar
  flow: within its boundary nothing fluctuates either.
- **The measured fluctuation.** In the mixed jet the exhaust's share
  fluctuates as Dowling and Dimotakis (1990) measured the concentration of
  round gas jets at Re0 5,000-40,000 (laser Rayleigh scattering,
  `tools/data/dowling_dimotakis_1990_jet_concentration.csv`): its r.m.s.
  is 0.237 ± 0.005 of the mean on the axis at Re0 16,000 (0.230 at 5,000),
  peaks at 0.275 of the centreline's mean at η = r/(x − x0) 0.08-0.09, the
  jet's shear region, and falls more slowly than the mean beyond, so that
  over the local mean it rises from 0.24 to 0.53 at the mean's half value
  (η 0.11) and 2.2 at their last station (η 0.19, the mean 8 % of the
  centreline's). The plume takes it by the share of the centreline's mean
  that its own mean has fallen to (its profile is narrower than theirs at
  the edge), held beyond their last station. Re0 16,000's profile is used:
  they find 40,000's the same, and the edge's r.m.s. rising with Re0 up to
  about 10⁴ (their eq. 14), so it stands for the rockets' far higher Re.
- **An intermittent edge that keeps the mean.** The factor on the mean is a
  rectified Gaussian, (n − t)⁺ / E[(n − t)⁺] on the unit noise n (the
  volume noise's blend over its measured 0.29 deviation; kurtosis 2.7, near
  enough a Gaussian's), its threshold t set so that its r.m.s. over its mean
  is the measured one (a table of sixteen in PlumeFrame): its mean is
  exactly 1 for a Gaussian n, so the mean field is today's. On the axis t
  is −4.2 and the factor 1 + 0.24 n; where the mean is thin t rises, and
  the exhaust is present only Φ(−t) of the time, in pockets bounded by
  clear air: the turbulent front. It is there half the time at η = 0.177;
  Corrsin and Kistler (1955, NACA Report 1244; their round jet's front at
  x/d = 60, `tools/data/corrsin_kistler_1955_round_jet_front.csv`) measured
  the vortical front at 0.160 with a standard deviation of 0.043, so the
  edge the measured r.m.s. implies lies within half a width of the measured
  front. (Wygnanski and Fiedler 1969, the plan's reference, is behind a
  paywall; Chevray and Tutu's 1978 intermittency agreed with both theirs
  and Corrsin and Kistler's, as Gilliland et al. review them in Flow,
  Turbulence and Combustion.) On the plume's own profile the front lies at about
  1.3 R in the far field, nearer in the near field, where the edge's band is
  thinner. The shutter's average and the footprint's fade weigh the
  factor towards 1, keeping its mean.
- **Billowing boundaries.** Where the air confines a ballooned plume's free
  expansion (P1's structure visibility), the boundary's cut, over 1-1.5 R,
  is the share of the time the expansion's gas is there, drawn as the same
  factor at the threshold of that presence (a logistic probit; where it
  lies only shapes the billows, the mean is kept). The S-IC's plume at
  burnout (65 km, wholly the free expansion, the air bounding it) was a
  smooth capsule; it billows (`p2-f1-billow`). A clear exhaust's ice fan
  (the J-2's above staging, the SPS's) keeps its mean boundary, faint
  against the dark sky: its billows would read the noise across a fan
  hundreds of metres wide, 1.6 ms more behind the S-II 10 s after staging.
  So do the solid motors' smoke (the retros' and the ullage motors' at
  staging, L: cost): their billows put the march's billow variant in the
  staging frame, 0.8 ms with auto exposure, 0.3 ms over today's. It was
  the variant's code, not its noise reads: a stricter footprint fade or
  reading the noise only in front of half opacity left the cost as it
  was.
- **The heat on its excess.** The temperature's excess over the air
  follows the exhaust's share where the jet is mixed: the core's gas as it
  mixes and the flame's heat beyond its tip, as the mixture fraction falls
  (Ta + (Tf − Ta) L_f/x). Where the afterburning flame burns (to its tip,
  fading beyond as L_f/x) the temperature is the flame's own and does not
  fluctuate: its light varies with its soot. The drawn excess is D δ, no
  hotter than the hottest gas, and the light follows it to first order in
  ln B, B(t) e^(bδ), b = D d ln B/dT per channel. Its mean over the
  rectified fluctuation, the density's with it, has a closed form, and the
  light is divided by it, so the mean is kept at the intermittent edge too,
  where the fluctuation's tail is heavy. (Normalised as for a Gaussian
  fluctuation, the light ran +28 % at 1.2 R and ×3.5 beyond 1.35 R: review
  of #110.) The shader folds Abramowitz and Stegun 7.1.26's exponential
  into one e^(−τ²/2) shared by Φ(τ), φ(τ) and each channel's tail, two
  exponentials a channel, seven a sample (eleven before). It is the jet's
  own gas that fluctuates with its heat, pc · jet · (1 − v) of the profile;
  a partly ballooned plume's free expansion (v, its billows included,
  which read the same noise) takes the mean light, so the two shares'
  means add to the mean field's. (With the light normalised for the whole
  profile, columns through the F-1 at 30 km, v 0.44, ran +9 to +24 % at
  1.0-1.3 R, and +3 to +6 % at 45 km: the fix-check of #110.) Its log-contrast is
  held to 1 per unit of the noise in its bluest channel (L): at 1,000-1,600
  K the light's slope is so steep that the noise's one eddy size would draw
  hot eddies tens of times the mean, the blobs again, and the light's mean
  would rest on the noise's far tail, which the volume noise lacks
  (kurtosis 2.7).
- **Checks** (`JetFluctuationsTests`, `JetFluctuationsRenderTests`):
  - the tables are tools/data's, their curves meet the printed centreline
    values, and Corrsin and Kistler's half-velocity radius is the round
    jet's 0.094;
  - the rectified Gaussian's moments, inverse and factor against numerical
    integrals (its mean 1 within 10⁻⁵ at every station);
  - the front against Corrsin and Kistler's (above);
  - the core: r.m.s. 0 on the CPU and the GPU (the plan's bound 10⁻³),
    the ballooned interior too, while the shear layer moves;
  - the mean column through the F-1 at the pad within 2 % of the mean
    field's, side-on at 6-160 m: by day its light and optical depth over
    384 moments (within 0.7 %); at night, beyond the flame, each point's
    light over the field's own distribution (within 0.1 %);
  - the light's mean over a Gaussian noise, point by point, out to 1.42 R:
    within 0.01 % (bound 0.5 %);
  - columns tangent to the far field beyond the flame at 1.2-1.4 R, the
    edge alone: the light's mean within 0.01 % over a Gaussian noise and
    −0.38 to +0.37 % over the field's own distribution (bounds 1 % and 2.5 %).
    The field's own distribution is the volume noise as the field reads
    it, trilinear between its texels at 2^17 points spread evenly over its
    tile, a channel a layer, the two cross-faded as a band's are (unit
    variance within 1 %); draws through the field had too few distinct
    eddies for the tail (±3 % between draws of 20,000), and the raw texels
    are 1.2 % wider than the filtered noise `noiseDeviation` was measured
    on;
  - the partly ballooned F-1 (30 km, v 0.44; 45 km, v 0.70): columns
    through the axis and tangent at 1.0-1.3 R where the heat is drawn,
    within 0.01 % over a Gaussian noise and −0.25 to +0.57 % over the field's
    own distribution;
  - the heat on its excess: with none (a warm air, the gas at it) the light
    follows the density alone; below the contrast's hold the drawn
    excursion is the excess times the fluctuation; none drawn above the
    hottest gas;
  - the billowing boundary keeps its mean within 1 %;
  - the GPU's field against the reference at the same noise (extinction
    within 10⁻⁴, light 2×10⁻⁴);
  - on screen, the same angular window of the F-1s' far field 2 km off
    (the 32× frame's, 49.1 by 78.5 m), 1× to 32× zoom: with the turbulence
    over without within 0.21 % at every zoom (its eddies under the footprint's
    cut-off at 1×, drawn in full from 4×), its light within 0.5 % of
    32×'s, one moment's frame moving 30 % r.m.s. a pixel at 32×;
  - hard goldens `p2-f1-shear-closeup` (the F-1 from its exit to 36 m,
    its potential core and the shear layer about it, from 40 m),
    `p2-f1-zoom-farfield` (the far field at 10°),
    `p2-f1-edge` (the edge 70 m down) and `p2-f1-billow` (the S-IC's five
    at 65 km).

## The upper stages

The J-2's plume in vacuum is dark: its water emits next to nothing in the
visible at the exit's 13 kPa and 1,200 K (HITRAN 2020's lines put it near
10⁻³ cd/m²), and its Mach disk at the S-II's ignition, 67 km up, stands
some 290 m behind each engine and is faint (P1's √(pa/p0)). Two things
show that it fires, both from its physics:

- **The chamber through the throat** (`ChamberGlow`, drawn by the
  nozzle-glow pass on the J-2's own drawn chamber, the convergent section,
  chamber wall and injector face behind the throat): each fragment gives
  the light of the hot gas between the throat and it, κ x_w p_c B(T_c) per
  metre, optically thin. κ is water's visible absorption weighted by the
  eye, 9×10⁻⁶ per atm·m: HITRAN 2020's bands summed at the J-2's chamber
  (3,373 K, 34 atm of water) give 3×10³ cd/m² through 0.5 m, about four
  times that with the hot bands HITRAN lacks; 1.2×10⁴ cd/m² is used. Its
  colour is the bands' (70 % near 590 nm, 15 % near 650, 15 % in 500-560:
  orange). It follows the flow at once (a choked throat's pressure), so the
  S-II's low mixture ratio dims it, the centre engine's cutoff and
  Apollo 13's engine 5 put it out, and it shows from any view into the
  nozzles, in sunlight and in the Earth's shadow: only on the gas side and
  only where the view ray reaches it through the exit and the throat (no
  line passes both beyond 26° off the J-2's axis; not on the engine's
  outside, 19 mm away through the tube wall, nor through the bell's wall,
  which the glow pass's slope-scaled depth bias would otherwise let through
  in views from the side). The S-II's centre J-2 is
  fixed, so its draws are its part's static ones, drawn again with the
  chamber picked out in the fragment. The water's blue continuum
  (chemiluminescent, growing as the pressure squared, the SSME's and
  Vulcain's bluish glow) is not counted: no absolute measure was found.
- **Ice in sunlight** (`PlumeLook.Ice`). The free expansion cools the gas
  isentropically, T = Te (ρ/ρe)^(γ-1); where its water saturates over ice
  (Murphy and Koop 2005, checked against Marti and Mauersberger's
  measurements within 3 %) it starts to condense, and by a fourth of that
  density 10 % of it has (Kung, Cianciolo and Myer 1975 for Apollo 8's
  S-IVB, 5-10 %; Wu 1975 10.5 %; Bernhardt 12.2 %). The ice follows the
  gas, so it lies where the expansion has thinned it: first in the plume's
  thin outer layer, a conical shell near the nozzle, then through the core
  further out (the J-2's from about 72 m on the axis; Wu put the onset
  41-55 m from the S-IVB's nozzle). It scatters sunlight as 0.1 µm spheres
  (Mie, `Mie`, checked against Bohren and Huffman's example): bluish,
  almost isotropic (g 0.24), its absorption nil. Side-on 100 m out a J-2's
  ice gives about 500 cd/m² in full sunlight, bluish; five overlap on the
  S-II. Seen against black space at a chase camera's daylight exposure it
  is a large pale fan with brighter limbs, the S-II's and S-IVB's "jellyfish"
  of ground photographs, and S69-39958's "faint lines at the plume's edges"
  at separation (an exposure set for the S-IC's bright plume).
  - **The owner's choice: the ice's size.** SP-201 (the Apollo 8 TLI cloud
    seen from Hawaii: as bright as the full Moon, scattering isotropically)
    bounds the particles at 0.1 µm and needs particles near that bound for
    the brightness it reports; Kung et al.'s 7-10 nm would scatter a
    thousand times less per kilogram and leave the ice invisible near the
    vehicle in daylight. 0.1 µm is used (L, observation-constrained).
- **The hypergols** (the SPS, the RCS, the S-IVB's APS) take the same water
  physics. The SPS's ice forms 25 m out and gives a faint haze in sunlight
  (30-150 cd/m² side-on); the RCS and APS jets are too small to show; the
  SPS extension's glow (`NozzleGlow`) stays its cue. The M1.6 near-exit
  glows of the clear exhausts (2-6 cd/m², L) are gone: physically their
  exits are dark.
- **Vacuum plumes are still**: a free expansion has no mixing layer, so no
  eddies (the turbulence's depth goes to 0 in vacuum; it was 0.15, L). Ice
  clusters march at half the steps (at least 16), equiangular about the
  free expansion's virtual source from any view, spaced by the onset
  surface's distance (their density falls as 1/d² off the source, and is
  nil inside the onset).
- **Staging and transients** need nothing new: the S-II ullage motors and
  the S-IC retros are P1's solids as before; an engine's start and
  shutdown follow its flow, the ice and the chamber's glow with it.

## Liftoff: the deck

The F-1s' exits sit 3.24 m below the Mobile Launcher's deck at rest, inside
its 45 ft opening (`LC39A`), so at first motion their plumes are mostly in
the opening and the trench, hidden. As the vehicle climbs and the jets
widen, what the opening no longer takes meets the deck and spreads across
it (`PlumeImpingement`):

- **The wall jet** is the free jet continued along the deck. At ρ from
  where a jet's axis meets the deck its flow has travelled h + ρ from the
  exit and keeps the free jet's state there (its flame to the flame's
  length, its mixing), its layer thickening as a radial wall jet entrains,
  δ = R(h)/2 + 0.087 ρ (Poreh, Tsuei and Cermak 1967), the exhaust diluted
  over it. Where the deck stops the jet its kinetic energy comes back as
  heat: the core recovers 0.89 (Pr^(1/3)) of its total temperature, the
  chamber's, so the deck holds a blinding, sooty fire.
- **Its share** is each jet's cross-section at the deck outside the
  opening's square, the outboard F-1s on its diagonals (182 in out, 3.59 m
  from two of its sides): none while an outboard jet fits the opening (to
  34 m of climb), 7 % at 38 m, 29 % at 53 m. Its reach is one and
  a half flame lengths less the climb: it dies away as the vehicle rises.
- **The merged far field** meets the deck where its own, wider column does
  (not where the centre engine's jet, which fits the opening longest,
  does), with the flow the members it stands for bring onto the deck (their
  shares weighted by their flow), so the fire carries on across the merge's
  window: where the deck lies past the merge the march reads that member
  alone.
- **The seam with the launch track:** this reads the scene's LC-39A site
  and `LC39A`'s opening. Nothing of `Effects/Launch/*` is touched. P4's
  `PadExhaust` shares its smoke between the deck and the trench by the same
  per-jet model since look round 2's LR4 (#106): each jet's disc against
  the opening's square, as here, with the fountain's reach
  (`PadExhaust.reaching`: all of the exhaust reaches the pad below about
  400 m of climb, none from about 500 m). Its sources keep the cluster
  centred and vertical while these members see the tower-clearance yaw,
  so the two shares differ by up to about 15 % from T1+7.5 to T1+11 s
  (Known limits).
- **Larger plumes.** The far field now spreads as a round jet's half-value
  radius does, 0.094 (Hussein, Capp and George 1994; it was 0.06, L), and
  the flame brush as half the compressible mixing layer's growth: the
  column after liftoff, at max-Q and up to staging is about half again as
  wide far out. The flame's length is P1's Delichatsios flame with the
  coflow's lengthening, unchanged: it does not under-size the visible
  plume, whose bright part is the flame (51.5 m at the pad) and whose
  column beyond it is smoke and condensate.

## The photographs as checks

The look comes from P1's physics where P1 has it; the photographs check
it, they do not set it.

- **The F-1's flame at the pad.** P1's flame is 51.5 m; the axis stays
  above about 1,900 K (blown out white against sunlit paint) for 64 m.
  S68-56050 (Apollo 8 at about T+10 s) shows some 35-40 m blown out: the
  model's flame is about 1.6 times the photograph's. The photograph is a
  visual estimate of a moving vehicle with the column partly hidden; the
  correlation's constant (23) is for momentum-dominated flames whose
  visible length it was fitted to.
- **Widening with altitude** (KSC-69PC-413): the flame lengthens as
  √(ρj/ρa), 105 m at 13 km and 381 m at 30 km, and widens with P1's
  boundary; the photograph's cone near 13 km is still wider than ours.
- **The white column below the flame** (S68-56050) and **the cloud at
  staging** (S69-39957): the condensate's depth and albedo (L).
- **The J-2's plume at separation** (S69-39958: nearly invisible, faint
  lines at the plume's edges): its ice's shell, limb-brightened, at an
  exposure set for the S-IC's plume; at a chase camera's daylight exposure
  the ice is a large pale fan.

## Constants still L, and why

- **Soot** (depth 8 per soot index, albedo 0.25), **the film's band**
  (depth 1.5 through 0.15 R): P1 gives the film's share of the flow and
  its temperature, not the soot yield or the band's optical depth; no
  source in hand measures the F-1's soot.
- **The airflow's choices:** at rest in the air at 2 % of the exit speed,
  the hand-over at most at 85 % of the built length, its window 15 %, the
  steepest turn drawn 70°; α2 fitted to Pratte and Baines.
- **The soot left burnt** (25 %), **the kerosene condensate** (depth 3,
  albedo 0.8): no measured column densities.
- **The ice's radius** (0.1 µm, from SP-201's photometry; the owner's
  choice above), **its ramp** (frozen by a fourth of the saturation
  density), **water's visible absorption** (a line sum, no measured
  luminance), **the wall jet's** recovery and growth as a free jet's
  continuation.
- **The base glow** (depth 1.5, 1,750-2,000 K), **the shock cells'
  strength** (±30 %), **the Mach disk's emissivity**, **the turbulence's
  lip eddies and shutter**: visual.
- **The fluctuations' ramps and holds** (`JetFluctuations`): the core's
  stillness across the mixing layer's inner half and on the axis to four
  core lengths, the measured r.m.s. held beyond Dowling and Dimotakis's last
  station, the light's log-contrast held to 1 a standard deviation, the
  billows' presence the boundary cut's share: no measurement in hand.
- **The phase functions' g**, **the alumina's diameter** (3 µm), **its
  thermal lag and emissivity**: particle optics without a measured size
  distribution for these motors.
- **The SPS extension's temperatures** and its heating and cooling times:
  no source in hand.

## Cost

`PlumeCostTests` (`docs/look/shots/p2-cost.json`; `ORBITSIM_TIMINGS=1`):
plumes on and off on alternate frames, the difference of the medians, at
3024×1964 on the M3 Pro. Measured with the airflow after its review at
High (32 steps); the plan's budget is 1.5 ms on the pad and 0.5 ms in
LEO, for the default physical look.

- **The fluctuations** (2026-11-28, look round 2, LR3 PR1, after its
  fix-checks), against main 51afb16, interleaved over four rounds on a
  quiet machine (no other build or test), both with the weather fields
  and settled (main / now, ms, the rounds whose "off" frames held
  steady): the ML base at T+5.5 s, LR0's worst pad frame
  (`p2-cost-pad-base-5s`, new) 8.13-8.65 / 8.02-8.05 (−0.36); max-Q
  4.25-4.36 / 4.07-4.21 (−0.20); staging 5.57-5.66 / 4.75 (−0.87); with
  auto exposure 6.24-6.92 / 5.38-5.63 (−1.15); the S-II 10 s after
  staging 5.70-5.89 / 4.96-5.09 (−0.75). The GPU ran 10-15 % slower that
  hour than in the runs before (the "off" frames 8.5-8.9 ms at the ML
  base, 7.7 before) but alike through the interleaved rounds; on an
  earlier quiet run (the previous head, before the solid motors' billows
  went) the ML base was −0.14, max-Q −0.13, staging −0.11, the S-II −0.54.
  Run to run a shot moves 0.1-0.4 ms. What pays for the
  fluctuations' own sums (about 0.4 ms at max-Q, spread over every
  overlapping member's sample, not in any one function):
  - the noise is read only until the plume in front of the sample is 90 %
    opaque (behind it a few per cent of a pixel's light could move; 0.5 ms
    at max-Q);
  - the field's reach is the mean field's 1.55 R, not the old ragged
    boundary's 1.78 R (proxies and rays shorter);
  - three variants of the march, each compiled without the fluctuations
    its clusters cannot have (`Plumes.variant`): none (an ice fan, a solid
    motor's smoke: the S-IC's retros and the ullage motors at staging; a
    plume in vacuum, a glow), the billows alone (the S-IC's F-1s at
    burnout, a ballooned kerosene plume), all of them. A fluctuation
    compiled in but never run still costs its registers: the S-II's ice
    paid 0.8 ms for it, and staging 0.4 ms for the heat's light;
  - the shader's E[(n − t)⁺] a polynomial (no exponential), the jet's
    table one float4 a station, the heat's light a channel at a time.
  The core skip alone saves little where the plume is far: its core is a
  small part of it.

- **After the second fix-check** (2026-11-22: the shadow's mean over each
  step, the ice's steps bounded by its onset surface, the chamber seen
  through the exit), against the first fix-check's head measured back to
  back twice (before / now, ms): pad plume 2.68-2.71 / 2.62-2.77; ascent
  3.84-3.85 / 3.77-3.87; max-Q 3.67-3.74 / 3.79-3.80; staging 4.70-4.74 /
  5.11-5.22; the S-II in LEO 4.48-4.53 / 4.70-4.78. Staging's rise is the
  shadow's mean taken over the retros' and ullage motors' dense steps.
- **After the upper stages' fix-check** (2026-11-22: R4's shadow over the
  vessel's shadow on the ray, unjittered; ice stepped about its source only
  seen across; the chamber glow through the throat), against the review's
  head measured back to back under another session's load (both higher
  than alone; before / now, ms): pad 1.78 / 1.91 and 3.57 / 3.69; ascent
  4.43 / 4.88; max-Q 4.61 / 4.32; staging 6.22 / 5.86 (auto 7.38 / 6.63);
  the S-II in LEO 6.13 / 5.74. The shadow's lookups now run only where a
  ray crosses the vessel's shadow: cheaper at max-Q, staging and in LEO;
  the ascent's chase view crosses it along much of the plume.
- **After the upper stages' review** (2026-11-22: the shadow's points
  jittered, the ice's steps equiangular about its source, the merged
  far field's wall jet, the chamber glow on the gas side; on top of the
  turbulence's review), against this PR's first version measured back to
  back (first / now, ms): pad 1.23 / 1.34 and 2.52 / 2.65; ascent 2.96 /
  3.71; max-Q 3.51 / 4.05; staging 4.87 / 5.07 (auto 5.52 / 5.71); the
  S-II in LEO 4.38 / 4.89; the SPS at night 0.01 / 0.01. Most of the rise
  at the ascent and max-Q is the turbulence's review (its cluster flow);
  in LEO the equiangular ice steps, near the nozzles where all five J-2s'
  fields are evaluated.
- **The upper stages and the larger plumes** (2026-11-22, on top of the
  flow noise; main / now, ms): pad 0.89 / 1.28 and 1.40 / 2.60; ascent
  2.12 / 2.95; max-Q 2.41 / 3.47; staging 4.04 / 4.96 (auto 4.40 / 5.65);
  the S-II in LEO about 0 / 4.46 (its ice fills the frame, marched at half
  the steps); the SPS at night 0.48 / 0.02 (its near-exit glow is gone, its
  extension's glow is drawn on the bell). The rise at the pad, the ascent
  and max-Q is the wider far field (the round jet's 0.094) and the wall jet
  on the deck; R7's tiers are the lever (Medium halves the steps).
- **After the turbulence's review** (2026-11-22: one flow through a
  cluster, the time scales from where the eddies are), against the first
  flow noise measured back to back, twice (first / now, ms): pad 1.37-1.38
  / 1.46-1.53; ascent 2.32-2.38 / 3.00-3.14; max-Q 2.81-2.85 / 3.31-3.38;
  staging 4.66-4.74 / 5.64-5.77 (auto 5.30-5.35 / 6.32-6.59); the SPS at
  night 0.58 / 0.64-0.68; LEO by day unchanged. The nearest axis's search
  is 0.2-0.4 ms of it (without it: max-Q 3.17, staging 5.32); the rest is
  the noise's way through the cluster's flow. The time scales cost nothing
  (the old constants measured the same).
- **The turbulence's flow noise** (2026-11-22), against main measured the
  same day under the same load (main / with it, ms): pad 0.89 / 0.89-0.98
  and 1.40 / 1.37-1.42; ascent 2.12 / 2.35-2.43; max-Q 2.41 / 2.83-2.91;
  staging 4.04 / 4.66-4.93 (auto 4.40 / 5.21-5.66); the SPS at night 0.48
  / 0.55; LEO by day unchanged. With no noise at all the pass costs 2.13
  at max-Q and 3.95 at staging: M1.6's first noise cost about 0.3 ms
  there, the flow noise 0.7-0.8 (two to four lookups a sample against two,
  each layer's coordinate carried back along the jet). Evaluated lazily,
  once a member takes the sample, on that member's flow; the layers'
  offsets hashed on the CPU each frame.
- Before it: pad 1.02-1.42 ms; ascent (T+30 s) 2.24 ms; max-Q 2.42 ms. The
  ascent and max-Q overrun is accepted: there the plume fills much of the
  frame, and P1's flame is long, the more so in the airstream (184 m at
  max-Q). Medium (16 steps) is the lever R7's tiers have.
- Staging (0.3 s after S-IC/S-II separation: the eight S-IC retros in
  four pairs and the four S-II ullage motors, eight clusters): 3.94 ms at
  EV 15, 3.90 ms under the app's auto exposure. It was 38 ms with each
  proxy as wide as P1's jet boundary; the proxies now hold what can show,
  and solid motors' clusters march at half the steps. The 3.9 ms is the
  retro pairs' accurate 70° end, 39 m: where their jets turn back into
  the oncoming air, found on the path's finer steps near the turn and
  between them. The 35 m before the review (2.94 ms then) was a stepping
  artefact, jumping from one station to the next. Kept for the physics:
  the retros burn 0.64 s, and R7's tiers can trim it.
- LEO, physical: about 0.02 ms by day (the J-2s and the SPS culled by the
  exposure, the SPS bell's glow drawn), the same in forward scatter; the
  SPS at night in eclipse 0.45 ms (glow-only, marched at a quarter of the
  steps, its proxy held to the glow).
- Readable plumes at High: 1.2-1.7 ms in LEO when large (opt-in). They
  are marched, so that they lie in R6's volumes layer with C2's clouds and
  keep their form seen end on; R7's tiers may bring back impostors at Low,
  where every cluster is drawn as one (0.05-0.10 ms in LEO).
- CPU: P2's planning and lighting take 0.02-0.10 ms a frame in a still
  scene with its caches warm, and 1.5 ms on the first frame at the pad.
  In flight the looks change every frame (the air thins, the airspeed
  rises, the flow ramps), and the caches only keep what does not move
  visibly. Through staging, stepped a frame at a time (`PlumeCostTests
  .testStagingCPUInFlight`), the frames' median is 0.47 ms, the 90th
  percentile 1.1 ms and the largest 2.4 ms. The visible extents (a 5 %
  key) and the light profiles (1-2 %) are kept across frames; the
  templates and trims (0.25 % in the air, flow and stream) are rebuilt as
  they move.

## Known limits

- The turbulence is flow noise with a jet's statistics, not a simulation of
  its eddies: no vortex pairing, one length scale per place (the noise's
  three octaves below it; LR3's PR2 adds detail octaves). The fluctuations'
  measured r.m.s. are a far-field jet's, taken by the mean's share, in the
  near field's mixing layer too; the burning flame's temperature does not
  fluctuate (the Burke-Schumann flame sheet is decision 8's later step), so
  the flame's light varies only with its soot, and in an optically thick
  flame hardly at all. The shutter's average draws the fast near field's
  edge smooth.
- C2's clouds are treated as one sheet at their mean depth for the plume
  inside them.
- Members are evaluated per sample with an early radial reject; the cost
  grows with overlapping members (the five F-1s at altitude).
- The S-IC's plume-induced flow separation (the bright envelope around the
  lower stack at high altitude) is not modelled.
- The SPS glow's temperatures are not sourced (L). The J-2's chamber glow
  leaves out the water's blue continuum and the light it throws on the
  nozzle's inside.
- A plume takes R4's shadow from its own vessel only: other vessels' (the
  separated S-IC over the S-II's plumes and ullage smoke at staging, the
  S-II over the S-IC's retros, the jettisoned interstage) and LC-39A's ML
  and tower on the deck's wall jet are left out. That is why `p4-liftoff`
  brightened in the plume's column 25-85 m below the deck, which the
  site's shadow had darkened; in the app that part is hidden below the
  deck at AS-506's launch and the tower's shadow falls away from the
  plume, so it shows mainly at staging. Each other caster's bounding
  sphere, swept from the Sun, added to the interval would bring them back.
- The launch track's deck smoke (`PadExhaust`) and the wall jet share the
  flow between the deck and the trench by one model since look round 2's
  LR4 (#106): each jet's disc against the opening's square, with the
  fountain's reach (`PadExhaust.reaching`). P4's sources keep the cluster
  centred and vertical, while P2's members see the tower-clearance yaw's
  drift, so their shares differ by up to about 15 % from T1+7.5 to T1+11 s.
- The wall jet spreads on the deck's plane past the deck's edges, and the
  flow down the opening onto the flame deflector is hidden, not modelled
  (P4's smoke leaves the trench).
- The tower jettison motor's plume is one member on its thrust axis, not
  two at its canted scarfed nozzles: the drawn nozzles are a placeholder
  not linked to the thruster (VG3's open item, exhaust datasheet §7.5).
- A jet firing into the oncoming air (the S-IC retros, an abort's motors)
  ends where its path turns back past 70°: the part swept back along the
  vehicle is not drawn. The bend is a shear of the straight field, so the
  far field's cross-sections are not tilted with it.
- The eddies' decay uses the centreline's turbulence intensity across the
  whole jet (the measured profile falls off past r½), the shear layer's
  through the core and a linear ramp to the far field's, and Viggiano's
  Lagrangian times from an incompressible water jet mapped on the core's
  length, held upstream of 15 D. Their streak through the shutter is the
  self-similar mixing layer's in a band, down the whole jet (the axis's is
  longer, the edge's shorter), where the layers live longer, about 1/4.7
  of what the local shear layer carries past in its Lagrangian time
  through the core, about 1/3.4 at three core lengths and 1/2 at four, the
  far field's own from about five on (a near-field
  streak would need a stretch applied to a per-band local offset, not to
  the axial coordinate). The depth the shutter keeps is each point's own.
- Small impostors still draw before R6's composite (C2's clouds lie over
  them); the large ones are marched.
