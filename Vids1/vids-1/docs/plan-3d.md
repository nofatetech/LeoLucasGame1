# Plan — 3D scenes, run like a real production  [M11]

Status: **PLAN** (not built yet).

Add a **3D stage** next to the flat 2D one: real sets, actors who walk, sit, and look, and
cameras that cover a scene the way a film crew would. The goal is realism in two senses:
1. **The output:** the frame looks like a photographed room with lighting that reads as real.
2. **The making:** authoring feels like a production. A writer writes, a director blocks,
   a cinematographer covers, an editor cuts. Each role is its own layer, with sensible
   defaults, so a plain script still renders well.

**Slice 1 shipped (2026-11-29):** `stage: 3d` / `--stage 3d`, Forward+ for 3D only, the
`kitchen_night` set (Poly Haven CC0 via `tools/polyhaven.py`), procedural mannequin actors in
the role's colors, start marks + cheat-out, master framed for any aspect, look-at the speaker,
screenplay sluglines and `>` action lines. 2D renders verified frame-identical to before.

**Slice 2 shipped (2026-11-29):** blocking verbs (§2) incl. `[wait: arrive]`, navmesh walks,
seat marks (`Marker3D` with `metadata/seat = true`; facing = the sitter's facing), and a
master that follows the cast (eased), falling back to the actor in focus when the whole cast
won't fit inside the set (`StageSet.max_camera_distance`). Marks with a rotation make an
arriving actor face that way; marks without one face the conversation (cheat-out).

**Slice 3 shipped (2026-11-29):** cameras + cutting (§5). `ShotCamera` (cinematographer)
frames master, two, medium, close, OTS, insert and set setups from the live actor
positions; `CutEditor` (editor) applies the cutting rules below and logs a cut list.
Grammar as in §2: `[shot:]`, `[camera:]` (push-in, pull-out, shake, handheld, setup),
`[lens:]`, `[focus:]`. An explicit `[shot:]` on a dialogue line holds for that line; on
its own line it holds (through moves) until the next line starts. Not built yet: `track`,
`pan`, `crane`, `[camera: cross]`, more than two people in one exchange (singles pick the
other half of the last exchange, else the nearest actor). 2D ignores camera verbs for now.

**Rigged actors shipped (2026-11-29):** §4 with the Quaternius Universal Animation Library
(CC0, 65-bone Unreal-style skeleton, 43 clips) as the one shared body + library. Clips are
picked from the actor's state; the role keeps its own head (built in code), so recasting
a body never changes who the character is. `[anim: <who> <clip>]` added. Not yet: a
retarget for other skeletons (Kenney Blocky), per-role body models, finger or face rigs.

**Camera moves shipped (2026-11-29):** track, follow, pan, pov (first person) as shots on a
subject (`[camera: track leo]` = `[shot: track leo]`), `[camera: manual|auto]` for the
auto-editor, and exact following of set `Setups/` cameras. Still open: crane, `[camera: cross]`,
car-mount shots on props (comes with non-humanoid movers).

**Movers shipped (2026-11-29):** non-human movers (props that drive to marks or along
`Paths/`), car-mount shots, and the `loading_yard` set. Movers are not navmesh obstacles once
they move (the navmesh is baked at load); routes come from marks and paths, not avoidance.

**Slice 4 shipped (2026-11-29):** `PrepCheck` (domains/director/prep_check.gd) runs before
every render via render.sh; `--tier previs` as in §6 but at half output size (encoding was
the bottleneck, so half-res 3D alone gave only 1.35×). The Studio dock doesn't run the
check or offer previs yet.

**Decisions (2026-11-29):**
- **80% useful, 20% beautiful.** Basics first: sets, marks, blocking, cameras, cuts, previs.
  Beauty (asset quality, lighting polish) comes from swapping assets, not from new code.
- **Realistic talking people, later.** Faces, lip sync, and eyes are a separate plan.
  This plan only leaves the hooks (a `face` slot on the actor, viseme events from the
  existing mouth timing).
- **Same principles as the 2D path:** dialogue is the clock; auto-direct by default and let
  the script override; renders are deterministic; assets are baked into the repo, never
  fetched at render time.
- **One script format for both stages.** Verbs are abstract (`[shot: close on leo]`,
  `leo walks to door`). The 2D stage maps them to `Camera2D` and slides; the 3D stage
  maps them to `Camera3D` and walking. The parser and Director are shared.

---

## 1. The production model

Each crew role is one layer. It owns one kind of file or decision, and each layer can be
swapped or grown without touching the others.

| Role | Layer | Owns | Default when the script says nothing |
|---|---|---|---|
| **Writer** | `episodes/*.md` | Story, dialogue, action lines | (required) |
| **Casting** | `actors/` + episode `cast:` | Which actor plays which role | Universe's default actor per character |
| **Production design** | `sets/<id>/` | Geometry, props, lights, **marks**, **camera setups** | Set's default marks per role |
| **Director** | blocking | Where actors stand and move, beat by beat | Actors start on their marks and face whoever is speaking |
| **Cinematographer** | coverage | Which shots exist for each beat (master, singles, OTS) | Generated from the blocking, keeping the 180° rule |
| **Editor** | cut list | Which shot is on screen when | Cut to the speaker, with a minimum hold and reaction shots |
| **Script supervisor** | prep check | Continuity and missing assets | Runs before every render; it fails early, not mid-render |
| **Post** | grade, sound, captions | Already built for 2D | Mood → grade, as today; adds 3D positional sound |
| **Producer** | render tiers | Previs vs final, takes | `previs` while writing, `final` to ship |

The **role vs actor** split matters. "Leo" is a role in the story. The actor is a body, a
walk style, and a voice. Recasting changes one line in `cast:`, and one actor can appear in
several shows.

---

## 2. Script grammar (writer + director)

Keep Markdown and the existing grammar. Borrow **screenplay conventions** (Fountain style) so a
real writer can read it, and add 3D verbs as ordinary directives (unknown verbs already
warn and skip).

```markdown
---
title: "The Last Cookie"
stage: 3d                     # 2d (default) | 3d
set: kitchen_night            # sets/<id>/
cast: { leo: actor_a, lucas: actor_b }
---

## INT. KITCHEN — NIGHT {mood: tense}
[place: leo at fridge, lucas at table]

> Leo opens the fridge. The light spills across the floor.

leo: (annoyed) You took the last cookie.
[block: lucas stands] [block: lucas walks to counter]
lucas: (whisper) Prove it.
[shot: close on leo] [camera: push-in 1.5]
[wait: 1.2]
```

- **Scene heading:** `## INT./EXT. LOCATION — TIME` opens a scene, and `## Scene: …` keeps
  working. LOCATION picks the set when the frontmatter does not, and TIME picks the light rig.
- **Action lines:** `> …` is description for the reader, not a caption. Later, simple action
  lines can be parsed into blocking ("Leo opens the fridge" → `interact leo fridge`).
- **Blocking verbs** (Span or Point, see `timeline-spec.md`):
  `place`, `walk to <mark|actor>`, `run to`, `sit [at <mark>]`, `stand`, `turn to`,
  `look at`, `pick up <prop>`, `put down`, `gesture <name>`, `enter [from <mark>]`, `exit [to <mark>]`.
  Short form `[block: leo walks to door]` and long form `[walk: leo, door]` resolve to the same event.
- **Camera verbs:** `[shot: wide|medium|close|two|ots <a> <b>|insert <prop>]`,
  `[camera: setup <name>]`, `[camera: push-in|pull-out|pan|track <actor>|crane|handheld|shake]`,
  `[lens: 35]`, `[focus: leo]` (focus pull).
- **Set cues:** `[cue: <verb> <args>]` (and `[viz: <args>]`, shorthand for `[cue: viz …]`)
  goes to the current set's root script, `func cue(verb: String, args: String)`, with args
  raw. A set owns its own directives (a map diorama's bars and rings); sets without
  `cue()` warn and skip; 2D ignores cues.
- **Timing:** a move started on a beat runs in parallel with dialogue. A line that must
  wait for a walk uses `[wait: arrive leo]` (the beat clock waits for the walk to finish).

---

## 3. Sets (production design)

A set is one Godot scene whose root runs `StageSet` (`domains/set/stage_set.gd`), so a
designer works in the Godot editor and the Director only reads named things:

```
sets/kitchen_night/
  set.tscn          # root: StageSet (start_marks); geometry, props, lights, WorldEnvironment
  assets/<id>/      # one folder per third-party asset, each with its LICENSE.txt
```

Named nodes inside `set.tscn`, found by folder (`Marks/`, `Setups/`, `Props/`):
- **Marks** (`Marker3D`): `fridge`, `table`, `door`, `couch_left`.
  A mark has a position and a facing, plus optional `sit` / `lean` flags.
- **Camera setups** (`Camera3D`): `master`, `kitchen_reverse`, `window`.
  Coverage uses these first and generates the rest.
- **Props**: `fridge`, `cookie_jar`, anything an actor can interact with or
  the camera can do an `insert` on.
- **Navigation:** one `NavigationRegion3D` baked from the floor, so walks route around furniture.
- **Light rigs:** child nodes named `light_day`, `light_night`, … toggled by TIME / `{light:}`.

---

## 4. Actors (casting)

- **One standard humanoid skeleton** for every actor (Godot `SkeletonProfileHumanoid`,
  retargeted on import). Any animation then works on any actor. This is the main thing
  that keeps the cast scalable.
- An actor is `actors/<id>/actor.tres`: model (`.glb`), voice (Piper, as today), walk speed,
  height, idle style, and later a face rig.
- **Animation library** shared by all actors: `idle`, `idle_talk`, `walk`, `run`, `turn_l/r`,
  `sit_down`, `sit_idle`, `stand_up`, `point`, `shrug`, `wave`, `pick_up`. One `AnimationTree`
  state machine per actor. Head and eye **look-at** is procedural (`LookAtModifier3D`), not
  an animation.
- Talking without lip sync (this plan): `idle_talk` body motion plus a jaw bone or blend
  shape driven by the existing mouth-open signal. That is enough to read who is speaking.

### Blocky cast (built)

`BlockyBody` (`domains/actor/blocky_body.gd`) is a block figure on the same UAL rig: the
mannequin's skin is hidden and rigid boxes ride its bones, so it keeps every clip, `[anim:]`
alias, sit, walk and head look-at that `RiggedBody` has (it *is* a RiggedBody with its own dress
step). The face is a pixel face on the head front whose mouth opens with the voice. It renders
faster than the skinned mannequin. A role picks it with `body = "blocky"`; `render.sh --body
blocky` puts the whole cast in blocks for one render.

Add a person in 10 lines: save as `universes/<u>/characters/<id>.tres` and cast it as `<id>`.

```
[gd_resource type="Resource" script_class="CharacterData" format=3]
[ext_resource type="Script" path="res://domains/character/character_data.gd" id="1"]
[resource]
script = ExtResource("1")
id = "driver"
display_name = "Driver"
body = "blocky"
body_color = Color(0.9, 0.5, 0.1, 1)
accessories = Array[String](["cap", "glasses"])
voices = { "en": "en_US-joe-medium" }
```

Every other field is optional (colors take four numbers):

| Field | Default | What it does |
|---|---|---|
| `body_color` | grey | shirt |
| `pants_color`, `shoe_color` | denim, dark brown | trousers, shoes |
| `skin_color`, `hair_color`, `eye_color` | | head, hands, hair and brows, eyes |
| `has_hair` | true | adds `hair_short` unless a `hair_*` accessory is listed |
| `long_sleeves` | false | lower arms in the shirt color instead of skin |
| `build` | `"adult"` | `"kid"`: ~1.1 m, bigger head, chunkier limbs |
| `shirt_texture` | none | picture on the shirt front (logo, uniform); transparent pixels show the shirt |
| `face_texture` | pixel face | replaces the face (it then doesn't talk) |
| `accessories` | `[]` | `cap`, `hard_hat`, `hair_short`, `hair_long`, `glasses`, `beard`, `apron`, `backpack`, `crown`, `horns` |
| `accessory_colors` | per item | `{"cap": Color(0.8, 0.1, 0.1, 1)}`; cap uses the shirt color, hair and beard the hair color |

`--check` warns about an accessory name that isn't in the kit. Samples: `farmer`, `devil`, `kid`
in `universes/public_domain/characters/`; demo episode `episodes/blocky_demo.md`. New kit items
are a few boxes in `BlockyBody.KIT`.

---

## 5. Auto-direction (cinematographer + editor)

The rules real crews use, as small rule functions with tunable numbers:
- **Coverage per scene:** a master (all actors), a single on each speaker, and an OTS for
  each pair facing each other. Use the set's camera setups first, then generate cameras from
  the actors' positions and the lens.
- **180° rule:** pick the axis between the two main actors. Generated cameras stay on one side
  unless the script says `[camera: cross]`.
- **Cutting:** cut to the speaker on a new line; hold for at least ~1.2 s; don't cut on lines
  under ~0.8 s; cut to a listener on a long line (reaction); go back to the master
  when someone walks or enters.
- **Moves:** a walk the camera is on gets a `track` or a pan; emphasis gets a slow push-in.
- **Lens defaults:** master 24–35 mm, medium 50 mm, close 85 mm, with depth of field on close shots.
- Every rule yields to an explicit `[shot:]` / `[camera:]` on the same beat.

---

## 6. Render tiers (producer)

| Tier | Looks | Use |
|---|---|---|
| `previs` | Grey materials, flat light, no GI, half resolution, burnt-in shot names + timecode | Blocking and cut review in seconds |
| `final` | Forward+, SDFGI or baked GI, volumetric fog, soft shadows, DoF, motion blur | The deliverable |

`./render.sh <ep> [style] --tier previs|final`. 3D episodes launch with
`--rendering-method forward_plus`; 2D episodes keep GL Compatibility, so nothing changes for them.

**Takes (later):** `--take N` seeds the choices the auto-director makes (which reaction
shot, cut timing within bounds), so a take is varied but still reproducible.

---

## 7. Prep check (script supervisor)

Runs before every render and as `./render.sh <ep> --check`:
- Every role has an actor, every mark/prop/setup named in the script exists in the set,
  and every animation used exists in the library.
- **Continuity:** an actor who exits scene 2 at `door` and is in the same set in scene 3
  starts there unless placed; a prop picked up stays in hand until put down.
- A **call sheet**: sets, actors, props, and music the episode needs, with license status.

---

## 8. Architecture

```
domains/
  script/          # parser learns: scene headings, action lines, blocking + camera verbs
  director/        # beat clock (unchanged) → emits Blocking/Camera events to the active stage
  stage/           # Stage interface: place, move, look, shot, cut
    stage_2d.gd    #   current behaviour (Camera2D, slides)
    stage_3d.gd    #   loads set, spawns actors, nav, cameras
  coverage/        # NEW: coverage + cutting rules → a cut list per scene
  actor/           # NEW: Actor resource, AnimationTree, look-at, jaw
  set/             # NEW: Set resource, mark/setup/prop lookup
actors/ sets/      # content (glTF + .tres + LICENSES)
```

The Director stays the single owner of time. Stages only receive "at beat N, do X", so the
2D and 3D stages can't drift apart in timing.

**Determinism:** no physics simulation on render paths (walks are nav path + animation,
time from the beat clock); any noise (handheld, grain) derives from the frame index.
Verify with two final renders compared byte for byte, as Slice A of M10 does.

**Budget:** 6 GB VRAM on the dev laptop (RTX 3060). Keep a set under ~2 GB of textures
(use 2K textures; 4K only for hero props).

---

## 9. Assets

All committed assets must allow **redistribution in a public repo** (CC0 preferred, CC-BY
with attribution OK). Anything else (Mixamo, store packs) goes in a git-ignored
`assets_local/` and is never required by a sample episode. Check each license when downloading
and copy it into `LICENSES/`.

| Need | Source | License | Notes |
|---|---|---|---|
| Real-looking skies + lighting | **Poly Haven** HDRIs | CC0 | Biggest realism win per byte |
| Real-looking surfaces | **Poly Haven** textures, **ambientCG** | CC0 | Wood, tile, plaster, concrete, fabric |
| Real-looking props + furniture | **Poly Haven** models | CC0 | Photoscanned; limited range, high quality |
| Fast blockout sets | **Kenney** Furniture Kit, City Kit, Nature Kit, Food Kit, Car Kit | CC0 | Stylized; perfect for previs and stylized shows |
| More stylized sets | **KayKit** (Kay Lousberg) packs, **Quaternius** modular packs | CC0 | Restaurant, dungeon, city, sci-fi |
| Placeholder actors + animations | **Quaternius** Universal Animation Library + mannequin | CC0 | Humanoid rig, retargets in Godot |
| Realistic humans (later) | **MPFB** (MakeHuman for Blender) | CC0 output | Real proportions, clothing, face rig |
| Extra animations (local only) | **Mixamo** | Adobe terms, no redistribution | `assets_local/` only |
| Ambience + foley | **Freesound** (CC0 filter), **Kenney** audio | CC0 | Room tone, footsteps, doors |

---

## 10. Showcase scenes

Each one proves specific features. They're ordered by build order, and each reuses an
existing episode where it can.

1. **The Last Cookie — 2D vs 3D** (`episodes/cookie.md`, set `kitchen_night`). The same script
   on both stages, side by side. Proves the shared grammar. Shows a night kitchen, fridge light
   spill, two actors, a walk to a mark, and auto-coverage. Kenney furniture for previs, Poly Haven
   materials for final.
2. **Interview set** (template `interview`, set `studio_interview`). Two chairs, three cameras
   (wide, two singles), soft key light, a dark background. The most useful format for real
   content (NoFate Media, client explainers). Proves seated blocking, OTS, and cutting rules.
3. **The Taco Debate as a TV debate** (`episodes/taco_debate.md`, set `debate_stage`). Podiums,
   spotlights, a moderator, crane moves. Proves 3+ actors, light rigs, and an ensemble master.
4. **Walk-and-talk at golden hour** (set `street_golden`). A Poly Haven HDRI with a Kenney or
   Quaternius street. Proves walking dialogue, tracking shots, and `[wait: arrive]`.
5. **Noir office** (set `office_noir`). Rain on the window, slatted blind shadows, volumetric
   fog, one desk lamp. Pure lighting showcase; proves light rigs and the `noir` grade in 3D.
6. **Presenter with a screen** (`episodes/slides_demo.md`, set `office_day`). A presenter at a
   desk with slides on a wall screen (reuses `[slide:]`). The product-explainer format clients ask for.

**More showcases (brainstorm, 2026-11-29).** Each needs one new capability, noted in brackets.
7. **Night car chase** (set `city_night`: Kenney City/Car kits or Quaternius cars, wet-road
   HDRI). Two cars on spline lanes, intercut with drivers in close-ups. [vehicles: `Path3D`
   lanes and `[drive: red_car along main_st fast]`; car-mount and `track` shots; engine and
   doppler sound]
8. **Digital twin of a company** (set `warehouse` or `office_floor`: Kenney Conveyor Kit,
   KayKit, Quaternius). A narrator tours the floor while forklifts, conveyors and screens
   move as the data says ("follow order #1042 from dock to truck"). Business uses:
   onboarding, safety training, process explainers, monthly ops reviews made from real
   numbers. [data-driven episodes: CSV/JSON → beats; screens showing live values; a
   flythrough `tour` camera]
9. **Kids: toy-box adventures** (KayKit / Kenney toy and furniture kits, bright `toy` style).
   Kids write simple sentences ("the dino walks to the castle"), pick characters, and record
   their own voices. [natural-language blocking from `>` action lines; build a set from a grid
   or a list of named pieces; microphone voices]
10. **Product demo** (any product model plus a studio HDRI): turntable, inserts on the
    features, a presenter. [turntable / orbit move; `insert` on parts]

**What these need underneath:**
- **Rigged actors** (Quaternius Universal Animation Library, CC0, humanoid rig) to replace
  the mannequins. This is the biggest jump in looks, and §4 already describes it.
- **Assets at scale:** cities and vehicles are hundreds of MB, so decide on Git LFS or an
  asset repo first (open question below). Also generate `CREDITS.md` from each set's
  `LICENSE.txt` files.
- **Sets from text:** an agent lays out kit pieces from "a kitchen at night".
- **Previs tier** (Slice 4): heavier sets render at 7–20% of real time, so reviewing cuts
  needs a fast mode.

---

## Build sequence

1. **Slice 1 — 3D stage skeleton.** `stage: 3d`, Forward+ launch flag, `Stage` interface,
   load a set, spawn two mannequins on marks, one fixed camera setup. `cookie.md` renders in 3D.
2. **Slice 2 — Blocking.** Marks, nav walks, sit/stand/turn/look-at, `place`/`walk`/`[wait: arrive]`.
3. **Slice 3 — Cameras.** `[shot:]`, `[camera:]`, lenses, setups; then auto-coverage + cutting. ✅
4. **Slice 4 — Previs tier + prep check.** Grey-box mode with burnt-in shot names; call sheet. ✅
5. **Slice 5 — Showcase sets** 1 → 2 → 3, then 4–6 as time allows. Final-tier lighting per set.
6. **Later:** takes; director's viewport (look through a setup, drag marks and cameras,
   save back to `set.tscn`, part of the Studio panel); 3D positional sound + room reverb;
   realistic humans + lip sync (its own plan).

## Open questions
- ~~Sets in the repo vs a separate asset repo~~ Decided 2026-11-29: small assets committed,
  big ones listed in `assets.json` and fetched by `tools/fetch_assets.py` (checksummed).
- How much of the action-line text to parse into blocking vs requiring explicit verbs.
- SDFGI (dynamic, any set) vs baked lightmaps (prettier, needs a bake step per set) for `final`.
- Do 2D episodes gain the same blocking verbs (slide to a mark) now, or only when needed?
