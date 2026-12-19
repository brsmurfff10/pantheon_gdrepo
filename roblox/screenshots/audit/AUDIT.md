# Pantheon Online: visual audit (step 1 of the polish pass)

Captured 2026-12-18 in Studio Play (one client, 1579x764 viewport, Gfx Quality High), branch `godot-port`.
63 PNG screenshots in this folder. Environment shots use the real game camera angle and FOV (look vector
(-0.34, -0.877, -0.34), about 61 degrees down, FOV 28) with a temporary client render-step override to move the
focus, and with HUD ScreenGuis hidden. The normal gameplay distance is about 130 studs. Wide shots use 200 to 420
studs to show a whole area. Characters are at 38 to 75 studs. No game code was changed.

How to read a filename: `NN_zone_spot_issue.png`. The `5x_`/`6x_` files are UI.

---

## 0. Technical baseline (what later steps must respect)

| Item | Current state |
|---|---|
| Lighting.Technology | Can't be read from the MCP/plugin context (RobloxScript capability). Not in default.project.json either. Check it by hand in Studio's Lighting properties. The look (soft shadows, PointLights casting) suggests Future or ShadowMap. |
| Who drives Lighting | `Controllers/Trials/DungeonLighting.lua` PRESETS. Open-world zones use owner "world", with a Clock plus Phases (dusk/night/dawn) per zone. `Controllers/Online/WorldLighting.lua` ticks every 2 s from the shared clock (`WorldClockService`: ReplicatedStorage attrs, 24-min cycle, Day 840 / Dusk 180 / Night 300 / Dawn 120 s) and scales zone PointLights (LAMPS table: Outskirts night x3.2). |
| Outskirts day values (sample) | ClockTime about 12.9, Brightness 2.7, Ambient (98,84,74), OutdoorAmbient (146,122,98), EnvDiffuse 0.5, EnvSpec 0.3, ShadowSoftness 0.12, Exposure -0.1, ColorShift_Top warm (255,226,186), GlobalShadows on |
| Pandemonium (sample) | Clock 17.8, Brightness 1.7, Ambient (84,68,100). It still renders almost black (see 30). |
| Erebus raid preset | Brightness 0.08, Ambient (10,8,16), EnvDiffuse 0.04, Atmosphere Density 0.46. Renders pitch black (see 46). |
| Post FX in Lighting | `Bloom` (Intensity 0.35, Size 26, Threshold 1.25), `SunRays` (0.05), `DepthOfField` (off), `ColorCorrectionEffect "TrialsDungeonGrade"` (Outskirts: Contrast 0.10, Saturation 0.14, warm tint). The open world reuses the Trials grade object. Per-zone Bloom and SunRays tuning is in `Controllers/Online/Environment.lua`. |
| Atmosphere | One `Atmosphere`, tuned per preset (Outskirts: Density 0.28, Haze 1.6, Glare 0.35, warm). FogEnd 100000, so Atmosphere does all the fog. |
| Sky / Clouds | `Sky "PantheonSky"` (skybox 6444884337), swapped per zone by Environment.lua. `Terrain.Clouds "PantheonClouds"` per zone and phase. At this camera pitch the sky is almost never visible; only cloud shadows show. |
| Terrain | Every zone is Terrain ground plus part props. `WorldService` clears a box to Air and runs FillBlock/FillBall/FillCylinder/FillWedge lists from `Shared/Online/Zones/<Zone>.lua` (`Terrain = {...}`). Decoration (grass) is on. Water: color (12,84,92), transparency 0.3, wave 0.15. |
| Terrain materials by zone (fill counts) | Outskirts: Rock 34, Sandstone 30, Ground 16, Pavement 14, Cobblestone 10, Limestone 9, Sand 8. Yomi: Rock 26, LeafyGrass 13, Slate 12, Ground 10, Cobblestone 10. Asphodel: Limestone 16, Rock 13, Ground 10, Slate 9. Olympus: Limestone 15, Rock 11, Pavement 9, Ground 9. Frostveil: Snow 14, Rock 14, Ground 12, Glacier 8, Slate 6, WoodPlanks 2. Labyrinth: Limestone 20, Rock 14, Pavement 13, Water 9. Gehenna: Basalt 22, Slate 13, Rock 11, CrackedLava 11. Pandemonium: Basalt 16, Slate 14, Pavement 9, Marble 9. Sundered: Basalt 13, Slate 11, Limestone 10, Marble 9. |
| Terrain material colours | Set globally, so they're shared by every zone. Sand (222,186,136), Sandstone (196,146,100), Ground (156,108,74), Grass (111,126,62), LeafyGrass (106,134,64), Snow (235,253,255), CrackedLava (255,24,67), Limestone (230,208,168), Pavement (184,156,118). Because the colours are global, Snow, Limestone and Pavement read the same in every zone, and no zone can have its own sand or grass hue. |
| MaterialVariants | None. MaterialService is empty. Every surface is a stock 2022 Roblox material. |
| Streaming | StreamingEnabled, MinRadius 64, TargetRadius 1024. Zones sit 4000 studs apart on -X (origin -6000). Sundered is at (-18000, -9000). |
| Graphics settings | `Controllers/GraphicsSettings.lua`. Quality Low/Medium/High/Ultra/Custom, auto-detected (Medium on touch-only devices). Keys: Shadows (forces GlobalShadows off), PostFX (SunRays + DoF off), Bloom (BloomEffects off), Weather 0..1, AmbientLife, Foliage 0..1, Nameplates, MobNameplates, DamageNumbers, ScreenShake, UiScale. These are mirrored as `Gfx_<Key>` player attributes. Colour correction is "art direction, never touched", so any grade change ships to phones too. Any new effect (MaterialVariants, extra lights, particles, decals) must check `Gfx_*` (Foliage, AmbientLife, Weather), stay inside the PointLight budget (`MaxWorldLights` in WorldService plus WorldLighting's MAX_EXTRA = 16), and degrade on Low. |
| Cameras | Open world: high iso, FOV 28, about 130 studs. Trials/dungeon: much closer (see 48). Hero preview in character creation: plain black viewport (51). |

---

## 1. Per-zone findings

### Outskirts / Helios' Rest (Lv 1-15). Shots 01-08, 33-37, 47
**Works:** the town reads clearly from the cutscene overview (01): walls, oasis, plaza, stalls. The warm palette suits
the zone. Palm and terrain shadows give depth (03). The oasis with grass ring and palms is the best spot in the zone.
Plutus's arena terrain dunes and rocks have real form (37).
**Weak:**
- **Ground is a flat orange field.** Sandstone, Sand and Ground in big soft blobs, stock textures, almost no value
  variation. From 130 studs the town floor is one orange plane (03, 07). Paths are a fuzzy reddish Ground strip
  (04) with no edging and no wheel ruts.
- **Saturation and warmth are pushed too far.** Grade Saturation +0.14 plus warm tint, warm ColorShift_Top, warm
  Atmosphere and orange ground give everything an orange-pink cast, and white highlights bloom (02, 33). Daytime has
  no cool shadow colour.
- **The plaza mosaic is stair-stepped blocks** (33, 36, 43). It looks like pixel art next to smooth meshes, and
  stripes and checkers shimmer at distance.
- **The fountain is a flat saturated blue disc** with a white dot (03, 09, 13, 16, 25). The same town kit (fountain,
  potion table, stalls, obelisk shrine, gold chest) appears in every zone, including Gehenna, which ends up with a
  blue fountain in hell.
- **Props are toy-like:** flat red-and-white striped awning slabs, gift-box crates, red dome braziers that glow
  like neon (35), part-block sarcophagi.
- **Landmarks are undersized.** "Broken Colossi" (05) are two leg stumps barely taller than a tent on a circular
  Ground decal. The ravine, well and camps are mostly empty sand with a few rubble chips (04, 05, 06).
- **Dusk is a flat mauve wash** (08). Night is readable and moody from a distance (07), but up close in town the
  LAMPS x3.2 night scale blows the lamp pools out into white-orange discs (47).
- **Terrain ball dunes hide the hero** from the iso camera (37). Occluder.lua only fades parts, not terrain.
- Quest trail dots and the waypoint ring are very bright yellow and draw more attention than the world (07, 08).

### Yomi / Kagero Rest (Lv 15-25). Shots 09-12
**Works:** LeafyGrass with Decoration gives the best ground texture in the game (10, 12). The river and red bridge
are a good composition (10). Lanterns and maple trees set the theme.
**Weak:** dark, blue-purple and murky by day (clock about 16.3, 09). Huge off-screen tree shadows fall over the town
square (09). The town is a box of Mud/Ground with the same blue fountain. Houses are plain boxes. Maples are three
orange spheres (toy-like). The boss arena is a perfect ring of identical terrain ball boulders with concentric
material rings (11), which looks procedural. Restless Graves (12) is an empty grass field with ankle-high graves.

### Asphodel / Lethe's Landing (Lv 25-35). Shots 13-15
**Works:** the teal monochrome mood is distinct, and the soul-wisp motes are a good idea.
**Weak:** the town is a huge empty pale-blue Pavement square (13), and the cool grade washes it out. The fields are
flat uniform grass with dark dots (14). The Styx is a saturated royal-blue river that isn't ghostly at all (14). The
colonnade landmark is knee-high and tiny from the camera (15). Crows are flat black X shapes. Pale Limestone and
Pavement are the same global colours as Olympus and Labyrinth.

### Olympus / Hestia's Hearth (Lv 35-45). Shots 16-18
**Works:** floating islands in a pink sky are the most distinctive silhouette in the game (17). Rainbow bridges are a
strong idea.
**Weak:** the Iris bridges are pure blown-out white-yellow slabs (bloom plus neon) with no rainbow or form (17, 18).
Off-screen columns throw huge diagonal shadow bars across the town (16). The Forge island (18) is a bare brown Ground
disc with one small box. The island edges are a thin dirt rim with no cliff underside, so they look like pancakes.
Grass is yellow-olive (global Grass colour) and clashes with the marble.

### Frostveil / Ravenhold (Lv 45-55). Shots 19-21
**Works:** the river water and the drowned longship hull (21) are good. Longhouses with snowy roofs read well.
**Weak:** snow is blown-out white (EnvDiffuse plus bloom), and the paths are dark grey Slate blobs. The contrast is
harsh and the blobs look like stains (20). Pines are stacked striped cones, which read as beehives or traffic cones
(20). The ice floe is a square plate with a white oval on it (21). The snow-oval decal clips through the longship deck
(21). Glacier walls are blocky voxel faces. The town is grey Slate with a WoodPlanks *terrain* road, which reads as
plastic.

### Labyrinth / Amnisos (Lv 55-65). Shots 22-24
**Works:** the Minoan houses (red/black stripes, flat roofs) have the right style (22). The turquoise sea is a good
accent.
**Weak:** **there's no maze.** The "Heart of the Maze" is a 300-stud empty circular pavement disc (23). The Maze Gate is
a brown plain with a canal (24). Fallen columns are flat slabs. Terrain shorelines show 4-stud voxel stair steps (24).
The town is again a big empty Pavement courtyard.

### Gehenna / Cinderwatch (Lv 65-75). Shots 25-27
**Works:** the brimstone obelisk lights and lava glow suit the theme.
**Weak:** the town has a blue water fountain and beige box tents (25). Lava is flat neon yellow-orange with no crust
or heat haze (25, 27). The Field of Thrones (26) is an empty maroon disc. The Hell Forge (27) is murky dark brown, with
neon bars as the only readable shapes. The zone overall is low contrast and muddy.

### Pandemonium / Penitent's Haven (Lv 75-85). Shots 28-30
**Works:** the neon heptagram (29) is a striking landmark.
**Weak:** **readability fails.** Blacks are crushed into indigo (28). The Court and the Spires (29, 30) are almost
pure black, and only neon decals show. The lighting values look moderate (Brightness 1.7, Ambient 84/68/100), so
something is blocking the sky (a roof or canopy?) or the dark Basalt/Slate soaks up the light. Investigate this in
step 2. NPCs and mobs become silhouettes on black.

### Sundered Fields (faction war). Shots 31-32
**Works:** the Concord camp ring of columns around a statue reads as a camp (31).
**Weak:** concentric material circles again (31). Tents are boxes. The centre (Titan's Grave, 32) is a patchwork of
fuzzy material blobs, black holes and two neon-violet water fissures. It doesn't read as a battlefield, and the
grade is dull mauve.

### Dungeons. Shots 45, 46, 48
- **Online dungeon, Necropolis (45)** and **Trials room (48):** the best-looking spaces in the game. Warm tiles,
  walls, pools of torch light and a vignette of darkness. The Trials camera is much closer than the open world, so
  detail holds up there. Weak points: everything is orange-on-orange, ally cyan ground discs are very loud (48), the
  stone texture repeats, and the edges are a black void.
- **Erebus raid halls (46):** pitch black. Floor and walls are invisible, and only the brazier orbs and party discs
  show. The preset (Brightness 0.08, Ambient 10/8/16, EnvDiffuse 0.04) is too dark, and the braziers don't light the
  floor.

### Characters and models. Shots 33-38, 43, 44, 51, 62
- **Hero (33, 44):** small on screen at gameplay distance (about 30 px tall). The bright green selection disc and
  sparkles are more visible than the body. The hit flash tints the whole hero saturated red (43).
- **NPCs (34, 35):** mixed styles. Some are proper skinned figures (Oracle, robed NPCs, 34), others are blocky
  part-built people (the red box-body Forgemaster-style NPC and the blue tiny figure, 35). The scale is small.
- **Mobs (36, 43):** the anubite jackals are good detailed meshes up close. In a pack at gameplay distance they become
  a dark clump under red telegraph decals.
- **World boss Plutus (38):** human-sized. A world boss needs to be 2-3x scale with an aura or ground decal.
- **Mounts (44, 62):** stable thumbnails show part-built low-poly animals (camel, fox, elk). The Frost Elk renders as a
  glowing white blob in the world because of Neon/ForceField bloom. The pet owl is tiny and its nameplate is
  illegible.
- **Character creation preview (51):** the hero sits on a plain black ViewportFrame with no backdrop, floor or rim
  light.

### Combat. Shots 36, 38-43
- Telegraphs: saturated filled discs and cones (red, magenta). Several overlapping ones cover the fight entirely
  (39, 40).
- No damage numbers appeared in these shots, and hit sparks were weak. The best feedback is the MULTI-KILL banner.
- **Mob death (41):** a big pink-white bloom flash whites out about 200 px around the hero.
- **Loot (42):** white glowing orbs with short beams. Rarity isn't readable (one yellow beam, the rest white), and
  there are no item shapes or labels unless Alt is held.

### UI. Shots 50-64
**Works:** a consistent dark-brown and gold "mythic" frame (`Ui/Ornament`) with serif titles, corner diamonds and
gold CTAs. Class select (50), inventory (54), finder (60), settings (58) and war (63) are clean and coherent. The HUD
hotbar and minimap are good (02).
**Weak:**
- Panels are **translucent**, so the world shows through the text areas (quest log 56, exchange 61), which hurts
  contrast.
- **Off-palette accents:** purple/indigo tab pills (quest log 56/57), a plain bright-blue selected role (finder 60),
  magenta CTAs and Ambrosia buttons (agora 59), a purple-to-yellow war bar (63).
- **Overlaps:** "NEW MOUNT" toasts stack (16 of them after the grant) over window titles (62, 63) and show an empty
  icon circle. The exchange window covers the hotbar (61). The map tab row runs past the window edge, and the
  "Secrets/Lore" counter overprints the footer hint (55). Map labels collide and the blackletter/serif text is
  illegible at that size (55). The settings footer bar covers list rows (58). The dialog letterbox bars sit under
  HUD widgets, which bleed over them (64).
- The menu is sparse, and its keybind hint is crammed into three lines (52/58 area).
- The zone title lower-right during creation (50/51) is a thin outlined serif that's hard to read.

---

## 2. Top problems ranked by visual impact

1. **Ground everywhere is flat, stock-textured and blobby.** Large soft-edged material blobs, concentric circles
   and no MaterialVariants. The ground fills most of every iso frame. (03, 05, 13, 20, 23, 26, 31, 32) [step 3]
2. **Unreadably dark areas.** The Erebus raid is pitch black, and Pandemonium's town, Court and Spires are crushed.
   Gehenna's Hell Forge is murky. (46, 28-30, 27) [step 2]
3. **Huge empty spaces and undersized landmarks.** The Heart of the Maze, Field of Thrones, Forge island and Asphodel
   town square are empty. The colossi and colonnade are tiny. The Labyrinth has no maze. (23, 26, 18, 13, 05, 15)
   [step 4]
4. **One shared town kit in every zone,** including a blue fountain in Gehenna, box tents in Gehenna and Sundered,
   and the same stalls and table everywhere. (09, 13, 16, 25, 31) [step 4]
5. **Bloom and neon blowouts:** the Iris bridges, waypoint and quest rings, the Frost Elk mount, death flashes, snow,
   and night lamp pools in Helios' Rest. (17, 44, 41, 20, 47) [steps 2, 6, 8]
6. **Saturation and warmth too high in daylight zones.** Outskirts is all orange and Olympus all pink, with no cool
   shadow colour. The Grade object is shared with Trials. (02, 03, 16) [step 2]
7. **Toy-like and blocky props:** pixel-step plaza mosaics, sphere maples, stacked-cone pines, slab awnings, neon dome
   braziers, square ice floes. (33, 10, 20, 35, 21) [step 4]
8. **Combat readability:** overlapping filled telegraph discs hide the fight, the death whiteout, faint hit feedback,
   no visible damage numbers, and loot orbs without readable rarity. (40, 41, 42) [step 8]
9. **Character scale and consistency:** the hero is about 30 px on screen, NPCs mix skinned and blocky styles, the
   world boss is human-sized, and mounts are part-built. (33, 35, 38, 62) [step 6]
10. **Off-screen tall props cast giant shadow bars** across towns (Yomi, Olympus, Gehenna). ShadowSoftness 0.12 at a
    low sun angle makes them hard and long. (09, 16, 25) [step 2]
11. **Terrain occludes the hero** (Gilded Hollow dunes), and Occluder.lua doesn't handle terrain. (37) [step 3]
12. **Water is saturated flat colour.** Fountains are blue discs, the Styx is royal blue, and the Labyrinth sea is
    cyan. Water has no zone identity. (03, 14, 24) [steps 3, 4]
13. **Dusk and night are flat colour washes** (mauve, purple) with too little contrast. Lamps either don't light the
    ground or blow it out. (07, 08, 47) [step 2]
14. **UI art inconsistency:** translucent panels, purple, blue and magenta off-palette accents, toast spam over
    windows, and overlaps on the map, exchange and dialog. (55, 56, 59-64) [step 7]
15. **No world life at distance.** Zones are static, birds are flat X sprites, and there's little or no visible ambient
    motion, smoke or banners. (04, 12, 14, 26) [step 5]

---

## 3. Prioritized fix list by step (with owners)

### Step 2: lighting and atmosphere per zone
- `Controllers/Trials/DungeonLighting.lua` PRESETS (zones and Erebus) and `Controllers/Online/WorldLighting.lua`:
  - Raise Erebus to readable levels: Brightness about 0.6 to 1, Ambient about 40-50, EnvDiffuse about 0.3. Keep the
    violet mood through Atmosphere colour and real PointLights on the braziers (DungeonController / RaidService room
    build). Also check the hero light (Range 24) is actually applied in raids.
  - Pandemonium: find out why it's black (a roof or canopy over the zone, Basalt albedo, Atmosphere Density/Haze), then
    lift the shadows to a readable indigo and keep the neon as the accent.
  - Gehenna: more contrast and a brighter key so silhouettes separate from the maroon ground.
  - Daylight zones: lower grade Saturation (Outskirts +0.14 to about +0.05), use cooler shadow ambient (blue-violet
    Ambient against warm ColorShift_Top), and use per-zone Grade objects instead of the shared
    "TrialsDungeonGrade" name.
  - Dusk and night Phases: more value contrast. Cap `LAMPS.Outskirts.Night` at about 1.6 to 2 and add lamp falloff
    so pools don't blow out (47).
  - Shadow bars: raise the sun's elevation (Clock and GeographicLatitude) so off-screen props don't cast 200-stud
    shadows, or soften them (ShadowSoftness about 0.3).
- `Controllers/Online/Environment.lua`: per-zone Bloom Threshold of 1.5 or more (Olympus, Frostveil), lower SunRays.
  Respect `Gfx_Bloom` and `Gfx_PostFX`, and note that the grade ships to phones.

### Step 3: terrain and ground
- Add a `MaterialService` with zone-specific MaterialVariants (sand ripples, cracked earth, flagstone, snow crust,
  basalt, mossy stone, marble tiles) and use them per zone. Because Terrain:SetMaterialColor is global, use
  `Terrain:SetMaterialSlot` / custom terrain materials (best practice: custom terrain materials) to give each zone its
  own palette.
- `Shared/Online/Zones/*.lua` terrain fills: replace the giant soft blobs and concentric circles with layered,
  irregular shapes. Add roads with edges and borders (Cobblestone or Pavement plus a Ground shoulder) and value
  variation (darker patches, scattered Rock).
- Fix voxel stair edges on shorelines (24) with FillWedge or slope fills, and give the Olympus islands cliff
  undersides (17).
- Gilded Hollow dunes (37): lower the dunes near paths or extend `Controllers/Online/Occluder.lua` to handle terrain
  (raise the camera, or add a hero silhouette or outline shader through Highlight when occluded).
- Water: per-zone water tints (Terrain.WaterColor is global, so tint with fake planes or particles). Turn the fountain
  discs into proper water (07, 25).

### Step 4: props and set dressing
- `ServerScriptService/Services/Online/WorldService.lua` town builder and the zone modules' Props: give each zone its
  own town kit (Gehenna: lava basin or brazier instead of a fountain, obsidian tents; Frostveil: hot-spring well;
  Pandemonium: neon shrine, and so on).
- Fill the empty landmarks: the Heart of the Maze (real hedge or stone maze walls), Field of Thrones (thrones,
  skeleton armies), Olympus Forge (anvils, forge, chains), Asphodel town (stalls, asphodel flowers, ferry dock),
  Broken Colossi (scale them up 3-4x), Colonnade (taller, more columns).
- Restyle the plaza mosaic as a smooth decal or texture instead of stepped parts (33). Replace sphere maples and cone
  pines with the Blender world-prop kits (`world-prop-kit-builder`). Give awnings thickness and droop. Turn the
  brazier domes into real flames.
- Clean up z-fighting and clipping: the snow oval through the longship (21) and the square ice floes.

### Step 5: world life
- `Controllers/Online/AmbientLife.lua`: give flocks real silhouettes (not X shapes) and use them in more zones (Yomi
  cranes, Frostveil ravens, Gehenna embers or harpies). Add chimney and forge smoke, banners and cloth sway, lava
  bubbles and heat haze, falling snow, Asphodel wisps that can be seen from the camera, and NPCs who walk around in
  town.
- Respect `Gfx_AmbientLife`, `Gfx_Foliage` and `Gfx_Weather` budgets.

### Step 6: character and model consistency
- `Controllers/ToonBody.lua`, `Controllers/Online/NpcView.lua`, `Services/Online/NpcService.lua`: replace the blocky
  part-built NPCs with the skinned NPC look (35 vs 34), and scale town NPCs up slightly.
- Make the hero more readable: a subtle rim or Highlight, a smaller and less saturated selection disc, and a hit flash
  that tints instead of turning the whole body red.
- World bosses (`Services/Online/WorldEventService`, BossRoster): 2-3x scale plus a ground aura (38).
- Mounts and pets (`Shared/Online/Mounts.lua`, `Pets.lua`, MountService/PetService models): remove the full-body
  Neon/ForceField on Frost Elk and others (44). Replace the part-built animals with meshes, and give pet nameplates
  a readable size.
- Character creation preview (`MenuController` look screen, 51): add a backdrop, floor and key/rim light to the
  ViewportFrame.

### Step 7: UI art consistency
- `Ui/Ornament`, `UiKit`, OnlineUi windows: make panel backgrounds opaque (or 0.05 transparency with a blur) behind
  text. Remap purple, blue and magenta tab and CTA colours to the gold and bronze palette (keep magenta only for
  Ambrosia currency, and even then use gold frames).
- Toasts (`NEW MOUNT`): batch them into one "16 mounts unlocked" message, queue them so they never cover window
  titles, and fill the empty icon slot.
- Map (`MapUi`, `MapKit`): wrap or scroll the tabs inside the window, move the Secrets/Lore counter off the footer,
  add label collision and a legible font at small sizes.
- Exchange: keep the window above the hotbar or hide the hotbar while it's open. Settings: stop the footer overlapping
  the list. Dialog (64): hide the HUD under the letterbox.

### Step 8: combat feel
- `Controllers/Online/CombatFeelOnline.lua` and the telegraph/decal code: draw outline-plus-low-alpha-fill
  telegraphs and fade overlaps. Cap mob-death bloom (41) with smaller, shorter, coloured bursts instead of white.
  Add punchier hit sparks and make sure damage numbers are visible (check `Gfx_DamageNumbers` defaults). Colour loot
  beams by rarity with item silhouettes (42).
- Lower the brightness of the ally cyan discs in Trials and raids (48, 46).

---

## 4. Caveats
- I couldn't read Lighting.Technology from the tool context (capability error). Please check it in Studio.
- Mob camps were empty in environment shots because mobs only spawn near the hero (the camera override doesn't move
  the hero). Mob samples come from FeelSwarm near the hero instead (36, 43).
- Pandemonium shots 29 and 30 were taken about 300-450 studs from the hero. Streaming (TargetRadius 1024) should cover
  that, but confirm the darkness in step 2 with the hero standing there.
- I didn't capture a close-up of every hero body (only Khepri). The look screen (51) lists the bodies.
- Time of day per shot: 01-06 day, 07 night, 08 dusk, and later zones at each preset's day Clock (Yomi about 16.3,
  Asphodel 15.5, Olympus 16.9, Frostveil 15.2, Labyrinth 14.3, Gehenna 16.8, Pandemonium 17.8, Sundered 17.6). By shot
  47 the cycle had moved on to night.

---

## 5. Step 2 notes for later steps
Step 2 (lighting and atmosphere) is done. The AFTER shots are in `step2/` (same numbers as above; `b` = an extra
phase, `_LOW_preset` / `_MEDIUM_preset` = phone presets). What step 2 changed that later steps build on:
- Per-zone lighting lives in `Controllers/Trials/DungeonLighting.lua` PRESETS (owner "world"). Zones now grade through
  their own ColorCorrection, "WorldGrade"; "TrialsDungeonGrade" is only for runs (Trials, dungeons, raids). Each Clock
  keeps the sun high (11-15.2 h). `Clock.Dusk` (only the Sundered Fields use it) stops the dusk sun higher. The dusk
  sweep is eased in (`Weather.Hour`), so the sun stays 15-25 degrees up for most of the dusk.
- Zone changes and phase changes ease over about 2.6-3.3 s (measured). Lamps fade in over the dusk (WorldLighting
  LAMPS, smooth ramp, extra lights fade in).
- Studio-only live tuning: `PlayerScripts:FindFirstChild("LightingTune", true):Invoke(presetId, patch)` deep-merges a
  patch into a preset and re-applies it. Copy any values you settle on into the file.
- Weather: Frostveil (Crisp / Snowfall / Blizzard), Sundered (Calm / Riftstorm), and an always-on low mist over
  Asphodel. Particle counts scale with Gfx_Weather and Gfx_Quality (Low 0.35, Medium 0.6).

### Step 3 (terrain and ground)
- Pale floors are now the main lighting limit. Olympus' white pavement, Labyrinth limestone and Asphodel's pale
  pavement throw lamp light back as a wash at night (18, 24, 15). Step 2 lowered the lamps, exposure and bloom there.
  Mid-value ground (about 150-190 albedo) would let the lamps read as pools.
- Olympus paving is near white by day too (16): exposure is already at -0.4 to hold it.
- Pandemonium paving reads lilac and the soul-river is a saturated violet. Gehenna's ground is orange under its
  ember light (26). A darker, less saturated Gehenna floor would give the night its oxblood.
- Yomi's town ground is dark mud (09): Yomi gets an exposure lift to compensate. Lighter paths would let it come back
  down.
- The Sundered Fields' western ridge shades both camps when the sun is low. That is why `Clock.Dusk = 16` is there.

### Step 4 (props and set dressing)
- Neon accents still glow saturated: Asphodel's teal lamp crystals and Pandemonium's magenta waygate and town-hall
  windows (28, 30). The themed waypoint rings in Gehenna and Pandemonium are still full neon (the Outskirts style ring
  was toned to a pale gold, Transparency 0.45). The waygate rings are bright yellow.
- The Iris bridges are now a Glass deck with pastel bands (17). Grass blades poke through the deck where it meets the
  ground.
- The Olympus Forge chimney cap and the Hell-Forge roof catch a white highlight (27): a darker roof material would fix
  it.
- Lamp colours are set where the world is built (WorldService). Asphodel's (90, 255, 204) is very saturated:
  something like (150, 230, 210) would read as soul-light without tinting the whole plaza.

### Step 5 (world life)
- The Sundered brazier at the Concord camp has no PointLight (32). The camp's night is lit only by the waypoint.
- Fireflies and soul motes are LightEmission 1 / Brightness 2-3. They read well now, but don't add more bright
  particles to the pale-floor zones.

### Step 6 (models)
- The Frost Elk bloom (44) is held by Frostveil's bloom threshold 1.8 by day and 1.4 by night. The mount's own Neon
  parts should still be toned (pale colour plus Transparency) in step 6.

### Steps 7 and 8 (UI, combat)
- The quest trail dots are bright white at night (07, 47): they could use the zone's accent colour.
- Erebus is now a dim violet half-light (Brightness 1, Ambient 72/62/100, Exposure 0.3). Telegraphs and players
  read (46). Raid telegraph colours should stay warm or saturated to contrast the violet floor.
- Trials and dungeon presets (Necropolis / Asphodel / Yomi) are unchanged and dark by design (45). Readability there
  comes from the room torches (DungeonController.updateLights: Low 12 lights / 0 shadow-casters, Medium 18 / 2,
  else 24 / 6) and the hero light. If combat needs more readability, lift those presets' Ambient a little.
- Console: the only warning is `rbxassetid://203785492` "Asset type does not match" (three times at startup). It
  isn't in the source, so it comes from a place asset. This was there before step 2.

---

## 6. Step 3 notes for later steps
Step 3 (terrain and ground) is done. The AFTER shots are in `step3/`. They use the same numbers as above; `n` means
night, `d` means dusk, and `p` means the Low (phone) preset. What step 3 changed that later steps build on:
- Ground is still generated at runtime. Each zone module's Terrain fills run first. Then
  `Services/Online/TerrainPainter.lua` repaints the voxels once per zone build. It does these things:
  - frays the edges of soft materials with noise
  - puts a shoulder or kerb band beside paved roads
  - adds variation patches (Vary)
  - puts rock on steep faces and deep exposed sides
  - bevels drops so shores and terraces don't stair-step
  - applies remaps (Frostveil's WoodPlanks road is now packed ice)

  The per-zone settings are in `Shared/Online/ZoneGround.lua`. Painting takes 0.4 s per zone and 1.5 s for the
  Outskirts. It only rewrites chunks that changed and yields every 12 ms.
- No custom terrain materials. `Terrain:SetMaterialSlot` crashed Studio play twice in this place. Expanded Terrain
  seems to be off, and the call also crashed when nothing else was painted. So each zone uses default materials it
  doesn't otherwise use (for example Snow, Asphalt, Concrete or Basalt) as stand-in "slots", tinted per zone. The
  tint is set on the client by DungeonLighting.applyZoneTerrain, which merges ZoneGround.Colors over the zone's
  MaterialColors. On the server, WorldService merges them too. If Expanded Terrain is turned on for the place, swap
  the stand-ins for real slots in ZoneGround (one table per zone). `generate_material` failed during this step, so
  there are no MaterialVariants either.
- **Material names now mean different things per zone.** For example, Outskirts "Basalt" is cracked clay, Frostveil
  "Sand" is snow shade, and Gehenna "Concrete" is ash. Environment.lua has no scatter rules for those stand-ins, so
  those patches stay bare. That reads fine as worn ground. Step 5 can add scatter keyed on the zone's ZoneGround
  slot names (`ZoneGround.Resolve(zoneId, name)`).
- `Marble` is not a terrain material: FillBlock with it made Grass, which caused the Pandemonium and Sundered
  patchwork. ZoneGround `Fill` aliases now map Marble to Limestone in Pandemonium and to Concrete in Sundered. Use the
  alias in new fills rather than `Marble`.
- Fountains: `FishingService` POOL_STYLES gives every town's SpringPool its own water colour and rim. The Gehenna one
  is a lava basin and the Pandemonium one a brimstone pool. The town plazas use the new `Procedural.FlagPlaza` (9
  parts) instead of the stair-stepped floor_big_4x4 mosaic.

### Step 4 (props and set dressing)
- Gehenna's lava rivers are `LavaFlow` Neon sheets, not terrain. They were a flat neon yellow from the iso camera.
  They are now (206, 78, 24) at Transparency 0.3, so the CrackedLava terrain under them reads. Their circular crust
  blobs still look like holes punched in the sheet: use irregular crust shapes.
- The Acheron SoulSheet is toned down to (76, 60, 104) at 0.78, and Pandemonium's water is darker. The SoulStreak
  dashes are still bright white neon bars and read as road markings (28). They could be fewer, thinner and tinted.
- The Gilded Hollow rim stays a wall on purpose: a collision ring of columns plus terrain. Only the north trail is
  open, and that is unchanged. The camera-side banks are now low and flat, so they no longer hide the hero (37).
- The Yomi arena and the Sundered centre courts are now irregular (11, 32). The ring of boulder balls around the Yomi
  arena and the ring of posts around the Sundered shrine are still perfect circles: jitter those props.
- Olympus islands now have rock cliff lips under the rim (17). The rainbow bridge deck is very bright at its middle.

### Step 5 (world life)
- Scatter is still keyed on default material names (see above). The Outskirts "CrackedClay" patches (Basalt) and the
  Frostveil "SnowShade" patches (Sand) get no grass or rocks. Add rules per slot if you want debris there.

### Steps 6-8 (models, UI, combat)
- No changes. Telegraphs were not re-checked on the new ground colours. The darker Gehenna and Pandemonium floors
  should help contrast, but the paler Labyrinth town floor is still light.
- Console: still only the `rbxassetid://203785492` warning. Painting raises no errors. `MovementValidation` rejects
  the debug teleports (expected).

## 7. Step 4 notes for later steps
Step 4 (props and set dressing) is done. The AFTER shots are in `step4/` (named by zone and landmark;
`phone_low_preset_frostveil.png` is the Low preset with the touch HUD). What step 4 added that later steps build on:
- **PropKit** (`Services/Online/PropKit.lua`) adds themed procedural builders to `Procedural` at the first zone build
  (Stash, Tent, Banner, Brazier, Jars, Goods, Vendor, Sakura, Maple, Pagoda, Grave, Mourner, FerryPost, IonicColumn,
  Anvil, Chains, Pine, CarvedPost, FurRack, FrostGiant, Fresco, CretanMaze, Cage, Spikes, BonePile, ThroneRuin,
  FallenAngel, TitanBones, FallenPharaoh and more). Each is keyed on a per-zone THEME, with jitter seeded by position.
  `PropKit.Flame` is the shared fire: a see-through neon teardrop with a pale heart, plus `fire_main.dds` particles at
  LightEmission 1. That sprite has a black background, so anything less than full additive blending draws dark smudges.
- **ZoneDress** (`Services/Online/ZoneDress.lua`) holds the per-zone lists:
  - `Build` holds the set pieces, placed during the zone build. A skipped one warns `[PropKit] <zone>: set piece ...
    skipped (<reason>)`.
  - `Town` holds the dressing, placed `DressDelay` (8 s) after the zone is Built. Every entry goes into
    `<Zone>/Dress/Dress_<id>_<n>` as an Atomic-streamed Model tagged `DecorDetail`.

  Placement checks every entry against these blockers:
  - waypoints, camps, boss arenas, NPC definitions
  - live Npcs, QuestObjects, Secrets, Interactables, Gathering, Fishing, Stations, RiftObelisk, Events and Markers
  - roads, exits, flat floor and collision boxes

  Dressing never adds a trunk-sized collision box: footprints under 4 studs are dropped, so plazas stay
  click-to-move clean. Stalls, tents and stashes keep their boxes.
- **DecorDetail** (`Controllers/Online/DecorDetail.lua`) hides every `DecorDetail` model when Gfx_Quality is Low or
  Foliage is under 0.45. It covers transparency, particles and lights, including models streamed in later. Set
  pieces such as the maze, colossi, jotun, pagoda and thrones are landmarks and always stay visible.
- Kit flames (`flame_*`, `onibi_*` pieces) lose their mesh texture, which was what made the Asphodel teal. They are
  now see-through neon in the zone's KIT_FIRE colour with particles. Lights with a `Priority` attribute (sacred fire
  bowls) always win the light budget.

### Step 5 (world life)
- Mourners, the jotun, the titan bones and the fallen angel are static. They are good anchors for ambient life such
  as crows on the bones, drifting veils, embers and snow sifting off the ribs.
- Spring pools are still flat discs in Yomi and Asphodel. The Restless Graves and the Field of Thrones have no
  ambient sound or particles yet.
- `Occluder.lua` fades parts by raycast, but dressing is CanQuery=false. Tall dressing such as pagoda eaves, pines
  and the colonnade (Height 30) never fades in front of the hero. Either add the Dress folder to its candidates via
  bounds, or give tall pieces a query proxy.

### Step 6 (models)
- The existing builders are still toy-like:
  - palms are flat star crowns;
  - `GodStatue` (the Zeus landmark in Olympus at -62,74) is made of blob primitives;
  - the RiftObelisk shrine is the same in every zone;
  - the Events caravan awning is flat.

  Replace these with kit meshes when they exist.
- FallenPharaoh (Outskirts, 280,-305) is block-built. The face reads only moderately from the iso camera, so a mesh
  would help.
- NPC bodies and mounts were not touched.

### Steps 7 and 8 (UI, combat)
- Nothing changed. Bigger landmarks sit outside the arenas: Gehenna thrones are at r168, outside the r118 field, and
  the Labyrinth maze is decor with no collision. Fights are unaffected. The maze kerbs are 1 stud tall, and
  telegraphs drawn over them should still read.
- Console: still only the `rbxassetid://203785492` warning. A teleport with `HumanoidRootPart.CFrame` trips
  MovementValidation ("bounds"/"speed"). Use PortalTravel, or StoryGoto. Sundered needs `FactionSet` first.

## 8. Step 5 notes for later steps

Step 5 (world life) is all client-side and cosmetic. Screenshots are in `screenshots/audit/step5/`.

What was added:
- `Controllers/Online/AmbientLife.lua` (rewritten): per-zone part-built birds with two-segment swept wings
  (gulls, vultures, crows, ravens, eagles, doves, cranes, bats, ghost crows), circlers by day/night, ground flocks
  that land and scatter when the hero comes within ~20 studs, critters (scarabs, butterflies, moths, fireflies,
  wisps, snow hares, goats, low bats), fish and glints in water, chimney smoke on the nearest house ridges and forges,
  calm-weather drift (petals, thistledown, fireflies at night), and batched sway of foliage, banners, cloth and
  lanterns. It runs one `BulkMoveTo` per frame.
- `Controllers/Online/Townsfolk.lua` (new): robed figures in each safe zone and Sundered war camp (soldiers with
  spears). They walk a grid that avoids NPCs, interactables and dressing, idle, chat in pairs, and some carry a
  lantern at night. All parts are anchored with CanCollide, CanQuery and CanTouch off. Raycasts, click-to-move and
  hover never hit them, and they keep at least 7 studs from quest NPCs.
- `Environment.lua`: per-slot ground scatter on the step-3 stand-in ground, cell models tagged `DecorDetail`, and a
  heat-haze shimmer in Gehenna.

Budgets (High, Outskirts town):
- AmbientLife uses about 110–160 parts and 0.2–0.35 ms per frame. Townsfolk use 9 walkers, about 100–120 parts and
  about 0.12 ms.
- Total frame time was 4.17 ms with both off and 4.19 ms with both on. CPU went up by about 0.13 ms.
- Medium (the phone default) scales life to 0.55 and townsfolk to 0.6. Night thins townsfolk by a further 0.55.
- Low, or the AmbientLife setting off, removes both entirely.

### Step 6 (character/model consistency)
- Townsfolk and birds are primitive builds: cylinders, sphere-mesh ellipsoids and wedge wings. They read well at
  the iso distance but are toy-like up close. If NpcBody kits get cheap, generic variants (not the 41 named NPCs,
  to avoid twins), the townsfolk could be swapped for them. `Townsfolk.lua` builds each figure in one function,
  `buildBody`, so a swap is local. Keep CanQuery false and the walker count budget.
- Goats, hares and scarabs are blocky. A small kit of 3–4 animal meshes would lift them most.
- The `Occluder` caveat from §6 still applies. Townsfolk and birds are CanQuery=false and never fade, but they are
  small enough not to hide the hero.

### Step 7 (UI art)
- Townsfolk have no nameplates or prompts by design. Do not add hover UI to them. They are not NPCs.
- The tutorial toasts re-appear after each travel in a fresh session and sit over the screen centre. Worth checking
  their placement in the UI pass.

### Step 8 (combat feel)
- Ambient life never enters mob folders and is not queryable, so attacks, aim rays and click-to-move ignore it.
- Ground flocks scatter when a hero is near. Hit-stop and screen shake don't touch them. If combat wants birds to
  flee from explosions, `AmbientLife` exposes no API yet. A `Startle(position, radius)` would be a small addition.
- Townsfolk only live inside safe zones and camps, so they will not wander into fights. Grazing animals (goats,
  hares) are kept out of town radii but can stand in the field. They are cosmetic and flee within 10–12 studs.

### Remaining issues
- Fish only appear on discs and rivers listed in zone data. Spring pools in Yomi and Asphodel are still flat.
- Smoke uses fixed part names (`HouseRidge`, `GableBoard`, `HellForge`, `ForgeChimney`). Renaming those builders
  in PropKit or WorldService would silently drop it.
- Townsfolk do not path between buildings by navmesh. They walk only to spots in straight lines, or via one middle
  spot, so in tight towns such as Olympus (209 spots) they gather in the open plaza.

## 9. Step 6 notes for later steps

Step 6 covered character and model consistency. Screenshots are in `step6/`.

### What changed (so later steps don't undo it)
- **`Shared/ModelStyle.lua` is the shared tone policy.**
  - `Tone(color, material, transparency, size)` caps lit colours at value 0.82 and saturation 0.85.
  - It dims large Neon parts (any side 0.9 or more) and makes them slightly see-through.
  - Opaque Glass becomes SmoothPlastic with reflectance 0.12.
  - It is applied in `MountController`, `PetController` and `AmbientLife` part factories.
  - New part-built models should call it too. Neon stays reserved for small glows.
- **Rim and Highlight policy (`HighlightController`):** one Highlight per model, outline only, at the lowest priority.
  - `RIM.Hero` is the local hero only: warm white, outline transparency 0.62.
  - `RIM.Boss` is for mobs with `Boss` or `WorldBoss`: ember, 0.5.
  - Townsfolk, pets, mounts, NPCs and ordinary mobs get no rim.
  - Roblox renders at most 31 Highlights, so don't rim crowds.
- **The hero's own CombatantRing in the open world (`OnlineZone` set) is now a quiet sage colour at transparency 0.62.** It was a neon green at 0.35 that out-read the body. Arena team colours are unchanged.
- **Service NPCs without their own kit now borrow a tinted NpcBody kit (`Figure.Body` / `Figure.BodyTint` in `Npcs.lua`).**
  - Covered: Agora broker, forgemaster, rift warden, coliseum, housing steward, fishmonger, umbral vendor and war herald.
  - NpcView stamps a `BodyKit` attribute on each model.
- **Townsfolk use NpcBody kits per culture with a robe tint and the Walk clip.**
  - The clip is driven by `NpcBody.SetWalking`.
  - Any kit worn by a named NPC within the town radius + 140 studs is excluded.
  - Soldiers and the Low preset keep the primitive figure.
- **Models fixed:**
  - Palm crowns now arch (19 parts each).
  - Zeus and the GodStatue family are rebuilt at about 34 parts.
  - The Fallen Pharaoh face has eyes, kohl, nose, lips and flat lappets.
  - The Dawn Scarab sun disc went from neon 1.35 to a 0.42 metal disc with a 0.22 glow core. The Scarab Strider and Barque suns are smaller too.

### Step 7 (UI art)
- The pet nameplate is now 190x26, TextSize 16, stroke 0.25. Re-check it against the final nameplate style.
- Service NPC nameplate heights did not change. Kit bodies are about the same height as the old part figures, so the plates still clear the heads. The war herald now uses the Phaedra kit, so re-check its plate.
- Townsfolk kit bodies still have no plates or prompts by design.
- In the Touch HUD (`after_phone_preset_touch_gfxlow`), MENU appears twice: the top button bar and the minimap. Also, the left stick overlaps the bottom-left of the world, and the tutorial toast sits at the screen centre.

### Step 8 (combat feel)
- **`HighlightController.Flash(model, color, fill?)`:**
  - The fill defaults to 0.55 and there is a coloured outline at 0.2. Both tween out.
  - MobBody passes fill 0.35 for hit flashes.
  - Flash temporarily overrides the rim. `applyBase` restores the hero or boss rim afterwards, so tune flash timing there, not by adding Highlights.
- **Bosses:** the boss rim is set in MobBody right before the hitbox is hidden.
  - Tested with FeelSwarm boss_plutus (Boss=true, BodyScale 1.88; he reads at about 2.5x hero height).
  - Not yet tested on a live WorldEventService world boss or on the Erebus raid bosses.
- Mob silhouettes across all 8 tiers read at 75 studs (`mobs_tier*`). Hrimthurs (Frostveil) is the largest and fills a 16-stud ring, so its telegraphs and hit ranges should be sized to its body.

### Remaining issues
- **Soldiers and town guards are still primitive part figures.** There are no generic, nameless NpcBody kits, so townsfolk borrow named kits with a tint.
  - In large towns a borrowed kit can still match a named NPC beyond the 140-stud clearance. This is most likely in Yomi, whose pool overlaps its NPC kits.
  - A set of 6–8 generic kits (uploaded meshes) would fix this. It needs an asset upload, so ask first.
- **Mounts and pets are still part-built (12–44 and 11–21 parts).** Toned now, but blocky next to the skinned hero bodies. Pegasus and Elk whites still read bright on sun-lit sand. Meshed kits are the real fix.
- **AmbientLife birds:**
  - Overflying gulls cast a large dark shadow, and their wedge wings look flat from above (visible in the phone shot).
  - Goats, hares and scarabs are still blocky.
  - Only the palette cap was applied to ambient life.
- Triangle cost: each townsfolk kit is about 7k triangles, so 9 visible townsfolk add about 63k triangles. Townsfolk StepMs went from 0.12 to 0.16 ms. Medium/Low already thin or remove them.
- The character-creation preview backdrop and the hero selection disc were not changed.

## 10. Step 7 notes for later steps

Screenshots: `screenshots/audit/step7/` (`before_*` and `after_*`, including `after_phone_iphone16_*`, `after_touch_hud_single_menu`, `after_window_menu_system_focus` and `after_hud_in_combat`).

### Shared tokens and components (use these, not literals)
- **`OnlineUi` tokens:**
  - Cells: `CellOff`, `CellHover`, `CellOn`.
  - Text: `Muted`, `Text`, `Subtext`, `Good`, `Bad`.
  - Currencies and accents: `Ambrosia`, `Essence`, `Xp`, `Rune`, and `Raid` (the raid accent, which replaced violet).
  - Sizes and shapes: `TextSize` (Caption 12, Small 13, Body 14, Label 15, Heading 18, Title 22), `Radius` = 3, `TapMin` = 44.
  - `OnlineUi.Hex(color)` already returns "#RRGGBB".
- **`UiKit.Theme.Accent`** is gold now (it was violet).
- **No indigo or navy literals are left in Online UI.** About 64 indigo literals, plus the navy-black wells and tracks (14,12,22 / 8,7,14), were remapped to warm tokens. The rich-text lavender greys became parchment greys (#A89C88 / #BAAE98 / #D2C8B4). Trials UI still has its own.
- **`UiKit.Corner(r)`:** radii of 4 or less are unchanged. Larger radii collapse to 3 unless the shape is a pill or circle (r*2 >= 70% of the short side). Rounded-rectangle windows and cells now share one radius.
- **`OnlineUi.Select(button, on)`** is the one selected/unselected look for tabs and role buttons. **`OnlineUi.Chip(frame)`** is the one HUD chip: 26 px tall, Panel 0.15, GoldDeep plate. The Shop, Pass, Rift, Finder, Patron and boss-line chips use both.
- **Gamepad focus:** `PlayerGui.SelectionImageObject` is a 3 px GoldPale frame named "PantheonFocus".
- **`OnlineUi.Window`** is opaque by default (transparency 0).
- **`UiKit.AutoScale(root, refHeight, bottomReserve?)`** keeps a window clear of the hotbar. The Exchange uses a reserve of 100.

### Notices and the screen centre
- **`OnlineUi.Rail()`** is the left notice column: ScreenGui "OnlineNotices", DisplayOrder 44, at (16, 30%), 392 wide, pass-through. The new-player tips (QuestGuide) and the unlock toasts (Fanfare) stack there.
- **Fanfare holds its queue** while any big window is open, while the HUD is hidden, or while not in the world (up to 120 s). Mount and pet grants that arrive together become one card ("16 mounts unlocked").
- **Nothing should pop at the screen centre any more:**
  - Banners moved up: the world-event banner to 15%, the boss name card to 16%, the level-up to 24%, and the slot callout to 33%.
  - The event tracker stays at top left, now at AutoScale 1000 (it was 1200, which gave 6 px text). Its pop-in UIScale also got stuck at 0.85 and is now forced to 1.
- **`OnlineUi.HideHud(key, hidden)` / `OnlineUi.HudHidden()`:**
  - Hides the HUD layers and restores each one to its previous state.
  - The NPC dialog letterbox uses it, so the HUD no longer bleeds under the bars. TouchHud also respects it.
  - Cutscenes do not use it yet. Use it for any later full-screen moment, such as a step 8 boss intro.

### HUD
- **Hotbar keycaps** are one size (24x18, 44x18 for long labels, TextSize 12). The K button uses the slots' rest edge (PanelStroke) and turns gold on hover.
- **Ability art is unchanged.** The cooldown overlay is still a bottom-up fill with a black 0.35 veil plus a number. If step 8 wants a radial sweep, do it in HudController `slot.Overlay`.
- **Locked loadout rows** in the Abilities window are now opaque, which fixes the "Q ◦ LOCKED" text overlap.
- **One MENU on phones:** the MenuController MENU hides while `OnlineTouchHud` is enabled. The touch MENU opens WindowMenu, which has a new SYSTEM entry (Settings and Leave World through `MenuController.ShowMenu`).
- **Minimap and backdrop zone names** now use the Merriweather display serif with a dark stroke, instead of the thin Fondamento outline.
- **World map:**
  - Labels under 18 px use the display serif.
  - A declutter pass (every 0.3 s while open) hides small labels that overlap a bigger label or another pin, and shows each name once. Plaques always show.
- **Loading screen** uses the gold-on-umber palette, a "P" monogram, and Online tips (the old tips spoke of 2v2 arena matches).

### For step 8 (combat feel)
- `after_hud_in_combat` shows the hotbar under cooldown. Keep floating numbers, hit flashes and boss bars out of the left rail (x < 410) and the top-right minimap and quest tracker.
- The centre band is reserved for aiming. Anything step 8 adds there must be pass-through (`OnlineUi.PassThrough`) and short-lived.
- At level 1 the elite (sand_wraith Shielded) showed no health bar at 900 px distance. Check where elite and boss bars sit when HUD feedback is tuned.

### Remaining issues
- **Mount and pet icons:** `Shared/Icons.lua` has no Mount entries, so toasts and cards fall back to a gold glyph (◈ / ●). Painted icons need an asset upload (not done).
- **Gamepad B / DPad** could not be exercised through the Studio input tool (CAS did not receive ButtonB). The WindowMenu binding is in code and unchanged; test it on a real pad.
- **Phone (iPhone 16, 733x391 viewport):**
  - Windows fit, but the Abilities window text is very small (about 8 px).
  - A phone-specific Abilities layout (tabs instead of three columns) is the real fix.
  - The touch quick bar draws under open windows.
- **Map:** at fit zoom the zone canvas is mostly fog at 1% explored, and labels scale with the canvas, so they get small when zoomed out. Counter-scaling labels against zoom would help.
- **Not opened this pass** (they need setup): Faction window (FactionSet), Raid UI (RaidStart), Story UI, Patron UI. They use the same tokens, but nobody has looked at them since the remap.
- **Main menu:** the titles are still Gotham Black and the HERO button keeps its violet portrait ring.

## 11. Step 8 notes (combat feel) and final summary

Step 8 covered combat feel. Screenshots are in `step8/`. They are `before_*` (old code, Guardian) and `after_*` (Arcanist, Slayer, Shadow and Oracle, plus a phone/Low shot). No damage, balance or keybind values changed.

**Capture caveat:** `screen_capture` does not render BillboardGuis. Damage numbers, the gold tally, XP floaters and health bars are all billboards, which is why the step-1 audit saw "no damage numbers". The `after_*` number shots used a temporary client ScreenGui that mirrors each billboard at its projected point. Size and position are close, but distance scaling is not exact. The mirror was removed afterwards.

### What changed (so later work doesn't undo it)

**Hit feedback**
- **One hit flash.** MobBody's white flash (HighlightController, capped at 18 flashing at once, which keeps it under the 31-Highlight limit) is the only flash on mobs. EffectsController no longer stacks its own flash on mobs.
- **Impact sparks.** These are pooled Neon slivers (workspace `ImpactSparks`, moved with BulkMoveTo), tinted by ability colour, with gold on crits.
  - Count per hit is 7 for a crit, 5 for a big hit and 3 for a normal hit.
  - The pool is capped by Gfx_Quality: `SPARK_CAP` is 24, 48, 90 or 120 from Low to Ultra.
- **Camera shake is subtler.** It is still scaled by the player's `ScreenShake` setting.
  - The ScreenShake default is now 60% (was 100%), and the description says that 0% turns all combat camera motion off.
  - Shake sizes: crit 0.16, big hit 0.1, kill 0.12, damage taken clamped to 0.1–0.45, elite death 0.3, boss death 0.7, boss phase 0.35.
  - Kill-cam FOV punches are reduced: elite 0.07, boss 0.12, crit 0.025.
- **Hit-stop and knockback** (MobBody Freeze/Punch) are unchanged.

**Damage numbers** (CombatFeelController)
- Colours come from the OnlineUi tokens: parchment own hits, amber big hits, gold crits with "!" and a dark-red stroke, coral damage taken, muted parchment DoTs, and ink strokes.
- Sizes: DoTs at 0.6 (others' DoTs 0.5, dimmed). Damage taken sits beside the hero on alternating sides, slightly lower.
- **Declutter:**
  - Numbers stack in up to 3 lanes per target.
  - Numbers are pushed sideways away from the hero in screen space and never start within 3.2 studs of the hero.
  - **AoE shrink:** after the first 3 own numbers in a 0.15 s sweep, the rest show at 72% size.
  - **Cap by quality:** `NUMBER_CAP` is 16, 26, 40 or 48. At the cap, muted numbers and DoTs are dropped first, then the oldest are evicted.
  - Heals on mobs that weren't yours (leash and regen) no longer show "+745".

**Telegraphs** (TelegraphController)
- Base alpha is 0.6 and fill alpha 0.62, both stronger.
- Boss telegraphs are hot rose (255,84,160) instead of violet, which read poorly on Gehenna and Pandemonium.
- When more than 3 telegraphs fill at once, they fade together toward 55% so overlapping AoEs don't merge into a solid sheet.
- World mob rings (HealthBarController) are now a dark SmoothPlastic disc in the bar colour at 0.62. Before, they were red neon discs that read as telegraphs (compare `before_pack_fight_outskirts` with `after_*`).
- Mob bolts get a small impact puff on hit and none when they expire. Bolt light brightness went from 0.6 to 0.4.

**Death**
- The per-death violet Nova (EffectsController) is removed for mobs. The near-white ToonFx core is now a translucent tinted core.
- Only the first 4 kills in 0.25 s get the full burst (2 on Low); the rest get sparks only. This removes the AoE whiteout (compare `before_aoe20_whiteout` with `after_aoe20_no_whiteout`).
- Only elites and bosses get a shockwave.
- MobBody's existing death clip and fade are unchanged.

**Loot and XP feedback**
- Gold coins pop out of the drop point with a bounce.
- A merged "+N gold" tally appears beside the hero's head (pickups within 0.9 s merge).
- XP floaters merge kills within 0.7 s and 30 studs into one number in the Xp token colour.

**Hotbar** (HudController)
- **Radial cooldown sweep:** two clipped half-veils driven by UIGradient rotation.
- **Ready flash** for cooldowns of 1 s or more (stroke, sheen and a 1.1 pop). The Primary slot is skipped.
- **Reject feedback:** a red stroke, an icon wiggle, a low click, and a caption such as "No target", "Silenced" or "Not enough". It is throttled to once every 0.3 s per slot.

**Audio** (SoundController / Sounds)
- There is a global combat voice limiter: at most 5 combat sounds per 0.12 s and 2 mob-hurt voices. Volume ducks by 1/sqrt(1 + 0.45n).
- Crits layer the new `hit_crit` on top of `hit_big`. DoT ticks play a quiet `hit`. Kill sounds and mob death voices go through the limiter.

**AmbientLife**
- `AmbientLife.Startle(pos, radius)` makes ground flocks scatter and hares and goats bolt.
- CombatFeel calls it on crits and big hits (22–26 studs), deaths (28/40/60 studs for a mob, elite or boss) and telegraph slams. Calls are throttled to one every 0.2 s, with at most 8 startles live at once.

**Perf fix** (MobBody)
- Each mob death ToonEffect costs about 14 ms to build, because of mesh clones. An AoE wipe built up to 6 in one frame, which caused a frame spike of about 110 ms.
- Death effects are now limited per frame by quality (`DEATH_FX_PER_FRAME`: 1, 1, 1 or 2), with fewer kept alive on Low and Medium (`DEATH_FX_LIVE`: 3, 4, 6 or 6). The rest of the pack still plays its death clip and fade.

**Debug**
- `FeelSwarm` now also takes `healthMult` (5th argument) and `damageMult` (6th argument) for tanky, harmless test packs.

### Perf (client RenderStepped, 4 s, FeelSwarm 20 one-hit plus a HitMobs wipe, High, Studio)

| Run | Avg frame | Worst frame |
| --- | --- | --- |
| Before (old code) | 5.22 ms | 18.4 ms |
| After, before the MobBody fix | 5.97 ms | 107–130 ms, every run |
| After, with the per-frame death-effect budget (two runs) | 5.77–5.81 ms | 34.7–36.0 ms |

- **The worst frame is still about double the before run.** The 107–130 ms spike was traced with probes to the ToonEffect death spawns, not to the new step-8 code: the CombatFeel handlers took at most 0.4 ms per event. The before run's 18 ms worst most likely missed the frame where the deaths landed. One death effect per frame now bounds the spike to about one effect build plus the burst.
- Avg frame is about 0.6 ms higher, from the spark pool, lanes and AoE startles.

### Tested
- **Classes:** Arcanist (caster AoE plus Q/E/R), Slayer, Shadow and Oracle (ranged bolts, a third aimed off-target so they miss).
- **Fights:** a durable pack of 6–10, a 20-mob one-hit wipe, an elite, a FeelSwarm boss kill (crit "82!" with a legendary drop), and boss and elite telegraph sets.
- **Phone preset:** Gfx_Quality Low with the touch HUD (`after_phone_low_aoe_numbers`).
- **Console:** clean apart from the known `rbxassetid://203785492` warning.
- **Not verified in this pass, though their code is untouched by step 8:**
  - **Melee dash:** a scripted swing at a mob 3–7 studs away moved the hero 0.0 studs, both through the remote and through a real click. The hero didn't jump back afterwards, but no dash was seen.
  - **Weapon trails, Phase Shift wander, and fading of missed needle shots.** The step-8 changes don't touch AbilityController, projectiles or mob AI. The only projectile change is the mob-bolt impact puff, which is skipped for expired bolts.

### Remaining issues (step 8)
- **AoE crit stacks are still busy.** Ten simultaneous crits over a tight pack still fill the area above it, even with the 72% shrink. Merging crits per sweep into one "x10" total would be the next step.
- **Mob death effects** are built by cloning, about 14 ms each. Pooling ToonEffect instances per kit would remove the remaining spike.
- **Melee dash not seen:** no movement was observed in this pass (see Tested). Check it by hand in a real session.
- **Touch HUD:** toasts ("The Sunken Warden stirs…") draw over the right-hand ability buttons on the phone preset.
- **No dedicated crit or kill sound assets.** `hit_crit` is an alias of `hit_big` pitched up. A real crit "ting" and kill "thump" need an asset upload.
- **The radial sweep only covers ability slots.** Mount and potion touch buttons keep their old fill.

### Final summary: remaining polish across all steps
- **Assets that need an upload (ask first):**
  - Generic NpcBody kits for soldiers and guards.
  - Meshed mounts and pets.
  - Mount and pet icons.
  - Crit and kill SFX.
- **Terrain:** there are no custom materials, because `Terrain:SetMaterialSlot` crashes play in this place. Ground variety relies on painted materials and decals.
- **World:**
  - Neon accents in Asphodel and Pandemonium are still saturated.
  - Waypoint and trail dashes are still white neon.
  - Some prop rings are perfect circles.
  - Spring pools in Yomi and Asphodel are flat.
  - Occluder ignores CanQuery=false dressing, so tall eaves and pines can hide the hero.
  - Townsfolk walk in straight lines, not by navmesh.
- **Models:** goats, hares and scarabs are blocky; the gull shadows are large; townsfolk kits cost about 7k triangles each.
- **UI:**
  - The phone Abilities window needs a tabbed layout.
  - The touch quick bar draws under windows.
  - Map labels shrink at fit zoom.
  - The Faction, Raid, Story and Patron windows have not been reviewed since the token remap.
  - The main-menu titles are still Gotham Black.
- **Combat:** see the step-8 list above.
- **Process:** BillboardGuis don't show in `screen_capture`, so check numbers and bars in a real client or with a mirror.
