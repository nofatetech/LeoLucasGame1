# ScriptParser - turns an episode .md into an EpisodeScript. Subset of docs/timeline-spec.md:
# frontmatter (episode/title/cast/stage/set), scene headers ("## Scene:" or screenplay-style
# "## INT. KITCHEN — NIGHT"), "> action" lines (reader-only), dialogue lines, and directives.
# Forward-compatible: unknown directives warn and are skipped, never fatal.
class_name ScriptParser
extends RefCounted

static func parse_file(path: String) -> EpisodeScript:
	if not FileAccess.file_exists(path):
		push_error("Episode not found: " + path)
		return EpisodeScript.new()
	return parse_text(FileAccess.get_file_as_string(path), path.get_base_dir())

## Data-driven episodes: fill {{…}} from the frontmatter's data:/vars: (ScriptTemplate).
## Episodes without placeholders pass through untouched.
static func _expand_data(text: String, base_dir: String, ep: EpisodeScript) -> String:
	if not text.contains("{{"):
		return text
	var data := {}
	var vars := {}
	var lines := text.split("\n")
	if lines.size() > 0 and lines[0].strip_edges() == "---":
		var i := 1
		while i < lines.size() and lines[i].strip_edges() != "---":
			var line := lines[i].strip_edges()
			if line.begins_with("data:"):
				var val := line.substr(5).strip_edges()
				if val.begins_with("{"):
					data = _parse_inline_map(val)
				elif val != "":   # data: orders.csv -> {{orders…}}
					var file := _unquote(val)
					data[file.get_file().get_basename()] = file
			elif line.begins_with("vars:"):
				vars = _parse_inline_map(line.substr(5))
			i += 1
	var t := ScriptTemplate.new()
	var out := t.expand(text, data, vars, base_dir)
	ep.data_errors = t.errors
	ep.data_summary = t.summary
	for e in t.errors:
		push_warning(e)
	return out

## Problems found while parsing (directives skipped, malformed verbs), for the prep check.
static var problems: Array = []

static func _warn(msg: String) -> void:
	push_warning(msg)
	problems.append(msg)

static func parse_text(text: String, base_dir := "res://episodes") -> EpisodeScript:
	problems = []
	var ep := EpisodeScript.new()
	text = _expand_data(text, base_dir, ep)
	var lines := text.split("\n")
	var i := 0

	# --- frontmatter ---
	if lines.size() > 0 and lines[0].strip_edges() == "---":
		i = 1
		while i < lines.size() and lines[i].strip_edges() != "---":
			_parse_front_line(lines[i], ep)
			i += 1
		i += 1   # skip closing ---

	# --- body ---
	var scene := ""
	var scene_mood := ""
	var scene_grade := ""
	while i < lines.size():
		var line := lines[i].strip_edges()
		i += 1
		if line == "":
			continue
		var heading := _scene_heading(line)
		if heading != "":
			var parsed := _parse_scene_header(heading)
			scene = parsed.name
			scene_mood = parsed.mood
			scene_grade = parsed.grade
			continue
		if line.begins_with("#") or line.begins_with(">"):
			continue                                  # heading / comment / action line
		var beats := []
		if line.begins_with("["):
			beats = _strip_directives(line).events    # directive-only line
		else:
			var colon := line.find(":")
			if colon > 0:
				beats = [_dialogue_beat(line, colon, ep)]
		for b in beats:                               # stamp scene context on every beat
			b["scene"] = scene
			b["scene_mood"] = scene_mood
			b["scene_grade"] = scene_grade
			ep.beats.append(b)
	ep.problems = problems.duplicate()
	return ep

# Text after a scene heading, or "" if the line isn't one. Accepts "## Scene: kitchen — night"
# and screenplay sluglines "## INT. KITCHEN — NIGHT", "## EXT. ...", "## INT./EXT. ...".
static func _scene_heading(line: String) -> String:
	if line.begins_with("## Scene:"):
		return line.substr(9)
	for p in ["## INT./EXT.", "## INT.", "## EXT."]:
		if line.begins_with(p):
			return line.substr(3)
	return ""

# "kitchen — night {mood: tense, grade: noir}" -> {name, mood, grade}.
# The {...} block is comma-separated `key: value` pairs (mood/grade today; light/lens later).
static func _parse_scene_header(s: String) -> Dictionary:
	s = s.strip_edges()
	var mood := ""
	var grade := ""
	var b := s.find("{")
	if b != -1:
		var e := s.find("}", b)
		if e != -1:
			for pair in s.substr(b + 1, e - b - 1).split(","):
				var c := pair.find(":")
				if c != -1:
					var k := pair.substr(0, c).strip_edges()
					var v := pair.substr(c + 1).strip_edges()
					match k:
						"mood": mood = v
						"grade": grade = v
			s = s.substr(0, b).strip_edges()
	return {"name": s, "mood": mood, "grade": grade}

static func _dialogue_beat(line: String, colon: int, ep: EpisodeScript) -> Dictionary:
	var alias := line.substr(0, colon).strip_edges()
	var rest := line.substr(colon + 1).strip_edges()
	# optional per-line language override: "leo@en: ..."
	var lang := ""
	var at := alias.find("@")
	if at != -1:
		lang = alias.substr(at + 1).strip_edges()
		alias = alias.substr(0, at).strip_edges()
	# inline directives on a dialogue line fire at the line's start (Point/Span).
	var stripped := _strip_directives(rest)
	rest = stripped.text
	var emote := ""
	if rest.begins_with("("):                          # optional (emote) prefix
		var close := rest.find(")")
		if close != -1:
			emote = rest.substr(1, close - 1).strip_edges()
			rest = rest.substr(close + 1).strip_edges()
	return {
		"type": "say", "speaker": ep.resolve(alias), "role": alias,
		"text": rest, "emote": emote, "lang": lang,
		"directives": stripped.events,
	}

# Pull every [verb: args] out of text, returning the cleaned text plus normalized events.
static func _strip_directives(text: String) -> Dictionary:
	var events := []
	var out := ""
	var j := 0
	while j < text.length():
		if text[j] == "[":
			var k := text.find("]", j)
			if k == -1:
				out += text.substr(j)
				break
			var ev := _normalize(text.substr(j + 1, k - j - 1))
			if not ev.is_empty():
				events.append(ev)
			j = k + 1
		else:
			out += text[j]
			j += 1
	return {"text": out.strip_edges(), "events": events}

# Turn a raw directive body into a beat-shaped event, or {} if unknown.
static func _normalize(inner: String) -> Dictionary:
	var verb := inner
	var args := ""
	var c := inner.find(":")
	if c != -1:
		verb = inner.substr(0, c).strip_edges()
		args = inner.substr(c + 1).strip_edges()
	if verb in MOVE_VERBS:
		return _move(args)
	if verb in BLOCK_VERBS or verb == "block":
		return _blocking(verb, args)
	if verb == "wait" and args.begins_with("arrive"):   # [wait: arrive leo] / [wait: arrive]
		return {"type": "arrive", "actor": args.substr(6).strip_edges()}
	if verb in CAMERA_VERBS:
		return _camera(verb, args)
	if verb == "cue" or verb in SET_CUE_VERBS:
		return _cue(verb, args)
	var name := ""
	var action := ""
	var offset := 0.0
	for tok in args.split(" ", false):
		if tok.begins_with("+") or tok.begins_with("-"):
			offset = float(tok)
		elif tok == "start" or tok == "stop":
			action = tok
		else:
			name = tok
	match verb:
		"wait": return {"type": "wait", "seconds": float(name)}
		"mood": return {"type": "mood", "name": name}
		"grade": return {"type": "grade", "name": name}
		"sfx": return {"type": "sfx", "name": name, "offset": offset}
		"ambience": return {"type": "ambience", "name": name, "action": action if action else "start"}
		"music": return {"type": "music", "name": name, "action": action if action else "start"}
		"slide", "media": return {"type": "media", "name": name, "action": action if action else "start"}
		_:
			_warn("Directive not yet supported, skipped: [%s]" % verb)
			return {}

# --- blocking (3D stage; docs/plan-3d.md §2) ---

const BLOCK_VERBS := ["place", "walk", "run", "sit", "stand", "turn", "look", "anim"]
const FILLER := ["to", "at", "on", "down", "up", "towards", "toward", "the", "into", "in"]

## Blocking directive -> {type:"block", action, actor, target} (actor/target are script
## aliases or mark names; the Director resolves aliases). Accepted shapes:
##   [walk: leo to door]  [walk: leo, door]  [run: leo to lucas]  [sit: lucas at chair]
##   [sit: lucas]  [stand: lucas]  [turn: leo to lucas]  [look: leo at fridge]
##   [anim: leo dance] [anim: lucas pickup]   (a clip from the animation library)
##   [place: leo at door, lucas at chair]           (opening positions, instant; props too)
##   [block: leo walks to door] / [block: lucas sits down]   (natural short form)
static func _blocking(verb: String, args: String) -> Dictionary:
	if verb == "place":
		var pairs := []
		for part in args.split(","):
			var w := _words(part)
			if w.size() >= 2:
				pairs.append([w[0], w[w.size() - 1]])
		return {"type": "block", "action": "place", "pairs": pairs}
	var words := _words(args)
	if verb == "block":
		if words.size() < 2:
			_warn("Blocking needs '<who> <verb> [target]': [block: %s]" % args)
			return {}
		var v: String = words[1]
		if v.ends_with("s") and v.substr(0, v.length() - 1) in BLOCK_VERBS:
			v = v.substr(0, v.length() - 1)
		if not v in BLOCK_VERBS:
			_warn("Blocking verb not yet supported, skipped: [block: %s]" % args)
			return {}
		verb = v
		words.remove_at(1)
	if words.is_empty():
		_warn("Blocking needs an actor: [%s]" % verb)
		return {}
	return {"type": "block", "action": verb, "actor": words[0],
		"target": words[words.size() - 1] if words.size() > 1 else ""}

# --- set cues (3D stage) ---

## Verbs that are shorthand for [cue: <verb> <args>]: the set implements them, not core.
const SET_CUE_VERBS := ["viz"]

## [cue: <verb> <args>] / [viz: <args>] -> {type:"cue", verb, args}. `args` stays raw (case and
## spacing kept): the set's own cue() parses it. Lets a set own its directives (a map
## diorama's bars and rings) with no set-specific code in core.
static func _cue(verb: String, args: String) -> Dictionary:
	if verb == "cue":
		var sp := args.find(" ")
		verb = args if sp == -1 else args.substr(0, sp)
		args = "" if sp == -1 else args.substr(sp + 1).strip_edges()
	if verb == "":
		_warn("Cue needs a verb: [cue: <verb> <args>]")
		return {}
	return {"type": "cue", "verb": verb.to_lower(), "args": args}

# --- camera (3D stage; docs/plan-3d.md §2, §5) ---

const CAMERA_VERBS := ["shot", "camera", "lens", "focus"]
const SHOT_KINDS := {
	"master": "master", "wide": "master", "establishing": "master",
	"two": "two", "two-shot": "two", "twoshot": "two",
	"medium": "medium", "single": "medium", "mcu": "medium",
	"close": "close", "closeup": "close", "close-up": "close", "cu": "close",
	"ots": "ots", "over": "ots", "insert": "insert", "cutaway": "insert", "setup": "setup",
	"track": "track", "tracking": "track", "follow": "follow", "pan": "pan",
	"pov": "pov", "first-person": "pov", "mount": "mount", "car-mount": "mount",
}
## Camera moves that are really shots on a subject ([camera: track leo] = [shot: track leo]).
const SUBJECT_MOVES := ["track", "follow", "pan", "pov", "mount"]
const SHOT_FILLER := ["over", "shoulder", "of", "shot", "with", "and", "from"]

## Camera directive -> event. Shapes:
##   [shot: wide] [shot: two] [shot: medium on leo] [shot: close on lucas]
##   [shot: ots leo over lucas] (leo's face over lucas's shoulder) [shot: insert cookie_jar]
##   [shot: setup window] / [camera: setup window]   (a Camera3D in the set's Setups/)
##   [camera: push-in 1.5] [camera: pull-out 2] [camera: shake 0.3] [camera: handheld]
##   [camera: track leo] (beside them, walking along) [camera: follow leo] (behind them)
##   [camera: pan leo] (turn on the spot to keep them) [camera: pov leo] (through their eyes)
##   [camera: manual] (the auto-editor stops cutting; shots hold until the next [shot:])
##   [camera: auto] (the auto-editor cuts again)
##   [lens: 35] (mm, until the next cut)   [focus: leo] (focus pull, until the next cut)
static func _camera(verb: String, args: String) -> Dictionary:
	var words := []
	for w in _words(args):
		if not w in SHOT_FILLER:
			words.append(w)
	match verb:
		"shot":
			if words.is_empty() or not SHOT_KINDS.has(words[0]):
				_warn("Shot kind not supported, skipped: [shot: %s]" % args)
				return {}
			return {"type": "shot", "kind": SHOT_KINDS[words[0]],
				"subject": words[1] if words.size() > 1 else "",
				"other": words[2] if words.size() > 2 else ""}
		"camera":
			if words.is_empty():
				return {}
			if words[0] in SUBJECT_MOVES:
				return {"type": "shot", "kind": words[0],
					"subject": words[1] if words.size() > 1 else "", "other": ""}
			var ev := {"type": "camera", "move": words[0], "amount": 0.0, "name": ""}
			if words.size() > 1:
				if words[1].is_valid_float():
					ev.amount = float(words[1])
				else:
					ev.name = words[1]
			return ev
		"lens":
			return {"type": "lens", "mm": float(args.to_lower().replace("mm", ""))}
		"focus":
			return {"type": "focus", "subject": words[0] if words.size() > 0 else ""}
	return {}

# --- movers (3D stage: props that drive) ---

const MOVE_VERBS := ["move", "drive"]
const PACES := ["slow", "walk", "normal", "fast", "run"]

## [move: truck to dock_2] [move: truck to dock_2 fast] [drive: truck along road 4]
## -> {type:"block", action:"move", actor, target, via:"to"|"along", pace, speed}
static func _move(args: String) -> Dictionary:
	var words := _words(args)
	var via := "along" if "along" in words else "to"
	words.erase("along")
	var pace := ""
	var speed := 0.0
	var rest := []
	for w in words:
		if w in PACES:
			pace = w
		elif w.is_valid_float():
			speed = float(w)
		else:
			rest.append(w)
	if rest.size() < 2:
		_warn("Move needs '<prop> to <mark>' or '<prop> along <path>': [move: %s]" % args)
		return {}
	return {"type": "block", "action": "move", "actor": rest[0], "target": rest[rest.size() - 1],
		"via": via, "pace": pace, "speed": speed}

## Lowercase words without commas or filler ("leo to the door" -> [leo, door]).
static func _words(text: String) -> Array:
	var out := []
	for w in text.replace(",", " ").split(" ", false):
		var lw := w.strip_edges().to_lower()
		if lw != "" and not lw in FILLER:
			out.append(lw)
	return out

static func _parse_front_line(raw: String, ep: EpisodeScript) -> void:
	var line := raw.strip_edges()
	var colon := line.find(":")
	if colon <= 0:
		return
	var key := line.substr(0, colon).strip_edges()
	var val := line.substr(colon + 1).strip_edges()
	match key:
		"episode": ep.episode = _unquote(val)
		"title": ep.title = _unquote(val)
		"language": ep.language = _unquote(val)
		"mood": ep.mood = _unquote(val)
		"style": ep.style = _unquote(val)
		"stage": ep.stage = _unquote(val).to_lower()
		"set": ep.set_id = _unquote(val)
		"cast": ep.cast = _parse_inline_map(val)
		"captions": ep.captions = _unquote(val).to_lower()
		"voices":   # voices: { narrator: en_US-lessac-high }
			for k in _parse_inline_map(val):
				ep.voices[k] = _unquote(str(_parse_inline_map(val)[k]))
		"voiceover":   # voiceover: narrator  /  voiceover: [narrator, host]
			for v in val.trim_prefix("[").trim_suffix("]").split(","):
				if v.strip_edges() != "":
					ep.voiceover.append(_unquote(v.strip_edges()))

static func _parse_inline_map(val: String) -> Dictionary:
	var out := {}
	val = val.strip_edges()
	if val.begins_with("{"): val = val.substr(1)
	if val.ends_with("}"): val = val.substr(0, val.length() - 1)
	for pair in val.split(","):
		var c := pair.find(":")
		if c != -1:
			out[pair.substr(0, c).strip_edges()] = pair.substr(c + 1).strip_edges()
	return out

static func _unquote(s: String) -> String:
	s = s.strip_edges()
	if s.length() >= 2 and (s.begins_with("\"") and s.ends_with("\"")):
		return s.substr(1, s.length() - 2)
	return s
