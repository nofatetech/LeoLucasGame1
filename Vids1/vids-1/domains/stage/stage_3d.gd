# Stage3D - the 3D stage. Loads a set, puts the cast on their marks, owns the camera, and
# turns beat events into staging (who looks at whom). The Director stays the only owner of
# time; this node just reacts to "at this beat, X happens". See docs/plan-3d.md §8.
#
# Slice 1: start marks, the set's `master` setup re-framed to fit the cast at any aspect,
# listeners look at the speaker, the speaker looks at the nearest listener.
class_name Stage3D
extends Node3D

const SETS_DIR := "res://sets"
const FRAME_MARGIN := 0.45      # metres of air around the cast in the master shot
const CAST_HEIGHT := 1.75       # what the master must fit vertically (feet → above head)

var set_node: StageSet
var camera: Camera3D
var _actors := {}               # role id -> Actor3D
var _order := []                # role ids, first-speaker order

## Build the stage. `roles` maps role id -> CharacterData, in first-speaker order.
## Returns role id -> Actor3D (the Director's cast).
func build(set_id: String, roles: Array, datas: Dictionary, viewport: Vector2) -> Dictionary:
	set_node = _load_set(set_id)
	add_child(set_node)
	_order = roles
	for i in roles.size():
		var a := Actor3D.new()
		a.name = "Actor_" + roles[i]
		a.data = datas[roles[i]]
		set_node.add_child(a)
		_actors[roles[i]] = a
		_place(a, i)
	_cheat_out()
	camera = Camera3D.new()
	camera.name = "ShotCamera"
	add_child(camera)
	_frame_master(viewport)
	camera.make_current()
	get_viewport().msaa_3d = Viewport.MSAA_4X   # clean edges on furniture and actors
	return _actors

## A line starts: everyone else looks at the speaker; the speaker at the nearest listener.
func on_say(speaker: String) -> void:
	var s: Actor3D = _actors.get(speaker)
	if s == null:
		return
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

## Placeholder set when none is given: grey floor, soft light, a master setup. Any 3D
## episode renders, like a missing sound renders as a tone.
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

# --- placement ---

func _place(a: Actor3D, index: int) -> void:
	var mark: Marker3D = null
	if index < set_node.start_marks.size():
		mark = set_node.mark(set_node.start_marks[index])
	if mark:
		a.global_transform = Transform3D(Basis(Vector3.UP, mark.global_rotation.y), mark.global_position)
	else:   # no mark: a row across the set's origin, facing the camera side (+Z)
		var n := float(maxi(_order.size(), 1))
		a.position = Vector3((float(index) - (n - 1.0) * 0.5) * 1.1, 0, 0)

## Real blocking "cheats out": actors turn partly toward camera instead of fully profile to
## each other. Face halfway between the partner and the master camera's side (+Z of set).
func _cheat_out() -> void:
	if _actors.size() < 2:
		return
	var centre := Vector3.ZERO
	for a in _actors.values():
		centre += a.global_position
	centre /= float(_actors.size())
	var cam_side := _master_position()
	for a in _actors.values():
		var to_centre: Vector3 = centre - a.global_position
		to_centre.y = 0
		var to_cam: Vector3 = cam_side - a.global_position
		to_cam.y = 0
		var dir: Vector3 = to_centre.normalized() + to_cam.normalized()
		if dir.length() > 0.01:
			a.face_point(a.global_position + dir)

func _master_position() -> Vector3:
	var m := set_node.setup("master")
	return m.global_position if m else Vector3(0, 1.5, 6)

# --- camera ---

## Keep the set's master angle (direction, lens) but dolly in or out so the whole cast fits
## the frame with a margin, for wide, square and vertical alike.
func _frame_master(viewport: Vector2) -> void:
	var m := set_node.setup("master")
	var fwd := Vector3(0, -0.12, -1).normalized()
	var fov := 40.0
	if m:
		fwd = -m.global_transform.basis.z
		fov = m.fov
		camera.attributes = m.attributes
		camera.near = m.near
	camera.fov = fov   # vertical fov (keep height)

	# Cast extent in the camera's horizontal axis.
	var right := fwd.cross(Vector3.UP).normalized()
	var lo := INF
	var hi := -INF
	var centre := Vector3.ZERO
	for a in _actors.values():
		var x: float = a.global_position.dot(right)
		lo = minf(lo, x)
		hi = maxf(hi, x)
		centre += a.global_position
	if _actors.is_empty():
		lo = -1.0
		hi = 1.0
	else:
		centre /= float(_actors.size())
	var half_w := (hi - lo) * 0.5 + FRAME_MARGIN
	var half_h := CAST_HEIGHT * 0.5 + FRAME_MARGIN * 0.5
	var vfov := deg_to_rad(fov)
	var hfov := 2.0 * atan(tan(vfov * 0.5) * viewport.x / viewport.y)
	var dist := maxf(1.5, maxf(half_w / tan(hfov * 0.5), half_h / tan(vfov * 0.5)))
	var target := Vector3(centre.x, CAST_HEIGHT * 0.5, centre.z)
	camera.global_position = target - fwd * dist
	camera.look_at(target, Vector3.UP)
