# Plan — Audio sources: recorded takes, your own sounds, generated voices  [M12]

Today every line is spoken by Piper (local, free, deterministic) or a placeholder tone, and
`[sfx:]` / `[music:]` / `[ambience:]` play procedural placeholders from `AudioLibrary`. This plan
adds three sources without changing the script model:

- **Recorded takes**: a person's recording replaces a line (family, clients, voice actors, kids).
- **Your own sound files** for sfx, music and ambience.
- **Generated voices from an API** (ElevenLabs first): many voice types, delivery from the
  script's `(emote)`, later speech-to-speech and designed voices.

Status: planned, not built.

## Why it fits

- **Dialogue is the clock.** A line lasts as long as its audio, so a take or a generated clip
  slots in where the Piper clip is today; everything after it moves with it.
- **Lip flap reads any WAV** (`ClipAmplitude`), on the 2D and the 3D stage.
- **The prep check** already lists voices and media per role; it grows to cover takes and cost.

## 1. Which audio a line gets

Most specific first; a missing source falls back, so a render never breaks:

1. **Recorded take** for this line (§2)
2. **Generated voice** (§4), from the local cache only
3. **Piper** voice (today's path)
4. **Tone** placeholder

`domains/audio/` gets a small `VoiceSource` step in `Director._clip_for()` that walks this list and
returns `{wav, dur, source}`; the call sheet prints each role's source and how many lines each
source covers (e.g. `leo  12 lines  takes 9, piper 3`).

## 2. Recorded takes

- **Line ids.** Each spoken line gets a stable id: `<speaker>_<hash of speaker + text>` (short).
  An explicit name wins: `leo: (annoyed) The jar is empty. {take: jar_01}`.
- **Files.** `<media>/takes/<episode>/<line-id>.wav` (or the explicit name). WAV, OGG, MP3, M4A
  are accepted; import converts to 16-bit mono WAV, trims leading/trailing silence and levels it.
- **Stale takes.** If the line's text changes after recording, its hash changes: the check warns
  `take for "…" is for an older version of the line` and lists orphaned files.
- **Tools.**
  - `tools/takes.py sheet <episode>`: a voice-actor sheet (CSV/Markdown: id, role, emote, line)
    to send to whoever records; files named by id import as-is.
  - `tools/takes.py record <episode> [--role leo]`: shows each line, records from the mic
    (PipeWire/ffmpeg), trims and saves; re-record one line by id.
  - `tools/takes.py import <folder> <episode>`: phone/voice-actor files → converted takes.
  - Later: a **Record** button per line in the Studio dock.
- **Partial takes are fine**: unrecorded lines fall back to the role's voice, so a family video
  can mix a kid's real lines with generated ones.

## 3. Your own sound effects, music and ambience

`[sfx: door_slam]` resolves by name, first hit wins:

1. `<media>/sfx/door_slam.(wav|ogg)` (private library)
2. `universes/<u>/audio/sfx/…` (the universe's, committed, CC0 only)
3. `audio/sfx/…` (project-wide, committed, CC0 only)
4. `AudioLibrary` procedural placeholder (today)

Same for `music/` and `ambience/` (loops: OGG with loop points, or a `loop: true` sidecar).
Big CC0 packs (e.g. Kenney audio, Sonniss GDC bundles where the license allows) go through
`tools/fetch_assets.py` like set models. The check warns on a name that resolves to the
placeholder, so a typo doesn't ship a beep.

## 4. Generated voices (ElevenLabs first)

- **Choosing a voice** uses the existing places with a provider prefix:
  - character: `voices = { "en": "eleven:<voice_id>" }`
  - episode: `voices: { narrator: eleven:<voice_id> }`
  - no prefix = Piper, as today. Other providers later use their own prefix.
- **No network while rendering.** `tools/voices.py fetch <episode>` (and `render.sh` before a
  final render) generates the missing lines into a cache keyed by provider + voice + model +
  settings + emote + text, then renders read only the cache. Renders stay repeatable and every
  line is paid for once; editing one line re-buys one line.
- **Cost.** `--check` prints characters to generate and an estimate; `--tier previs` and drafts
  never call the API (they use Piper/tone), so drafts are free.
- **Delivery.** The `(emote)` we already parse (and drop) maps to the provider's delivery
  controls (audio tags / style settings): `(whisper)`, `(angry)`, `(excited)`, `(sad)`…; unknown
  emotes pass through as text tags where the model supports it, else are ignored with a warning.
  Scene moods keep setting pace and expressiveness.
- **Speech-to-speech.** A take can be *re-voiced*: record the performance (timing, acting), the
  API returns it in the character's voice. `{take: devil_03 as devil}` or a role setting. Good for
  kids' videos and for keeping a real performance with a character voice.
- **Designed voices.** `tools/voices.py design "old farmer, warm, slow, rural"` → previews →
  save the chosen voice id on the character.
- **Cloned voices** only with the person's consent; the character records `voice_consent:` (who,
  when) and the check refuses a cloned voice without it.
- **Key handling.** `ELEVENLABS_API_KEY` env var or `~/.config/vids1/keys.json`; never in the repo,
  never in logs.
- **Licensing.** Commercial use needs a paid plan; the call sheet prints the provider and plan
  terms per voice like it prints Piper licenses today (`tools/piper_voice.py`).
- **Offline alternatives** stay possible behind the same prefix scheme (local open-weight TTS
  models), so a machine without a key or network still renders.

## 5. Where files live (public repo)

- The repo is public: **personal and client recordings never go in it.** A private media folder,
  default `~/Vids1-media/` (override `VIDS_MEDIA_DIR`), holds `takes/`, `sfx/`, `music/`,
  `ambience/` and the generated-voice cache. It can sit in a private repo or synced folder.
- Committed audio is CC0 only, with a `LICENSE.txt` beside it, as for models.

## 6. Build order

1. **Sources + takes + own sounds** (offline, free): the `VoiceSource` order, line ids, take
   lookup and import, sfx/music/ambience lookup, check warnings, call-sheet sources.
   Done when: an episode mixes recorded, Piper and tone lines with correct timing and lip flap,
   a custom `[sfx:]` file plays, and a renamed line flags its stale take.
2. **ElevenLabs TTS**: provider prefix, fetch-to-cache, cost estimate, emote mapping, key handling.
   Done when: a final render uses cached ElevenLabs lines with no network access, and a second
   render costs nothing.
3. **Recording workflow**: `takes.py record/sheet/import`, Studio **Record** button.
4. **Speech-to-speech and designed voices**, consent field for clones.

## Open questions

- ElevenLabs account and plan (needed to test step 2; step 1 needs nothing).
- Private media folder: `~/Vids1-media/` vs a folder in Vault1 vs a private git repo.
- Should takes be per episode only, or also shareable per character (catchphrases, laughs)?
