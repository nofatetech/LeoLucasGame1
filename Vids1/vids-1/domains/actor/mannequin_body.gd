# MannequinBody - the procedural body: capsules on pivots (hips, knees, shoulders, neck) in
# the role's colors, posed by code (walk cycle, sit, idle breathing, head look-at). No asset
# needed, so any machine renders a 3D episode; RiggedBody is the default when its model is
# in the repo. Front = +Z. The head kit (skin, hair, eyes, mouth) is shared with RiggedBody,
# so a role keeps its face whichever body plays it.
class_name MannequinBody
extends Node3D

const HIP_Y := 0.86           # hip joint height, standing
const THIGH := 0.42
const SHIN := 0.40
const HEAD_Y := 1.47          # neck pivot height
const STRIDE := 0.62          # metres per full walk cycle (two steps)
const HEAD_SPEED := 4.0       # head turn easing (1/s)

var _body: Node3D             # everything above the floor point; lowered when seated
var _torso: Node3D
var _head: Node3D
var _mouth: MeshInstance3D
var _arms := []               # [left, right] shoulder pivots
var _thighs := []             # [left, right] hip pivots
var _shins := []              # [left, right] knee pivots

func build(a: Actor3D) -> void:
	var data := a.data
	var shirt := mat(data.body_color, 0.75)
	var pants := mat(data.body_color.darkened(0.55), 0.85)
	var skin := mat(data.skin_color, 0.55)
	var dark := mat(Color(0.08, 0.05, 0.05), 0.5)

	_body = Node3D.new()
	add_child(_body)
	for side in [-1.0, 1.0]:
		var hip := pivot(_body, Vector3(side * 0.1, HIP_Y, 0))
		capsule(hip, 0.078, THIGH + 0.08, Vector3(0, -THIGH * 0.5, 0), pants)
		var knee := pivot(hip, Vector3(0, -THIGH, 0))
		capsule(knee, 0.068, SHIN + 0.06, Vector3(0, -SHIN * 0.5, 0), pants)
		box(knee, Vector3(0.11, 0.07, 0.24), Vector3(0, -SHIN - 0.025, 0.045), dark)
		_thighs.append(hip)
		_shins.append(knee)

	_torso = pivot(_body, Vector3(0, HIP_Y - 0.02, 0))
	capsule(_torso, 0.17, 0.62, Vector3(0, 0.3, 0), shirt, Vector3(1.0, 1.0, 0.62))

	for side in [-1.0, 1.0]:
		var shoulder := pivot(_body, Vector3(side * 0.22, 1.36, 0))
		capsule(shoulder, 0.05, 0.6, Vector3(0, -0.3, 0), shirt)
		sphere(shoulder, 0.05, Vector3(0, -0.64, 0.01), skin)
		_arms.append(shoulder)

	_head = pivot(_body, Vector3(0, HEAD_Y, 0))
	capsule(_head, 0.045, 0.12, Vector3(0, -0.02, 0), skin)   # neck
	_mouth = build_head(_head, data)

## Eye point, world space.
func head_position() -> Vector3:
	return _head.global_transform * Vector3(0, 0.12, 0.05)

func head_basis() -> Basis:
	return _head.global_basis

## Blend idle, walk cycle and sit pose into joint angles.
func pose(a: Actor3D, delta: float) -> void:
	var t := a._t
	var ph := a.phase()
	var cyc := a._walked / STRIDE * TAU
	var g := a._gait
	var s := smoothstep(0.0, 1.0, a._sit)
	var talk := a._mouth_open if a._speaking else 0.0
	_mouth.scale.y = lerpf(0.15, 1.0, a._mouth_open)

	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var swing := sin(cyc + (PI if i == 1 else 0.0))            # legs opposite
		var thigh := swing * deg_to_rad(26.0) * g
		var knee := maxf(0.0, -cos(cyc + (PI if i == 1 else 0.0))) * deg_to_rad(38.0) * g
		_thighs[i].rotation.x = lerpf(-thigh, deg_to_rad(-88.0), s)
		_shins[i].rotation.x = lerpf(knee, deg_to_rad(88.0), s)
		var arm := -swing * deg_to_rad(20.0) * g + sin(t * 0.9 + ph + i) * deg_to_rad(1.5)
		if i == 1:
			arm += deg_to_rad(-10.0) * talk
		_arms[i].rotation.x = lerpf(arm, deg_to_rad(-25.0), s)
		_arms[i].rotation.z = side * deg_to_rad(6.0)

	# Hips drop to the seat; a step bobs the body; idle breathes and shifts weight.
	var bob := absf(sin(cyc)) * 0.035 * g
	_body.position.y = lerpf(bob, -(HIP_Y - 0.5), s)
	_body.position.z = lerpf(0.0, -0.12, s)
	var breathe := sin(t * 1.6) * 0.012
	_torso.scale = Vector3(1.0, 1.0 + breathe, 1.0 + breathe * 0.6)
	_torso.rotation.x = lerpf(deg_to_rad(4.0) * g, deg_to_rad(-6.0), s)
	_body.rotation.z = sin(t * 0.5 + ph) * deg_to_rad(0.6) * (1.0 - g)

	var look := a.look_angles(_head.global_position + Vector3(0, 0.1, 0))
	var k := clampf(delta * HEAD_SPEED, 0.0, 1.0)
	_head.rotation.y = lerp_angle(_head.rotation.y, look.x, k)
	_head.rotation.x = lerp_angle(_head.rotation.x, look.y + talk * sin(t * 7.0) * 0.06, k)

# --- shared builders ---

## The role's head on `parent` (origin = neck pivot, front = +Z): skin, hair, eyes, mouth.
## Returns the mouth, which speech scales open and shut.
static func build_head(parent: Node3D, data: CharacterData) -> MeshInstance3D:
	var skin := mat(data.skin_color, 0.55)
	sphere(parent, 0.115, Vector3(0, 0.12, 0.01), skin, Vector3(0.92, 1.08, 1.0))
	if data.has_hair:
		sphere(parent, 0.122, Vector3(0, 0.155, -0.012), mat(data.hair_color, 0.9), Vector3(0.95, 0.85, 1.0))
	for side in [-1.0, 1.0]:
		sphere(parent, 0.016, Vector3(side * 0.04, 0.14, 0.1), mat(data.eye_color, 0.2))
	return box(parent, Vector3(0.05, 0.022, 0.02), Vector3(0, 0.07, 0.105), mat(Color(0.08, 0.05, 0.05), 0.5))

static func pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n

static func mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

static func mesh(parent: Node3D, m: Mesh, pos: Vector3, material: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = material
	mi.layers = Actor3D.LAYER
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	return mi

static func capsule(parent: Node3D, r: float, h: float, pos: Vector3, material: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = h
	return mesh(parent, m, pos, material, scl)

static func sphere(parent: Node3D, r: float, pos: Vector3, material: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	return mesh(parent, m, pos, material, scl)

static func box(parent: Node3D, size: Vector3, pos: Vector3, material: Material) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return mesh(parent, m, pos, material)
