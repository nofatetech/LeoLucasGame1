# BlockyBody - a block figure (toy-brick style) on the same rig as RiggedBody: the Quaternius
# mannequin's skinned mesh is hidden and rigid boxes ride its bones (head, chest, hips, upper
# and lower arms, hands, thighs, shins, shoes). Everything RiggedBody does is inherited (clip
# choice, [anim:] aliases, crossfades, sit compensation, head look-at, frame-clock timing);
# only the dress step differs. A role is customized from its CharacterData: shirt (body_color),
# pants, skin, hair and shoe colors, long sleeves, a shirt picture, a face picture, a build
# (adult | kid) and accessories from KIT. The default face is a pixel face whose mouth opens
# with the voice. See docs/plan-3d.md "Blocky cast".
class_name BlockyBody
extends RiggedBody

const KID_SCALE := 0.62       # kid: ~1.1 m tall ...
const KID_HEAD := 1.35        # ... with a bigger head ...
const KID_LIMBS := 1.15       # ... and chunkier limbs
const FACE_PX := 16           # pixel face resolution
const FACE_SIZE := 0.26       # face picture width on the head front (m, unscaled)
const HEAD_CENTER := Vector3(0, 0.155, 0)     # head box center above the neck point
const HEAD_SIZE := Vector3(0.30, 0.28, 0.28)

## Body boxes in the mannequin's rest pose (T-pose, model space, front +Z, metres unscaled):
## [bone, center, size, color]. Right-side parts are mirrored from these left ones.
const PARTS := [
	["pelvis", Vector3(0, 0.95, -0.01), Vector3(0.36, 0.2, 0.22), "pants"],
	["spine_02", Vector3(0, 1.27, -0.01), Vector3(0.40, 0.46, 0.22), "shirt"],
	["upperarm_l", Vector3(0.335, 1.44, -0.065), Vector3(0.26, 0.13, 0.13), "shirt"],
	["lowerarm_l", Vector3(0.603, 1.44, -0.065), Vector3(0.274, 0.12, 0.12), "sleeve"],
	["hand_l", Vector3(0.80, 1.44, -0.065), Vector3(0.12, 0.10, 0.12), "skin"],
	["thigh_l", Vector3(0.095, 0.696, -0.005), Vector3(0.17, 0.33, 0.17), "pants"],
	["calf_l", Vector3(0.095, 0.316, -0.02), Vector3(0.15, 0.43, 0.16), "pants"],
	["foot_l", Vector3(0.095, 0.055, 0.055), Vector3(0.15, 0.11, 0.29), "shoes"],
]

## Accessories: name -> {color: "hair" | "shirt" | Color, boxes: [[at, center, size, (euler°)]]}.
## `at` is "head" (head-local: origin at the neck point, the head box is HEAD_CENTER/HEAD_SIZE)
## or a bone name (center in rest model space, like PARTS). accessory_colors overrides the color.
const KIT := {
	"cap": {"color": "shirt", "boxes": [
		["head", Vector3(0, 0.315, 0), Vector3(0.32, 0.05, 0.30)],
		["head", Vector3(0, 0.298, 0.19), Vector3(0.28, 0.02, 0.14)]]},
	"hard_hat": {"color": Color(0.95, 0.74, 0.1), "boxes": [
		["head", Vector3(0, 0.33, 0), Vector3(0.31, 0.09, 0.29)],
		["head", Vector3(0, 0.29, 0.0), Vector3(0.38, 0.02, 0.38)]]},
	"hair_short": {"color": "hair", "boxes": [
		["head", Vector3(0, 0.305, -0.005), Vector3(0.31, 0.03, 0.29)],
		["head", Vector3(0, 0.21, -0.148), Vector3(0.31, 0.17, 0.03)],
		["head", Vector3(-0.152, 0.245, -0.04), Vector3(0.02, 0.1, 0.21)],
		["head", Vector3(0.152, 0.245, -0.04), Vector3(0.02, 0.1, 0.21)],
		["head", Vector3(0, 0.275, 0.145), Vector3(0.31, 0.035, 0.02)]]},
	"hair_long": {"color": "hair", "boxes": [
		["head", Vector3(0, 0.305, -0.005), Vector3(0.32, 0.035, 0.30)],
		["head", Vector3(0, 0.11, -0.155), Vector3(0.33, 0.40, 0.04)],
		["head", Vector3(-0.16, 0.16, -0.03), Vector3(0.03, 0.28, 0.24)],
		["head", Vector3(0.16, 0.16, -0.03), Vector3(0.03, 0.28, 0.24)],
		["head", Vector3(0, 0.275, 0.145), Vector3(0.32, 0.035, 0.02)]]},
	"glasses": {"color": Color(0.07, 0.07, 0.09), "boxes": [
		["head", Vector3(0, 0.21, 0.147), Vector3(0.22, 0.014, 0.01)],
		["head", Vector3(-0.05, 0.15, 0.147), Vector3(0.09, 0.012, 0.01)],
		["head", Vector3(0.05, 0.15, 0.147), Vector3(0.09, 0.012, 0.01)],
		["head", Vector3(-0.095, 0.18, 0.147), Vector3(0.012, 0.07, 0.01)],
		["head", Vector3(0.095, 0.18, 0.147), Vector3(0.012, 0.07, 0.01)],
		["head", Vector3(-0.005, 0.18, 0.147), Vector3(0.012, 0.07, 0.01)],
		["head", Vector3(0.005, 0.18, 0.147), Vector3(0.012, 0.07, 0.01)],
		["head", Vector3(-0.152, 0.205, 0.06), Vector3(0.01, 0.012, 0.17)],
		["head", Vector3(0.152, 0.205, 0.06), Vector3(0.01, 0.012, 0.17)]]},
	"beard": {"color": "hair", "boxes": [
		["head", Vector3(0, 0.045, 0.12), Vector3(0.30, 0.075, 0.06)],
		["head", Vector3(-0.135, 0.11, 0.115), Vector3(0.04, 0.13, 0.06)],
		["head", Vector3(0.135, 0.11, 0.115), Vector3(0.04, 0.13, 0.06)]]},
	"apron": {"color": Color(0.92, 0.9, 0.84), "boxes": [
		["spine_02", Vector3(0, 1.26, 0.11), Vector3(0.28, 0.30, 0.02)],
		["pelvis", Vector3(0, 0.88, 0.11), Vector3(0.34, 0.34, 0.02)]]},
	"backpack": {"color": Color(0.5, 0.3, 0.16), "boxes": [
		["spine_02", Vector3(0, 1.26, -0.19), Vector3(0.30, 0.36, 0.14)],
		["spine_02", Vector3(-0.1, 1.30, 0.105), Vector3(0.05, 0.38, 0.012)],
		["spine_02", Vector3(0.1, 1.30, 0.105), Vector3(0.05, 0.38, 0.012)]]},
	"crown": {"color": Color(0.95, 0.75, 0.2), "boxes": [
		["head", Vector3(0, 0.33, 0), Vector3(0.30, 0.07, 0.28)],
		["head", Vector3(-0.13, 0.385, 0.12), Vector3(0.04, 0.05, 0.04)],
		["head", Vector3(0.13, 0.385, 0.12), Vector3(0.04, 0.05, 0.04)],
		["head", Vector3(-0.13, 0.385, -0.12), Vector3(0.04, 0.05, 0.04)],
		["head", Vector3(0.13, 0.385, -0.12), Vector3(0.04, 0.05, 0.04)],
		["head", Vector3(0, 0.39, 0.12), Vector3(0.045, 0.065, 0.04)]]},
	"horns": {"color": Color(0.42, 0.05, 0.05), "boxes": [
		["head", Vector3(-0.1, 0.32, 0.03), Vector3(0.06, 0.07, 0.06), Vector3(0, 0, 20)],
		["head", Vector3(0.1, 0.32, 0.03), Vector3(0.06, 0.07, 0.06), Vector3(0, 0, -20)],
		["head", Vector3(-0.125, 0.38, 0.035), Vector3(0.035, 0.07, 0.035), Vector3(0, 0, 35)],
		["head", Vector3(0.125, 0.38, 0.035), Vector3(0.035, 0.07, 0.035), Vector3(0, 0, -35)]]},
}

var _face: MeshInstance3D
var _faces := []              # [closed, half, open] face materials (one when face_texture is set)
var _mouth_state := -1
var _head_scale := 1.0

## Accessory names in `names` that KIT doesn't have.
static func unknown_accessories(names: Array) -> Array:
	return names.filter(func(n): return not KIT.has(String(n).to_lower()))

func head_position() -> Vector3:
	return _head.global_transform * ((HEAD_CENTER + Vector3(0, 0.02, 0.14)) * _head_scale)

func _scale_for(data: CharacterData) -> float:
	return SCALE * KID_SCALE / 0.92 if data.build == "kid" else SCALE

func _set_mouth(open: float) -> void:
	var state := 0 if open < 0.25 else (1 if open < 0.6 else 2)
	if _faces.size() > 1 and state != _mouth_state:
		_mouth_state = state
		_face.material_override = _faces[state]

func _dress(data: CharacterData) -> void:
	var kid := data.build == "kid"
	var limbs := KID_LIMBS if kid else 1.0
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).visible = false   # the mannequin's skin: blocks replace it
	var mats := {
		"shirt": MannequinBody.mat(data.body_color, 0.8),
		"pants": MannequinBody.mat(data.pants_color, 0.85),
		"skin": MannequinBody.mat(data.skin_color, 0.6),
		"shoes": MannequinBody.mat(data.shoe_color, 0.7),
	}
	mats["sleeve"] = mats.shirt if data.long_sleeves else mats.skin
	var attach := {}
	for p in PARTS:
		var right := (p[0] as String).ends_with("_l")
		for side in ([1.0, -1.0] if right else [1.0]):
			var bone: String = (p[0] as String).trim_suffix("_l") + ("_l" if side > 0 else "_r") if right else p[0]
			var size: Vector3 = p[2]
			if kid:   # thicker across the bone, same length along it
				size = Vector3(size.x * (1.0 if bone.contains("arm") or bone.contains("hand") else limbs),
					size.y * (limbs if bone.contains("arm") or bone.contains("hand") else 1.0), size.z * limbs)
			_rest_box(attach, bone, p[1] * Vector3(side, 1, 1), size, Vector3.ZERO, mats[p[3]])
	if data.shirt_texture:
		var t := data.shirt_texture
		var w := 0.32
		var h := minf(w * float(t.get_height()) / float(t.get_width()), 0.38)
		w = h * float(t.get_width()) / float(t.get_height())
		var q := QuadMesh.new()
		q.size = Vector2(w, h) * Vector2(limbs, 1)
		_rest_mesh(attach, "spine_02", q, Transform3D(Basis(), Vector3(0, 1.30, 0.101 * limbs + 0.001)), _decal(t))
	# Head: a box with the face on its front, turned by RiggedBody._place_head like any head.
	_head_scale = _scale * (KID_HEAD if kid else 1.0)
	var kit := Node3D.new()
	kit.name = "Blocks"
	kit.scale = Vector3.ONE * _head_scale
	_head.add_child(kit)
	MannequinBody.box(kit, HEAD_SIZE, HEAD_CENTER, mats.skin)
	if data.face_texture:
		_faces = [_decal(data.face_texture)]
	else:
		for state in 3:
			_faces.append(_decal(ImageTexture.create_from_image(_pixel_face(data, state)), true))
	var q := QuadMesh.new()
	q.size = Vector2(FACE_SIZE, FACE_SIZE)
	_face = MannequinBody.mesh(kit, q, HEAD_CENTER + Vector3(0, -0.005, HEAD_SIZE.z / 2 + 0.002), _faces[0])
	# Accessories (hair first, so hats and horns sit on it).
	var items: Array = data.accessories.map(func(n): return String(n).to_lower())
	if data.has_hair and not items.any(func(n): return n.begins_with("hair_")):
		items.push_front("hair_short")
	for n in items:
		if not KIT.has(n):
			push_warning("BlockyBody: %s has an unknown accessory '%s' (known: %s)" % [data.id, n, ", ".join(KIT.keys())])
			continue
		var item: Dictionary = KIT[n]
		var c = data.accessory_colors.get(n, item.color)
		var color: Color = data.hair_color if str(c) == "hair" else (data.body_color if str(c) == "shirt" else c)
		var m := MannequinBody.mat(color, 0.6)
		for b in item.boxes:
			var rot: Vector3 = b[3] if b.size() > 3 else Vector3.ZERO
			if b[0] == "head":
				var mi := MannequinBody.box(kit, b[2], b[1], m)
				mi.rotation_degrees = rot
			else:
				_rest_box(attach, b[0], b[1] * Vector3(limbs, 1, limbs), b[2], rot, m)

## A box that rides `bone`, placed where it sits in the rest pose.
func _rest_box(attach: Dictionary, bone: String, center: Vector3, size: Vector3, rot: Vector3, m: Material) -> void:
	var b := BoxMesh.new()
	b.size = size
	var turn := Basis.from_euler(rot * PI / 180.0)
	_rest_mesh(attach, bone, b, Transform3D(turn, center), m)

func _rest_mesh(attach: Dictionary, bone: String, mesh: Mesh, rest_xform: Transform3D, m: Material) -> void:
	var i := _skeleton.find_bone(bone)
	if i < 0:
		push_warning("BlockyBody: no bone '%s'" % bone)
		return
	if not attach.has(bone):
		var ba := BoneAttachment3D.new()
		ba.name = "On_" + bone
		ba.bone_name = bone
		_skeleton.add_child(ba)
		attach[bone] = ba
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.layers = Actor3D.LAYER
	mi.transform = _skeleton.get_bone_global_rest(i).affine_inverse() * rest_xform
	attach[bone].add_child(mi)

## A picture material for a quad: transparent pixels show what's behind.
static func _decal(t: Texture2D, pixel := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = t
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold = 0.5
	m.roughness = 0.6
	if pixel:
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return m

## The default face, 16×16: brows (hair color), eyes with a highlight, and a mouth that is
## closed (0), half open (1) or open (2).
static func _pixel_face(data: CharacterData, state: int) -> Image:
	var img := Image.create(FACE_PX, FACE_PX, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var dark := Color(0.12, 0.05, 0.05)
	var px := func(x0: int, y0: int, w: int, h: int, c: Color) -> void:
		img.fill_rect(Rect2i(x0, y0, w, h), c)
	if data.has_hair:
		px.call(3, 3, 4, 1, data.hair_color.darkened(0.2))
		px.call(9, 3, 4, 1, data.hair_color.darkened(0.2))
	for x in [4, 10]:
		px.call(x, 5, 2, 3, data.eye_color)
		px.call(x, 5, 1, 1, Color(1, 1, 1))
	match state:
		0:
			px.call(6, 11, 4, 1, dark)
			px.call(5, 10, 1, 1, dark)
			px.call(10, 10, 1, 1, dark)
		1:
			px.call(6, 10, 4, 2, dark)
		2:
			px.call(6, 10, 4, 3, dark)
			px.call(7, 12, 2, 1, Color(0.8, 0.3, 0.3))
	return img
