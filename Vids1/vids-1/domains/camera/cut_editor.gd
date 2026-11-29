# CutEditor - the editor. Decides which shot is on screen, line by line, with the rules real
# editors use for dialogue, and tells the ShotCamera when to cut:
#   - open each scene on the master (establishing);
#   - cut to the speaker on a new line: over the listener's shoulder at first, then closer
#     as the scene goes on, or straight to a close-up when the line is intense;
#   - hold every shot at least MIN_HOLD; never cut for a line shorter than MIN_LINE;
#   - on a long line, cut to the listener partway through (a reaction shot);
#   - go back to the master when someone moves (walk, sit, stand) and stay on it while
#     anyone is still walking when a line starts;
#   - [camera: manual] turns these rules off: explicit shots then hold until the next one
#     (a first-person or set-camera piece); [camera: auto] turns them back on.
#   - an explicit [shot:] wins: written on a line, for that line; on its own line, until
#     the next line starts. Then the rules take over again.
# Time is the frame clock (fixed fps), so the same script always cuts the same way.
class_name CutEditor
extends Node

const MIN_HOLD := 1.2          # seconds a shot stays up before the next cut
const MIN_LINE := 0.8          # lines shorter than this don't earn a cut
const REACTION_AFTER := 3.5    # lines longer than this get a reaction shot
const REACTION_AT := 0.55      # ...this far into the line
const CLOSE_AFTER := 3         # lines into a scene before singles go close
const INTENSE := ["angry", "annoyed", "shout", "shouting", "yell", "yelling", "furious",
	"whisper", "scared", "afraid", "crying", "sad", "shocked", "pleading"]

var cam: ShotCamera
var stage: Stage3D

var _t := 0.0
var _last_cut := -INF
var _pending := []             # [{at, shot, why}] cuts scheduled on the frame clock
var _lines := 0                # lines spoken in the current scene
var _scene := "\u0000"
var manual := false            # [camera: manual]: no automatic cuts at all
var _lock := ""                # "" | "inline" (explicit shot on the line about to start)
                               #    | "line" (that line is playing) | "until-line"

func _process(delta: float) -> void:
	_t += delta
	while not _pending.is_empty() and _t >= float(_pending[0].at):
		var p: Dictionary = _pending.pop_front()
		_cut(p.shot, p.why, p.get("keep", false))

## [camera: manual] / [camera: auto]. Back to auto, the rules resume on the next line.
func set_manual(on: bool) -> void:
	manual = on
	_pending.clear()
	if not on:
		_lock = ""

## An explicit [shot:] / [camera: setup]: cut now. `inline` (written on a dialogue line):
## hold it for that line; else hold it (through moves too) until the next line starts.
func explicit(s: Dictionary, inline: bool) -> void:
	_pending.clear()
	_cut(s, "script")
	_lock = "inline" if inline else "until-line"

## A line starts. `emote`/`text` decide how tight; `dur` whether it earns a reaction.
func on_line(speaker: String, dur: float, emote: String, text: String, scene: String) -> void:
	if scene != _scene:
		_scene = scene
		_lines = 0
		if _lock == "" and not manual:
			_cut({"kind": "master"}, "new scene")
	_lines += 1
	if manual:
		return
	_pending.clear()
	if _lock == "inline":
		_lock = "line"
		return
	_lock = ""
	var mover := stage.walking_role()
	if mover != "":
		_schedule({"kind": "master"}, "%s moving" % mover)
		return
	if _lines == 1 or dur < MIN_LINE:
		return   # the scene opens on the master; a quick line doesn't earn a cut
	var s := stage.actor(speaker)
	if s == null:
		return
	var listener := stage.partner(s)
	_schedule(_single(speaker, listener, emote, text), "speaker", true)
	if listener and dur > REACTION_AFTER:
		var at := _t + dur * REACTION_AT
		_pending.append({"at": maxf(at, _due() + MIN_HOLD),
			"shot": _single(stage.role_of(listener), s, "", ""), "why": "reaction"})

## A voice-over line: no cut (the picture stays on what it shows), but it counts as a line of
## the scene, so the next on-screen speaker gets a single rather than the opening master.
func on_voiceover(scene: String) -> void:
	if scene != _scene:
		_scene = scene
		_lines = 0
	_lines += 1

## Someone starts to move: back to the master, which follows the move.
func on_move() -> void:
	if _lock != "" or manual:
		return
	_pending.clear()
	_schedule({"kind": "master"}, "movement")

func _single(role: String, other: Actor3D, emote: String, text: String) -> Dictionary:
	var other_role := stage.role_of(other) if other else ""
	var tight := _lines > CLOSE_AFTER or emote.to_lower() in INTENSE or text.contains("!")
	if tight or other == null:
		return {"kind": "close" if tight else "medium", "subject": role, "other": other_role}
	return {"kind": "ots", "subject": role, "other": other_role}

func _schedule(s: Dictionary, why: String, keep := false) -> void:
	if cam.is_on(s):
		return
	_pending.append({"at": _due(), "shot": s, "why": why, "keep": keep})

## The earliest moment the next cut may happen (the current shot has held long enough).
func _due() -> float:
	return maxf(_t, _last_cut + MIN_HOLD)

func _cut(s: Dictionary, why: String, keep := false) -> void:
	if cam.is_on(s):
		return
	cam.cut_to(s, keep)
	_last_cut = _t
	var who := str(s.get("subject", ""))
	if s.get("other", "") != "":
		who += "/" + str(s.other)
	Log.info("Cut %6.2fs  %-6s %-12s (%s)" % [_t, s.kind, who, why], "Editor")
