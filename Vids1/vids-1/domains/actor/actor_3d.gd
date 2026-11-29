# Actor3D - a cast member on the 3D stage. Same contract as the 2D Character, so the
# Director treats both alike: `data` (CharacterData: name, voice, colors), speak(wav),
# stop_speaking(). The role (CharacterData) is separate from the body (this node), so a
# role can be recast without touching the script. See docs/plan-3d.md §1 and §4.
#
# Body: a procedural mannequin built from the role's colors (no asset needed, CC0 by
# construction). Later a rigged .glb on the standard humanoid skeleton replaces it.
# Motion is deterministic: time comes from the accumulated (fixed, under Movie Maker) delta.
class_name Actor3D
extends Node3D

const HEIGHT := 1.62          # metres, feet to crown
const HEAD_Y := 1.47          # neck pivot height
const TURN_SPEED := 4.0       # head turn easing (1/s)

var data: CharacterData

var _wav: AudioStreamWAV
var _speaking := false
var _t := 0.0
var _mouth_open := 0.0
var _look_target := Vector3.ZERO
var _has_look := false

var _voice: AudioStreamPlayer
var _torso: Node3D
var _head: Node3D
var _mouth: MeshInstance3D
var _arm_l: Node3D
var _arm_r: Node3D

func _ready() -> void:
	if data == null:
		data = CharacterData.new()
	_voice = AudioStreamPlayer.new()
	_voice.name = "Voice"
	add_child(_voice)
	_build_body()

## Point of interest for the head (eyes), in world space.
func head_position() -> Vector3:
	return global_transform * Vector3(0, HEAD_Y + 0.1, 0)

## Turn the head toward a world point (eased; body stays put).
func look_at_point(p: Vector3) -> void:
	_look_target = p
	_has_look = true

## Turn the whole body to face a world point on the floor plane (instant; used at placement).
func face_point(p: Vector3) -> void:
	var flat := Vector3(p.x, global_position.y, p.z)
	if flat.distance_to(global_position) > 0.01:
		look_at(flat, Vector3.UP, true)   # +Z is the mannequin's front

func speak(wav: AudioStreamWAV) -> void:
	_wav = wav
	_speaking = true
	_voice.stream = wav
	_voice.play()

func stop_speaking() -> void:
	_speaking = false
	_voice.stop()

func _process(delta: float) -> void:
	_t += delta
	# Mouth from the clip's loudness, smoothed (same rule as the 2D Character).
	var target := 0.0
	if _speaking and _voice.playing and _wav != null:
		target = clampf(ClipAmplitude.rms_at(_wav, _voice.get_playback_position(), 0.045) / 0.3, 0.0, 1.0)
	_mouth_open = lerpf(_mouth_open, target, clampf(delta * 25.0, 0.0, 1.0))
	_mouth.scale.y = lerpf(0.15, 1.0, _mouth_open)

	# Idle: breathing + a slow weight shift. Talking adds small nods and arm beats.
	var breathe := sin(_t * 1.6) * 0.012
	_torso.scale = Vector3(1.0, 1.0 + breathe, 1.0 + breathe * 0.6)
	rotation_degrees.z = sin(_t * 0.5 + _phase()) * 0.6
	var talk := _mouth_open if _speaking else 0.0
	_arm_r.rotation_degrees.x = -8.0 * talk + sin(_t * 0.9 + _phase()) * 1.5
	_arm_l.rotation_degrees.x = sin(_t * 0.8 + _phase() + 1.0) * 1.5

	# Head: ease toward the look target (yaw + pitch, clamped like a real neck) + nods.
	var yaw := 0.0
	var pitch := 0.0
	if _has_look:
		var local := (global_transform.affine_inverse() * _look_target) - Vector3(0, HEAD_Y + 0.1, 0)
		yaw = clampf(atan2(local.x, local.z), deg_to_rad(-70), deg_to_rad(70))
		pitch = clampf(-atan2(local.y, Vector2(local.x, local.z).length()), deg_to_rad(-25), deg_to_rad(25))
	var k := clampf(delta * TURN_SPEED, 0.0, 1.0)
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

	for side in [-1.0, 1.0]:   # legs + shoes
		_capsule(self, 0.075, 0.82, Vector3(side * 0.1, 0.42, 0), pants)
		_box(self, Vector3(0.11, 0.07, 0.24), Vector3(side * 0.1, 0.035, 0.04), dark)

	_torso = Node3D.new()
	_torso.position = Vector3(0, 0.84, 0)
	add_child(_torso)
	_capsule(_torso, 0.17, 0.62, Vector3(0, 0.3, 0), shirt, Vector3(1.0, 1.0, 0.62))

	_arm_l = _arm(-1.0, shirt, skin)
	_arm_r = _arm(1.0, shirt, skin)

	_head = Node3D.new()
	_head.position = Vector3(0, HEAD_Y, 0)
	add_child(_head)
	_capsule(_head, 0.045, 0.12, Vector3(0, -0.02, 0), skin)                     # neck
	_sphere(_head, 0.115, Vector3(0, 0.12, 0.01), skin, Vector3(0.92, 1.08, 1.0)) # head
	if data.has_hair:
		_sphere(_head, 0.122, Vector3(0, 0.155, -0.012), hair, Vector3(0.95, 0.85, 1.0))
	for side in [-1.0, 1.0]:
		_sphere(_head, 0.016, Vector3(side * 0.04, 0.14, 0.1), _mat(data.eye_color, 0.2))
	_mouth = _box(_head, Vector3(0.05, 0.022, 0.02), Vector3(0, 0.07, 0.105), dark)

func _arm(side: float, shirt: Material, skin: Material) -> Node3D:
	var pivot := Node3D.new()   # shoulder
	pivot.position = Vector3(side * 0.22, 1.36, 0)
	pivot.rotation_degrees.z = side * 6.0
	add_child(pivot)
	_capsule(pivot, 0.05, 0.6, Vector3(0, -0.3, 0), shirt)
	_sphere(pivot, 0.05, Vector3(0, -0.64, 0.01), skin)
	return pivot

func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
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
