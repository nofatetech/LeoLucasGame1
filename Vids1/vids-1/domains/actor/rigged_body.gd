# RiggedBody - a rigged, animated body: the Quaternius Universal Animation Library mannequin
# (CC0, actors/ual/) dressed in the role's colors, wearing the role's head (skin, hair, eyes,
# talking mouth; shared with MannequinBody). What the actor is doing picks the clip:
#   standing: Idle_Loop, or Idle_Talking_Loop while speaking
#   walking/running: Walk_Loop / Jog_Fwd_Loop, played at the speed the actor really moves
#   sitting down / seated / standing up: Sitting_Enter / Sitting_Idle_Loop (Talking) / Sitting_Exit
#   [anim: leo dance]: any clip in the library, until the actor moves or another [anim:] comes
# Clips crossfade. The head turns by code toward the look target, like MannequinBody's.
# All of it advances on the frame clock, so renders stay deterministic.
class_name RiggedBody
extends Node3D

const MODEL := "res://actors/ual/UAL1_Standard.glb"
const SCALE := 0.92           # 1.83 m mannequin -> ~1.68 m, close to the procedural cast
const WALK_SPEED := 0.975     # m/s the Walk_Loop clip covers at speed 1 (1.3 m in 1.33 s)
const JOG_SPEED := 3.0        # m/s Jog_Fwd_Loop reads right at
const RUN_FROM := 2.0         # actor speed (m/s) from which the jog clip is used
const SIT_CLIP := 1.3         # seconds Sitting_Enter / Sitting_Exit last
const BLEND := 0.25           # crossfade between clips (s)
const HEAD_SPEED := 4.0
const SEAT_SHIFT := 0.24      # how far back the clip moves the hips when sitting (m, unscaled)
const SEAT_HEIGHT := 0.5      # hip height in the seated clips (m, unscaled)

## Short names a script can use in [anim:] -> clip names.
const ALIASES := {
	"idle": "Idle_Loop", "talk": "Idle_Talking_Loop", "walk": "Walk_Loop", "jog": "Jog_Fwd_Loop",
	"run": "Jog_Fwd_Loop", "sprint": "Sprint_Loop", "dance": "Dance_Loop", "cheer": "Dance_Loop",
	"interact": "Interact", "use": "Interact", "pickup": "PickUp_Table", "pick": "PickUp_Table",
	"punch": "Punch_Cross", "jab": "Punch_Jab", "hit": "Hit_Chest", "fall": "Death01",
	"die": "Death01", "jump": "Jump_Start", "crouch": "Crouch_Idle_Loop", "kneel": "Fixing_Kneeling",
	"fix": "Fixing_Kneeling", "push": "Push_Loop", "roll": "Roll", "drive": "Driving_Loop",
	"wave": "Spell_Simple_Shoot", "point": "Spell_Simple_Shoot", "swim": "Swim_Idle_Loop",
}

var _model: Node3D
var _skeleton: Skeleton3D
var _player: AnimationPlayer
var _head: Node3D             # the role's head, placed on the Head bone every frame
var _mouth: MeshInstance3D
var _head_bone := -1
var _clip := ""
var _custom := ""             # an [anim:] clip holding until the actor moves
var _custom_done := false
var _sit_state := ""          # "" | "enter" | "seated" | "exit"
var _look := Vector2.ZERO
var _first := true            # the first pose snaps (a seated opening doesn't blend from idle)
var _scale := SCALE           # model scale (BlockyBody's kid build is smaller)

static func available() -> bool:
	return ResourceLoader.exists(MODEL)

## Would [anim: <name>] find a clip? (alias, clip name with or without _Loop, any case)
static func has_clip(name: String) -> bool:
	if not available():
		return false
	var model := (load(MODEL) as PackedScene).instantiate()
	var player := model.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var clip: String = ALIASES.get(name.to_lower(), name)
	var want := [clip.to_lower(), clip.trim_suffix("_Loop").to_lower()]
	var found := false
	for c in player.get_animation_list():
		if String(c).to_lower() in want:
			found = true
	model.free()
	return found

func build(a: Actor3D) -> void:
	_model = (load(MODEL) as PackedScene).instantiate() as Node3D
	_scale = _scale_for(a.data)
	_model.scale = Vector3.ONE * _scale
	add_child(_model)
	_skeleton = _model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	_player = _model.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	# Godot's importer loops clips named *_Loop and strips the suffix (Idle_Loop -> Idle);
	# _resolve() accepts either spelling.
	_player.animation_finished.connect(func(_n): _custom_done = true)
	_head_bone = _skeleton.find_bone("Head")
	_head = Node3D.new()
	_head.name = "RoleHead"
	add_child(_head)
	_dress(a.data)
	_play("Idle_Loop", 0.0)

func head_position() -> Vector3:
	return _head.global_transform * Vector3(0, 0.12, 0.05)

func head_basis() -> Basis:
	return _head.global_basis

## Play a library clip by alias or name (an [anim:] beat). Returns false if unknown.
func play_custom(name: String) -> bool:
	var clip := _resolve(ALIASES.get(name.to_lower(), name))
	if clip == "":
		return false
	_custom = clip
	_custom_done = false
	_play(clip, BLEND)
	return true

func pose(a: Actor3D, delta: float) -> void:
	_set_mouth(a._mouth_open)
	var walking := a._gait > 0.05 and a.is_walking()
	if walking or a._sit_goal > 0.0 or a._seated:
		_custom = ""   # moving or sitting ends a custom clip
	var clip := _clip
	var speed := 1.0
	var shift := 0.0          # hips' backward travel in the sit clip, compensated below
	if a._sit_goal > 0.5 or a._seated or a._sit > 0.001:
		var s := smoothstep(0.0, 1.0, a._sit)
		shift = SEAT_SHIFT * s
		if a._seated and absf(a._sit - a._sit_goal) <= 0.001:
			clip = "Sitting_Talking_Loop" if a._speaking else "Sitting_Idle_Loop"
		elif a._sit_goal > 0.5:
			clip = "Sitting_Enter"
			speed = SIT_CLIP / Actor3D.SIT_TIME
		else:
			clip = "Sitting_Exit"
			speed = SIT_CLIP / Actor3D.SIT_TIME
	elif walking:
		var run := a._speed >= RUN_FROM
		clip = "Jog_Fwd_Loop" if run else "Walk_Loop"
		speed = a._speed / (JOG_SPEED if run else WALK_SPEED)
	elif _custom != "" and not (_custom_done and not _loops(_custom)):
		clip = _custom
	else:
		_custom = ""
		clip = "Idle_Talking_Loop" if a._speaking else "Idle_Loop"
	if clip != _clip or _first:
		_play(clip, 0.0 if _first else BLEND)
		_first = false
	_player.speed_scale = speed
	# Sitting_Enter carries the hips back over the seat; the actor's origin is the seat point,
	# so pull the model forward by what the clip has moved back.
	_model.position.z = shift * _scale
	# A smaller build sits lower in the same clip: lift it to the seat height.
	_model.position.y = smoothstep(0.0, 1.0, a._sit) * SEAT_HEIGHT * (SCALE - _scale)
	_place_head(a, delta)

func _play(clip: String, blend: float) -> void:
	_clip = clip
	var c := _resolve(clip)
	if c != "":
		_player.play(c, blend)

## The library's name for a clip: as given, without its _Loop suffix, or case-insensitive.
func _resolve(clip: String) -> String:
	var bare := clip.trim_suffix("_Loop")
	for c in [clip, bare]:
		if _player.has_animation(c):
			return c
	for c in _player.get_animation_list():
		if String(c).to_lower() in [clip.to_lower(), bare.to_lower()]:
			return c
	return ""

func _loops(clip: String) -> bool:
	var c := _resolve(clip)
	return c != "" and _player.get_animation(c).loop_mode != Animation.LOOP_NONE

## Put the role's head on the Head bone (position from the animation, so it bobs, sits and
## dances with the body); its turn comes from the look target, eased like a neck.
func _place_head(a: Actor3D, delta: float) -> void:
	if _head_bone < 0:
		return
	var bone := _skeleton.global_transform * _skeleton.get_bone_global_pose(_head_bone)
	var neck := bone.origin - a.global_transform.basis.y * 0.07 * _scale
	var target := a.look_angles(neck + Vector3(0, 0.1, 0))
	var k := clampf(delta * HEAD_SPEED, 0.0, 1.0)
	_look.x = lerp_angle(_look.x, target.x, k)
	_look.y = lerp_angle(_look.y, target.y, k)
	var nod := (a._mouth_open if a._speaking else 0.0) * sin(a._t * 7.0) * 0.06
	_head.global_transform = Transform3D(
		a.global_transform.basis * Basis.from_euler(Vector3(_look.y + nod, _look.x, 0)), neck)

## Shrinks one bone after the animation pose is applied (the mannequin's own head, hidden
## inside the role's head).
class HeadShrink extends SkeletonModifier3D:
	var bone := -1
	func _process_modification() -> void:
		var sk := get_skeleton()
		if sk and bone >= 0:
			sk.set_bone_pose_scale(bone, Vector3.ONE * 0.55)

# --- the dress step: what the body looks like (BlockyBody overrides these three) ---

## Model scale for this role.
func _scale_for(_data: CharacterData) -> float:
	return SCALE

## Open the mouth 0..1 (speech amplitude).
func _set_mouth(open: float) -> void:
	_mouth.scale.y = lerpf(0.15, 1.0, open)

## Body in the role's colors (main surfaces the body color, joint bands a darker one) and the
## role's head, with the mannequin's own head shrunk inside it.
func _dress(data: CharacterData) -> void:
	var shrink := HeadShrink.new()
	shrink.bone = _head_bone
	_skeleton.add_child(shrink)
	_mouth = MannequinBody.build_head(_head, data)
	var main := MannequinBody.mat(data.body_color, 0.7)
	var joints := MannequinBody.mat(data.body_color.darkened(0.45), 0.8)
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		m.layers = Actor3D.LAYER
		for i in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(i)
			var is_joint := src != null and src.resource_name.to_lower().contains("joint")
			m.set_surface_override_material(i, joints if is_joint else main)
