# Clouds (M1.6 track C2)

How the renderer draws the clouds from C1's weather, what it was checked
against, what it costs, and what other tracks read from it. Design:
docs/m16/design-earth-moon.md, clouds; plan: docs/m16/plan.md, C2.

## What is where

- **OrbitScene/Clouds** (pure Swift, Linux-tested):
  - `CloudNoise`: tileable Perlin, Worley, Perlin-Worley and curl noise, the
    reference the GPU's volumes mirror;
  - `CloudScattering`: Henyey-Greenstein, Draine, Jendersie and d'Eon's
    approximate Mie, and the march's lighting (`CloudLighting`);
  - `CloudSlab`: that lighting marched through a flat homogeneous slab,
    and the far regime's LUT baked from it;
  - `CloudCoverage`: the coverage thresholds, so the drawn cover is ERA5's,
    and the statistics that tie the march and the cirrus to C1's layer model
    (`CloudCoverageTables.swift`, baked from the shape volume);
  - `CloudFrame`: the per-frame geometry in Double (figure coordinates,
    shells, noise origin, reprojection, the shadow map's frame, regimes,
    wind advection, the cirrus's streak frame, the reprojection rule);
  - `CloudWeatherMap`: what the GPU assembles C1's weather from, and its
    mirror;
  - `ProceduralWeather` and `WeatherGeography`: the seeded global weather
    beyond the ERA5 fields (below, The weather).
- **OrbitRender**: `Passes/CloudPass.swift` (P0, and R6's first
  half-resolution effect), `Shaders/CloudShaders.swift` (module `Cloud`, and
  the `.cloudShadow` header for other tracks), `Clouds/CloudNoise.swift` (the
  volumes and the slab LUT on the GPU, and `CloudAir`: A1's tables as A2
  shares them).
- **Settings**: `CloudSettings` (`RenderSettings.cloud`; `lookDev.field`
  a look-dev weather sample of the noise's clouds, calm): `weather`
  ("auto" or "historic", "random", a mission, "climatology", "clear") and
  `seed`. The app's Weather menu chooses historic or random and draws a new
  seed (New Weather); every scenario start draws one too, logged as
  `OrbitSim: weather <mode>, seed <n>` and kept in F12's snapshot specs
  (`ORBITSIM_WEATHER_SEED` forces one).
- **Specs**: `docs/look/shots/c2.json` (look-dev goldens: the cloud slab,
  and LR2's cumulus of a look-dev weather sample, `lookDev.field`, settled
  32 frames),
  `c2-scenes.json` (the contact sheet: Apollo 8's pad and ascent on
  `apollo8-first-motion`, AS-506's pad, ascent, orbit and terminator, the
  climb),
  `c2-near.json` (the ascent under, inside, on top of and over a uniform
  deck).

## The frame

In P0, on the command buffer:
1. **Noise volumes**, once: 128³ shape (Perlin-Worley, three Worley fBm
   octaves), 32³ detail (Worley fBm), 128² curl, mipmapped.
2. **The weather map**, 1440 × 721 like ERA5: the two snapshots around the
   time, the procedural weather beyond the field's span (fading over 3 h),
   the pad's observed sky (TM X-64796), then the low layer's heights and
   how cumuliform it is (C1's `CloudWeather` and `CloudWeatherMap.texel`,
   line for line). Assembled again when a weight moves by 1/500, and band by
   band as the procedural weather's nodes are made again (below).
3. **The cloud shadow map**, 256² along the Sun around the camera's ground
   point (100 km on the ground, growing to 1,000 km from orbit on a ladder
   of 100, 200, 400 and 800 km, so its texel changes at four heights only),
   snapped to whole texels of a lattice through an anchor near the camera,
   moved by whole texels when the camera is a quarter of the map away (it
   turns about the anchor with the Sun, a quarter of a texel a minute).
   Each texel holds
   the optical depth along its line towards the Sun above 0, 2, 6 and 10 km,
   the cirrus included, marched on the curved Earth with the weather where
   the line crosses the layers (refetched every 4 km). The heights along a
   line are exact in figure space (`cloud_lineAt`: the sphere of radius a
   there, z stretched by a/b, as `cloud_height` measures them). The
   parabola h(t) = hBase + μ0 t + t²/2R dropped a factor 1 − μ0², and from
   orbit, where the map's plane lies hundreds of km off the ground at its
   edges, marched the low layer kilometres under its heights: no shadow
   beyond 150-200 km of the map's centre line. The sphere's own quadratic
   in body axes that replaced it still dropped the stretch, 0.3-1.4 km off
   at mid latitudes and 2 km at a 20° Sun, enough to miss part of the low
   deck. Beside it the sky map (below, For other tracks). Both are made
   whenever the clouds or R3's probe need the frame, on screen or not.
4. **The march** of the low and mid layers at R6's half resolution in the
   near field, a quarter of it from 20 km up. It marches one texel in four a
   frame and reprojects the rest, or every texel when reprojection is off
   (10× warp, a reset). Each ray goes through a Halton point of its texel and
   starts at a blue-noise jitter (below, Temporal).
5. **The resolve**: each texel marched this frame, blended with its
   history where it keeps one; each texel not marched, its history (beside
   a failure, clamped to the variance box of the four marched around it).
   The history is last frame's at the same point, the clouds' wind
   followed (rescaled to this frame's pre-exposure). This is
   `.cloudLayer` and `.cloudDepth` (w: the samples each texel's history
   holds).

In P3, R6's half-resolution encoder: **the slot copy** adds the far layers
and the cirrus per texel of R6's targets, orders them by distance, hazes
them, cuts the clouds at the scene's depth, and writes R6's clouds layer
and its front. The haze: with the camera inside the air, one lookup of
A2's aerial-perspective froxels at the parts' combined, opacity-weighted
mean distance; above the air, each part through the air above it: A1's
transmittance from the part to space, channel by channel, and of A2's
in-scatter over the ground from space the share of the air's mass above
the part, e^(−h / 8 km). The two blend over the 40 km above the air's top,
where the froxels still hold the whole air, so a climb or an entry does
not step there. The froxels reach 2,000 km along the ray, not in
altitude, so from orbit they would leave the disc's outer part unhazed.

## The weather

Franz on the first version (2026-11-22): the Earth was "covered by the same
weather globally". Beyond a mission's ERA5 days, and everywhere without the
fields (a fresh checkout), the map had been the zonal climatology: one
cover per latitude row, the same at every longitude. It is now a seeded
generator with the general circulation's structure (`ProceduralWeather`,
mirrored on the GPU by `cloud_procedural`), calibrated row by row so its
zonal means stay the climatology's.

- **Nodes**: 720 × 361 (0.5°), each a latent low, mid and high cover, the
  low layer's base and top, and how cumuliform it is. The map's grid points
  are bilinear between them; a grid point's cover is the logistic of its
  latent value plus its row's offset.
- **Calibration** (`cloud_calibrate`): each row's offsets, by bisection,
  make its mean cover the climatology's for the month (each layer's), then
  smoothed over ±2° (the climatology is 5° means). Only what varies along a
  parallel survives: a term of latitude alone is absorbed by the offset.
- **Geography** (`WeatherGeography`, from `landmask.bin`, once): land, the
  continents (500 km), the distance inland, the ice sheets (all the land
  south of 60° S, the ice-covered islands in the shelves included, and
  Greenland's; Greenland's takes in Ellesmere and Axel Heiberg, joined to it
  across the Nares Strait on this grid and largely ice-capped too),
  and along each parallel a continent or the sea close to the east and
  west, from which come the eastern-boundary stratocumulus decks (cold
  upwelling under the trades; not in enclosed seas, and not in an island's
  lee: land counts as a continent from 1.5 million km² in one piece, so
  Greenland does and New Guinea does not), the dry west coasts and humid
  east coasts, the deserts.
- **The terms** (latent units, about ±3 for a system's core):
  - the ITCZ at 6 ± 4° N over the sea, 2 ± 10° over the continents (the
    monsoons), a month behind the Sun;
  - the subtropical highs' subsidence; the deserts (Sahara, Arabia,
    Australia, the Atacama and Namib, the mid-latitude interiors) clear in
    every layer; the decks (base 480 m, top 1,350 m, thickest at dawn,
    thinning by day), giving way westward to trade cumulus (600-750 m to
    2,400 m);
  - over land, cumulus with the surface's heating (the Sun's elevation
    three hours earlier, so a 15 h peak and none at night; single-valued at
    the poles, and in polar day a daily cycle that follows the Sun's
    elevation, weaker the nearer the pole), its base higher where dry; polar
    stratus over the sea; on the ice sheets no heating and little low cloud,
    mostly stratiform (a cumulus fraction of 0.2);
  - between the systems, weather noise (six octaves of gradient noise on the
    sphere, cells of 3,200 to 100 km) carried by the steering wind
    (850-500 hPa zonal mean), made afresh every 18 h with a new offset and
    cross-faded over 36 h, so features grow and decay and the jets' shear
    does not stretch them for ever.
- **Systems**, each born at a time hashed from the seed and integrated from
  its birth (so warp, jumps and snapshots give the same sky):
  - 11 northern and 13 southern extratropical cyclones (4-6.5 days), born in
    the storm tracks' genesis regions (Hoskins and Hodges 2002: off Japan and
    the United States, the lee of the Rockies, the North Pacific and
    Atlantic, the Mediterranean; the Southern Ocean all round), moving east
    at 7-17 m/s and poleward at 1.5-3.5 m/s, slowing as they occlude. Their
    template (`ProceduralWeather.cycloneTemplate`, `testWriteTemplates`
    draws it): the warm front's shield (cirrus furthest ahead), the cold
    front's band with its convective line (to 8 km), the warm sector's
    stratus, the comma head spiralling in as it occludes, the dry slot, open
    cells in the cold air behind;
  - 52 ITCZ convective clusters (0.6-2.2 days, cores of 180-400 km) where
    the tropics convect (Africa, the Amazon, the Maritime Continent, the
    warm pool...), drifting west, strongest late in the afternoon over land,
    their anvils spreading downstream and outliving them; tops 11-15 km;
  - tropical cyclones in their basins' seasons (Gray 1968), an eye, a
    central dense overcast and two spiral bands, west then recurving
    poleward, weakening over land; tops 14 km.
- **Statistics** (`ProceduralWeatherTests`): the zonal means within 0.03 of
  the climatology in every 5° band (July, January); the cover's standard
  deviation along a parallel 0.12 or more in every row from 60° S to 60° N
  (the climatology's is 0); the shares of clear, broken and overcast sky per
  layer within 0.1 of ERA5's (Apollo 11's field: 0.31/0.53/0.16 low,
  0.50/0.40/0.10 mid, 0.55/0.24/0.21 high, which set the logistic's gains
  2.5, 3 and 5); one sky per seed; six hours on another sky, a minute on the
  same; no jumps over half a day in minutes; the decks off Peru, Namibia and
  California and the clear Sahara; the ITCZ over Africa further north in
  July than in January; cyclonic winds.
- **ERA5** still draws a mission's days in the historic setting
  ("auto"): the field's weight falls from 1 to 0 over 3 h beyond its span,
  into the procedural weather instead of the climatology. "random" draws the
  procedural weather everywhere, without the pad's observed sky.
- **Winds at the camera** (the noise's drift, the cirrus's streaks): the
  procedural weather's zonal means at 850, 500 and 250 hPa (the jets, the
  trades) and its cyclones' circulations, beyond the field.
- **Cost** (M3 Pro, `CloudCostTests.testProceduralKernelCost`, 20 dispatches
  back to back): 0.61 ms for all the nodes, 0.12 ms for the rows'
  calibration. They are made again when the time has moved 30 s, a band of
  a quarter of the rows a frame with one state, with the map's rows over
  the band and the 12 before it, and at once only after a jump of an hour,
  a new seed or a new start. A frame of a sweep costs 0.7-0.9 ms more than
  one that keeps the map (`testWeatherAssemblyCost`, three runs, every
  default pass at 3024 × 1964 from the parking orbit): most of it is the
  map's rows (a quarter of 1440 × 721 texels), not the nodes. At 1× that is
  four frames in 30 s of the clock; at 1,000× warp, every frame.
  `testProceduralSweepEndsWithAFreshMap` checks that a sweep ends with the
  map a fresh pass makes.

## The regimes

- **Near and orbit** are one march. Clear-air steps are uniform across the
  shell in orbit, and grow with the distance in the near field. A ray above
  every layer jumps to the highest top on the curved Earth, and a ray below
  every layer going down stops. On meeting cloud it finds the edge by
  bisection. Through the cloud's first two optical depths it steps 0.4; after
  that the steps grow with the distance, up to 2. The detail erodes the
  shapes out to 15-60 km. A light march of 4 samples over 1.5 km looks
  towards the Sun.
- **Density:** the thresholded shape alone averages 0.1-0.2 of C1's
  in-cloud extinction, so the march scales it by `CloudCoverage`'s
  `densityScale` (5-11 by cover): in cloud its extinction averages C1's β,
  peaks at 3-4 times that.
- **Far** is a surface layer: per pixel, each layer's cover times the slab
  LUT at C1's in-cloud optical depth (`farDensity` 1; the mid layer's
  lenses at the march's own column depth, `CloudCoverage.columnDepth`), with
  the same phase, Sun and sky. Seen from below it takes the cover along the ray instead,
  1 − (1 − c)^(1 + span / cell): a slant ray sees through only where the
  gaps of every cell on the way line up (the span the low layer's depth, or
  the mid layer's lens band's effective 350 m, times tan θ; the cells a
  quarter of each layer's shape period), as C2's own field integrates along
  the pad's horizon. It is drawn only where it lies in front of the ground. With the march's extinction at C1's in cloud the two agree on
  a broken deck: the march lights each sample through its column at that
  density, which reflects as C1's slab does (an independent-pixel average
  over the march's actual column depths came out 1.5-1.7 times too dark).
  The LUT holds each slab seen from above and from below, so the far layer
  serves the pad's horizon as well as orbit.
- **Hand-over:** by the pixel's footprint on the low layer (1.5-6 km), so
  from orbit the limb is far while nadir is marched; and by the camera's
  height (3,000-6,000 km). Above 6,000 km nothing is marched. Inside the
  shell the footprint rule holds where the camera is clear of the layers
  the ray meets: under the low base, over the mid top, or between the low
  top and the mid base looking down (ramped over 50-300 m), and on the same
  side of the far layers' reference shells (2 and 4.5 km) as of those. Inside a layer
  the march does everything out to `nearReach` (150 km). The footprint is
  R6's half-resolution texel's whatever the march's scale, so a change of
  scale does not move it. The two parts' mean distances blend by their
  shares of the opacity.
- **Cirrus** is a 2D layer at 10 km, 1.8 km deep (lidar climatologies'
  mean deck; the 8-12 km band made it twice too thick): fibres of the Worley
  fBm with their own coverage thresholds and scale (its in-cloud extinction
  averages C1's, so its optical depth averages 0.37),
  stretched eight times along the 250 hPa wind in a streak frame anchored on
  the ground (body-fixed: re-anchored after 1,000 km or a 30° turn of the
  wind, the old frame fading over 2 s), warped by the curl in that frame's
  tangent plane. Lit as a thin slab: the Sun scattered once in closed form,
  and the slab's diffuse streams scattered towards the eye as the march
  does, with ice's phase (g 0.75). The fibres are drawn from the shape's
  mip 0 or 1 (their thresholds are mip 0's) and hand over to the deck's mean
  (its in-cloud depth over the cover's share) over 128-512 m footprints,
  the two blended in light and opacity, each lit at its own depth.
- **Profiles:** the low layer rises fast from its base and tapers above 0.4
  of its depth (flat bases, domed tops). The mid layer's profile peaks at
  0.35 and rounds off both ways, so a patch of altocumulus is a lens as
  thick as its density is over the cover's threshold; a plateau cut every
  patch at the same two heights, boxes when seen edge-on from afar.
- **Wind:** each layer's noise drifts with its wind; the drift starts over
  only with a scene (the extractor's first frame or a jump in time), not on
  a warp change or a camera cut.
- **Large-scale structure:** two octaves (400 km and 100 km) of the shape
  volume on the sphere move partial cover up and down, by 4c(1 − c) of
  `coverageModulation`. They are applied alike in the march and the far
  layer, so ERA5's 28 km grid does not show.

## Temporal (look round 2, LR2)

Franz on the clouds up close (2026-11-23): discrete shapes. The march took
its samples at fixed places and the history was gated off in flight
(`docs/m16/look-round-2.md` §1):
- after each skip a ray landed 25 m outside the layer and stepped on
  deterministically, so every ray sampled one lattice of heights: terraces;
- the weather was held for 4 km along a ray and fetched again, so cover,
  base and top stepped: bands;
- the history mixed 50/50 with no sub-texel jitter, and switched off above
  1.5 pixels of motion a frame, so flown frames were always fresh.

The rules are `OrbitScene/Clouds/CloudTemporal` (Linux-tested), which the
march and the resolve mirror:
- **The jitter** is R1's blue noise (`orbit_effectJitter`) at the march's
  thread position (with the checkerboard, the texel's place in the lattice
  of the frame's marched texels, so each frame's samples are blue noise
  over them), rotated by the golden ratio over the texel's own marches (the
  frame index over four with the checkerboard). It places the ray's first
  sample, and its first after each skip: landed 25 m outside the boundary,
  then a jittered fraction of the step that follows there. The in-layer
  step (a twelfth of the layer's depth in height) applies within 50 m of
  the layer, where a skip lands.
- **The weather along a ray** is interpolated between its planes fetched
  8 km apart (covers, base, top), then the layers derived from them.
  Against the map's bilinear field (its 0.25° grid), with neighbouring grid
  values unrelated (the worst case: ERA5's and the procedural weather's
  fields vary over several cells), a ray's planes depart from it by 3 % of
  the grid's spread in RMS and 14 % at the 99th percentile, where a chord
  crosses a grid line and the field bends; held 4 km apart, as before, by
  9 % and 30 %, in steps (bands across the view). Interpolated 4 km apart
  they would depart by 1.1 % and 5.5 %, for a fetch more every 8 km, a
  quarter of a millisecond at the pad
  (`CloudTemporalTests.testWeatherAlongARayAgainstTheBilinearField`).
- **The sub-texel point** of march k is Halton (2, 3) at 1 + (k mod 16), so
  a texel's history integrates its footprint: 16 points, the blend's window,
  each sixteenth of the texel once across.
  Frames that never accumulate (10× warp and more, resets, reprojection
  off) march through the texels' centres: a point sample through another
  Halton point every frame made their edges wobble by up to half a texel.
- **The four texels of a 2 × 2 block**, marched on the checkerboard's four
  frames at one lattice place and march index, take jitters a quarter apart
  (they shared one).
- **The blend**: a marched texel takes max(1/16, 1/(n + 1)) of its new
  sample, n the samples its history holds (`.cloudDepth`'s w, up to 15):
  their mean while there are fewer than 16, then an exponential average of
  about 31 samples' variance. 1/16 is the plan's (L); the history lags by 15
  marches, a second.
- **The history** is read with Catmull-Rom through five bilinear taps
  (Jimenez 2016), its overshoot clamped to the range of the five taps (a
  ring read back with 15/16 of its weight every march would grow).
- **Each read takes from the count what it blurred.** A read at a
  sub-texel offset keeps r of the history's detail at half the target's
  Nyquist frequency (Catmull-Rom's response there, |(w1 − w3) + i (w2 −
  w0)| on each axis: 1 at the texels' centres, 0.884 halfway). Read every
  frame over a window of 64 frames, a tenth of a texel a frame kept 0.43 of
  it: in the flown chase the edges were 1.42 times as wide as the same
  instant's mean over fresh jitters. Each read now multiplies the count by
  r⁹: at steady state, marched one frame in four, the detail a march leaves
  is k/(k + 1) = 0.9 of it, the plan's 10 % (L: the reference frequency).
  A still view reads at the texels' centres and keeps its whole count; in
  motion the blend takes more of the new samples (about half at 30°/s), so
  the edges stay within the plan's 10 % (1.10; the three reads between a
  texel's marches, which no blend weight reaches, take the rest) and the
  noise of fewer samples shows instead.
- **Rejection**, texel by texel on the stored mean depth (in place of the
  1.5 px gate): the texel's ray is reprojected at its depth (this frame's
  mean, a neighbour's, or the low layer's reference shell when clear) to
  where the history holds content at its own stored mean depth; that depth
  on the texel's ray must reproject within one history texel of it. Where
  the two depths cannot part by a tenth of a texel at this frame's motion
  (a still view's, the pad's), the second reprojection is the first. The
  motion is the clouds' against the camera: the camera's over the Earth's
  body and the wind's drift (`CloudAdvection.steps`, each layer's), so a
  held camera at 5× warp under a 20 m/s wind (1.7 m a frame) still tests,
  as the T+60 s chase does (4.3 m); a turn moves every depth alike. The
  Sun's motion, the exposure's rescale (the history's tags) and the weather
  map's own change move no content along the ray and do not enter it
  (`CloudTemporalRenderTests.testParallaxBoundCountsTheCloudsMotion`). A still
  camera keeps every texel whatever the depths (no parallax); a moving one
  rejects where the history held something nearer or farther that now lies
  elsewhere. Each layer's clouds are reprojected where their wind carried
  them (`CloudAdvection.steps`): the march tags a texel with the layer that
  holds most of its opacity (its depth's w, carried in the history's), so
  a cumulus tower over the mid layer's base drifts with the low wind.
- **The texels not marched** take their history; without one, the mean of
  the four marched around them. Where the reprojection may fail nearby, one
  of the four left to the far layer (the march says so in its depth's w),
  or its new depth and the texel's history parting by a texel at this
  frame's motion (`CloudTemporal.parallax`: the clouds' motion against the
  camera times |1/a − 1/b|; the disocclusions the test rejects), the history
  is clamped to the YCoCg variance box (Salvi 2016) of the four's new
  samples. (Each marched texel's own test, flagged for the four around it,
  cost the pad a quarter of a millisecond; a second dispatch to read the
  four as resolved, half the resolve again):
  - the box's half width is √3 σ, the most any of four samples can lie from
    their mean, so it always holds the four themselves (at γ = 1 edges
    converged to twice the error);
  - it clamps only beside a failure. Clamped every frame of a still view,
    fine detail went towards its neighbours: after 64 frames the 8 × 8
    blocks were 3.0 % off the mean of 256 jitters, 1.3 % unclamped
    (`CloudTemporalRenderTests.testSettledFrameMatchesTheJitterMean`); and
    the four's new samples are points at one sub-texel offset, which at an
    edge often all lie on one side of it, so a box of them at every frame
    left edges at half a point sample's error
    (`CloudTemporalTests.testCheckerboardConvergesOnTheFootprint`). Beside
    a failure the history it clamps is in doubt anyway.
- **A texel the march leaves to the far layer** (the far layer taking it
  whole, or the ray missing the shell) keeps no history: kept by its depth,
  the march's clouds there faded at 1/16 a march, and a second after the
  chase's camera climbed over the mid layer's top, where the far layer
  takes the farthest texels, the march's layer was 20 % too opaque.
- **The front and the entry** of a marched texel are its new sample's; where
  its ray met no cloud and it keeps its history, the history's (the march
  writes them, so the texels around it take the same). An edge the history
  half covers keeps the depths the slot cuts the clouds at: with none, R6's
  composite dropped such texels, dark dots along every edge, one marched
  texel in four. Its mean depth weighs the new sample's and the history's
  by their opacity, so the reprojection follows the clouds the texel holds.
- **Steps**: 32 through clear air (48 before), and through a layer's clear
  air at most `layerStep`, 512 m, half the shape volume's finest Worley
  cell (16 across its 16,384 m period). The near field's step grows with
  the distance (2 t / steps, 1.6 km 25 km off at 32), and the cumulus there
  came out 32 % too faint against 1,024 steps at 32 and 20 % at 48 (main's
  bias too); 6 % with the cap at either (2 % at 256 m;
  `CloudTemporalRenderTests.testDistantCumulusHoldsAtTheStep`). With the
  cap 48 steps drew nothing more and cost 0.5 ms more at the pad, 1.4 ms on
  fresh frames (an approved deviation from the plan, which had 32 alone;
  `docs/m16/look-round-2.md` §3). The mid layer's cap is as much of its
  own shape's period (1,024 m). The cap applies inside a layer only, and a
  ray may take as many capped steps as its path through the bands (the
  camera's low layer, the mid layer) needs, with a margin; spent, it goes
  on uncapped. Bound at twice the steps, slant rays from the pad stopped
  60-80 km out and left the far mid layer unsampled (#116's review; the
  pad's band 1.5-5° up 0.92 of 1,024 steps now,
  `testSlantRaysReachTheFarLayers`). The cap's reading as the Nyquist rate
  of the finest cell is disputed: L. Reprojection is off only at
  10× warp and after a reset (`CloudReprojection`).

## Lighting

Per unit extinction and irradiance, at each sample:
- **The Sun's light scattered once**, with Jendersie and d'Eon's
  approximate Mie for 20 µm drops (g 0.879), through the light march's
  optical depth. The air's transmittance comes from A1's table (as A2
  binds it, `CloudAir`) at the
  sample's height and fades over the Sun's disc as it sets.
- **Multiple scattering** from the two-stream slab C1 checks clouds against
  (Bohren 1987): the diffuse streams of the sample's column, of optical depth
  σ times the layer's thickness. The sample's depth in the column is the
  lesser of its height fraction and the light march's (made vertical). The
  Sun feeds the column's top flux, less the direct beam.
- **The sky's light**, entering the same column diffusely from A1's sky
  irradiance at the sample's height.

The design's octaves (Wrenninge 2013) were tried first and dropped. Their
light comes out of the cloud's top optical depth only, so with Hillaire's
a = b = c = 0.5 a deck of τ 90 had a plane albedo of 0.09 against 0.18 for
τ 3. The two-stream slab gives 0.87 and 0.18.

## Checks

| Check | Result |
|---|---|
| Worley against a brute-force search | 1e-5 |
| Curl's divergence against its gradients | under 1e-3 |
| HG, Draine, approximate Mie normalised; Mie g at 20 µm | 1e-3; 0.879 (water clouds 0.86-0.88) |
| Streams' top flux = C1's slab reflectance; R(10, 0.85) | exact; 0.430 |
| March's single scattering against its closed form | 1 % |
| Slab plane albedo against two-stream, Sun at 60° | within 15 % from τ 10 to 90, 0.04 below |
| Drawn cover against the cover | within 0.03 |
| Weather mirror against `CloudWeather.sample` | 1e-6 |
| GPU noise volumes against `CloudNoise` | one 8-bit step |
| GPU weather map against the mirror | half-float steps |
| GPU march on a slab against `CloudSlab.march` | 1-2 % per texel |
| GPU march against the far LUT, slab from LEO | 1.6 % mean, worst texel 4.3 % |
| Shadow map under a slab of τ 20 | 5 % |
| A slab seen from below: single scattering against its closed form; a thick deck's base against two-stream's transmitted light (T/π and T/R of its top) | 1e-9; within 25 % |
| The march's in-cloud extinction against C1's β, low and mid, cover 0.1-0.9 (an independent sample) | within 8 % (15 % at 0.1) |
| Cirrus: drawn cover against the cover; in-cloud optical depth against C1's | within 0.04; 8 % (15 % at 0.1) |
| GPU: a broken low deck marched against the far layer from LEO, cover 0.3 and 0.7 | radiance within 25 %, opacity within 30 % (oblique views see more cloud than the cover) |
| GPU: 4/10 cirrus from orbit at 650 m footprints (the deck's mean drawn) | 4/10 of the deck's opacity within 20 % |
| GPU: the cirrus's opacity at 0.2-6 km footprints, 1/10 and 5/10 cover; through a re-anchor's fade | the same within 25 % (35 % at 1/10); within 10 % mid-fade |
| GPU: the hand-over at a far weight of 0.16, the march's gaps | the far layer's share shows in over 75 % (none before) |
| GPU: the shadow map at Apollo 8's dawn, a full deck but a clear pad | over 95 % of the lines crossing it 60-400 km out shaded |
| GPU: the shadow map from orbit (800 km, the Sun 31° up), a full deck | every line through the ground shaded, beyond 200 km of the centre line too (44 % before) |
| GPU: the shadow map's lines (`cloud_lineAt`) at 28.5°, 32.5° and 57°, planes 150 km under to 300 km over the ground, the Sun 15° and 45° up | at their heights within 10 m (1.2 m; the sphere's own quadratic 740 m off) |
| GPU: the sky map against its Swift mirror: a clear pad in an overcast at dawn; 0.3° Sun; three decks stacked | clear at the pad, the overcast where its lines fall and beyond 380 km; the overcast on every line; within 0.01 |
| GPU: the weather map after another mission | the same as a fresh pass's |
| GPU: the wind's drift through a warp change | goes on (1 m) |
| GPU: the hand-over's pixel angle across the march's scale changes | the same |
| GPU: the pad's horizon 0.3-1.5° up, the far layer against C2's field integrated to convergence (the #73 review's port), 1/10 and 3/10 | within 0.08 (0.76 against 0.73-0.85; 0.99), and no thinner than the march |
| GPU: the far layers in front of the ground only, from 2.9 km over the ascent | the low layer the same with a 5/10 mid layer behind the Earth (0.07 of it before) |
| GPU: under a 2.8 km base at 2.2 km, rays 0.3-1° down | no far layer (0.28 opaque before) |
| GPU: the haze from above the air: at 1,500 km over the disc's outer part, and across 2,000 km | hazed (0.84-0.93 of the bare clouds); the same within 5 % (1.000) |
| GPU: the haze through the air's top, AS-506's ascent 1 km under and over 100 km | the same within 3 % (0.999; the hard switch 1.13, 1.00, 0.87) |
| GPU: the pad's horizon 0.6-1.5° up, the far mid layer alone against C2's converged field (the #73 fix check's port), 1/10 and 3/10 | within 0.06 (0.19 against 0.19-0.21; 0.52 against 0.49-0.53) |
| GPU: the march in its own GPU pass | four encoders, after A2's LUTs |
| GPU: the resolve after a 2 EV jump | within 2 % of a steady exposure |
| The cirrus's noise coordinate as the camera moves 400 km; the shadow map's lattice across 20 km | whole periods; whole texels |
| LR2, CPU: the checkerboard's rules on a field with a sharp edge, 64 frames; the edge's texels against their footprints | 0.046 (a point sample 0.217; the box at γ = 1 or of fresh samples 0.10-0.11) |
| LR2, CPU: Catmull-Rom's five taps against its sixteen; the detail a march leaves in steady motion | within 1 %; 0.9 or more at any offset |
| LR2, GPU: no altitude lattice: a 60 m deck from under it, the phase of each ray's first sample over the march's 5 m steps | resultant 0.05 over 10,720 rays (0.86 landed without the jitter) |
| LR2, GPU: a settled frame (64 frames) of a look-dev cumulus field against the mean of 256 jitters, over 8 × 8 texels; over the view | radiance 1.1 %, opacity 0.5 %; −0.9 %, −0.3 % (a texel alone 4.7 % and 2.8 %, its samples' noise) |
| LR2, GPU: a flown chase (T+60 s, 30°/s): frames reprojected; texels keeping their history; edges kept against the instant's mean over 128 fresh jitters; opacity | 60 of 60; 94.7 % or more; 0.91, a spread of 1.10 (0.71 before the reads took from the count; the reference split into whole Halton cycles); within 0.3 % |
| LR2, GPU: the cover drawn from LEO against the climatology's; against ERA5's (Apollo 11, when its field is there) | 0.321 against 0.337; 0.398 against 0.405 |
| LR2, GPU: the march's slab settled against the far LUT | the worst texel 4 % (a fresh frame at 48 steps 7 %), the means 0.7 % |
| LR2, GPU: the pad's horizon 0.3-1.5° up, the march against C2's converged field, 1/10 and 3/10 | 0.78 against 0.79; 0.99 against 0.99 (before less: kilometre steps out there) |
| LR2, GPU: the look-dev weather sample under the settings' weathers | the same texels (calm winds) |
| LR2, GPU: cumulus 20-30 km from the pad, settled, against 1,024 steps | 0.94 at 32 steps or 48 (uncapped: 0.68 at 32, 0.80 at 48) |
| LR2, GPU: the pad's band 1.5-5° up under the launch day's sky (low 0.1, mid 0.2), settled, against 1,024 steps | 0.92 (uncapped at 48: 0.70; the cap without its budget stopped slant rays 60-80 km out) |
| LR2, GPU: the rejection, the camera turned 6° about the vehicle 3 km off; held | 236 inner texels rejected, all within the move's parallax (9 texels) of a depth step; none |
| LR2, GPU: the parallax bound, a held camera at 5× warp under 20 m/s; calm at 1× | 1.67 m a frame, 0.11 texel between 2 km and the sky: tested; 0: skipped |
| LR2, CPU: the weather along a ray against the map's bilinear field (unrelated grid values) | RMS 3.1 %, 99th percentile 14 % of the grid's spread (held every 4 km before: 9 %, 30 %) |
| LR2, GPU: the variance box at the edges of an odd target (81 × 49) from orbit, the march's targets poisoned where it does not march | the same texels (125 edge texels boxed) |

## Cost

M3 Pro, 3024 × 1964, GPU lock held, on main 8f17bc3 (A2's air, R1's breaks,
E1's tiles, R2's vessel pass) with this follow-up's fixes.
One queue, clouds on and off on alternate frames; difference of the
medians (`CloudCostTests`, `ORBITSIM_CLOUD_COST=1`). The P0 pass alone,
steady (reprojecting) and fresh (every texel marched, as at 10× warp):

| Shot | Steady | Fresh |
|---|---|---|
| Pad (AS-506) | 2.3 ms | 4.7 ms |
| Ascent, 60 s | 2.1 ms | 4.3 ms |
| LEO | 1.5 ms | 3.9 ms |
| Earth from 22,000 km | under 0.1 ms | under 0.1 ms |

With every default pass (`ORBITSIM_CLOUD_COST_FULL=1`), the clouds add the
following (steady, two runs). R6's slots cost 0.8-0.9 ms of it whenever
anything draws through them,
even a tiny test slab (`ORBITSIM_CLOUD_COST_R6=1`; R1's #70 resolves the
scene at the break), so the clouds' own share is the difference:

| Shot | Clouds added | R6's slots | Clouds' own (budget) |
|---|---|---|---|
| Pad | 2.1-2.2 ms | 0.9 ms | 1.2-1.3 ms (3.0) |
| Ascent, 60 s | 2.0 ms | 0.8 ms | 1.2 ms |
| LEO | 2.0-2.9 ms | 0.9 ms | 1.1-2.0 ms (2.0) |
| Earth from 22,000 km | 1.7 ms | 0.8 ms | 0.9 ms |

- Fresh frames add about 1 ms. Run to run the full frame varies by about
  0.3 ms, the P0 pass alone by up to 0.7 ms, and LEO's addition by up to
  0.9 ms (2.0-2.9 ms over five runs since the split).
- LEO is within its budget, at the top of its range only just.
- **After the look survey (2026-11-22)**, the P0 pass alone, steady, three
  runs each of #90's build and the look follow-up's, interleaved, with other
  sessions on the GPU (the empty frames alone swung 0.6-4.8 ms): pad
  0.6-2.8 ms before, 2.0-2.8 after (budget 3.0); ascent 60 s 1.8-2.6
  before, 2.0-3.2 after; LEO 1.6 before, 0.7 after (budget 2.0), fresh
  1.6 and 1.5. No regression stands out of the noise.
- **The march has a GPU pass of its own.** Apple's driver merges
  consecutive compute encoders into one GPU pass, and an encoder that
  depends on any part of it waits for all of it. A Metal System Trace
  (`xctrace`, the LEO shot) showed A2's LUTs and the march merged into one
  pass, "Atmosphere LUTs & Clouds". P1's planet pass reads the LUTs, so it
  waited for the march's 2 ms: the clouds added 1.2 ms more with A2 in the
  frame than without, for the same GPU work. CloudPass now encodes the
  weather and shadow maps (which P1 reads through slot 24), then a
  one-command blit, the march and resolve, and another blit. The march
  then overlaps P1. The clouds' addition went from 3.7-4.0 ms to 2.0-2.9 ms
  in LEO, from 3.3-3.8 ms to 2.1-2.6 ms on the pad and from 3.5 ms to
  2.0 ms in the ascent (`testMarchHasAGPUPassOfItsOwn` keeps the encoders
  apart).
- The clouds' haze (inside the air one froxel lookup per texel, above it
  two texture reads and A1's table per part) measures nothing in LEO and
  0.3-0.4 ms on the pad (a build with it disabled); the far layer and
  the shadow map were 0.1 ms or less in LEO (2026-11-15, before the sky
  map and the off-screen maps). The shadow and sky maps together cost about
  0.27 ms (2026-11-22, `testCostReport`'s leo-up, the clouds off screen and
  R3's probe alone needing them, two runs: 0.08-0.09 ms a frame with
  ORBITSIM_CLOUD_SKIP=shadow against 0.34-0.36 ms without); on screen it is
  the same dispatch. (A later on-screen LEO re-measure, with other
  sessions on the GPU, swung by more than that between runs.)
- The far layer is evaluated only for rays that meet a layer's shell before
  the ground: under the cloud base, the downward rays used to evaluate it
  over the whole ground (1.4 ms on the pad) only for the depth cut to drop
  it.

## For other tracks

- **The cloud shadow** (the planet's ground, R2/R4's vessels, P2's plumes):
  add `.cloudShadow` to a module's headers and call
  `orbit_cloudSunTransmittance(p, atmosphere, texture 24, sampler 14)` at a
  camera-relative point: the direct beam, e^−τ, for what is lit by the Sun
  as a light (the vessels and LC-39A since the look follow-up, the plumes).
  The Earth's ground (the planet and tiled-planet modules) takes
  `orbit_cloudGroundTransmittance(p, μ0, ..., texture 31, ...)` instead,
  two factors:
  - the Sun's light through the clouds on its line: a conservative slab of
    vertical optical depth τ, direct and diffuse, 2 / (2 + (1 − g)τ) with g
    0.85 (Bohren 1987; `CloudOptics.slabTransmittance`): 0.4 of the light
    under τ 20, 0.97 under thin cirrus. τ is the map's depth along the
    Sun's curved ray times the ray's slope at the clouds (2 km),
    √(μ0² + 2h/R);
  - the sky's light (most of it scattered in the air above the clouds)
    through the cover overhead, from the sky map (slot 31, rg), which
    `cloud_shadow` writes beside the shadow map: at each map line's two
    ground points, where it rises toward the Sun (x, the ground with the
    Sun up) and where it falls (y, the Sun under the ground's horizon),
    `cloud_skyColumn` of the weather there (a line that passes over the
    ground takes its lowest point for both, where they merge at tangency, so
    the map is continuous through the terminator). Each layer has gaps,
    which pass the sky's diffuse light whole, and cloudy columns of their
    mean optical depth (C1's extinction × the layer's depth ×
    `CloudCoverage.columnDepth`), the layers overlapping at random; over the
    eight cases the cloudy layers stack as conservative slabs by two-stream
    adding, 1/T = 1 + Σ (1 − g) τ / 2 (g 0.75 for the cirrus: the light
    reflected between decks included, as the Sun's term adds the depths);
    C2's own streams pass the sky's light down so. The weather's 25 km cells are about the sky a point sees
    through a deck 1-2 km up, so under broken cloud the sky's light does
    not follow the cast shadows (which lie kilometres toward the Sun at a
    low Sun and hundreds at the terminator), and a local overcast in
    twilight darkens the ground. Within a cell the cumulus' own gaps are
    not resolved: the sky's light there is the cell's mean.
  R3's probe draws its ground and LC-39A with the map shifted to the
  probe's centre, as R4's maps are (`VesselPass.probeShift`,
  `EnvironmentProbePass` and `VesselPass.probeAtmosphere`), so the vessels'
  light from below is the screen's ground's. It reads `AtmosphereUniforms.cloudShadowMatrix`
  (camera-relative world to the map's u, v and the height above the ground)
  and `cloudLayer` (w is 1 when the clouds draw). Off the map it is 1; from
  orbit the far layer's own cover darkens the ground beyond it.
- **Plumes and particles**: R6's composite orders the clouds layer against
  theirs by front. `.cloudLayer` (premultiplied radiance, pre-exposed, and
  1 − T) and `.cloudDepth` (log2 of the linear depth of the front, the
  opacity-weighted mean and the entry) hold the march's clouds at the march
  target's resolution, for a pass that wants the transmittance in front of a
  point: (1 − a) raised to the fraction of the way from the entry to twice
  the mean depth. These are not hazed: a pass that reads them applies A2's
  air at its own distance, as the slot copy does (inside the air the
  froxels; above it A1's transmittance from the point to space and A2's
  in-scatter over the ground from space, the share of the air's mass
  above the point).
- **A2 (AtmosphereContext):** the clouds read A1's transmittance and sky
  irradiance from A2's LUT pass (`FrameContext.textures` `.atmosphereLUTs`
  and `.atmosphereIrradiance`, set in P0 before the clouds), and with the
  atmosphere off from A2's `AtmosphereTables` cache, uploaded once. The slot
  copy reads A2's froxels (slot 30) and `AtmosphereUniforms` (buffer 28) for
  the aerial perspective inside the air, and above it A2's haze over the
  ground from space (`.spaceGroundScatter`, `.spaceGroundTransmittance`)
  with A1's transmittance table, blended with the froxels over the 40 km
  above the air's top. A2's tests and look-dev goldens draw the air
  alone (clouds off); C2's slab tests and goldens draw the clouds alone
  (atmosphere off), whose pixels the adoption left unchanged.

## The look survey (2026-11-22)

Franz: "Clouds still look terrible... the effects are sloppy." The clouds
were flown through the app's own path (`CloudSurveyTests`,
`ORBITSIM_CLOUD_SURVEY=<dir>`: Simulation, SceneExtractor, the default
passes, auto exposure, reprojection; the pad, the ascent at 10, 30 and
60 km, LEO by day, looking down, at the terminator, by night, at 100× and
1000×, and the Earth from 8,000 km) in the historic and the random weather,
with the march's resolved layer, its depths and R6's half-resolution clouds
written beside each frame. Against the physics, worst first:

1. **Rings of dashes over LEO views.** Three causes, in the slot copy and
   the resolve: the cirrus was put in front of or behind the other clouds by
   comparing entry distances, which the reprojection's depths nudged across
   one another along the checkerboard's rows (it now goes by height,
   `cloud_cirrusFirst`: in front of what the ray enters on the shell's far
   side from the camera, and of what a ray from above enters above the shell
   on its way up again, behind what it enters on the camera's side, so a
   cumulonimbus top above 10 km stands over the cirrus from orbit, and from
   below 10 km the cirrus lies behind the clouds; the decks lie kilometres
   from the shell and do not flip. The march's part and the far layers'
   each take their own order, then blend by the far weight, so the order
   does not step at the hand-over's end over towers above the shell); the
   depths were half floats,
   1 % steps (2 km at LEO), which put a deck's back and the ground behind it
   within a step or two of each other (now 32-bit); and the cut against the
   scene took the ground under a low deck for something inside it (the
   ground, within the depth spread of a half-resolution texel, now never
   cuts; the cirrus, like the far layers, is drawn only where the ray meets
   it before the ground, or the shell's far side beyond the Earth showed
   through the clouds below the horizon from under 10 km). The resolve's front and entry for unmarched texels are now the
   nearest of this frame's marched neighbours: min'd with the history's
   they only ever came nearer. A texel with no cloud keeps the low layer's
   reference shell as its depth, so the resolve reprojects it from there,
   not from infinity.
2. **A bright veil around a dark disc from orbit.** The far mid layer had
   C1's optical depth over the whole 3 km (28), the march's altocumulus
   lenses a twelfth of that layer (2-4). The march's mean column depth per
   cover is now baked (`CloudCoverage.columnDepth`, CloudCoverageTables) and
   the far mid layer and the march's own column lighting of the mid layer
   both take it: altocumulus are thin, translucent and lit as such, and the
   march and the far layer agree.
3. **No cloud shadows on the ground or the vessels.** Only the plumes and
   the probe read the shadow map. The vessels' Sun now passes through it
   (e^−τ, R4's patch), the ground's Sun through a slab, direct and diffuse,
   and its sky light through the cover overhead (above, For other tracks).

Still open from the survey, worst first:
- **From orbit, cumulus as 4-8 pixel blocks** (the steady state's march
  texels are 1.1 km from LEO; 1-2 km cumulus come out binary per texel).
  Averaging the density over a texel's footprint (the hinge at the cover's
  threshold smoothed over the shape's spread there) was tried and dropped:
  the clouds' in-cloud extinction is 0.06 /m, so even a faint smeared
  density is opaque over a kilometre, and a spread of 0.06 in the shape
  tripled a broken deck's opacity against the far layer (Jensen on the
  transmittance, not the density). What would work: the march carrying the
  covered fraction of each step apart from its in-cloud optical depth, a
  sub-texel jitter accumulated by the resolve (the steady state only), or
  the march at R6's half resolution from orbit (about 4 times its 1.5 ms).
  LR2 took the second: each texel's history now integrates its footprint
  through the Halton points (above, Temporal), over a texel's 16 marches
  when still and fewer in motion.
- The cumulus are all of one size (the 16 km
shape period's 1-4 km cells) whatever the cloud type the weather now gives
(the map's B.y, how cumuliform: stratocumulus, trade and continental cumulus,
fronts' nimbostratus), which wants a scale or octave mix per type with its
own coverage tables; the shadow map's 256 texels over 100-800 km are too
coarse for cumulus shadows from orbit; the cirrus is a 2D layer at 10 km
with no 22° halo.

## Open

- **Near field** (this follow-up): done are the horizon from below (the far
  layer seen from below), the ascent under, inside and over a deck
  (`c2-near.json`), the views from between the layers, and the aerial
  perspective (A2's froxels inside the air, above it A2's haze from space,
  blended over the 40 km above the air's top).
  Open: the detail erosion up close wants tuning against photographs.
- **The 13 km step:** the march switches from near to orbit at the shell's
  top in one frame. Inside the shell its reach is 150 km, its clear-air
  steps grow with the distance and the far layer takes no ray; above, the
  ray spans the shell to the horizon in uniform steps and the far layer
  takes it by footprint. As the camera climbs through 13 km a band 3-7°
  below the horizon changes at once. This follow-up hands rays
  to the far layer by footprint from the ground up (wherever the camera is
  clear of the layers it meets), which takes the far layer's step away; the
  reach and the steps still want blending there. `CloudFrame.regimes`'
  near and orbit weights are reported, not used.
  Out there the march's clear-air steps (4 km at 100 km) find less than
  the field holds: 0.42 opaque at the pad's horizon at 1/10 where the far
  layer and the converged field give 0.76-0.79, so above the band the far
  layer takes (to about 1.2° at 1280 × 800) the clouds thin toward the
  march's.
- **The far layer from above at grazing views** keeps the cover overhead
  (the LEO limb): seen from below it takes the cover along the ray, but the
  march from orbit sees the deck's shadowed sides at oblique views as well,
  and scaling the light by the cover along the ray made it 37 % brighter
  than the march (testMarchAndFarAgreeOnABrokenDeck).
- **Water paths** (decision 29): not added. The far layer's optical depth
  is the layer model's. ERA5's total column liquid and ice water would vary
  the brightness of thin and thick decks; adding them is two OSCLOUD1
  planes, a change to C1's tool and a 3-6 minute re-fetch per mission (the fetches took 2:42-5:44).
- **Apollo 8:** `apollo8-pad` (and `apollo8-first-motion`, its stack at
  first motion, which the shots use) is a look-development stand-in: AS-506's
  stack, physics unchanged, dressed as AS-503 on Apollo 8's day. The
  parking orbit on that day is M2's, so the test harness
  (`CloudApollo8Shots`) only draws a daylit orbit.
