# Actor3D - a cast member on the 3D stage. Same contract as the 2D Character, so the
# Director treats both alike: `data` (CharacterData: name, voice, colors), speak(wav),
# stop_speaking(). The role (CharacterData) is separate from the body (this node), so a
# role can be recast without touching the script. See docs/plan-3d.md §1 and §4.
#
# Staging (where the actor is, where they walk, sit and look) lives here; how they look and
# move their limbs is the body's job: RiggedBody (Quaternius mannequin + animation library,
# the default when actors/ual/ is in the repo), BlockyBody (block figure on the same rig) or
# MannequinBody (procedural, no asset). The role's CharacterData.body picks one; `--body
# mannequin|rigged|blocky` forces it for a render. All wear the role's colors.
#
# Motion is deterministic: everything advances from the frame delta, which Movie Maker fixes.
class_name Actor3D
extends Node3D

const TURN_SPEED := 6.0       # body yaw easing (1/s)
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
var body: Node3D              # RiggedBody or MannequinBody: build(actor), pose(actor, delta), head_position()

func _ready() -> void:
	if data == null:
		data = CharacterData.new()
	_voice = AudioStreamPlayer.new()
	_voice.name = "Voice"
	add_child(_voice)
	var want := _cmdline_value("--body")   # render.sh --body overrides the role's choice
	if want == "":
		want = data.body
	if want == "mannequin" or not RiggedBody.available():
		body = MannequinBody.new()
	elif want == "blocky":
		body = BlockyBody.new()
	else:
		body = RiggedBody.new()
	body.name = "Body"
	add_child(body)
	body.build(self)
	_yaw_target = rotation.y

# --- staging API (called by Stage3D) ---

## Eye point, world space.
func head_position() -> Vector3:
	return body.head_position()

## The head's world rotation (front = +Z): where the eyes point, for a first-person camera.
func head_basis() -> Basis:
	return body.head_basis()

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

## Play an animation clip ([anim: leo dance]); rigged bodies only. Holds until the actor
## moves or another clip is asked for; one-shot clips end on their last frame.
func play_anim(clip: String) -> bool:
	if body is RiggedBody:
		return body.play_custom(clip)
	return false

## [yaw, pitch] (radians, actor-local, clamped like a neck) from `from` toward the look target.
func look_angles(from: Vector3) -> Vector2:
	if not _has_look:
		return Vector2.ZERO
	var inv := global_transform.affine_inverse()
	var local := inv * _look_target - inv * from
	var yaw := clampf(atan2(local.x, local.z), deg_to_rad(-70), deg_to_rad(70))
	var pitch := clampf(-atan2(local.y, Vector2(local.x, local.z).length()), deg_to_rad(-25), deg_to_rad(25))
	if _gait > 0.5:   # walking: eyes on the path
		yaw *= 0.3
	return Vector2(yaw, pitch)

## Per-actor phase so two idle actors don't sway in lockstep (deterministic, from the id).
func phase() -> float:
	return float(hash(data.id) % 628) / 100.0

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
	body.pose(self, delta)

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

static func _cmdline_value(flag: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i != -1 and i + 1 < args.size() else ""
