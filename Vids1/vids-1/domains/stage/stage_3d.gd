# Stage3D - the 3D stage. Loads a set, puts the cast on their marks, owns the camera, and
# turns beat events into staging: blocking (walk, sit, turn, look) and who looks at whom.
# The Director stays the only owner of time; this node reacts to "at this beat, X happens"
# and answers "is X still moving?" for [wait: arrive]. See docs/plan-3d.md §2, §3, §8.
class_name Stage3D
extends Node3D

const SETS_DIR := "res://sets"
const WALK_SPEED := 1.25        # m/s, an unhurried indoor walk
const RUN_SPEED := 3.2
const TALK_DISTANCE := 0.95     # how close an actor stops when walking up to another actor
const SEAT_APPROACH := 0.5      # stand this far to the seat's side before sitting

var set_node: StageSet
var camera: ShotCamera          # the cinematographer: frames whichever shot is up
var editor: CutEditor           # the editor: decides when to cut and to what
var _actors := {}               # role id -> Actor3D
var _movers := {}               # prop name -> Mover (made the first time a prop is moved)
var _order := []                # role ids, first-speaker order
var _nav_map: RID
var _nav_region: RID
var _focus := ""                # role the master favours when the cast doesn't fit
var _speaker := ""              # who is talking now, and who talked before them:
var _prev_speaker := ""         # the pair a dialogue is between

## Build the stage. `roles`: role ids in first-speaker order; `datas`: role -> CharacterData;
## `places`: role -> mark for the opening positions (else the set's start_marks).
func build(set_id: String, roles: Array, datas: Dictionary, viewport: Vector2,
		places: Dictionary = {}) -> Dictionary:
	set_node = _load_set(set_id)
	add_child(set_node)
	_bake_nav()   # before actors join the set, so they aren't baked as obstacles
	_order = roles
	for i in roles.size():
		var a := Actor3D.new()
		a.name = "Actor_" + roles[i]
		a.data = datas[roles[i]]
		set_node.add_child(a)
		_actors[roles[i]] = a
	for i in roles.size():
		var mark_id: String = places.get(roles[i], "")
		if mark_id == "" and i < set_node.start_marks.size():
			mark_id = set_node.start_marks[i]
		_place(_actors[roles[i]], mark_id, i)
	for a in _actors.values():
		if not _is_seat(_actor_mark(a)):
			a.face_now(_conversation_yaw(a))
	for k in places:   # props named in the opening [place:] start there on frame one
		if not _actors.has(k) and mover(k) and set_node.mark(places[k]):
			var pm := set_node.mark(places[k])
			mover(k).place(pm.global_position, pm.global_rotation.y if absf(pm.global_rotation.y) > 0.01 else INF)
	camera = ShotCamera.new()
	camera.name = "ShotCamera"
	add_child(camera)
	camera.setup(self, viewport)
	camera.make_current()
	editor = CutEditor.new()
	editor.name = "CutEditor"
	editor.cam = camera
	editor.stage = self
	add_child(editor)
	if Actor3D._cmdline_value("--tier") == "previs":
		_previs()
	else:
		get_viewport().msaa_3d = Viewport.MSAA_4X   # clean edges on furniture and actors
	return _actors

# --- previs tier (render.sh --tier previs) ---

var _slate: Label               # previs: shot name + timecode, burnt in
var _clock := 0.0

## A fast draft for blocking and cut review: grey sets (actors keep their colors), no GI,
## fog, glow, SSAO or point/spot shadows, no MSAA, and a slate burnt in.
func _previs() -> void:
	var grey := StandardMaterial3D.new()
	grey.albedo_color = Color(0.62, 0.62, 0.6)
	grey.roughness = 1.0
	for n in set_node.find_children("*", "GeometryInstance3D", true, false):
		if not _is_actor_part(n):
			(n as GeometryInstance3D).material_override = grey
	for n in set_node.find_children("*", "WorldEnvironment", true, false):
		var env := ((n as WorldEnvironment).environment as Environment).duplicate() as Environment
		env.sdfgi_enabled = false
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = false
		env.glow_enabled = false
		env.volumetric_fog_enabled = false
		env.fog_enabled = false
		(n as WorldEnvironment).environment = env
	for n in set_node.find_children("*", "Light3D", true, false):
		if not n is DirectionalLight3D:
			(n as Light3D).shadow_enabled = false
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED   # (render.sh also halves the output size)
	var layer := CanvasLayer.new()
	layer.layer = 120
	_slate = Label.new()
	_slate.position = Vector2(12, 8)
	_slate.add_theme_font_size_override("font_size", 14)
	_slate.add_theme_color_override("font_color", Color(1, 0.9, 0.2))
	_slate.add_theme_color_override("font_outline_color", Color.BLACK)
	_slate.add_theme_constant_override("outline_size", 6)
	layer.add_child(_slate)
	add_child(layer)
	Log.info("Tier: previs (grey sets, no GI, slate)", "Stage3D")

func _is_actor_part(n: Node) -> bool:
	var p := n.get_parent()
	while p:
		if p is Actor3D:
			return true
		p = p.get_parent()
	return false

func _process(delta: float) -> void:
	# The video clock: frames since launch (the stage is built a couple of frames in).
	_clock = Engine.get_process_frames() * delta
	if _slate:
		var s := camera.shot
		var who := str(s.get("subject", ""))
		if str(s.get("other", "")) != "":
			who += "/" + str(s.other)
		_slate.text = "PREVIS  %02d:%05.2f   %s %s%s" % [int(_clock / 60.0), fmod(_clock, 60.0), s.kind, who,
			"   [manual]" if editor.manual else ""]

## A line starts: everyone else looks at the speaker; the speaker at whom they talk to.
## The editor then picks the shot. `beat` is the say beat (emote, text, scene).
func on_say(speaker: String, dur: float = 0.0, beat: Dictionary = {}) -> void:
	var s: Actor3D = _actors.get(speaker)
	if s == null:   # a voice-over: no one to look at; the editor only notes the scene and line
		editor.on_voiceover(str(beat.get("scene", "")))
		return
	_focus = speaker
	if speaker != _speaker:
		_prev_speaker = _speaker
		_speaker = speaker
	for a in _actors.values():
		if a != s:
			a.look_at_point(s.head_position())
	var p := partner(s)
	if p:
		s.look_at_point(p.head_position())
	editor.on_line(speaker, dur, str(beat.get("emote", "")), str(beat.get("text", "")),
		str(beat.get("scene", "")))

## A set cue: hand it to the set's root script, `func cue(verb: String, args: String)`
## (optionally a third `inline: bool`). Sets without one warn and skip, like unknown verbs.
func cue(verb: String, args: String, inline := false) -> void:
	if not set_node.has_method("cue"):
		Log.warning("Set '%s' has no cue(); skipped [%s: %s]" % [set_node.name, verb, args], "Stage3D")
		return
	if set_node.get_method_argument_count("cue") >= 3:
		set_node.call("cue", verb, args, inline)
	else:
		set_node.call("cue", verb, args)

## A camera directive: {type: shot|camera|lens|focus, ...} (aliases already resolved).
func camera_event(ev: Dictionary) -> void:
	match ev.type:
		"shot":
			editor.explicit({"kind": ev.kind, "subject": ev.get("subject", ""),
				"other": ev.get("other", "")}, ev.get("inline", false))
		"camera":
			if ev.move in ["manual", "auto"]:
				editor.set_manual(ev.move == "manual")
			elif ev.move == "setup":
				editor.explicit({"kind": "setup", "subject": ev.get("name", "")}, ev.get("inline", false))
			else:
				camera.move(ev.move, float(ev.get("amount", 0.0)))
		"lens": camera.set_lens(float(ev.mm))
		"focus": camera.set_focus(str(ev.get("subject", "")))

# --- what the camera crew asks the stage ---

func actor(role: String) -> Actor3D:
	return _actors.get(role)

func actors() -> Array:
	return _actors.values()

func role_of(a: Actor3D) -> String:
	for id in _actors:
		if _actors[id] == a:
			return id
	return ""

func focus_role() -> String:
	return _focus

## Whom `a` is in a scene with: the other half of the current exchange, else the nearest.
func partner(a: Actor3D) -> Actor3D:
	var role := role_of(a)
	if role == _speaker and _actors.has(_prev_speaker):
		return _actors[_prev_speaker]
	if role == _prev_speaker and _actors.has(_speaker):
		return _actors[_speaker]
	var nearest: Actor3D = null
	for o in _actors.values():
		if o != a and (nearest == null or o.global_position.distance_to(a.global_position) < nearest.global_position.distance_to(a.global_position)):
			nearest = o
	return nearest

func master_position() -> Vector3:
	return _master_position()

## A blocking event: {action, actor, target, pairs}. Actor/target are role ids or mark names.
func block(ev: Dictionary) -> void:
	var action: String = ev.get("action", "")
	if action == "place":
		for pair in ev.get("pairs", []):
			var pa: Actor3D = _actors.get(pair[0])
			var pm := mover(pair[0]) if pa == null else null
			if pm:
				var m := set_node.mark(pair[1])
				if m:
					pm.place(m.global_position, m.global_rotation.y if absf(m.global_rotation.y) > 0.01 else INF)
				else:
					Log.warning("Place: no mark '%s' for %s" % [pair[1], pair[0]], "Stage3D")
			if pa:
				_place(pa, pair[1], _order.find(pair[0]))
				if not _is_seat(pair[1]):
					pa.face_now(_conversation_yaw(pa))
		return
	if action == "move":
		_move(ev)
		return
	var a: Actor3D = _actors.get(ev.get("actor", ""))
	if a == null:
		Log.warning("Blocking: no actor '%s'" % ev.get("actor", ""), "Stage3D")
		return
	if action in ["walk", "run", "sit", "stand"]:
		_focus = ev.actor   # the eye follows movement
		editor.on_move()
	var target: String = ev.get("target", "")
	match action:
		"walk", "run": _go(a, target, RUN_SPEED if action == "run" else WALK_SPEED)
		"sit": _sit(a, target)
		"stand": a.stand_up(func(): a.turn_to(a.global_position + _dir_yaw(_conversation_yaw(a))))
		"turn": a.turn_to(_point_of(target, a))
		"look": a.look_at_point(_look_point(target, a))
		"anim":
			if not a.play_anim(target):
				Log.warning("Anim: no clip '%s' for %s (rigged bodies only)" % [target, ev.actor], "Stage3D")
		_: Log.warning("Blocking: unknown action '%s'" % action, "Stage3D")

# --- movers (props that drive: boxes, carts, vehicles) ---

## The Mover for a prop in the set's Props/ folder, or null if there's no such prop.
func mover(prop_name: String) -> Mover:
	if _movers.has(prop_name):
		return _movers[prop_name]
	var p := set_node.get_node_or_null("Props/" + prop_name) as Node3D
	if p == null:
		return null
	var m := Mover.new()
	m.setup(p)
	add_child(m)
	_movers[prop_name] = m
	return m

## [move: truck to dock_2 fast] / [move: truck along road 4]: {actor, target, via, speed}.
func _move(ev: Dictionary) -> void:
	var m := mover(str(ev.get("actor", "")))
	if m == null:
		Log.warning("Move: no prop '%s' in Props/" % ev.get("actor", ""), "Stage3D")
		return
	var target := str(ev.get("target", ""))
	var speed: float = ev.get("speed", 0.0)
	if speed <= 0.0:
		speed = Mover.SPEEDS.get(str(ev.get("pace", "")), Mover.SPEEDS.normal)
	if ev.get("via", "to") == "along":
		var path := set_node.get_node_or_null("Paths/" + target) as Path3D
		if path == null or path.curve == null:
			Log.warning("Move: no path '%s' in Paths/" % target, "Stage3D")
			return
		var pts := PackedVector3Array()
		for p in path.curve.get_baked_points():
			pts.append(path.global_transform * p)
		m.drive(pts, speed)
		return
	var goal: Variant = null
	if set_node.mark(target):
		goal = set_node.mark(target).global_position
	elif _actors.has(target):
		goal = _actors[target].global_position
	elif set_node.get_node_or_null("Props/" + target):
		goal = (set_node.get_node("Props/" + target) as Node3D).global_position
	if goal == null:
		Log.warning("Move: no mark, actor or prop '%s'" % target, "Stage3D")
		return
	m.drive(PackedVector3Array([goal]), speed)

## An actor or a mover (props are made movers on demand), for the camera.
func subject(name: String) -> Object:
	if _actors.has(name):
		return _actors[name]
	return mover(name)

## The first actor walking, or "" (the editor holds the master while someone walks).
func walking_role() -> String:
	for id in _actors:
		if _actors[id].is_walking():
			return id
	return ""

## Is this actor (or, with "", any actor) still moving?
func is_busy(role: String = "") -> bool:
	if role != "":
		var a: Actor3D = _actors.get(role)
		if a == null and _movers.has(role):
			return _movers[role].is_walking()
		return a != null and a.is_busy()
	for mv in _movers.values():
		if mv.is_walking():
			return true
	for a in _actors.values():
		if a.is_busy():
			return true
	return false

# --- blocking ---

func _go(a: Actor3D, target: String, speed: float) -> void:
	var other: Actor3D = _actors.get(target)
	var mark := set_node.mark(target)
	var goal: Vector3
	var on_arrive: Callable
	if other:   # walk up to where the other actor will be, and face them
		var there := other.rest_position()
		var d := a.global_position - there
		d.y = 0
		goal = there + d.normalized() * TALK_DISTANCE
		on_arrive = func(): a.turn_to(other.global_position)
	elif mark:
		if _is_seat(target):
			_sit(a, target)
			return
		goal = mark.global_position
		on_arrive = func(): _settle(a, mark)
	else:
		Log.warning("Blocking: no mark or actor '%s'" % target, "Stage3D")
		return
	a.set_meta("mark", target if mark else "")
	a.walk_path(_path(a.global_position, goal), speed, on_arrive)

## Walk to a seat mark's side, turn to its facing, slide in and sit.
func _sit(a: Actor3D, seat_id: String) -> void:
	var seat := set_node.mark(seat_id) if seat_id != "" else null
	if seat == null:
		seat = _nearest_seat(a.global_position)
	if seat == null:
		Log.warning("Blocking: no seat for %s" % a.name, "Stage3D")
		return
	var yaw := seat.global_rotation.y
	var side := seat.global_transform.basis.x.normalized() * SEAT_APPROACH
	var approach := seat.global_position + side
	if (seat.global_position - side).distance_to(a.global_position) < approach.distance_to(a.global_position):
		approach = seat.global_position - side   # come in from the nearer side
	a.set_meta("mark", String(seat.name))
	a.walk_path(_path(a.global_position, approach), WALK_SPEED,
		func(): a.sit_at(seat.global_position, yaw))

## On arrival at a mark: face the mark's direction if it has one, else the conversation.
func _settle(a: Actor3D, mark: Marker3D) -> void:
	if absf(mark.global_rotation.y) > 0.01:
		a.turn_to(mark.global_position + _dir_yaw(mark.global_rotation.y))
	else:
		a.turn_to(a.global_position + _dir_yaw(_conversation_yaw(a)))

func _point_of(target: String, a: Actor3D) -> Vector3:
	var other: Actor3D = _actors.get(target)
	if other:
		return other.global_position
	var mark := set_node.mark(target)
	if mark:
		return mark.global_position
	var prop := set_node.get_node_or_null("Props/" + target) as Node3D
	return prop.global_position if prop else a.global_position + a.global_transform.basis.z

func _look_point(target: String, a: Actor3D) -> Vector3:
	var other: Actor3D = _actors.get(target)
	if other:
		return other.head_position()
	if target == "camera":
		return camera.global_position
	var p := _point_of(target, a)
	return p + Vector3(0, 0.9, 0) if p.y < 0.5 else p

# --- marks & seats ---

## A seat is a Marker3D with metadata `seat = true` (its position is the floor point under
## the seat centre, its facing is the way a sitter faces).
func _is_seat(mark_id: String) -> bool:
	var m := set_node.mark(mark_id) if mark_id != "" else null
	return m != null and bool(m.get_meta("seat", false))

func _nearest_seat(from: Vector3) -> Marker3D:
	var best: Marker3D = null
	for id in set_node.mark_ids():
		if _is_seat(id):
			var m := set_node.mark(id)
			if best == null or m.global_position.distance_to(from) < best.global_position.distance_to(from):
				best = m
	return best

func _actor_mark(a: Actor3D) -> String:
	return str(a.get_meta("mark", ""))

# --- set ---

func _load_set(set_id: String) -> StageSet:
	var path := SETS_DIR.path_join(set_id).path_join("set.tscn")
	if set_id != "" and ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene == null:   # e.g. its fetched assets are missing (tools/fetch_assets.py)
			Log.error("Set '%s' failed to load (missing files?); using the void set" % set_id, "Stage3D")
			return _void_set()
		var s := scene.instantiate() as StageSet
		if s:
			Log.info("Set: %s" % set_id, "Stage3D")
			return s
		Log.warning("Set '%s' root is not a StageSet; using the void set" % set_id, "Stage3D")
	elif set_id != "":
		Log.warning("No set '%s' (%s); using the void set" % [set_id, path], "Stage3D")
	return _void_set()

## Placeholder set when none is given: grey floor, soft light. Any 3D episode renders,
## like a missing sound renders as a tone.
func _void_set() -> StageSet:
	var s := StageSet.new()
	s.name = "VoidSet"
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.16, 0.17, 0.2)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.5, 0.52, 0.58)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	s.add_child(env)
	var floor := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 30)
	floor.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.42, 0.43, 0.45)
	floor.material_override = fm
	s.add_child(floor)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	s.add_child(sun)
	return s

# --- navigation ---

## Bake a walkable floor from the set's meshes (furniture becomes obstacles). Done once at
## load, synchronously, so paths are the same on every render.
func _bake_nav() -> void:
	var nm := NavigationMesh.new()
	nm.cell_size = set_node.nav_cell_size
	nm.cell_height = set_node.nav_cell_size
	nm.agent_radius = snappedf(0.2, nm.cell_size) if nm.cell_size <= 0.2 else nm.cell_size   # a multiple of cell_size
	nm.agent_height = 1.6
	nm.agent_max_climb = 0.1
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_MESH_INSTANCES
	var src := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nm, src, set_node)
	NavigationServer3D.bake_from_source_geometry_data(nm, src)
	_nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(_nav_map, nm.cell_size)
	NavigationServer3D.map_set_cell_height(_nav_map, nm.cell_height)
	NavigationServer3D.map_set_active(_nav_map, true)
	_nav_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_map(_nav_region, _nav_map)
	NavigationServer3D.region_set_navigation_mesh(_nav_region, nm)
	NavigationServer3D.map_force_update(_nav_map)

func _exit_tree() -> void:
	if _nav_region.is_valid():
		NavigationServer3D.free_rid(_nav_region)
	if _nav_map.is_valid():
		NavigationServer3D.free_rid(_nav_map)

## Floor path between two points; a straight line when the navmesh has no answer
## (void set, or a mark placed off the walkable floor).
func _path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var p := NavigationServer3D.map_get_path(_nav_map, from, to, true)
	if p.size() < 2:
		return PackedVector3Array([to])
	p.remove_at(0)   # the actor is already at the start
	p[p.size() - 1] = Vector3(to.x, p[p.size() - 1].y, to.z)   # end exactly on the mark
	return p

# --- placement ---

func _place(a: Actor3D, mark_id: String, index: int) -> void:
	var mark := set_node.mark(mark_id) if mark_id != "" else null
	a.set_meta("mark", mark_id if mark else "")
	if mark and _is_seat(mark_id):
		var side := mark.global_transform.basis.x.normalized() * SEAT_APPROACH
		var exit := mark.global_position + side   # step out on the side facing into the room
		if (mark.global_position - side).length() < exit.length():
			exit = mark.global_position - side
		a.sit_now(mark.global_position, mark.global_rotation.y, exit)
	elif mark:
		a.global_position = mark.global_position
	else:   # no mark: a row across the set's origin
		var n := float(maxi(_order.size(), 1))
		a.position = Vector3((float(index) - (n - 1.0) * 0.5) * 1.1, 0, 0)

## Real blocking "cheats out": actors turn partly toward camera instead of fully profile to
## each other. Face halfway between the others and the master camera's side.
func _conversation_yaw(a: Actor3D) -> float:
	var centre := Vector3.ZERO
	var n := 0
	for o in _actors.values():
		if o != a:
			centre += o.global_position
			n += 1
	var to_cam := _master_position() - a.global_position
	to_cam.y = 0
	var dir := to_cam.normalized()
	if n > 0:
		var to_others: Vector3 = centre / float(n) - a.global_position
		to_others.y = 0
		dir += to_others.normalized()
	return atan2(dir.x, dir.z)

func _dir_yaw(yaw: float) -> Vector3:
	return Vector3(sin(yaw), 0, cos(yaw))

func _master_position() -> Vector3:
	var m := set_node.setup("master")
	return m.global_position if m else Vector3(0, 1.5, 6)
