# PrepCheck - the script supervisor. Before a render, reads the episode and checks that
# everything it names exists: cast and voices, the set and its marks, seats, props, paths and
# camera setups, shot subjects, animation clips, sounds and slides, plus directives the
# parser had to skip. Prints a call sheet. Errors stop the render (a typo fails in a second,
# not halfway through a ten-minute render); warnings render with a placeholder.
# Run: ./render.sh <episode> --check (render.sh also runs it before every render).
# See docs/plan-3d.md §7.
class_name PrepCheck
extends RefCounted

var errors: Array = []
var warnings: Array = []
var sheet: Array = []          # call sheet lines

var _script: EpisodeScript
var _set: StageSet
var _roles := {}               # cast id -> true (speaking roles)
var _host: Node

## `set_id` = the set the Director would load ("" for 2D or the void set); `language` = the
## fallback language (--lang); `stage` = "2d" | "3d".
## `host`: a node in the tree; the set is added under it so its _ready runs (sets may build
## their marks and setups there), then removed.
func run(script: EpisodeScript, stage: String, set_id: String, language: String, host: Node) -> void:
	_script = script
	_host = host
	for p in script.problems:
		warnings.append("Script: " + str(p))
	for e in script.data_errors:
		errors.append(str(e))
	sheet.append("Title: %s   Stage: %s%s" % [script.title, stage,
		("   Set: " + (set_id if set_id != "" else "(void)")) if stage == "3d" else ""])
	for d in script.data_summary:
		sheet.append("Data: " + str(d))
	_check_cast(language)
	if stage == "3d":
		if _load_set(set_id):
			_check_3d()   # (a set that can't load would only add follow-on errors)
	_check_media()
	_estimate()
	if _set:
		_set.get_parent().remove_child(_set)
		_set.free()

func ok() -> bool:
	return errors.is_empty()

func report() -> String:
	var out := PackedStringArray(["── Call sheet ──"])
	out.append_array(PackedStringArray(sheet))
	for w in warnings:
		out.append("WARN  " + str(w))
	for e in errors:
		out.append("ERROR " + str(e))
	out.append("Prep check: %s (%d error%s, %d warning%s)" % ["OK" if ok() else "FAILED",
		errors.size(), "" if errors.size() == 1 else "s", warnings.size(), "" if warnings.size() == 1 else "s"])
	return "\n".join(out)

# --- cast & voices ---

func _check_cast(fallback_lang: String) -> void:
	var lines := {}
	for b in _script.beats:
		if b.get("type") == "say":
			var id := str(b.speaker)
			lines[id] = int(lines.get(id, 0)) + 1
	for id in lines:
		_roles[id] = true
		if not CastRegistry.has(id):
			errors.append("Cast: no character '%s' in universes/*/characters/ (check cast: in the frontmatter)" % id)
			continue
		var c := CastRegistry.create(id)
		var data: CharacterData = c.data if c and c.data else CharacterData.new()
		var lang := _script.language if _script.language != "" else (fallback_lang if fallback_lang != "" else "en")
		if data.language != "":
			lang = data.language
		var model := data.voice_for(lang)
		for alias in _script.cast:   # the episode's voices: override (by alias or id)
			if _script.cast[alias] == id and _script.voices.has(alias):
				model = str(_script.voices[alias])
		if _script.voices.has(id):
			model = str(_script.voices[id])
		var voice := "tone (no voice for '%s')" % lang
		if model != "":
			if not Tts.available():
				voice = "%s (Piper missing: tone)" % model
				warnings.append("Voice: Piper is not installed; %s speaks as a tone" % id)
			elif not Tts.has_voice(model):
				voice = "%s (model missing: tone)" % model
				warnings.append("Voice: model '%s' for %s is missing: run tools/piper_voice.py %s" % [model, id, model])
			else:
				voice = model
		else:
			warnings.append("Voice: %s has no voice for language '%s' (a tone stands in)" % [id, lang])
		sheet.append("Cast: %-10s %-14s %2d line%s  voice %s" % [_aliases_of(id), "(" + data.display_name + ")",
			lines[id], " " if lines[id] == 1 else "s", voice])
		for n in BlockyBody.unknown_accessories(data.accessories):
			warnings.append("Look: %s has an unknown accessory '%s' (known: %s)" % [id, n, ", ".join(BlockyBody.KIT.keys())])
		if c:
			c.free()

func _aliases_of(id: String) -> String:
	var out := []
	for alias in _script.cast:
		if _script.cast[alias] == id:
			out.append(alias)
	return ", ".join(out) if not out.is_empty() else id

# --- 3D: set, marks, props, cameras, clips ---

## False when the set can't be checked (missing, or its fetched assets aren't there).
func _load_set(set_id: String) -> bool:
	if set_id == "":
		warnings.append("Set: none given and none matches the scene heading; the grey void set is used")
		return true
	var path := "res://sets/%s/set.tscn" % set_id
	if not ResourceLoader.exists(path):
		errors.append("Set: no %s" % path)
		return false
	if not _check_fetched("res://sets/%s" % set_id):
		return false   # loading the set would fail on its missing files
	var node := (load(path) as PackedScene).instantiate()
	_set = node as StageSet
	if _set == null:
		errors.append("Set: %s's root is not a StageSet" % path)
		node.free()
		return false
	_set.visible = false
	_host.add_child(_set)   # runs the set's _ready
	sheet.append("Marks: %s" % ", ".join(_set.mark_ids()))
	sheet.append("Setups: %s   Props: %s" % [", ".join(_set.setup_ids()), ", ".join(_names("Props"))])
	return true

## Big assets listed in <folder>/assets.json must be fetched (tools/fetch_assets.py).
func _check_fetched(folder: String) -> bool:
	var manifest := folder.path_join("assets.json")
	if not FileAccess.file_exists(manifest):
		return true
	var m: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest))
	var ok := true
	for a in (m.get("assets", []) if m is Dictionary else []):
		if not FileAccess.file_exists(folder.path_join("fetched").path_join(str(a.id)).path_join(".fetched")):
			ok = false
			var how := ("download %s from %s into ~/Downloads, then " % [a.file, a.manual]) if a.has("manual") else ""
			errors.append("Assets: '%s' isn't fetched (%s): %srun tools/fetch_assets.py %s" % [a.id,
				a.get("license", "?"), how, folder.trim_prefix("res://")])
	return ok

func _check_3d() -> void:
	var used_marks := {}
	var shots := {}
	for b in _all_events():
		match str(b.get("type")):
			"block": _check_block(b, used_marks)
			"shot": shots[_check_shot(b)] = true
			"camera":
				if b.get("move") == "setup":
					_need_setup(str(b.get("name", "")))
			"focus": _need_subject(str(b.get("subject", "")), "[focus:]")
			"cue":
				if _set and not _set.has_method("cue"):
					warnings.append("Cue: [%s: %s] but set '%s' has no cue(); it will be skipped" % [b.verb, b.args, _set.name])
	var marks := used_marks.keys().filter(func(m): return _has_mark(str(m)))
	if not marks.is_empty():
		sheet.append("Marks used: %s" % ", ".join(marks))
	shots.erase("")
	if not shots.is_empty():
		sheet.append("Shots called: %s (the editor cuts the rest)" % ", ".join(shots.keys()))

func _check_block(b: Dictionary, used: Dictionary) -> void:
	var action := str(b.get("action"))
	if action == "place":
		for pair in b.get("pairs", []):
			var who := _script.resolve(str(pair[0]))
			if not _roles.has(who) and not _has_prop(who):
				warnings.append("Place: '%s' is neither a speaking role nor a prop" % pair[0])
			_need_mark(str(pair[1]), "[place: %s at %s]" % [pair[0], pair[1]])
			used[pair[1]] = true
		return
	var who := _script.resolve(str(b.get("actor", "")))
	var target := _script.resolve(str(b.get("target", "")))
	match action:
		"move":
			if not _has_prop(who):
				errors.append("Move: no prop '%s' in the set's Props/" % who)
			if b.get("via") == "along":
				if _set and _set.path(target) == null:
					errors.append("Move: no path '%s' in the set's Paths/" % target)
			elif not (_has_mark(target) or _roles.has(target) or _has_prop(target)):
				errors.append("Move: '%s' is not a mark, role or prop" % target)
			else:
				used[target] = true
			return
		"anim":
			if not _roles.has(who):
				errors.append("Anim: '%s' has no lines, so isn't on stage" % who)
			elif RiggedBody.available() and not RiggedBody.has_clip(target):
				errors.append("Anim: no clip '%s' (aliases: %s)" % [target, ", ".join(RiggedBody.ALIASES.keys())])
			return
	if not _roles.has(who):
		errors.append("Blocking: '%s' has no lines, so isn't on stage ([%s: %s …])" % [who, action, b.get("actor", "")])
	if target == "" or target == "camera":
		if action == "sit" and _set and not _any_seat():
			errors.append("Sit: %s sits, but the set has no seat mark (metadata/seat)" % who)
		return
	if action in ["walk", "run", "sit"]:
		if not (_has_mark(target) or _roles.has(target)):
			errors.append("Blocking: [%s: %s to %s]: no mark or role '%s'" % [action, who, target, target])
		elif action == "sit" and _has_mark(target) and not bool(_set.mark(target).get_meta("seat", false)):
			warnings.append("Sit: mark '%s' isn't a seat (metadata/seat = true)" % target)
		used[target] = true
	elif action in ["turn", "look"]:
		if not (_has_mark(target) or _roles.has(target) or _has_prop(target)):
			warnings.append("Blocking: [%s: %s %s]: no mark, role or prop '%s'" % [action, who, target, target])

func _check_shot(b: Dictionary) -> String:
	var kind := str(b.get("kind"))
	var subject := _script.resolve(str(b.get("subject", "")))
	var other := _script.resolve(str(b.get("other", "")))
	match kind:
		"setup": _need_setup(subject)
		"insert":
			if not _has_prop(subject):
				errors.append("Shot: [shot: insert %s]: no prop '%s'" % [subject, subject])
		"track", "follow", "pan", "mount":
			if not (_roles.has(subject) or _has_prop(subject)):
				errors.append("Shot: [%s %s]: no role or prop '%s'" % [kind, subject, subject])
		_:
			_need_subject(subject, "[shot: %s %s]" % [kind, subject])
			_need_subject(other, "[shot: %s … %s]" % [kind, other])
	return kind + (" " + subject if subject != "" else "")

func _need_subject(role: String, where: String) -> void:
	if role != "" and not _roles.has(role):
		errors.append("Shot: %s: '%s' has no lines, so isn't on stage" % [where, role])

func _need_setup(id: String) -> void:
	if _set and _set.setup(id) == null:
		errors.append("Camera: no setup '%s' in the set's Setups/ (has: %s)" % [id, ", ".join(_set.setup_ids())])

func _need_mark(id: String, where: String) -> void:
	if _set and not _has_mark(id):
		errors.append("Mark: %s: no mark '%s' (has: %s)" % [where, id, ", ".join(_set.mark_ids())])

func _has_mark(id: String) -> bool:
	return _set != null and _set.mark(id) != null

func _has_prop(id: String) -> bool:
	return _set != null and _set.get_node_or_null("Props/" + id) != null

func _any_seat() -> bool:
	for id in _set.mark_ids():
		if bool(_set.mark(id).get_meta("seat", false)):
			return true
	return false

func _names(folder: String) -> Array:
	var out := []
	var f := _set.get_node_or_null(folder) if _set else null
	if f:
		for c in f.get_children():
			out.append(String(c.name))
	return out

# --- sounds, slides ---

func _check_media() -> void:
	for b in _all_events():
		match str(b.get("type")):
			"sfx":
				if not AudioLibrary.SFX.has(str(b.name)):
					warnings.append("Sound: no sfx '%s' (a plain beep stands in; known: %s)" % [b.name, ", ".join(AudioLibrary.SFX.keys())])
			"music":
				if b.get("action", "start") == "start" and not AudioLibrary.MUSIC.has(str(b.name)):
					warnings.append("Music: no '%s' (the happy loop stands in)" % b.name)
			"media":
				if b.get("action", "start") == "start" and MediaLibrary._find(str(b.name)) == "":
					warnings.append("Slide: '%s' not in media/ (a placeholder card shows)" % b.name)

## Rough length: dialogue at ~14 characters a second plus waits (TTS sets the real clock).
func _estimate() -> void:
	var secs := 0.0
	var lines := 0
	for b in _script.beats:
		match str(b.get("type")):
			"say":
				secs += maxf(0.8, str(b.text).length() / 14.0) + 0.35
				lines += 1
			"wait":
				secs += float(b.get("seconds", 0.0))
	sheet.append("Lines: %d   Dialogue + waits: ~%ds (TTS and moves set the real length)" % [lines, int(round(secs))])

## Every event: stand-alone beats and the directives on dialogue lines.
func _all_events() -> Array:
	var out := []
	for b in _script.beats:
		out.append(b)
		for d in b.get("directives", []):
			out.append(d)
	return out
