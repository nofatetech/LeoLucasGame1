# Vids1 — script-driven animated episodes in Godot

Turn a markdown script into an exported animated video. Flat one-color-shape characters
(South Park–ish), driven by an opinionated `.md` script. Godot is the renderer; the script
is the source of truth.

**Bias:** simple / scalable / cool. 80% useful, 20% beautiful. Build the spine first.

---

## How it works (the spine)

```
episode.md  ──parse──▶  ScriptResource  ──drive──▶  Director  ──render──▶  video file
													   │
			  cast/bg/sfx registries ─────────────────┘
```

1. **Parse** the `.md` into a `ScriptResource` (scenes → beats → directives).
2. The **Director** walks beats, resolving timing from real audio length
   (dialogue is the clock — see [`timeline-spec.md`](timeline-spec.md)).
3. Characters/backgrounds/sfx come from **registries** referenced by name.
4. Export deterministically via Godot **Movie Maker mode** (`--write-movie`).

Core model: every event is **Clock / Point / Span** (one beat / an instant / a span).
Same model covers sound, animation, and camera. Full detail in the timeline spec.

---

## Key decisions (locked)

- **Data-driven, not codegen.** Godot reads the script at runtime; we never generate `.gd`/`.tscn`.
- **Dialogue is the clock.** No absolute timing — everything is beat-relative, so re-recording
  a line never breaks downstream events.
- **Movie Maker export**, not screen capture. Deterministic, frame-perfect, audio-synced.
- **Two render modes:** Preview (fast, placeholder timing) and Final (real TTS, video export).
- **Mirror the sibling project's layout** (`domains/`, `autoload/event_bus.gd`, MVC bases).

---

## Layout (target)

```
vids-1/
  docs/                  ← you are here (README + plan-* + spec)
  addons/vids_studio/    editor dock (browse, check, preview, draft, render via render.sh)
  domains/
    script/              md parser → EpisodeScript
    director/            beat playback, pacing, cast spawn, audio events
    character/           character.gd (contract) + mouth.gd + character_data.gd (bible)
      cast_registry.gd   id → cast scene (dynamic: scans universes/)
      character.tscn     TEMPLATE to duplicate for new characters
    audio/               tts (Piper), tone, clip_amplitude, audio_library (sfx/music)
    show/                Show / Season / EpisodeRef resources
    universe/            Universe resource
    mood/                Mood resource + MoodLibrary (presets)
    style/               Style + StyleLibrary + shaders/ (anaglyph/bw/crt)
  universes/<id>/        characters/<id>.tscn (+ universe.tres) — reusable cast
  shows/<id>/            show.tres
  episodes/              the .md scripts (cookie.md, cow.md)
  scenes/                main.tscn (entry)
  output/                rendered videos (gitignored)
```

---

## Milestones

### M0 — Prove the pipeline (no parser yet)  ✅ done
The risky part is export + audio sync. Hardcode a scene, prove it renders to a file.
- [x] `Character.tscn` + procedural draw from `CharacterData` (body/head/eyes/mouth)
- [x] Amplitude-driven mouth flap from an audio clip (`ClipAmplitude` reads clip RMS)
- [x] Minimal `Director`: plays 3 hardcoded lines with placeholder audio (`Tone`)
- [x] Movie Maker export + `domains/export/export.md` (auto-quit on `--render` user flag)
- [x] Verified in editor: two characters flap mouths in sync, subtitles advance
- [x] Verified export: renders `out.avi` (147 frames @ 30 FPS, ~4.3 s) and auto-quits
- **Done:** `godot --path . --fixed-fps 30 --write-movie out.avi res://scenes/main.tscn -- --render`

### M1 — Script format + parser  ✅ core done
- [x] `.md` → `EpisodeScript` parser (`domains/script/`): frontmatter (episode/title/cast),
      `## Scene:` headers, dialogue (`alias: (emote) text`), `[wait]`, comments
- [x] Director consumes `EpisodeScript` instead of hardcoded beats; cast spawned from
      `CastRegistry` (hand-editable scenes), auto-spread across the stage
- [x] Verified: editing `episodes/cookie.md` changes the rendered output, no code edits
      (added `[wait]` + whisper line → render grew 4.27 s → 5.16 s)
- [ ] Deferred: lock remaining grammar open questions (timeline spec §7); explicit
      Preview-vs-Final toggle (placeholder timing is already the default path)
- **Done when:** editing the `.md` changes the rendered output, no code edits. ✔

### M2 — Audio & timing for real  ✅ done
- [x] Local offline TTS via **Piper** (`domains/audio/tts.gd`), per-line clips, cached by
      text+voice hash → deterministic re-renders; falls back to `Tone` if Piper/voice missing
- [x] Clock resolves from **true clip length** (`_clip_for` / `_wav_seconds` in Director)
- [x] Language model: episode `language:` + `CharacterData.language`/`voices` + per-line
      `@lang` override, resolved most-specific-first (see [`plan-studio-panel.md`](plan-studio-panel.md) §3)
- [x] **SFX points** (inline or standalone, optional `+offset`), **ambience/music spans**
      (`start`/`stop`), **auto-duck** music under dialogue — `AudioLibrary` resolves names to
      deterministic procedural placeholders (real files drop in by name later)
- [x] Subtitles render from script lines (free)
- [x] Verified: `cow.md` renders in real LATAM Spanish (Leo `es_MX`, Lucas `es_AR`),
      lip-synced, with ducked music + sfx (12 beats, no warnings)
- **Done:** Final render has synced voices, sfx, ducked music, and on-screen captions.

### M3 — Reusability & polish  🟡
- [x] **Data-driven character base** (parameterized characters). `character_base.tscn` +
      `CharacterArt` build a character's look from `CharacterData` — procedural (body/head/hair
      color, eyes, hair toggle) **or** image cutouts (`body_texture`, auto-scaled; optional
      `mouth_closed`/`mouth_open` for lip-sync) — so a character is a `.tres`, no scene to
      author. `CastRegistry` resolves an id to a bespoke `.tscn` (heroes; wins on collision) or
      the data base (simple/PD cast). Samples: `public_domain/characters/{sage,glyph}.tres`.
- [ ] Background/prop registry
- [ ] Camera framings (wide/mid/close/shake) + scene transitions/stingers  *(see M10 Slice B)*
- [x] **Presentation media** (`domains/stage/`): `[slide: name]` / `[slide: stop]` (alias
      `[media:]`) shows an image or `.ogv` clip — or a labelled placeholder — on the set
      (behind the cast, graded with the scene). `MediaLibrary` resolves names under
      `res://media/`; the Studio dock's **"Add media…"** transcodes any image/video in via
      ffmpeg (→ png / Ogg Theora, optional aspect preset). Verified: real image + missing-asset
      placeholder + clear all render clean.
- [ ] Thumbnail + description emitted per episode
- **Done when:** a new episode is "write `.md`, add any new assets, render."

### M4 — Later / nice-to-have  ⬜
- [ ] `[sync: marker]` escape hatch (frame-exact points)
- [ ] Multi-speaker overlap / crosstalk
- [ ] Per-character voice tuning, music ducking envelopes

### M5 — Studio panel + series structure  🟡 core done  (plan: [`plan-studio-panel.md`](plan-studio-panel.md))
- [x] `Show`/`Season`/`EpisodeRef` resources (`domains/show/`) + `shows/leo_lucas/show.tres`
- [x] Editor dock (`addons/vids_studio/`): browse the season/episode tree, Preview / Render /
      Render-all / Open-output; render status persists back to the `.tres`
- [x] Verified: editor mounts the plugin cleanly; the dock's render command produces
	  `output/cow.avi` (it shells out to the same CLI we use by hand)
- [x] Show/season `language` wired into the Director: the dock passes `--language` (resolved
	  episode→season→show default); it sits below the `.md`'s own `language:` in the chain
- [x] Dock runs `render.sh` (2026-11-29): **Check** (prep check → call sheet in a dialog),
      **Draft** (`--tier previs`), **Render** / **Render all** (prep check first; a failure
      shows render.sh's output and stops the queue). One render path for the CLI and the dock,
      so the dock now also gets the 3D renderer, previs, MP4 + loudness. `render.sh` takes
      `GODOT_BIN` (the dock passes the editor's executable). Verified by driving the dock's
      real code paths from a script (check, draft, render; status saved) and loading the editor.
- [ ] Remaining: inline param editing in the dock (use the Inspector on `show.tres` for now);
      in-editor click-through QA
- **Note:** verified headlessly (load + render path); give the buttons a click in the editor.

### M6 — Localization output  ⬜
- [ ] Per-language `.srt` captions as a render byproduct
- [ ] Language-variant renders from one script (`cow.es.mp4`, `cow.en.mp4`)

### M7 — Universe + productions  🟡 foundation done  (plan: [`plan-universe.md`](plan-universe.md))
- [x] Characters are a **shared library**: `universes/<id>/characters/*.tscn`, discovered by a
      dynamic `CastRegistry` (scans universes; id = file basename). Leo/Lucas moved here.
- [x] `CharacterData` grew a **bible** (bio, personality, relationships, catchphrases, tags)
- [x] `Universe` resource (`universes/leo_lucas/universe.tres`); `Show.universe` pointer
- [x] Verified: cow renders unchanged via the dynamic registry (no behavior change)
- [x] **Moods** (`domains/mood/`): trickle-down preset resolved scene `{mood:x}` → episode
      `mood:` → `--mood` → none. Controls **bg tint**, **pace** (beat gaps), and **voice
      delivery** (Piper `length_scale`/`noise_scale`). Built-ins (happy/tense/calm/spooky/manic)
      + `universes/<u>/moods/<id>.tres` overrides. Verified: cookie `{mood: tense}` → slower,
      flatter speech + dim background.
- [ ] Next: **Movie** production type; episode/show **templates**; story stages + outline;
      dock Universe/Characters tabs + auto-derived character history

### M9 — Templates (four axes)  🟡 style + formats done  (plan: [`plan-templates.md`](plan-templates.md))
"Template" = four composable axes: **format** (story skeleton), **style** (render look),
**content pack** (PD universe), **archetype** (show preset). Obsidian-first management.
- [x] **Style layer** (`domains/style/`): `Style`/`StyleLibrary`, resolved episode `style:` →
      `--style` → none. Aspect presets (`wide`/`vertical` 9:16/`square`) + post shaders
      (`anaglyph`/`bw`/`crt`). Responsive scene layout. Resolution via `override.cfg`
      (dock-managed, since Movie Maker bakes the viewport size). Verified: vertical → a true
      1080×1920 AVI; anaglyph shader renders.
- [x] **Format skeletons** (`templates/episodes/*.md`): `promo` / `fable` / `interview`
      skeletons (parser-valid, `#` comment guidance, `{{...}}` fill-ins). Dock **"New…"** copies
      a template into `episodes/` and registers an `EpisodeRef`. Real **Vids1 self-promo**
      (`episodes/promo_vids1.md`, vertical) dogfoods the promo format — verified renders.
- [ ] **Obsidian conventions** (wikilink cast refs, Dataview starters, vault) — Obsidian-first
- [ ] **PD content pack** (`aesop` universe + `fable` format) — 🟡 **library scaffolded:**
      `universes/public_domain/` (universe.tres + empty `characters/` + `LICENSES/` + README;
      CC0-only, licenses baked in). Fill with samples once the M3 data-driven base lands.
- [ ] **Archetypes** (show presets: sitcom / storytime / news-desk)

### M10 — Moviemaking (cinematography)  🟡 grade done  (plan: [`plan-moviemaking.md`](plan-moviemaking.md))
Make the flat shows look *shot, not drawn* — a staging layer the Director drives from markdown,
deterministic, no engine fork. **Auto + override**; keep it simple, ship per slice.
- [x] **Slice A — Light & color grade** (`domains/grade/`): `Grade`/`GradeLibrary` +
      `grade.gdshader` (tint / contrast / saturation / temperature / vignette / TIME-grain),
      a post pass below the style shaders. Resolved `[grade:]` → scene `{grade:}` → mood's grade
      → neutral; moods imply a grade (`tense→noir`, `calm/happy→warm`). Scene header `{...}` now
      multi-key. Verified: tense→noir reads cold/vignetted, and **two renders are byte-identical**
      (grain deterministic).
- [ ] **Slice B — Camera & framing** (`Camera2D` + `Shot` presets + auto-frame speaker + moves)
- [ ] **Slice C — Depth & composition** (parallax bg layers + rule-of-thirds placement)
- [ ] **Phase 2 (optional)** — character rig: blink / breathe first; brows / look-at / gesture later
- Assets are **format-agnostic**: cast/props/bg may be flat `Polygon2D`, **SVG**, or **bitmap**
  (PNG/JPG/WebP) or a mix — the `Character` contract is shape-agnostic. Ours-by-default for
  coherence; CC0 packs supported; bake assets + licenses into the repo (no fetch at render).

### M11 — 3D scenes, run like a real production  ⬜  (plan: [`plan-3d.md`](plan-3d.md))
A 3D stage next to the 2D one, sharing the script grammar and the Director's beat clock.
Crew roles as layers (writer, casting, sets, blocking, coverage, editing, prep check, render tiers).
- [x] **Slice 1 — 3D stage skeleton**: `stage: 3d` (or `render.sh --stage 3d`) → Forward+,
      `Stage3D` loads `sets/<id>/set.tscn` (from `set:` or the scene's location — time slug, else a
      void set), procedural `Actor3D` mannequins in the role's colors on start marks, cheat-out,
      master framed per aspect, listeners look at the speaker. Parser: `## INT./EXT.` sluglines,
      `> action` lines. Set `kitchen_night` from Poly Haven (CC0, `tools/polyhaven.py`).
      Verified: wide + vertical renders pass `inspect.sh`; 2D `cookie` frame-identical to `main`.
- [x] **Slice 2 — Blocking**: `[place:]` (opening positions, applied before frame 1), `[walk:]`/`[run:]`
      to a mark or an actor (navmesh baked from the set, so walks route around furniture),
      `[sit:]`/`[stand:]` on seat marks (`metadata/seat`), `[turn:]`, `[look:]`, natural
      `[block: leo walks to door]`, and `[wait: arrive leo]` (the clock waits for the move).
      Mannequin gained hips/knees: walk cycle, sit pose. The master now **follows the cast**,
      eased like an operator; when the cast won't fit within the set's `max_camera_distance`
      it frames the actor in focus (moving, else last speaker). Verified wide + vertical;
      2D `cookie` + `promo_vids1` frame-identical to `main`.
- [x] **Slice 3 — Cameras + cutting**: a cinematographer (`ShotCamera`, `domains/camera/`)
      frames any shot from where the actors are now: master, `two`, `medium`/`close` singles
      (50/85 mm, look room, shallow depth of field), `ots` (over the listener's shoulder),
      `insert <prop>` (actors left out of frame), `setup <name>` (a set camera). Singles keep
      the 180° rule (master's side of the line) and try other angles near walls. An editor
      (`CutEditor`) cuts by rule: open on the master; OTS on the speaker, then close as the
      scene goes on (or at once on an intense line); hold ≥ 1.2 s; no cut for lines < 0.8 s;
      reaction shot on lines > 3.5 s; master while anyone walks. Script overrides:
      `[shot: …]` (on a line: that line; alone: until the next line), `[camera: push-in 1.2 |
      pull-out | shake 0.3 | handheld | setup x]`, `[lens: 35]`, `[focus: leo]`. The render log
      prints the cut list. Sets gain `camera_bounds`. Walking up to an actor now aims for where
      they will be (e.g. after standing up). Verified wide + vertical; 2D unchanged.
- [x] **Rigged actors** (between slices 3 and 4): Quaternius Universal Animation Library (CC0,
      `actors/ual/`) replaces the procedural mannequin. `RiggedBody` dresses it in the role's
      colors and puts the role's head (hair, eyes, talking mouth) on the head bone. Clips follow
      what the actor does (idle, talking idle with hand gestures, walk/jog synced to speed, sit
      enter/idle/talk/exit), and `[anim: leo dance]` plays any of the 43 clips (aliases: dance,
      cheer, pickup, interact, punch, wave, kneel, …). `MannequinBody` (procedural) stays as the
      fallback (`render.sh --body mannequin`). Verified wide + vertical + mannequin; 2D unchanged.
- [x] **Blocky cast**: `BlockyBody`, a block figure riding the same UAL rig (all clips, sits,
      `[anim:]`, head look-at), with a pixel face that talks. Built from CharacterData: `body =
      "blocky"`, shirt/pants/skin/hair/shoe colors, long sleeves, shirt and face pictures,
      `build = "kid"`, and accessories (cap, hard_hat, hair, glasses, beard, apron, backpack, crown,
      horns). `--check` warns on unknown accessories; `render.sh --body blocky` forces it. Samples
      farmer, devil, kid + `blocky_demo.md`. Renders faster than the rigged mannequin (23% vs 15%
      of real time). How to add a person: plan-3d.md §4 "Blocky cast".
- [x] **Set cues**: `[cue: <verb> <args>]` / `[viz: <args>]` reach the set's own
      `cue(verb, args)` (raw args), so a set (e.g. a data map) owns its directives. No cue()
      → warning + skip; 2D ignores. Verified on a test set, a plain set and 2D.
- [x] **Caption names** (both stages): frontmatter `captions: names | roles | off`. `roles` uses the
      script alias (`store_owner` → "Store owner:") so one character can play named roles;
      `off` drops the prefix. `render.sh` now imports the project on a fresh clone/worktree
      (without it a render never finished).
- [x] **Camera moves**: `[camera: track leo]` (beside them, walking along; keeps its line
      when they stop), `[camera: follow leo]` (behind, over the shoulder), `[camera: pan leo]`
      (turns on the spot), `[camera: pov leo]` (through their eyes, body hidden),
      `[camera: manual]` / `[camera: auto]` (switch the auto-editor off/on). Set `Setups/`
      cameras are now followed exactly (position, rotation incl. roll, fov) so a set can
      animate its own camera; the shot camera runs after actors and sets each frame.
      Demo: `episodes/camera_moves_demo.md`. Verified: setup error 0.000000 over 143 frames;
      screenplay cut list unchanged; 2D identical.
- [x] **Movers** (props that drive): any `Props/` node can `[move: truck to dock_2 (slow|fast|4)]`,
      `[move: truck along road]` (a `Paths/` Path3D), `[place: truck at gate]`, and
      `[wait: arrive truck]`. It eases in/out, turns its nose to the road, spins `wheel*` child
      nodes (axle = local X); `metadata/forward` fixes models that face -Z/±X; `metadata/accel`
      (m/s², default 1.6) sets how hard it speeds up and brakes (chase cars: 6–8). Camera
      `track`/`follow`/`pan` work on movers, plus `[camera: mount truck]` (car-mount). New set
      `loading_yard` (primitives; seed for the digital twin) and `episodes/loading_yard_demo.md`.
      Sets get `nav_cell_size` (outdoor sets bake fast at 0.1). `render.sh` re-imports when a
      script changed. Note: the first render right after an import can differ slightly
      (~41 dB PSNR, every frame) from later ones; re-render to compare 2D.
- [x] **Slice 4 — Previs tier + prep check**: `render.sh --check` (and automatically before
      every render; `--no-check` to override) is the script supervisor: a call sheet (cast,
      voices, set, marks, setups, props, shots called) and every missing name — cast, Piper
      voices, marks, seats, props, paths, setups, shot subjects, `[anim:]` clips, sfx, music,
      slides, skipped directives — in about a second; errors stop the render. `--tier previs`:
      half output size; in 3D grey-box sets, no GI/fog/glow/SSAO/point shadows, and a slate
      (shot + timecode) burnt in. Kitchen screenplay: 26% → 77% of real time (~3× faster).
- [ ] **Slice 5 — Showcase sets** (cookie 2D vs 3D, interview, debate stage, …)
- [x] **Data-driven episodes** (both stages): frontmatter `data: { orders: orders.csv, kpi: kpi.json }`
      (next to the episode, else `data/`) and `vars: { client: "Acme" }`; placeholders
      `{{kpi.sales | money}}`, `{{orders.count}}`, `{{orders.sum:qty | comma}}`, `{{orders.1.id}}`;
      blocks `{{#each orders where status=late sort qty desc limit 3}} … {{/each}}` and
      `{{#if kpi.rate >= 0.9}} … {{else}} … {{/if}}`; filters int, round:N, comma, money, pct,
      upper, lower, words. Expanded before parsing (`ScriptTemplate`), so blocking, moves and
      shots can come from data too. Missing files / unknown names are prep-check errors. Demo:
      `episodes/yard_report_demo.md` + `data/yard_*`. render.sh marks CSVs `importer="keep"`.
      Known: the first render right after render.sh re-imports can differ very slightly from
      later ones; compare 2D on a second render.
- [x] **Big assets by manifest** (not committed): a set/actor folder's `assets.json` lists each
      asset (direct URL, Poly Haven `kind:id:res`, or a manual download such as Kenney/itch by
      file name) with license, source and SHA-256. `tools/fetch_assets.py [folder]` fetches into
      git-ignored `fetched/<id>/` (downloads cached in `~/.cache/vids1-assets`, manual files
      picked up from `~/Downloads`), `--status` lists what's missing, `add …` records a new
      asset. The prep check fails with the exact command when a set's assets aren't fetched.
      Small assets (< ~20 MB a set) can stay committed. `loading_yard` now uses a Poly Haven sky.
- [x] **Showcase: order journey** (`episodes/order_journey.md`, ~55 s): one order's day told
      from `data/order_1042.json` + `yard_kpi.json`: drone opening, forklift picks the crate
      up, scan dialogue, truck arrives and docks, forklift loads it, truck leaves; counters
      (shipped today, on time) update on screen. New: `voiceover: narrator` (a role heard, not
      placed on stage; both stages), template math filters (add/sub/mul/div), and the
      `loading_yard` set script (`[cue: counter Label=value]`, `[cue: carry forklift crate]`,
      `[cue: drop crate]`), forklift prop, exit/to_truck paths, dock_cam/scan_cam setups.
      Known: only two English Piper voices are installed, so the narrator shares one.
- [x] **Voices per episode + license-aware install**: frontmatter `voices: { narrator:
      en_US-ljspeech-high }` overrides a role's voice (by alias or cast id) without touching the
      character; the prep check shows it and suggests `tools/piper_voice.py <name>` when it's
      missing. `tools/piper_voice.py` installs Piper voices and prints the training data's
      license, flagging non-commercial ones. **Note:** `en_US-ryan-high` (Leo, Sage) and
      `en_US-hfc_*` are CC BY-NC-SA: fine for personal videos, not for client work. Safe English
      voices: ljspeech (f, PD), joe (m, CC0), norman/john (m, PD), alba (f, CC BY).
      `order_journey` now uses ljspeech/joe/norman.
- [x] **Loudness**: render.sh normalizes every final mix to -16 LUFS (EBU R128, two-pass,
      linear, true peak -1.5 dB; `--lufs -14` for YouTube level, `--lufs off` for the raw mix).
      Piper already peak-normalizes each clip (voices sit within ~5 dB), so per-line leveling
      was tried and dropped: the peak ceiling left it ~1 dB of room. Audio is now 48 kHz AAC
      160k. 2D frames unchanged.
- [x] **loading_yard with real models** (2026-11-29): Kenney Car Kit (delivery van as the truck,
      box as the crate, cones) and City Kit Industrial (buildings, containers, tank, water
      tower) at their real-world scale (×1.8 / ×7), fetched via `assets.json` (manual Kenney
      zips, checksummed), not committed. Warehouse and forklift stay primitive (no forklift in
      the kits). The van's `wheel-*` nodes spin with the Mover as-is.
- Realistic faces + lip sync: separate plan, later.

### M12 — Audio sources: recorded takes, own sounds, generated voices  ⬜  (plan: [`plan-audio.md`](plan-audio.md))
Each line takes the most specific audio it has: recorded take → generated voice (cached, no
network at render) → Piper → tone. Personal/client audio lives in a private media folder.
- [ ] **Sources + takes + own sounds**: line ids, take import/stale check, sfx/music/ambience files
- [ ] **ElevenLabs TTS**: `eleven:<voice_id>`, fetch-to-cache, cost estimate, `(emote)` delivery
- [ ] **Recording workflow**: voice-actor sheet, mic recording tool, Studio Record button
- [ ] **Speech-to-speech + designed voices**; consent required for cloned voices

### M8 — Story graph (multi-path stories)  ⬜  (research done; see progress log)
Prior art: Ink/Twine/Yarn for authoring; formal models (choices-as-edges/nodes, hypertext,
storylets/quality-based, character supernodes). Maps cleanly onto us:
- [ ] **Episodes = nodes, path edges between them**; rendering a branch = pick a path and
      concatenate the episodes along it (one linear video out — no renderer change)
- [ ] Ink-style `->` diverts / choice metadata in `.md`; a `StoryGraph` resource over a season
- [ ] Storylet option: episodes that "unlock" on conditions (reuses the resolution philosophy)
- [ ] Optional Twine-like graph view in the dock; character supernode = our bible + history

---

## Progress log

- **2026-06-28** — Empty Godot 4.7 project (GL Compatibility, 2D stretch). Agreed on
  architecture (data-driven), audio/event model (Clock/Point/Span, dialogue-as-clock),
  and Movie Maker export. Wrote timeline spec + this doc.
- **2026-06-28** — Scaffolded M0: `domains/{character,director,audio,export}`, autoloads
  (`EventBus`, `Log`), `scenes/main.tscn`, project wired (main scene, 1280×720, movie fps 30).
  Director plays a 3-line cookie cold-open with tone-driven mouth flap + subtitles.
- **2026-06-28** — **M0 done.** Verified in Godot 4.7: characters render + flap in sync,
  export produces a playable AVI and auto-quits. Fixes along the way: autoload `Logger`→`Log`
  (clashes with native class in 4.7); spawn cast after first frame (adding during `_ready`
  trips the "parent busy" guard); quit on `--render` user flag (engine eats `--write-movie`
  before script args); export needs a real GL context (xvfb, not `--headless`) and explicit
  `--fixed-fps`.
- **2026-06-28** — Hand-editable character refactor + **M1 core done.** Characters are now
  per-id scenes (`domains/character/cast/*.tscn`) of real shape nodes you edit by hand,
  sharing one `Character` contract (needs `Voice` + `Mouth`); `Mouth` (`mouth.gd`) drives
  flap by scaling one shape or swapping 2+ shapes. `CastRegistry` maps id → scene. Director
  now parses `episodes/cookie.md` → `EpisodeScript` and plays its beats; cast auto-spawned
  and spread. Verified by render. Note: new `class_name` scripts need a project reimport
  (`godot --path . --import`) before headless runs see them in the global class cache.
- **2026-06-28** — **M2 voice core + language model.** Local Piper TTS wired
  (`domains/audio/tts.gd`): per-line synth → 16-bit mono PCM → `AudioStreamWAV`, cached by
  text+voice hash (deterministic), `Tone` fallback when Piper/voice absent. Clock now uses
  real clip length. Language resolution chain implemented at episode/character/line levels
  (`language:` frontmatter, `CharacterData.language`+`voices`, `alias@lang:`). `cow.md`
  verified rendering in real LATAM Spanish (Leo es_MX, Lucas es_AR). Piper binary + voices
  live outside the repo (`~/Apps/piper`, `VIDS_PIPER_BIN` to override). Wrote
  `plan-studio-panel.md` (editor dock + Show/Season model + full language design).
- **2026-06-28** — **M2 done.** Audio event model complete (`AudioLibrary` +
  Director `_fire_event`/`_span`/`_duck_music`): sfx Points (inline w/ optional `+offset`),
  ambience/music Spans (`start`/`stop`, looped), music auto-ducks under dialogue. Parser
  normalizes all directives to beat-shaped events; inline directives on a dialogue line fire
  at line start, standalone ones ride the playhead. Placeholder audio is deterministic
  procedural synth (no `randf()`), names resolve to real files later. `cow.md` verified with
  ambience+music+sfx, ducked, no warnings.
- **2026-06-28** — **M5 core.** `Show`/`Season`/`EpisodeRef` resources (`domains/show/`) +
  `shows/leo_lucas/show.tres` (Season 1: cookie, cow). Studio editor dock
  (`addons/vids_studio/`, enabled in project.godot): season/episode tree with
  Preview/Render/Render-all/Open-output; render shells out to the same CLI via
  `OS.create_process`, polls the PID, persists `status=rendered` back to the `.tres`. Verified
  headlessly — editor mounts the plugin clean, show.tres deserializes, dock render command
  produces `output/cow.avi`. Remaining: in-dock param editing + show/season into the language
  chain + click-through QA.
- **2026-06-28** — **Bilingual cast + show-language wiring.** Cookie was silent-ish (English
  text, cast had only `es` voices → placeholder tone). Gave Leo/Lucas English voices
  (`en_US-ryan-high`, `en_GB-alan-medium`), declared `language: en` on `cookie.md`, and wired
  the show/season default into the Director via a `--language` arg the dock passes (sits below
  the `.md` language in the chain). Cookie now renders in real English speech; cow stays
  Spanish. Cast is multilingual (>1 voice).
- **2026-06-28** — **M7 foundation: Universe.** Reframed the model — a Universe owns reusable
  characters; productions (Shows/Movies) cast from it. Wrote `plan-universe.md` (decisions:
  universe-first, Movies as a production type, moods shape voice too). Built: `Universe`
  resource; `CharacterData` bible fields; **dynamic `CastRegistry`** that scans
  `universes/*/characters/*.tscn` (id = basename); moved Leo/Lucas to
  `universes/leo_lucas/characters/`; `Show.universe` pointer. Cow re-rendered unchanged →
  the dynamic registry resolves cast from the new home.
- **2026-06-28** — **Moods.** Researched branching-narrative prior art first (Ink/Twine/Yarn +
  formal story-graph models) → logged **M8: Story graph** (episodes-as-nodes, render a chosen
  path). Then built moods (`domains/mood/`): a trickle-down preset (scene `{mood:x}` → episode
  `mood:` → `--mood`) setting bg tint + beat pace + Piper voice `length_scale`/`noise_scale`.
  `MoodLibrary` has built-ins (happy/tense/calm/spooky/manic) overridable via
  `universes/<u>/moods/*.tres`. Parser now stamps scene+mood on every beat; `Tts.synth` takes
  delivery params (cache key includes them). Verified: cookie `{mood: tense}` → slower/flatter
  speech + dim bg.
- **2026-06-28** — **Templates: style layer (M9, slice 1).** Brainstormed the four template axes
  (format/style/content-pack/archetype) + **Obsidian-first** management (`plan-templates.md`).
  Built the **style** axis: `domains/style/` (`Style`/`StyleLibrary` + `anaglyph`/`bw`/`crt`
  shaders), resolved `style:` → `--style`. Made the scene layout **responsive** (positions/scale
  from viewport). Discovered Movie Maker bakes the project viewport size → resolution must come
  from `override.cfg` (proved: vertical → real 1080×1920 AVI; the dock writes/cleans it around a
  render). Anaglyph shader verified rendering. Show/EpisodeRef got a `style` field.
  **Next M9 slices: format skeletons + Vids1 promo, Obsidian conventions, PD pack.**
- **2026-06-28** — **Composition + background fix.** Made the cast composition **aspect-aware**
  (target-height scale, vertically-centred band, grass line snaps to the feet, subtitle scales) so
  vertical/square/wide all frame well — vertical was previously tiny + lower-middle. Found a
  long-standing bug: Background/Ground `ColorRect`s were children of the Node2D root, so their
  Control anchors never resolved and **every render had no sky/grass** (flat default field). Moved
  them under a `CanvasLayer` (like the Subtitle) — fixed in all aspects. Dock now **auto-transcodes
  AVI→MP4** (H.264) after each render when ffmpeg is present (Godot's MJPEG AVI plays only
  partially in many players — the "renders just the beginning" report).
- **2026-06-28** — **Templates: format skeletons (M9, slice 2).** Added `templates/episodes/`
  with `promo` / `fable` / `interview` parser-valid skeletons (`#` comment guidance + `{{...}}`
  fill-ins). Dock **"New…"** copies a template into `episodes/` and registers an `EpisodeRef`.
  Wrote the real **Vids1 self-promo** (`episodes/promo_vids1.md`, vertical, mood shifts + sfx +
  music) — dogfoods the promo format and is a usable marketing asset. Verified it renders.
  **Next M9 slices: Obsidian conventions, PD content pack (`aesop` + `fable`), archetypes.**
- **2026-06-28** — **Planned M10 — Moviemaking (cinematography)** (`plan-moviemaking.md`). A
  deterministic **staging layer** the Director drives from markdown (auto + override): grade +
  light, then camera/framing, then depth — flat shapes shot, not drawn. Decided assets are
  **format-agnostic** (flat `Polygon2D` / **SVG** / **bitmap** PNG-JPG-WebP, freely mixed — the
  `Character` contract is shape-agnostic); ours-by-default for coherence, CC0 packs supported,
  baked into the repo. Character richness deferred (optional). **Build first: Slice A — grade.**
- **2026-06-28** — **M10 Slice A — color grade.** New `domains/grade/` (`Grade` + `GradeLibrary`
  + `grade.gdshader`): a fullscreen post pass (tint / contrast / saturation / temperature /
  vignette / film grain) below the style shaders. Resolved most-specific-first
  `[grade:]` → scene `{grade:}` → active mood's grade → `neutral`; built-in moods now imply a
  grade. Parser: scene header `{...}` is multi-key (`mood`+`grade`, room for `light`/`lens`);
  added the `grade` directive verb. Verified: `tense`→`noir` renders cold + desaturated +
  vignetted; **re-render is byte-identical** (TIME-based grain is deterministic under Movie
  Maker). Note: new `class_name`s need a `.godot` class-cache rescan — happens on editor open
  (or `godot --editor --headless --quit-after N` for CLI). **Next: Slice B — camera & framing.**
- **2026-07-04** — **Presentation media layer (M3).** New `[slide: name]` / `[slide: stop]`
  directive (alias `[media:]`): shows an image or `.ogv` clip on the set — behind the cast,
  tinted by the scene's grade/style — or a labelled **placeholder card** when the asset is
  missing (same "names resolve to real files later" philosophy as audio). `domains/stage/
  media_library.gd` resolves bare names under `res://media/`; the Director mounts a
  `TextureRect`/`VideoStreamPlayer` panel on the Stage layer, one slide at a time, cleared on
  `stop` + finish. Studio dock gained **"Add media…"** — pick any image/video, ffmpeg
  transcodes it in (→ png / Ogg Theora) at an optional aspect preset, then rescans so it
  imports. Verified headlessly: real image (`icon.svg`) + missing-asset placeholder +
  `[slide: stop]` all render clean, exit 0. Registered `episodes/slides_demo.md` in `show.tres`
  (raw `.md` files don't appear in the dock until an `EpisodeRef` points at them — the "New…"
  button is what normally registers). **Backlog bumped:** M3 **data-driven character base**
  marked ⭐ priority (kills `.tscn` duplication; covers procedural *and* image/PD cutouts).
  Scaffolded the sample library: `universes/public_domain/` (universe.tres + empty
  `characters/` + `LICENSES/` + README, CC0-only) — fill once the base lands.
- **2026-07-04** — **Data-driven character base (M3 priority).** A character can now be pure
  data: drop `characters/<id>.tres` (a `CharacterData`) and it's castable — the shared
  `character_base.tscn` builds the look via `CharacterArt` at load, no scene to author.
  `CharacterData` grew a **Look** group: `procedural` (body/skin/hair colour, hair toggle,
  eyes → flat shapes matching the hand-drawn cast's footprint) or `image` (`body_texture`
  auto-scaled to the native height + optional `mouth_closed`/`mouth_open` cutouts that lip-sync
  via mouth.gd's swap mode). `CastRegistry` now indexes `.tres` too and resolves an id to the
  base-scene+data, with a bespoke `.tscn` winning on collision (heroes keep full control).
  Samples `public_domain/characters/{sage (procedural), glyph (image, icon stand-in)}.tres` +
  `episodes/pd_demo.md`. Verified (Godot 4.7): both build in the real Director flow and render
  clean, exit 0; bespoke `leo` unchanged. This unlocks cheap population of the PD library (M9)
  — a sample is now a `.tres` (+ optional textures), not a hand-built scene.

---

## Conventions & guardrails

- **Determinism is non-negotiable** in render paths: fixed timestep, seeded RNG, no `randf()`.
  Re-rendering an episode must be byte-identical.
- Names over paths: scripts reference cast/bg/sfx by **registry name**, never by file path.
- Unknown directives warn-and-skip — scripts stay forward-compatible.
- Preview and Final share one Director; only the timing/audio source differs.

See [`timeline-spec.md`](timeline-spec.md) for the script grammar and beat→seconds resolution.
