# Actor3D - a cast member on the 3D stage. Same contract as the 2D Character, so the
# Director treats both alike: `data` (CharacterData: name, voice, colors), speak(wav),
# stop_speaking(). The role (CharacterData) is separate from the body (this node), so a
# role can be recast without touching the script. See docs/plan-3d.md §1 and §4.
#
# Body: a procedural mannequin (hips, knees, shoulders, neck) built from the role's colors;
# no asset needed. Later a rigged .glb on the standard humanoid skeleton replaces it behind
# the same methods (walk_path, sit_at, stand_up, turn_to, look_at_point).
#
# Motion is deterministic: everything advances from the frame delta, which Movie Maker fixes.
class_name Actor3D
extends Node3D

const HIP_Y := 0.86           # hip joint height, standing
const THIGH := 0.42
const SHIN := 0.40
const HEAD_Y := 1.47          # neck pivot height
const STRIDE := 0.62          # metres per full walk cycle (two steps)
const TURN_SPEED := 6.0       # body yaw easing (1/s)
const HEAD_SPEED := 4.0       # head turn easing (1/s)
const SIT_TIME := 0.9         # seconds to sit down / stand up
const LAYER := 2              # render layer of actor meshes (an insert shot can leave them out)

var data: CharacterData

# Speech
var _wav: AudioStreamWAV
var _speaking := false
var _mouth_open := 0.0
# Look (head)
var _look_target := Vector3.ZERO
var _has_look := false
# Locomotion
var _path := PackedVector3Array()
var _speed := 1.2
var _walked := 0.0            # distance along the current walk (drives the leg cycle)
var _gait := 0.0              # 0 standing still .. 1 full stride (eased in/out)
var _yaw_target := 0.0
var _on_arrive: Callable
# Sitting
var _sit := 0.0               # 0 standing .. 1 seated (pose blend)
var _sit_goal := 0.0
var _sit_from := Vector3.ZERO
var _sit_to := Vector3.ZERO
var _seated := false
var _t := 0.0

var _voice: AudioStreamPlayer
var _body: Node3D             # everything above the floor point; lowered when seated
var _torso: Node3D
var _head: Node3D
var _mouth: MeshInstance3D
var _arms := []               # [left, right] shoulder pivots
var _thighs := []             # [left, right] hip pivots
var _shins := []              # [left, right] knee pivots

func _ready() -> void:
	if data == null:
		data = CharacterData.new()
	_voice = AudioStreamPlayer.new()
	_voice.name = "Voice"
	add_child(_voice)
	_build_body()
	_yaw_target = rotation.y

# --- staging API (called by Stage3D) ---

## Eye point, world space.
func head_position() -> Vector3:
	return _head.global_transform * Vector3(0, 0.12, 0.05)

func look_at_point(p: Vector3) -> void:
	_look_target = p
	_has_look = true

## Turn the body to face a floor point (eased).
func turn_to(p: Vector3) -> void:
	var d := p - global_position
	if Vector2(d.x, d.z).length() > 0.01:
		_yaw_target = atan2(d.x, d.z)

## Face instantly (placement).
func face_now(yaw: float) -> void:
	rotation.y = yaw
	_yaw_target = yaw

## Walk (or run) along a floor path; `on_arrive` runs once at the end.
func walk_path(path: PackedVector3Array, speed: float, on_arrive: Callable = Callable()) -> void:
	if _seated or _sit_goal > 0.0:
		# Stand first, then go: real people don't slide off chairs.
		stand_up(func(): walk_path(path, speed, on_arrive))
		return
	_path = path
	_speed = speed
	_on_arrive = on_arrive

## Sit on a seat: slide from where the actor stands onto `seat` while the pose bends.
func sit_at(seat: Vector3, yaw: float) -> void:
	face_now(yaw)
	_sit_from = global_position
	_sit_to = seat
	_sit_goal = 1.0

## Seat instantly (placement on a seat mark). `exit` is where standing up steps to.
func sit_now(seat: Vector3, yaw: float, exit: Vector3) -> void:
	sit_at(seat, yaw)
	_sit_from = exit
	global_position = seat
	_sit = 1.0
	_seated = true

## Stand up, stepping back to where the actor came from (or forward off the seat).
func stand_up(then: Callable = Callable()) -> void:
	if not _seated and _sit_goal == 0.0:
		if then.is_valid():
			then.call()
		return
	_sit_goal = 0.0
	_on_arrive = then

## True while walking, sitting down or standing up ([wait: arrive] waits on this).
func is_busy() -> bool:
	return not _path.is_empty() or absf(_sit - _sit_goal) > 0.001

## Where the actor will stand once the current move ends (end of the walk, or the spot
## a stand-up steps out to), so others can walk up to where they will be.
func rest_position() -> Vector3:
	if not _path.is_empty():
		return _path[_path.size() - 1]
	if _sit_goal == 0.0 and _sit > 0.001:
		return _sit_from
	return global_position

## True while walking or running a path (not while sitting down or standing up).
func is_walking() -> bool:
	return not _path.is_empty()

func speak(wav: AudioStreamWAV) -> void:
	_wav = wav
	_speaking = true
	_voice.stream = wav
	_voice.play()

func stop_speaking() -> void:
	_speaking = false
	_voice.stop()

# --- per frame ---

func _process(delta: float) -> void:
	_t += delta
	_step_walk(delta)
	_step_sit(delta)
	rotation.y = lerp_angle(rotation.y, _yaw_target, clampf(delta * TURN_SPEED, 0.0, 1.0))
	_step_mouth(delta)
	_pose(delta)

func _step_walk(delta: float) -> void:
	var moving := not _path.is_empty()
	_gait = move_toward(_gait, 1.0 if moving else 0.0, delta * 4.0)
	if not moving:
		return
	var left := _speed * delta
	while left > 0.0 and not _path.is_empty():
		var goal := _path[0]
		goal.y = global_position.y
		var to := goal - global_position
		var dist := to.length()
		if dist <= left:
			global_position = goal
			left -= dist
			_walked += dist
			_path.remove_at(0)
		else:
			global_position += to / dist * left
			_walked += left
			left = 0.0
			_yaw_target = atan2(to.x, to.z)
	if _path.is_empty():
		_arrived()

func _step_sit(delta: float) -> void:
	if absf(_sit - _sit_goal) <= 0.001:
		return
	_sit = move_toward(_sit, _sit_goal, delta / SIT_TIME)
	var k := smoothstep(0.0, 1.0, _sit)
	global_position = _sit_from.lerp(_sit_to, k)
	if absf(_sit - _sit_goal) <= 0.001:
		_seated = _sit_goal > 0.5
		if not _seated:
			_arrived()

func _arrived() -> void:
	var cb := _on_arrive
	_on_arrive = Callable()
	if cb.is_valid():
		cb.call()

func _step_mouth(delta: float) -> void:
	var target := 0.0
	if _speaking and _voice.playing and _wav != null:
		target = clampf(ClipAmplitude.rms_at(_wav, _voice.get_playback_position(), 0.045) / 0.3, 0.0, 1.0)
	_mouth_open = lerpf(_mouth_open, target, clampf(delta * 25.0, 0.0, 1.0))
	_mouth.scale.y = lerpf(0.15, 1.0, _mouth_open)

## Blend idle, walk cycle and sit pose into joint angles.
func _pose(delta: float) -> void:
	var ph := _phase()
	var cyc := _walked / STRIDE * TAU
	var g := _gait
	var s := smoothstep(0.0, 1.0, _sit)
	var talk := _mouth_open if _speaking else 0.0

	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var swing := sin(cyc + (PI if i == 1 else 0.0))            # legs opposite
		var thigh := swing * deg_to_rad(26.0) * g
		var knee := maxf(0.0, -cos(cyc + (PI if i == 1 else 0.0))) * deg_to_rad(38.0) * g
		_thighs[i].rotation.x = lerpf(-thigh, deg_to_rad(-88.0), s)
		_shins[i].rotation.x = lerpf(knee, deg_to_rad(88.0), s)
		var arm := -swing * deg_to_rad(20.0) * g + sin(_t * 0.9 + ph + i) * deg_to_rad(1.5)
		if i == 1:
			arm += deg_to_rad(-10.0) * talk
		_arms[i].rotation.x = lerpf(arm, deg_to_rad(-25.0), s)
		_arms[i].rotation.z = side * deg_to_rad(6.0)

	# Hips drop to the seat; a step bobs the body; idle breathes and shifts weight.
	var bob := absf(sin(cyc)) * 0.035 * g
	_body.position.y = lerpf(bob, -(HIP_Y - 0.5), s)
	_body.position.z = lerpf(0.0, -0.12, s)
	var breathe := sin(_t * 1.6) * 0.012
	_torso.scale = Vector3(1.0, 1.0 + breathe, 1.0 + breathe * 0.6)
	_torso.rotation.x = lerpf(deg_to_rad(4.0) * g, deg_to_rad(-6.0), s)
	_body.rotation.z = sin(_t * 0.5 + ph) * deg_to_rad(0.6) * (1.0 - g)

	# Head: ease toward the look target (yaw + pitch clamped like a neck) + small nods.
	var yaw := 0.0
	var pitch := 0.0
	if _has_look:
		var local := global_transform.affine_inverse() * _look_target - Vector3(0, HEAD_Y + 0.1 + _body.position.y, 0)
		yaw = clampf(atan2(local.x, local.z), deg_to_rad(-70), deg_to_rad(70))
		pitch = clampf(-atan2(local.y, Vector2(local.x, local.z).length()), deg_to_rad(-25), deg_to_rad(25))
	if g > 0.5:   # walking: eyes on the path
		yaw *= 0.3
	var k := clampf(delta * HEAD_SPEED, 0.0, 1.0)
	_head.rotation.y = lerp_angle(_head.rotation.y, yaw, k)
	_head.rotation.x = lerp_angle(_head.rotation.x, pitch + talk * sin(_t * 7.0) * 0.06, k)

## Per-actor phase so two idle actors don't sway in lockstep (deterministic, from the id).
func _phase() -> float:
	return float(hash(data.id) % 628) / 100.0

# --- procedural mannequin (front = +Z) ---

func _build_body() -> void:
	var shirt := _mat(data.body_color, 0.75)
	var pants := _mat(data.body_color.darkened(0.55), 0.85)
	var skin := _mat(data.skin_color, 0.55)
	var hair := _mat(data.hair_color, 0.9)
	var dark := _mat(Color(0.08, 0.05, 0.05), 0.5)

	_body = Node3D.new()
	add_child(_body)
	for side in [-1.0, 1.0]:
		var hip := _pivot(_body, Vector3(side * 0.1, HIP_Y, 0))
		_capsule(hip, 0.078, THIGH + 0.08, Vector3(0, -THIGH * 0.5, 0), pants)
		var knee := _pivot(hip, Vector3(0, -THIGH, 0))
		_capsule(knee, 0.068, SHIN + 0.06, Vector3(0, -SHIN * 0.5, 0), pants)
		_box(knee, Vector3(0.11, 0.07, 0.24), Vector3(0, -SHIN - 0.025, 0.045), dark)
		_thighs.append(hip)
		_shins.append(knee)

	_torso = _pivot(_body, Vector3(0, HIP_Y - 0.02, 0))
	_capsule(_torso, 0.17, 0.62, Vector3(0, 0.3, 0), shirt, Vector3(1.0, 1.0, 0.62))

	for side in [-1.0, 1.0]:
		var shoulder := _pivot(_body, Vector3(side * 0.22, 1.36, 0))
		_capsule(shoulder, 0.05, 0.6, Vector3(0, -0.3, 0), shirt)
		_sphere(shoulder, 0.05, Vector3(0, -0.64, 0.01), skin)
		_arms.append(shoulder)

	_head = _pivot(_body, Vector3(0, HEAD_Y, 0))
	_capsule(_head, 0.045, 0.12, Vector3(0, -0.02, 0), skin)                     # neck
	_sphere(_head, 0.115, Vector3(0, 0.12, 0.01), skin, Vector3(0.92, 1.08, 1.0)) # head
	if data.has_hair:
		_sphere(_head, 0.122, Vector3(0, 0.155, -0.012), hair, Vector3(0.95, 0.85, 1.0))
	for side in [-1.0, 1.0]:
		_sphere(_head, 0.016, Vector3(side * 0.04, 0.14, 0.1), _mat(data.eye_color, 0.2))
	_mouth = _box(_head, Vector3(0.05, 0.022, 0.02), Vector3(0, 0.07, 0.105), dark)

func _pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n

func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.layers = LAYER
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	return mi

func _capsule(parent: Node3D, r: float, h: float, pos: Vector3, mat: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = h
	return _mesh(parent, m, pos, mat, scl)

func _sphere(parent: Node3D, r: float, pos: Vector3, mat: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	return _mesh(parent, m, pos, mat, scl)

func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mesh(parent, m, pos, mat)
