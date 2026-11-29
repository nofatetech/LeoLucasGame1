# Stage3D - the 3D stage. Loads a set, puts the cast on their marks, owns the camera, and
# turns beat events into staging: blocking (walk, sit, turn, look) and who looks at whom.
# The Director stays the only owner of time; this node reacts to "at this beat, X happens"
# and answers "is X still moving?" for [wait: arrive]. See docs/plan-3d.md §2, §3, §8.
class_name Stage3D
extends Node3D

const SETS_DIR := "res://sets"
const FRAME_MARGIN := 0.45      # metres of air around the cast in the master shot
const CAST_HEIGHT := 1.75       # what the master must fit vertically (feet → above head)
const WALK_SPEED := 1.25        # m/s, an unhurried indoor walk
const RUN_SPEED := 3.2
const TALK_DISTANCE := 0.95     # how close an actor stops when walking up to another actor
const SEAT_APPROACH := 0.5      # stand this far to the seat's side before sitting
const CAMERA_EASE := 1.6        # how quickly the master follows the cast (1/s)

var set_node: StageSet
var camera: Camera3D
var _actors := {}               # role id -> Actor3D
var _order := []                # role ids, first-speaker order
var _nav_map: RID
var _nav_region: RID
var _viewport := Vector2(1280, 720)
var _cam_fwd := Vector3.FORWARD
var _cam_pos := Vector3.ZERO
var _cam_target := Vector3.ZERO
var _focus := ""                # role the master favours when the cast doesn't fit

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
	camera = Camera3D.new()
	camera.name = "ShotCamera"
	add_child(camera)
	_setup_camera(viewport)
	camera.make_current()
	get_viewport().msaa_3d = Viewport.MSAA_4X   # clean edges on furniture and actors
	return _actors

## A line starts: everyone else looks at the speaker; the speaker at the nearest listener.
func on_say(speaker: String) -> void:
	var s: Actor3D = _actors.get(speaker)
	if s == null:
		return
	_focus = speaker
	var nearest: Actor3D = null
	for id in _actors:
		var a: Actor3D = _actors[id]
		if a == s:
			continue
		a.look_at_point(s.head_position())
		if nearest == null or a.global_position.distance_to(s.global_position) < nearest.global_position.distance_to(s.global_position):
			nearest = a
	if nearest:
		s.look_at_point(nearest.head_position())

## A blocking event: {action, actor, target, pairs}. Actor/target are role ids or mark names.
func block(ev: Dictionary) -> void:
	var action: String = ev.get("action", "")
	if action == "place":
		for pair in ev.get("pairs", []):
			var pa: Actor3D = _actors.get(pair[0])
			if pa:
				_place(pa, pair[1], _order.find(pair[0]))
				if not _is_seat(pair[1]):
					pa.face_now(_conversation_yaw(pa))
		return
	var a: Actor3D = _actors.get(ev.get("actor", ""))
	if a == null:
		Log.warning("Blocking: no actor '%s'" % ev.get("actor", ""), "Stage3D")
		return
	if action in ["walk", "run", "sit", "stand"]:
		_focus = ev.actor   # the eye follows movement
	var target: String = ev.get("target", "")
	match action:
		"walk", "run": _go(a, target, RUN_SPEED if action == "run" else WALK_SPEED)
		"sit": _sit(a, target)
		"stand": a.stand_up(func(): a.turn_to(a.global_position + _dir_yaw(_conversation_yaw(a))))
		"turn": a.turn_to(_point_of(target, a))
		"look": a.look_at_point(_look_point(target, a))
		_: Log.warning("Blocking: unknown action '%s'" % action, "Stage3D")

## Is this actor (or, with "", any actor) still moving?
func is_busy(role: String = "") -> bool:
	if role != "":
		var a: Actor3D = _actors.get(role)
		return a != null and a.is_busy()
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
	if other:   # walk up to another actor and face them
		var d := a.global_position - other.global_position
		d.y = 0
		goal = other.global_position + d.normalized() * TALK_DISTANCE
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
		var s := (load(path) as PackedScene).instantiate() as StageSet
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
	nm.cell_size = 0.05
	nm.cell_height = 0.05
	nm.agent_radius = 0.2   # a multiple of cell_size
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

# --- camera ---

## The master: the set's `master` angle and lens, dollied in or out so the cast fits the
## frame with a margin (wide, square and vertical alike). It follows the cast as they move,
## eased like a camera operator, so a walk never leaves the frame.
func _setup_camera(viewport: Vector2) -> void:
	_viewport = viewport
	var m := set_node.setup("master")
	_cam_fwd = Vector3(0, -0.12, -1).normalized()
	camera.fov = 40.0   # vertical fov (keep height)
	if m:
		_cam_fwd = -m.global_transform.basis.z
		camera.fov = m.fov
		camera.attributes = m.attributes
		camera.near = m.near
	var pose := _master_pose()
	_cam_pos = pose[0]
	_cam_target = pose[1]
	camera.global_position = _cam_pos
	camera.look_at(_cam_target, Vector3.UP)

func _process(delta: float) -> void:
	if camera == null:
		return
	var pose := _master_pose()
	var k := clampf(delta * CAMERA_EASE, 0.0, 1.0)
	_cam_pos = _cam_pos.lerp(pose[0], k)
	_cam_target = _cam_target.lerp(pose[1], k)
	camera.global_position = _cam_pos
	camera.look_at(_cam_target, Vector3.UP)

## [camera position, look target] that frames every actor where they stand now; if that
## would leave the set, the actor in focus (moving, else last speaker) instead.
func _master_pose() -> Array:
	var pose := _pose_for(_actors.values())
	var limit: float = set_node.max_camera_distance
	if pose[2] > limit and _actors.has(_focus):
		pose = _pose_for([_actors[_focus]])
	if pose[2] > limit:
		pose[0] = pose[1] - _cam_fwd * limit
	return pose

## [camera position, look target, distance] framing these actors.
func _pose_for(actors: Array) -> Array:
	var right := _cam_fwd.cross(Vector3.UP).normalized()
	var lo := -1.0
	var hi := 1.0
	var centre := Vector3.ZERO
	if not actors.is_empty():
		lo = INF
		hi = -INF
		for a in actors:
			var x: float = a.global_position.dot(right)
			lo = minf(lo, x)
			hi = maxf(hi, x)
			centre += a.global_position
		centre /= float(actors.size())
	var half_w := (hi - lo) * 0.5 + FRAME_MARGIN
	var half_h := CAST_HEIGHT * 0.5 + FRAME_MARGIN * 0.5
	var vfov := deg_to_rad(camera.fov)
	var hfov := 2.0 * atan(tan(vfov * 0.5) * _viewport.x / _viewport.y)
	var dist := maxf(1.5, maxf(half_w / tan(hfov * 0.5), half_h / tan(vfov * 0.5)))
	var target := centre + right * ((lo + hi) * 0.5 - centre.dot(right))
	target.y = CAST_HEIGHT * 0.5
	return [target - _cam_fwd * dist, target, dist]
