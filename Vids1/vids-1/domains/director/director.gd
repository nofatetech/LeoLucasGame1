# Director - parses an episode .md into an EpisodeScript and plays its beats, advancing
# the playhead by each beat's duration (dialogue is the clock; see docs/timeline-spec.md).
# The visual cast comes from hand-editable scenes via CastRegistry.
extends Node

@export_file("*.md") var episode_path: String = "res://episodes/cookie.md"
@export var quit_on_finish := false

## Placeholder-tone pacing, used only when no real voice is available for a line.
const SECS_PER_CHAR := 0.06
const MIN_BEAT := 0.8
const BEAT_GAP := 0.25
const DEFAULT_LANGUAGE := "en"   # bottom of the language resolution chain

## Music mixing: base level, and how far to duck while someone is speaking.
const MUSIC_DB := -8.0
const MUSIC_DUCK_DB := -20.0
const AMBIENCE_DB := -16.0

var _cast := {}   # cast id -> Character (2D) or Actor3D (3D); same speak/data contract
var _stage3d: Stage3D   # set when the episode says `stage: 3d`
var _script: EpisodeScript
var _episode_language := ""
var _fallback_language := ""   # show/season default, passed by the Studio dock via --language
var _spans := {}   # "music"/"ambience" name -> AudioStreamPlayer (active spans)
var _slide: Control   # current presentation media (image/video/placeholder); one at a time

# Mood state (set per scene; defaults = neutral).
var _episode_mood := ""
var _fallback_mood := ""       # show/season default, passed via --mood
var _scene_seen := "<init>"   # sentinel so the first beat always applies a mood
var _pace := 1.0
var _voice_length := 1.0
var _voice_noise := 0.667
var _default_bg := Color(0.53, 0.81, 0.92)

# Style state (render look: resolution + post shader), resolved once per render.
var _episode_style := ""
var _fallback_style := ""

# Grade state (color grade post pass). The material persists; uniforms change per scene/beat.
var _grade_mat: ShaderMaterial
var _mood_grade := ""           # grade implied by the active mood (below scene/beat overrides)

func _ready() -> void:
	run()

func run() -> void:
	var path := _resolve_episode_path()
	_fallback_language = _cmdline_value("--language")
	_fallback_mood = _cmdline_value("--mood")
	_fallback_style = _cmdline_value("--style")
	var bg := _background()
	if bg:
		_default_bg = bg.color
	var script := ScriptParser.parse_file(path)
	_script = script
	_episode_language = script.language
	_episode_mood = script.mood
	_episode_style = script.style
	# Apply style (resolution + post shader) BEFORE the first recorded frame.
	_apply_style(_resolve_style_name())
	_setup_grade()   # color-grade post pass (uniforms set per scene below the style shaders)
	Log.info("Playing '%s' (%d beats, lang=%s, tts=%s)" % [
		script.title, script.beats.size(),
		_episode_language if _episode_language else "(default)",
		"on" if Tts.available() else "off (tone)"], "Director")
	# Spawn after the first frame: adding to Main during _ready() trips Godot's
	# "parent busy setting up children" guard and the nodes never enter the tree.
	await get_tree().process_frame
	var forced := _cmdline_value("--stage")   # render.sh --stage 2d|3d
	if forced != "":
		script.stage = forced
	if "--check" in OS.get_cmdline_user_args():   # render.sh --check: prep check only
		_prep_check(script)
		return
	if script.stage == "3d":
		_build_stage_3d(script)
	else:
		_build_cast(script)
	await get_tree().process_frame   # let characters' _ready run

	for i in script.beats.size():
		var beat: Dictionary = script.beats[i]
		_maybe_apply_mood(beat)
		match beat.get("type"):
			"say": await _play_say(beat, i)
			"wait": await get_tree().create_timer(beat.seconds).timeout
			"grade": _apply_grade(str(beat.get("name", "")))   # mid-scene look override
			"block": _block(beat)   # staging: a Point; the move runs alongside the clock
			"arrive": await _wait_arrive(beat)   # hold the clock until a move finishes
			"shot", "camera", "lens", "focus": _camera(beat)   # Points: cut / move now
			"cue": _cue(beat)   # Point: the set handles it
			"sfx", "ambience", "music", "media": _fire_event(beat)   # Points/Spans: never block the clock

	_stop_all_spans()
	_clear_slide()
	_set_subtitle("", "")
	EventBus.episode_finished.emit()
	Log.info("Episode finished", "Director")
	# Quit so Movie Maker finalizes the file. The engine consumes --write-movie before
	# it reaches script args, so render with a user flag after `--` (always preserved).
	if quit_on_finish or "--render" in OS.get_cmdline_user_args():
		await get_tree().create_timer(0.5).timeout
		get_tree().quit()

func _play_say(beat: Dictionary, index: int) -> void:
	var c = _cast.get(beat.speaker)
	if c == null:
		Log.warning("No cast member for '%s', skipping line" % beat.speaker, "Director")
		return
	# Directives attached to this line fire at its start (sfx offsets are relative to here).
	for ev in beat.get("directives", []):
		var e: Dictionary = ev.duplicate()
		e["inline"] = true   # a [shot:] on a line holds for that line
		_fire_event(e)
	var clip := _clip_for(c, beat)
	if _stage3d:
		_stage3d.on_say(beat.speaker, clip.dur, beat)   # staging (who looks at whom) + the cut
	_set_subtitle(_caption_name(c, beat), beat.text)
	EventBus.beat_started.emit(index, beat.text)
	_duck_music(MUSIC_DUCK_DB, 0.12)
	c.speak(clip.wav)
	await get_tree().create_timer(clip.dur).timeout   # dialogue is the clock
	c.stop_speaking()
	_duck_music(MUSIC_DB, 0.2)
	await get_tree().create_timer(BEAT_GAP * _pace).timeout   # mood pacing

## Real TTS clip if a voice resolves for the beat's language; else a placeholder tone.
## Returns {wav: AudioStreamWAV, dur: float} - dur drives the playhead.
func _clip_for(c: Node, beat: Dictionary) -> Dictionary:
	var lang := _resolve_language(beat, c)
	var model: String = _voice_override(beat)
	if model == "":
		model = c.data.voice_for(lang)
	if model != "":
		var wav := Tts.synth(beat.text, model, _voice_length, _voice_noise)
		if wav != null:
			return {"wav": wav, "dur": _wav_seconds(wav)}
		Log.warning("TTS failed for voice '%s', using tone" % model, "Director")
	var dur := maxf(MIN_BEAT, SECS_PER_CHAR * beat.text.length()) * _voice_length
	return {"wav": Tone.speech_like(dur, 140.0 * c.data.voice_pitch), "dur": dur}

## The episode's `voices:` choice for this line's role (alias first, then cast id), or "".
func _voice_override(beat: Dictionary) -> String:
	if _script == null:
		return ""
	for key in [str(beat.get("role", "")), str(beat.get("speaker", ""))]:
		if key != "" and _script.voices.has(key):
			return str(_script.voices[key])
	return ""

## Language for a line, most specific first:
## @lang -> character -> episode (.md) -> show/season (--language) -> hard default.
func _resolve_language(beat: Dictionary, c: Node) -> String:
	if beat.get("lang", "") != "":
		return beat.lang
	if c.data.language != "":
		return c.data.language
	if _episode_language != "":
		return _episode_language
	if _fallback_language != "":
		return _fallback_language
	return DEFAULT_LANGUAGE

func _wav_seconds(wav: AudioStreamWAV) -> float:
	return (wav.data.size() / 2) / float(wav.mix_rate)   # 16-bit mono

# --- mood (per-scene preset: bg tint + pace + voice delivery) ---

func _maybe_apply_mood(beat: Dictionary) -> void:
	var scene := str(beat.get("scene", ""))
	if scene == _scene_seen:
		return
	_scene_seen = scene
	_apply_mood(_resolve_mood_name(str(beat.get("scene_mood", ""))))   # sets _mood_grade
	_apply_grade(_resolve_grade_name(str(beat.get("scene_grade", ""))))

## Mood name, most specific first: scene {mood} -> episode mood: -> --mood -> none.
func _resolve_mood_name(scene_mood: String) -> String:
	if scene_mood != "":
		return scene_mood
	if _episode_mood != "":
		return _episode_mood
	return _fallback_mood

func _apply_mood(name: String) -> void:
	var m := MoodLibrary.get_mood(name)
	if m:
		_pace = m.pace
		_voice_length = m.voice_length_scale
		_voice_noise = m.voice_noise_scale
		_mood_grade = m.grade
		_set_bg(m.bg_color if m.has_bg() else _default_bg)
		Log.info("Mood: %s" % name, "Director")
	else:
		_pace = 1.0
		_voice_length = 1.0
		_voice_noise = 0.667
		_mood_grade = ""
		_set_bg(_default_bg)

func _set_bg(color: Color) -> void:
	var bg := _background()
	if bg:
		create_tween().tween_property(bg, "color", color, 0.4)

func _background() -> ColorRect:
	return get_parent().get_node_or_null("Stage/Background") as ColorRect

# --- style (render look: resolution + post shader) ---

## Style name, most specific first: episode style: -> --style -> none.
func _resolve_style_name() -> String:
	if _episode_style != "":
		return _episode_style
	return _fallback_style

func _apply_style(name: String) -> void:
	var s := StyleLibrary.get_style(name)
	if s == null:
		return
	# Resolution must be set at launch (Movie Maker bakes the project viewport size). The
	# Studio dock / render CLI writes override.cfg; here we just verify and adapt the layout.
	if s.has_resolution():
		var vp := Vector2i(_viewport_size())
		if vp == s.resolution:
			Log.info("Style: %s (%dx%d)" % [name, vp.x, vp.y], "Director")
		else:
			Log.warning("Style '%s' wants %dx%d but viewport is %dx%d — set via the dock or override.cfg" % [
				name, s.resolution.x, s.resolution.y, vp.x, vp.y], "Director")
	if s.shader != "":
		_add_post_shader(s.shader)
		Log.info("Style shader: %s%s" % [s.shader, " (below captions)" if s.below_captions else ""], "Director")
		if s.below_captions:   # captions over the style (100) and grade (50) passes
			var ui := get_parent().get_node_or_null("UI") as CanvasLayer
			if ui:
				ui.layer = 110

func _add_post_shader(shader_name: String) -> void:
	var path := "res://domains/style/shaders/%s.gdshader" % shader_name
	if not ResourceLoader.exists(path):
		Log.warning("No shader '%s'" % shader_name, "Director")
		return
	var mat := ShaderMaterial.new()
	mat.shader = load(path)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = mat
	var layer := CanvasLayer.new()
	layer.layer = 100   # above scene + subtitles
	layer.add_child(rect)
	add_child(layer)

# --- grade (color-grade post pass: tint / contrast / vignette / grain) ---

## Build the persistent grade pass once, below the style shaders. Neutral defaults = identity,
## so it's a no-op until a scene/mood/beat sets a grade.
func _setup_grade() -> void:
	var path := "res://domains/grade/shaders/grade.gdshader"
	if not ResourceLoader.exists(path):
		return
	_grade_mat = ShaderMaterial.new()
	_grade_mat.shader = load(path)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = _grade_mat
	var layer := CanvasLayer.new()
	layer.layer = 50   # grades the scene + cast + subtitles; style shaders (100) sit on top
	layer.add_child(rect)
	add_child(layer)

## Grade name, most specific first: scene {grade:} / [grade:] -> active mood's grade -> neutral.
func _resolve_grade_name(scene_grade: String) -> String:
	if scene_grade != "":
		return scene_grade
	if _mood_grade != "":
		return _mood_grade
	return "neutral"

func _apply_grade(name: String) -> void:
	if _grade_mat == null:
		return
	var g := GradeLibrary.get_grade(name)
	if g == null:
		g = GradeLibrary.get_grade("neutral")
	if g == null:
		return
	_grade_mat.set_shader_parameter("tint", g.tint)
	_grade_mat.set_shader_parameter("contrast", g.contrast)
	_grade_mat.set_shader_parameter("saturation", g.saturation)
	_grade_mat.set_shader_parameter("temperature", g.temperature)
	_grade_mat.set_shader_parameter("vignette", g.vignette)
	_grade_mat.set_shader_parameter("grain", g.grain)
	Log.info("Grade: %s" % g.id, "Director")

# --- audio events (Point: sfx; Span: ambience/music) ---

func _fire_event(ev: Dictionary) -> void:
	match ev.type:
		"sfx": _schedule_sfx(ev.name, ev.get("offset", 0.0))
		"ambience": _span("ambience", ev)
		"music": _span("music", ev)
		"media": _media(ev)
		"block": _block(ev)
		"shot", "camera", "lens", "focus": _camera(ev)
		"cue": _cue(ev)

## Play a one-shot, optionally `offset` seconds later. Async, intentionally not awaited.
func _schedule_sfx(name: String, offset: float) -> void:
	if offset > 0.0:
		await get_tree().create_timer(offset).timeout
	var p := AudioStreamPlayer.new()
	add_child(p)
	p.stream = AudioLibrary.sfx(name)
	p.finished.connect(p.queue_free)
	p.play()

func _span(kind: String, ev: Dictionary) -> void:
	var name: String = ev.name
	var prefix := kind + ":"
	if ev.get("action", "start") == "stop":
		# Empty name stops every span of this kind (e.g. "[music: stop]").
		for key in _spans.keys():
			if key.begins_with(prefix) and (name == "" or key == prefix + name):
				_spans[key].queue_free()
				_spans.erase(key)
		return
	var key := prefix + name
	if _spans.has(key):
		return
	var p := AudioStreamPlayer.new()
	add_child(p)
	p.stream = AudioLibrary.music(name) if kind == "music" else AudioLibrary.ambience(name)
	p.volume_db = MUSIC_DB if kind == "music" else AMBIENCE_DB
	p.play()
	_spans[key] = p

func _duck_music(db: float, dur: float) -> void:
	for key in _spans:
		if key.begins_with("music:"):
			create_tween().tween_property(_spans[key], "volume_db", db, dur)

func _stop_all_spans() -> void:
	for p in _spans.values():
		p.queue_free()
	_spans.clear()

# --- presentation media (slides / clips shown on the set) ---

## A visual Span: show a slide/clip on the set, or clear it ([slide: stop]). One at a time.
## Sits on the Stage layer (in front of the backdrop, behind the cast) so the grade/style
## post passes still tint it and a presenter can stand in front of it.
func _media(ev: Dictionary) -> void:
	_clear_slide()
	if ev.get("action", "start") == "stop":
		return
	var panel := _slide_panel()
	var m := MediaLibrary.resolve(ev.name)
	match m.kind:
		"video":
			var v := VideoStreamPlayer.new()
			v.stream = m.stream
			v.expand = true
			v.loop = true
			v.play()
			_mount_slide(v, panel)
			Log.info("Slide (video): %s" % ev.name, "Director")
		"image":
			var t := TextureRect.new()
			t.texture = m.texture
			t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			_mount_slide(t, panel)
			Log.info("Slide (image): %s" % ev.name, "Director")
		_:
			_mount_slide(_placeholder_card(ev.name), panel)
			Log.warning("Slide '%s' not found in res://media/ — placeholder" % ev.name, "Director")

## A screen-shaped rect (16:9) in the upper-centre of the frame, above where the cast stands.
func _slide_panel() -> Rect2:
	var vp := _viewport_size()
	var w := vp.x * 0.62
	var h := w * 9.0 / 16.0
	return Rect2((vp.x - w) * 0.5, vp.y * 0.07, w, h)

func _mount_slide(ctrl: Control, panel: Rect2) -> void:
	ctrl.position = panel.position
	ctrl.size = panel.size
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var stage := get_parent().get_node_or_null("Stage")
	if stage:
		stage.add_child(ctrl)   # after Background/Ground: in front of backdrop, behind cast
	else:
		add_sibling(ctrl, true)
	_slide = ctrl

## Deterministic stand-in when the asset is missing (matches the audio placeholder philosophy).
func _placeholder_card(name: String) -> Control:
	var card := ColorRect.new()
	card.color = Color(0.11, 0.12, 0.17)
	var label := Label.new()
	label.text = "▶  %s" % (name if name != "" else "slide")
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", Color(0.88, 0.9, 0.96))
	card.add_child(label)
	return card

func _clear_slide() -> void:
	if _slide and is_instance_valid(_slide):
		_slide.queue_free()
	_slide = null

# --- 3D stage (docs/plan-3d.md) ---

## Hide the flat backdrop, load the set, and cast each speaking role as an Actor3D. The
## role's CharacterData (name, voice, colors) comes from the same universe files as 2D.
func _build_stage_3d(script: EpisodeScript) -> void:
	var stage := get_parent().get_node_or_null("Stage") as CanvasLayer
	if stage:
		stage.visible = false
	var ids := _speaker_ids(script).filter(func(id): return not _is_voiceover(script, id))
	var datas := {}
	for id in ids:
		datas[id] = _character_data(id)
	_stage3d = Stage3D.new()
	_stage3d.name = "Stage3D"
	add_sibling(_stage3d, true)
	var set_id := _resolve_set_id(script)
	var opening := _opening_places(script)
	_cast = _stage3d.build(set_id, ids, datas, _viewport_size(), opening).duplicate()   # (voice-overs join _cast, not the stage)
	_add_voiceovers(script)
	_layout_stage(_viewport_size(), _viewport_size().x / _viewport_size().y < 0.9, 0.0)
	Log.info("Stage: 3d (set=%s, renderer=%s)" % [set_id if set_id else "void",
		RenderingServer.get_current_rendering_method()], "Director")

## The script supervisor's pass: print the call sheet and problems, exit 1 on errors.
func _prep_check(script: EpisodeScript) -> void:
	var check := PrepCheck.new()
	check.run(script, script.stage, _resolve_set_id(script) if script.stage == "3d" else "",
		_fallback_language, self)
	print(check.report())
	get_tree().quit(0 if check.ok() else 1)

## Set, most specific first: frontmatter `set:` -> first scene's location + time as a slug
## ("kitchen — night" / "INT. KITCHEN — NIGHT" -> kitchen_night) -> location alone -> "" (void).
func _resolve_set_id(script: EpisodeScript) -> String:
	if script.set_id != "":
		return script.set_id
	var scene := ""
	for beat in script.beats:
		if str(beat.get("scene", "")) != "":
			scene = str(beat.scene)
			break
	var s := scene.to_lower()
	for p in ["int./ext.", "int.", "ext."]:
		if s.begins_with(p):
			s = s.substr(p.length())
	var parts := s.split("—")
	var location := parts[0].strip_edges().replace(" ", "_")
	var both := location
	if parts.size() > 1:
		both += "_" + parts[1].strip_edges().replace(" ", "_")
	for id in [both, location]:
		if id != "" and ResourceLoader.exists("res://sets/%s/set.tscn" % id):
			return id
	return ""

## Blocking event with script aliases resolved to cast ids (marks pass through unchanged).
func _resolved(ev: Dictionary) -> Dictionary:
	var out := ev.duplicate(true)
	if out.has("actor"):
		out.actor = _script.resolve(str(out.actor))
	if out.has("target"):
		out.target = _script.resolve(str(out.target))
	for k in ["subject", "other"]:
		if out.has(k):
			out[k] = _script.resolve(str(out[k]))
	if out.has("pairs"):
		for pair in out.pairs:
			pair[0] = _script.resolve(str(pair[0]))
	return out

func _block(ev: Dictionary) -> void:
	if _stage3d:
		_stage3d.block(_resolved(ev))
	# 2D stage: blocking is not staged yet (characters stay in their row).

## Camera directive: the 3D stage's cinematographer/editor take it. The 2D stage has no
## camera moves yet, so it ignores them (the script still renders).
func _camera(ev: Dictionary) -> void:
	if _stage3d:
		_stage3d.camera_event(_resolved(ev))

## Set cue ([cue: verb args] / [viz: …]): the 3D set's own directive. 2D has no set: ignored.
func _cue(ev: Dictionary) -> void:
	if _stage3d:
		_stage3d.cue(str(ev.verb), str(ev.get("args", "")), bool(ev.get("inline", false)))

func _wait_arrive(ev: Dictionary) -> void:
	if _stage3d == null:
		return
	var who := _script.resolve(str(ev.get("actor", ""))) if str(ev.get("actor", "")) != "" else ""
	var limit := 600   # frames (20 s at 30 fps): never hang a render on a stuck move
	while _stage3d.is_busy(who) and limit > 0:
		await get_tree().process_frame
		limit -= 1

## Opening positions: `[place: …]` lines before the first spoken line or wait, applied when
## the stage is built so the first frame already shows them.
func _opening_places(script: EpisodeScript) -> Dictionary:
	var out := {}
	for beat in script.beats:
		var t := str(beat.get("type"))
		if t == "say" or t == "wait" or t == "arrive":
			break
		if t == "block" and beat.get("action") == "place":
			for pair in _resolved(beat).pairs:
				out[pair[0]] = pair[1]
	return out

## Is this cast id a voice-over role (frontmatter `voiceover:` lists aliases or ids)?
func _is_voiceover(script: EpisodeScript, id: String) -> bool:
	for v in script.voiceover:
		if script.resolve(str(v)) == id or str(v) == id:
			return true
	return false

## Voice-over roles: heard (voice, captions), never placed on a stage.
func _add_voiceovers(script: EpisodeScript) -> void:
	for id in _speaker_ids(script):
		if _is_voiceover(script, id):
			var vo := VoiceOver.new()
			vo.name = "VoiceOver_" + id
			vo.data = _character_data(id)
			add_child(vo)
			_cast[id] = vo

## Speaking roles in first-line order.
func _speaker_ids(script: EpisodeScript) -> Array:
	var ids := []
	for beat in script.beats:
		if beat.get("type") == "say" and not ids.has(beat.speaker):
			ids.append(beat.speaker)
	return ids

## A role's CharacterData, read from its universe file (the 2D body is built and discarded).
func _character_data(id: String) -> CharacterData:
	var c := CastRegistry.create(id)
	if c == null:
		Log.error("Unknown cast id: " + id, "Director")
		var d := CharacterData.new()
		d.id = id
		d.display_name = id.capitalize()
		return d
	var data: CharacterData = (c.data if c.data else CharacterData.new()).duplicate()
	if data.id == "":
		data.id = id
	# Hand-drawn (.tscn) heroes keep their colors on the shapes, not in the data: copy them
	# so the 3D actor reads as the same character (Leo red, Lucas blue).
	for pair in [["Body", "body_color"], ["Head", "skin_color"], ["Hair", "hair_color"]]:
		var shape := c.get_node_or_null(pair[0]) as Polygon2D
		if shape:
			data.set(pair[1], shape.color)
	c.free()
	return data

# A character is drawn feet-at-origin and stands ~224px tall, ~58px half-wide at scale 1.
# Tune these if you redraw the cast; the composition math derives everything from them.
const _CHAR_NATIVE_H := 224.0
const _CHAR_NATIVE_HALFW := 58.0

func _build_cast(script: EpisodeScript) -> void:
	# Spawn each speaking character once, spread across the stage in first-seen order.
	# The composition is aspect-aware so wide / square / vertical each frame the cast well
	# instead of the naive min-scale that left tall frames mostly empty.
	var vp := _viewport_size()
	var portrait := (vp.x / vp.y) < 0.9

	var ids := []
	for beat in script.beats:
		if beat.get("type") == "say" and not ids.has(beat.speaker) and not _is_voiceover(script, beat.speaker):
			ids.append(beat.speaker)
	_add_voiceovers(script)

	# Target the cast at a fraction of frame height (taller fill for vertical), then derive scale.
	var target_h := (0.36 if portrait else 0.31) * vp.y
	var scale := target_h / _CHAR_NATIVE_H
	# Cap so neighbours never collide: bound by the horizontal slot between adjacent positions.
	if ids.size() > 1:
		var slot := (0.72 - 0.28) * vp.x / float(ids.size() - 1)
		scale = minf(scale, slot / (2.0 * _CHAR_NATIVE_HALFW * 1.1))

	# Centre the cast band vertically (slightly high on vertical to leave subtitle room),
	# then place feet = centre + half the character's height.
	var center_frac := 0.46 if portrait else 0.50
	var ground := center_frac * vp.y + (_CHAR_NATIVE_H * scale) * 0.5

	_layout_stage(vp, portrait, ground)

	var xs := _spread(ids.size(), vp.x)
	for idx in ids.size():
		_spawn(ids[idx], Vector2(xs[idx], ground), scale)

# Snap the grass line to where the cast actually stands, and size the subtitle band for the
# aspect — small fixed text looked lost on tall/large frames.
func _layout_stage(vp: Vector2, portrait: bool, ground: float) -> void:
	var grass := get_parent().get_node_or_null("Stage/Ground") as Control
	if grass:
		grass.anchor_top = ground / vp.y
		grass.offset_top = 0.0
	var label := get_node_or_null("%Subtitle") as Label
	if label:
		var font := int(roundf(vp.x * (0.052 if portrait else 0.030)))
		font = clampi(font, 30, 72)
		label.add_theme_font_size_override("font_size", font)
		label.offset_top = -(font * 2.6 + 16.0)   # room for up to ~2 wrapped lines
		label.offset_bottom = -16.0

func _spawn(id: String, pos: Vector2, scale: float) -> void:
	var c := CastRegistry.create(id)
	if c == null:
		Log.error("Unknown cast id: " + id, "Director")
		return
	c.position = pos
	c.scale = Vector2.ONE * scale
	add_sibling(c, true)   # sibling of Director -> child of Main, drawn above the ground
	_cast[id] = c

## Evenly spaced x positions across the stage width for n characters.
func _spread(n: int, width: float) -> Array:
	if n <= 1:
		return [width * 0.5]
	var left := width * 0.28
	var right := width * 0.72
	var out := []
	for i in n:
		out.append(left + (right - left) * float(i) / float(n - 1))
	return out

## The true output frame size (project viewport / override.cfg), not the window's visible
## rect: with a height-clamped window the visible rect differs, and Movie Maker captures
## the project-size canvas, so framing to the window clips the cast.
func _viewport_size() -> Vector2:
	return Vector2(
		ProjectSettings.get_setting("display/window/size/viewport_width"),
		ProjectSettings.get_setting("display/window/size/viewport_height"))

## Episode to play: the exported default, overridable at render time with
## `-- --episode res://episodes/<name>.md` (no code edit needed).
func _resolve_episode_path() -> String:
	var override := _cmdline_value("--episode")
	return override if override != "" else episode_path

## Value following a user-arg flag (after `--`), or "" if absent.
func _cmdline_value(flag: String) -> String:
	var uargs := OS.get_cmdline_user_args()
	var i := uargs.find(flag)
	return uargs[i + 1] if i != -1 and i + 1 < uargs.size() else ""

## Caption prefix per frontmatter `captions:` — names: the character's display name (default);
## roles: the script's alias ("store_owner" -> "Store owner"), for one character playing
## different named roles; off: no prefix.
func _caption_name(c, beat: Dictionary) -> String:
	match _script.captions:
		"off": return ""
		"roles":
			var r := str(beat.get("role", "")).replace("_", " ").strip_edges()
			if r != "":
				return r.substr(0, 1).to_upper() + r.substr(1)
	return c.data.display_name

func _set_subtitle(speaker: String, text: String) -> void:
	var label := get_node_or_null("%Subtitle") as Label
	if label:
		if text == "":
			label.text = ""
		elif speaker == "":
			label.text = text
		else:
			label.text = "%s:  %s" % [speaker, text]
