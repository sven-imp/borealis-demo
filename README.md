# BOREALIS shader demo (Godot 4.x, Forward+, Jolt)

Open `project.godot` in Godot, let it import the `.glb` models (first open only), press F5.

## Controls
| Key | Action |
|---|---|
| WASD / Shift / Space | move / sprint / jump |
| Ctrl or C | crouch (smooth, resizes the Jolt capsule) |
| hold Z | optical zoom (FOV lerp, mouse sensitivity scales with it) |
| LMB / RMB | place portal A (blue) / B (orange) |
| R | clear portals |
| F | freeze / thaw the flooded turbine pit (ice becomes walkable at 100%) |
| G | cycle snow level (0 / 45 / 100%) |
| H | toggle geothermal steam + heat haze |
| F1 | toggle automatic 3D resolution scaling |
| Space / Ctrl (or C) | swim up / down while in the water; Shift swims faster |
| Esc | release mouse |

## What is where
- `shaders/water_ice.gdshader` - liquid shader: depth absorption, screen-space refraction, shoreline foam, then a noisy frost front sweeps across and turns it into cracked voronoi ice (`freeze` 0..1).
- `shaders/aurora_sky.gdshader` - sky shader: layered aurora curtains, stars, horizon wash.
- `shaders/borealis_surface.gdshader` - procedural brutalist concrete + world-space snow accumulation + frost crystals (`snow_amount`, `frost_amount`, `wetness`). Replace the procedural albedo/roughness/normal with your 4K PBR maps and keep the snow/frost layers.
- `shaders/heat_haze.gdshader` - screen-distortion steam column for vents.
- `shaders/portal.gdshader` - portal surface v2: dissolving elliptical aperture that opens on placement, live feed with radial ripple refraction + chromatic aberration, swirling energy fill until the other portal exists, hot animated rim with streaks and sparks.
- `shaders/portal_halo.gdshader` - additive glow ring behind each portal.
- `shaders/k44_energy.gdshader` - flowing energy for the capacitor rod and emitter disc (tinted blue/orange per last shot).
- `scripts/portal.gd` - portal views via an off-axis camera at the mirrored eye (near plane = exit portal plane, so wall/geometry behind the portal is clipped exactly); view resolution follows on-screen size.
- `scripts/main.gd` - builds the chamber, environment (SDFGI, SSR, SSAO, SSIL, volumetric fog, glow), snow particles, portal placement and teleport.
- `models/*.glb` - generated in Blender: environment kit by `tools/build_models.py`, the K-44 by `tools/build_k44.py`.
- `K-44 nodes`: `CoilRing` (spins), `Trigger`, `Needle` (gauge), `LampA`/`LampB` (portal-state lamps), `Core`, `Muzzle` (empty at the emitter tip). `main.gd` finds them by name and animates recoil, spin, trigger pull and gauge.

## Underwater
Walk off the edge of the flooded pit (or swim from the shallows) and you can swim. Under the surface:
- `shaders/underwater_post.gdshader` - fullscreen effect on a camera-parented quad: per-channel absorption (red dies first), depth fog, distance murk (mip blur), surface-wave wobble, ray-marched light shafts, darkening with depth, vignette. Fades in/out over ~0.15 s as your head crosses the surface.
- `shaders/water_ice.gdshader` - now double-sided. From below you see Snell's window (a bright cone showing aurora and moon through the surface) ringed by total internal reflection; a frozen surface looks like frosted ice from below.
- `shaders/borealis_surface.gdshader` - everything below the waterline in the pit gets animated caustics (strength follows how thawed the water is), a darker wet look, and no snow/frost.
- `scripts/player.gd` - swim physics: look-direction swimming while submerged, tread water at the surface, hop out onto a ledge with Space; emits a `splashed` signal.
- `scripts/main.gd` - splash droplets and bubbles, floating particles while submerged, volumetric fog swapped for the post shader's fog underwater, ice stays non-solid while someone is swimming under it.
- Tuning: absorption / fog_density / shaft_intensity on `underwater_post.gdshader`; `window_boost` on the water shader; `caustic_*` on the concrete shader.

## Viewmodel and performance notes
- **Gun clipping:** the K-44 is rendered in the main world on its own layer (portal cameras skip it), so it gets exactly the same lighting as the scene. When a surface is closer than the muzzle it lowers and pulls back just enough to stay out of it.
- **Draw calls:** the 48 wall panels are a single MultiMesh.
- **Shaders:** lite (fewer-octave) noise for per-pixel work; ice/frost code is skipped while the water is liquid / there is no frost; concrete bump and pits fade out with distance.
- **Portals:** a portal view only renders when the portal is in the camera frustum, front-facing, within 40 m; its resolution drops in distance tiers; portal viewports use a small shadow atlas and the stripped environment.
- **Resolution:** F1 auto-scaling lowers 3D resolution (FSR upscale) below ~52 fps and creeps back up; the gun and HUD stay native resolution.
- **Lights:** dual-paraboloid omni shadows, light distance fade, 2-split directional shadows.
- Godot auto-generates mesh LODs for the imported .glb files.

## Rebuilding the models
```
pip install bpy        # needs Python 3.11 for bpy 5.0
python tools/build_models.py models/
python tools/build_k44.py models/k44_link_tool.glb preview.png   # preview.png optional (Cycles renders 3 angles)
```
Edit the script (dimensions, bevel widths, blade count) and re-run; Godot re-imports on focus.

## Known limitations
- Portal cameras use a stripped environment (no SDFGI/SSR/volumetric fog) for performance. Set `portal_lite_environment = false` on the Main node to match the main view exactly at a large GPU cost.
- Teleport is simplified: you pass through by temporarily ignoring the wall the portal is mounted on.

## Viewmodel PBR
The K-44 uses baked glTF PBR materials (base colour, ORM, normal) with tangents: worn yellow paint over bare steel/rust, gun-metal, copper patina, rubber and a cream decal. `tools/pbr_bake.py` repacks UVs and bakes AO and edge-wear masks in Cycles, then composes the maps in numpy. Run `tools/build_k44.py <out.glb> [preview.png]`; env vars: `K44_PBR=0` to skip, `K44_TEX_SIZE` (default 2048), `K44_TEXDIR` for texture PNGs. `M_Energy` and lamps keep their shader/emissive overrides in `main.gd`.

## Environment PBR
Every environment model (pillar, sluice gate, turbine rotor, copper panel, heliostat, wall-panel ties) now carries baked glTF PBR maps (albedo / ORM / normal + tangents): rusted steel, worn safety-yellow, gun-metal and verdigris copper, with AO- and edge-driven wear. Concrete is deliberately left on `borealis_surface.gdshader` so snow, frost and wetness still react live; `main.gd` swaps it in by the exact material name `M_Concrete`. `tools/build_models.py` also merges Blender's duplicate materials (`M_Concrete.001`...) into one per type; before that, only the first surface of each model matched the concrete shader. Rebuild with `ENV_TEX_SIZE` (default 2048; shipped at 1024), `ENV_TEXDIR`, or `ENV_PBR=0` to skip: `python tools/build_models.py models/`.

## Water interaction
- `scripts/water_fx.gd` reacts to the player touching water. Ripples: splash rings on entry, swim strokes, treading water and random ceiling drips, all drawn by `water_ice.gdshader` as up to 24 expanding ring waves (`ripples[]`, `ripple_now`), with vertex displacement, exact normals and a bubbly foam crest. They calm down with depth and vanish as the pit freezes.
- Sounds (`audio/*.ogg`, synthesised by `tools/make_water_audio.py`, no samples needed): splash in / out, swim stroke (quieter and lower with the head under), bubbles on submerging, underwater ambience loop, runoff drips after surfacing, a 3D lapping loop at the pit and 3D drips. While your head is under, the master bus gets a low-pass (`AudioEffectLowPassFilter`, 20 kHz down to 650 Hz).

## Sound
All audio is synthesised with numpy (`tools/audio_synth.py` toolkit; `make_water_audio.py`, `make_game_audio.py`) and encoded to small Ogg Vorbis files in `audio/` (about 0.8 MB for ~40 sounds). Re-run `python tools/make_game_audio.py audio/` to regenerate or tweak them (needs numpy and ffmpeg). `scripts/game_audio.gd` plays:
- **Movement:** concrete or snow footsteps (3 variants, stride follows walk / sprint / crouch), jump, and landings scaled by fall speed.
- **Portals / K-44:** a shot sound per portal colour plus a coil whine, bolt impact, open, close, a per-portal 3D hum (orange sits lower than blue), step-through whoosh, a clear chime on R, and a soft link chime when both portals connect.
- **Pit and weather:** ice cracking while the pit freezes (F), a thaw sound, snow gusts (G), wind that follows the snow level, steam hiss that follows H, and a turbine hum that slows and fades as the pit freezes.
- **Plant ambience:** room tone plus occasional distant metal creaks and pipe clanks.
Water sounds are in `scripts/water_fx.gd`. `scripts/audio_lib.gd` loads a sound (.ogg or .wav) and sets looping.

## Viewmodel animation, portal light, quality
- **K-44 animation** (`_animate_viewmodel` in `main.gd`): draw-in at start, breathing, stride-based walk bob, sprint pose, mouse-look sway, jump/landing spring, per-shot kick with a random twist, crouch dip, swimming drift, and a **V** inspect animation (cancelled by shooting, sprinting or swimming).
- **Portals glow**: each portal has a tinted `OmniLight3D` (no shadow map) that follows its open animation, brighter once the pair is linked, with a slight flicker.
- **Quality presets**: **F2** cycles high (default) / medium / low. Medium drops SDFGI, SSR and SSIL; low also drops fog, most shadows and halves the portal-feed resolution and snow density. The water ripple loops also cost nothing while the pit is calm.
- Project icon: `icon.svg`.

## Intro, menus, settings, bunnyhopping
- **Intro** (`scripts/intro_ui.gd`, `shaders/intro_aurora.gdshader`): aurora fades in over the polar night, the facility name, the title, then Fröken Svea's welcome with a chime. Any key or click skips it (or tick "Skip intro on startup").
- **Main menu / pause** (`scripts/menu_ui.gd`): Play / Settings / Quit over a slow orbit of the flooded pit. **Esc** in game pauses (Resume / Settings / Main menu / Quit).
- **Settings** (`scripts/game_settings.gd`, saved to `user://settings.cfg`): master volume, mouse sensitivity, FOV, bunnyhopping, viewmodel animation strength, quality preset, dynamic resolution, fullscreen, VSync, HUD, skip intro. They apply live; F1 / F2 stay in sync with the menu.
- **Bunnyhopping** (`_move_source` in `player.gd`, Source-style): friction is skipped on the frame you jump and the air wish-speed cap is small, so turning while strafing in the air (A or D plus mouse) builds speed. Hold **Space** to keep hopping on landing. Speed is soft-capped at 20 m/s, shows in the HUD, and widens the FOV slightly. Turn it off in Settings for the old movement.

## Night sky, screen drips, recursive portals

- **Night aurora sky** (`shaders/aurora_sky.gdshader`): the scene is a clear polar night. The sky has a moon
  (disc, halo, direction matches the moonlight `DirectionalLight3D`), two star layers with colour tints, a faint
  Milky Way band and animated aurora curtains with vertical rays (green lower edge to teal, violet and crimson
  high up). The aurora and moon are damped in the ambient/reflection pass so they don't tint the scene.
- **Water running down the screen** (`shaders/screen_drips.gdshader`, driven by `water_fx.gd`): after your head
  leaves the water a wet film clears from the top of the screen while beads slide down in stop-and-go jumps,
  leaving thin trails, and small static droplets evaporate. It refracts the rendered frame and fades over about
  9 seconds. It is separate from the removed bubble overlay.
- **Recursive portals** (`portal.gd`): portals now show portals inside portals (infinite-hall effect when two
  portals face each other). Each portal keeps two feed buffers: the player's camera sees the newest one, the
  portal cameras see their own portal surface using the previous frame. Quality `Low` turns it off to save
  memory and GPU time.

### Night setting
The whole scene is graded as night: dimmer sky-driven ambient light, darker blue fog, weaker and bluer moonlight,
brighter facility lamps and a little more bloom so lamps, portals and the aurora stand out. Tweak the values at the
top of `_build_environment()` in `scripts/main.gd` if it is too dark for your screen.

### Screen drips v2
`shaders/screen_drips.gdshader` was reworked: beads are teardrop-shaped lenses (flipped refraction, dark rim,
glint), grow when they start, slide in pause-and-go steps and thin out at the end of their run. Trails grow
from where the bead began and fade behind it. Everything fades continuously, so nothing pops when the lens dries
or when columns switch on and off, and the film clears from the top with an uneven front.

### Aurora v2 and drip trigger
- The aurora is now built from physically-shaped curtains: wavy sheets standing on a meandering line, a thin
  bright lower edge, fine vertical rays that converge toward the zenith, drifting bright patches, and colour by
  altitude (magenta fringe, green, teal, dim red/violet on top). A second, fainter curtain crosses at another angle.
- Screen drips now play **only** when your head comes out of the water (they used to be visible at start-up).

## Portal colour fix, water reflections, player body
- **Portal cameras (#15):** feeds are now rendered with a *linear* environment (no tonemap, glow or colour grading,
  no SSAO) built by `Portal.feed_environment()`. Before, the picture was tonemapped once in the portal view and again
  on the main screen, so portals looked darker and more contrasty than the world around them.
- **Water reflections (#16):** `scripts/water_reflection.gd` renders a mirrored camera looking up through the pit's
  rectangle (same off-axis window trick as the portals, near plane = the water surface, so nothing below the water
  leaks in). `water_ice.gdshader` samples it distorted by the wave normal and weighted by Fresnel, so you see the
  columns, lamps, sky, aurora, moon and your own body mirrored in the water. It only renders while the water is on
  screen and you are above it. Low quality turns it off (sky reflections only), Medium 512 px, High 768 px.
  Portal views reuse the same water material, so reflections seen *through* a portal come from your camera's
  point of view, not the portal's.
- **Player body (#17):** `models/player_body.glb` (built by `tools/build_player.py`) is a technician in an insulated
  hi-vis suit with a battery pack. It is invisible in first person (render layer 8 is culled by your camera) but
  you see it in portals and water reflections. `scripts/player_body.gd` animates it: walk/run swing, head pitch
  follows the camera, crouch squash and a face-down swim pose.

### Player body PBR, water through portals
- `models/player_body.glb` now has baked PBR (albedo / occlusion-roughness-metal / normal, JPEG inside the glb to keep
  the download small): quilted insulated fabric with a rip-stop grid, fading at seams and dirty in folds, matte webbing,
  retroreflective tape, a glossy scratched visor and rubber boots. Rebuild with `tools/build_player.py`
  (`PLAYER_TEX_SIZE`, `PLAYER_PBR=0` to skip the bake).
- **Water seen through portals:** portal cameras draw their own copy of the water mesh (same material, so ripples and ice
  match) with the planar reflection switched off per instance (`reflect_gate`), because that mirror image is made for
  your eye. If a portal exit is below the water line, the portal view now also gets the underwater look (absorption,
  fog, light shafts), which previously only your own camera had.

### Underwater v2
`underwater_post.gdshader` gained: slight chromatic dispersion toward the screen edges, forward-scattering glow when you
look up toward the moon, and three parallax layers of suspended particles ("marine snow") that drift upward, hide behind
nearer geometry and brighten inside the light shafts. Tunables: `dispersion`, `snow_amount`, `scatter_intensity`.
Portal views use the same shader when their exit is below the water.
