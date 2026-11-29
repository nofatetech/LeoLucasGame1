# ShotCamera - the cinematographer. One Camera3D that can become any shot of the coverage:
# master, two-shot, medium or close single, over-the-shoulder (OTS), insert on a prop, or a
# fixed set setup. A shot is a framing rule re-evaluated every frame from where the actors
# are now, so it keeps its subject framed as they move, like an operator following. A cut
# snaps to the new framing; within a shot the frame eases. Singles and OTS stay on the
# master's side of the line between the two actors (180° rule). See docs/plan-3d.md §5.
class_name ShotCamera
extends Camera3D

const SENSOR_H := 24.0         # mm (full frame): lens focal length -> vertical fov
const FRAME_MARGIN := 0.45     # metres of air around the cast in the master
const CAST_HEIGHT := 1.75      # what the master fits vertically (feet -> above head)
const SINGLE_ANGLE := 0.85     # rad (~49°) a single sits off the line toward the camera side
const EASE := {"master": 1.6, "two": 2.0, "track": 2.5, "follow": 2.5, "pan": 2.5}   # follow speed (1/s)
const EASE_DEFAULT := 3.0
## Shots that follow their source exactly every frame (no easing): a set's own Camera3D
## (animated by the set designer, who eases it there) and an actor's eyes.
const EXACT := ["setup", "pov"]
const POV_MM := 24.0           # first person: a wide, game-like view
const TRACK_MM := 35.0

## Lens and framing per shot size. h: frame height (m), w: minimum frame width (m, wins on
## vertical video), eye: how far the frame centre sits below the eyes.
const SIZES := {
	"two":    {"mm": 35.0, "h": 1.30, "w": 0.0,  "eye": 0.42},
	"medium": {"mm": 50.0, "h": 0.95, "w": 0.75, "eye": 0.30},
	"close":  {"mm": 85.0, "h": 0.48, "w": 0.42, "eye": 0.06},
	"ots":    {"mm": 45.0},
	"insert": {"mm": 50.0},
}

var shot := {"kind": "master"}
var stage: Stage3D

var _viewport := Vector2(1280, 720)
var _fwd := Vector3(0, -0.12, -1).normalized()   # the master's viewing direction
var _master_fov := 40.0
var _pos := Vector3.ZERO
var _target := Vector3.ZERO
var _anchor := Vector3.ZERO    # the subject point a push-in moves toward (their face)
var _fov := 40.0
var _focus_dist := 0.0
var _lens_mm := 0.0            # [lens: N] override until the next cut
var _focus_role := ""          # [focus: x] override until the next cut
var _move := {}                # {kind, start, dur}: push-in / pull-out over time
var _shake_start := -1.0
var _shake_amount := 0.0
var _handheld := false
var _t := 0.0
var _attrs := CameraAttributesPractical.new()
var _basis := Basis.IDENTITY   # exact shots (setup, pov) keep their source's full rotation
var _pan_from := Vector3.ZERO  # a pan turns on the spot it started from
var _hidden: Actor3D = null    # the POV actor (their own body is hidden)
var _travel := Vector3.ZERO    # track/follow: the subject's walking direction, kept when they stop

func setup(s: Stage3D, viewport: Vector2) -> void:
	stage = s
	_viewport = viewport
	var m := s.set_node.setup("master")
	if m:
		_fwd = -m.global_transform.basis.z
		_master_fov = m.fov
		near = m.near
		if m.attributes is CameraAttributesPractical:
			_attrs = m.attributes.duplicate()
	attributes = _attrs
	process_priority = 100   # after actors and set animation: frame where they are this frame
	cut_to({"kind": "master"})

## Snap to a new shot (a cut). Lens, focus and move overrides end at a cut, unless `keep`
## (the cut to the speaker carries the moves written on that same line onto the new shot).
func cut_to(s: Dictionary, keep := false) -> void:
	shot = s
	_pan_from = global_position
	_travel = Vector3.ZERO
	if _hidden:
		_hidden.visible = true
		_hidden = null
	if s.get("kind") == "pov":
		_hidden = stage.actor(str(s.get("subject", "")))
		if _hidden:
			_hidden.visible = false
	if keep:
		if not _move.is_empty():
			_move.start = _t
	else:
		_lens_mm = 0.0
		_focus_role = ""
		_move = {}
		_handheld = false
	var p := _pose()
	_pos = p.pos
	_target = p.target
	_anchor = p.get("anchor", p.target)
	_fov = p.fov
	_focus_dist = p.focus
	_basis = p.get("basis", Basis.IDENTITY)
	_apply()

## A camera move on the current shot: push-in, pull-out, shake, handheld.
func move(kind: String, amount: float) -> void:
	match kind:
		"push-in", "push", "pull-out", "pull":
			_move = {"kind": "in" if kind.begins_with("push") else "out",
				"start": _t, "dur": amount if amount > 0.0 else 2.0}
		"shake":
			_shake_start = _t
			_shake_amount = amount if amount > 0.0 else 0.3
		"handheld":
			_handheld = true
		_:
			Log.warning("Camera move not supported, skipped: %s" % kind, "ShotCamera")

func set_lens(mm: float) -> void:
	_lens_mm = mm

func set_focus(role: String) -> void:
	_focus_role = role

## Same framing? (cutting to the shot already on screen is a jump, not a cut)
func is_on(s: Dictionary) -> bool:
	return s.get("kind") == shot.get("kind") and s.get("subject", "") == shot.get("subject", "") \
		and s.get("other", "") == shot.get("other", "")

static func lens_fov(mm: float) -> float:
	return rad_to_deg(2.0 * atan(SENSOR_H * 0.5 / mm))

func _process(delta: float) -> void:
	if stage == null:
		return
	_t += delta
	var p := _pose()
	var k := 1.0 if shot.kind in EXACT or shot.kind == "mount" else clampf(delta * float(EASE.get(shot.kind, EASE_DEFAULT)), 0.0, 1.0)
	_basis = p.get("basis", Basis.IDENTITY)
	_pos = _pos.lerp(p.pos, k)
	_target = _target.lerp(p.target, k)
	_anchor = _anchor.lerp(p.get("anchor", p.target), k)
	_fov = lerpf(_fov, p.fov, k)
	_focus_dist = lerpf(_focus_dist, p.focus, k)
	_apply()

## Place the camera from the eased pose, then layer the moves on top.
func _apply() -> void:
	var pos := _pos
	var target := _target
	if not _move.is_empty():   # dolly toward the subject; they keep their place in frame
		var u := smoothstep(0.0, 1.0, clampf((_t - float(_move.start)) / float(_move.dur), 0.0, 1.0))
		var f := lerpf(1.0, 0.72 if _move.kind == "in" else 1.35, u)
		pos = _anchor + (pos - _anchor) * f
		target = _anchor + (target - _anchor) * f
	if shot.kind not in EXACT:
		pos = _clamp_to_set(pos)
	global_position = pos
	if shot.kind in EXACT and _move.is_empty():
		global_basis = _basis   # the source's own rotation, roll included
	elif pos.distance_to(target) > 0.01:
		look_at(target, Vector3.UP)
	fov = _fov
	# An insert is a pick-up shot of the prop alone: actors standing over it would block it.
	cull_mask = 0xFFFFF & ~Actor3D.LAYER if shot.kind == "insert" else 0xFFFFF
	if _handheld:   # slow operator sway (deterministic: from time, not random)
		rotate_object_local(Vector3.RIGHT, 0.004 * sin(_t * 1.3) + 0.002 * sin(_t * 3.1))
		rotate_object_local(Vector3.UP, 0.005 * sin(_t * 0.9 + 1.0) + 0.002 * sin(_t * 2.3))
	if _shake_start >= 0.0:
		var age := _t - _shake_start
		if age < 0.6:
			var a := _shake_amount * 0.05 * (1.0 - age / 0.6)
			rotate_object_local(Vector3.RIGHT, a * sin(_t * 47.0))
			rotate_object_local(Vector3.UP, a * sin(_t * 31.0 + 2.0))
		else:
			_shake_start = -1.0
	_apply_dof()

func _apply_dof() -> void:
	var kind: String = shot.kind
	var shallow: bool = kind in ["medium", "close", "ots", "insert", "follow", "mount"] or _focus_role != ""
	_attrs.dof_blur_far_enabled = shallow
	_attrs.dof_blur_near_enabled = kind == "ots"
	if shallow:
		var d := _focus_dist
		var fa: Actor3D = stage.actor(_focus_role)
		if fa:
			d = global_position.distance_to(fa.head_position())
		_attrs.dof_blur_far_distance = d + (0.6 if kind == "close" else 1.2)
		_attrs.dof_blur_far_transition = 2.5
		_attrs.dof_blur_near_distance = maxf(0.3, d * 0.45)
		_attrs.dof_blur_near_transition = 0.4
		_attrs.dof_blur_amount = 0.06

# --- framing rules: each returns {pos, target, fov, focus} ---

func _pose() -> Dictionary:
	var kind: String = shot.get("kind", "master")
	var a: Actor3D = stage.actor(str(shot.get("subject", "")))
	var b: Actor3D = stage.actor(str(shot.get("other", "")))
	if kind in ["track", "follow", "pan", "mount"]:   # these also work on movers (vehicles, boxes)
		var sub = stage.subject(str(shot.get("subject", "")))
		if sub:
			match kind:
				"track": return _track(sub)
				"follow": return _follow(sub)
				"mount": return _mount(sub)
				"pan":
					var chest: Vector3 = sub.head_position() - Vector3(0, 0.35, 0)
					return {"pos": _pan_from, "target": chest, "fov": _lens_or(_fov),
						"focus": _pan_from.distance_to(chest)}
	match kind:
		"medium", "close":
			if a:
				return _single(a, b if b else stage.partner(a), SIZES[kind])
		"two":
			var pair := []
			if a:
				pair.append(a)
				pair.append(b if b else stage.partner(a))
			else:
				pair = stage.actors().slice(0, 2)
			pair = pair.filter(func(x): return x != null)
			if not pair.is_empty():
				return _framed(pair, SIZES.two)
		"ots":
			if a:
				var fg: Actor3D = b if b else stage.partner(a)
				if fg:
					return _ots(a, fg)
				return _single(a, null, SIZES.medium)
		"insert":
			var prop := stage.set_node.get_node_or_null("Props/" + str(shot.get("subject", ""))) as Node3D
			if prop:
				return _insert(prop)
		"setup":
			var cam := stage.set_node.setup(str(shot.get("subject", "")))
			if cam:
				return {"pos": cam.global_position, "target": cam.global_position - cam.global_transform.basis.z,
					"fov": _lens_or(cam.fov), "focus": 3.0, "basis": cam.global_basis.orthonormalized()}
		"pov":
			if a:
				return _pov(a)
	return _master()

func _lens_or(default_fov: float) -> float:
	return lens_fov(_lens_mm) if _lens_mm > 0.0 else default_fov

func _hfov(vfov_deg: float) -> float:
	return 2.0 * atan(tan(deg_to_rad(vfov_deg) * 0.5) * _viewport.x / _viewport.y)

## The master: the set's master angle and lens, dollied so the whole cast fits with a margin.
## If that would leave the set, frame the actor in focus (moving, else last speaker).
func _master() -> Dictionary:
	var v := _lens_or(_master_fov)
	var p := _fit(stage.actors(), _fwd, v, CAST_HEIGHT + FRAME_MARGIN, CAST_HEIGHT * 0.5, FRAME_MARGIN)
	var limit: float = stage.set_node.max_camera_distance
	var f: Actor3D = stage.actor(stage.focus_role())
	if p.dist > limit and f:
		p = _fit([f], _fwd, v, CAST_HEIGHT + FRAME_MARGIN, CAST_HEIGHT * 0.5, FRAME_MARGIN)
	if p.dist > limit:
		p.pos = p.target - _fwd * limit
	return {"pos": p.pos, "target": p.target, "fov": v, "focus": p.dist}

## Two-shot: the master's direction, tighter (mid-thigh up).
func _framed(actors: Array, size: Dictionary) -> Dictionary:
	var v := _lens_or(lens_fov(size.mm))
	var eye := 0.0
	for x in actors:
		eye += x.head_position().y
	eye /= float(actors.size())
	var p := _fit(actors, _fwd, v, size.h, eye - float(size.eye), 0.3)
	return {"pos": p.pos, "target": p.target, "fov": v, "focus": p.dist}

## {pos, target, dist} framing these actors from direction `fwd` with a vertical fov.
func _fit(actors: Array, fwd: Vector3, vfov_deg: float, frame_h: float, centre_y: float, margin: float) -> Dictionary:
	var right := fwd.cross(Vector3.UP).normalized()
	var lo := -1.0
	var hi := 1.0
	var centre := Vector3.ZERO
	if not actors.is_empty():
		lo = INF
		hi = -INF
		for x in actors:
			var px: float = x.global_position.dot(right)
			lo = minf(lo, px)
			hi = maxf(hi, px)
			centre += x.global_position
		centre /= float(actors.size())
	var half_w := (hi - lo) * 0.5 + margin
	var vfov := deg_to_rad(vfov_deg)
	var dist := maxf(1.5, maxf(half_w / tan(_hfov(vfov_deg) * 0.5), frame_h * 0.5 / tan(vfov * 0.5)))
	var target := centre + right * ((lo + hi) * 0.5 - centre.dot(right))
	target.y = centre_y
	return {"pos": target - fwd * dist, "target": target, "dist": dist}

## A single on `a`, from just off the eyeline to `b` on the camera side of the line, with
## look room: the subject sits off centre, away from where they look. Near a wall, try
## other angles on the same side before giving up (squeezing the camera toward the line
## would put the partner's head in frame).
func _single(a: Actor3D, b: Actor3D, size: Dictionary) -> Dictionary:
	var v := _lens_or(lens_fov(size.mm))
	var eye := a.head_position()
	var vfov := deg_to_rad(v)
	var hfov := _hfov(v)
	var dist := maxf(size.h * 0.5 / tan(vfov * 0.5), size.w * 0.5 / tan(hfov * 0.5))
	var first := {}
	for angle in [SINGLE_ANGLE, SINGLE_ANGLE + 0.2, SINGLE_ANGLE - 0.2, SINGLE_ANGLE + 0.4, SINGLE_ANGLE - 0.4]:
		var dir := _toward_camera_side(a, b, angle)
		var target := Vector3(eye.x, eye.y - float(size.eye), eye.z)
		if b:
			var right := (-dir).cross(Vector3.UP).normalized()
			var side := signf((b.global_position - a.global_position).dot(right))
			target += right * side * dist * tan(hfov * 0.5) * 0.25
		var pos := target + dir * dist
		pos.y = eye.y - float(size.eye) * 0.35
		var pose := {"pos": pos, "target": target, "fov": v, "focus": dist,
			"anchor": Vector3(eye.x, eye.y - float(size.eye), eye.z)}
		if _inside(pos):
			return pose
		if first.is_empty():
			first = pose
	return first

## Tracking shot: the camera travels beside the actor on the master's side, a little ahead,
## framing them head to toe (35 mm) with room in the direction they walk.
func _track(a) -> Dictionary:
	var v := _lens_or(lens_fov(TRACK_MM))
	var f := _travel_dir(a)
	var side := f.rotated(Vector3.UP, PI * 0.5)
	if side.dot(stage.master_position() - a.global_position) < 0.0:
		side = -side
	var half := _half_size(a)   # half the framing height: ~1 m for a person, more for a truck
	var dist := half / tan(deg_to_rad(v) * 0.5)
	var target: Vector3 = a.global_position + Vector3(0, half * 0.9, 0) + f * 0.45
	var pos: Vector3 = a.global_position + side * dist + f * 0.9 + Vector3(0, half * 1.25, 0)
	return {"pos": pos, "target": target, "fov": v, "focus": dist}

## Following shot: behind the actor and over their shoulder, looking where they go.
func _follow(a) -> Dictionary:
	var v := _lens_or(lens_fov(TRACK_MM))
	var f := _travel_dir(a)
	var side := f.rotated(Vector3.UP, PI * 0.5)
	if side.dot(stage.master_position() - a.global_position) < 0.0:
		side = -side
	var eye_y: float = a.head_position().y - a.global_position.y
	var back := 2.2
	var up := 0.15
	if not a is Actor3D:   # a vehicle: from well behind it and above its roof
		var sz: Vector3 = a.size()
		back = maxf(sz.x, sz.z) * 0.5 + 7.0
		up = 1.8
	var pos: Vector3 = a.global_position - f * back + side * 0.45 + Vector3(0, eye_y + up, 0)
	var target: Vector3 = a.global_position + f * 2.5 + Vector3(0, eye_y - 0.25, 0)
	return {"pos": pos, "target": target, "fov": v, "focus": 2.2}

## Mounted on a mover (a car-mount): fixed to its side, near the front, looking ahead along
## it, so the vehicle fills one side of the frame and the road rushes past.
func _mount(m) -> Dictionary:
	var v := _lens_or(lens_fov(TRACK_MM))
	var b: Basis = m.global_basis
	var sz: Vector3 = m.size() if m.has_method("size") else Vector3(0.6, 1.7, 0.4)
	var half_w := maxf(sz.x, sz.z) * 0.5
	var side := b.x if b.x.dot(stage.master_position() - m.global_position) >= 0.0 else -b.x
	var pos: Vector3 = m.global_position + side * (half_w * 0.55 + 0.5) - b.z * half_w * 0.6 \
		+ Vector3(0, sz.y * 0.75, 0)
	var target: Vector3 = m.global_position + b.z * (half_w + 6.0) + Vector3(0, sz.y * 0.45, 0)
	return {"pos": pos, "target": target, "fov": v, "focus": 3.0}

## Half the framing height for a subject: ~1 m for a person, half a vehicle's height + air.
func _half_size(a) -> float:
	if a is Actor3D:
		return 1.05
	var sz: Vector3 = a.size()
	return maxf(1.05, maxf(sz.y, maxf(sz.x, sz.z) * 0.5) * 0.75)

## First person: the camera is the actor's eyes (their head's turn and the walk's bob come
## with it); their own body is hidden while it is up.
func _pov(a: Actor3D) -> Dictionary:
	var v := _lens_or(lens_fov(POV_MM))
	var head := a.head_basis()
	var b := head.rotated(head.y.normalized(), PI)   # the head looks along +Z, a camera along -Z
	var eye := a.head_position()
	return {"pos": eye, "target": eye - b.z * 3.0, "fov": v, "focus": 3.0, "basis": b.orthonormalized()}

## Where the subject walks; once they stop (and turn to talk), the camera keeps the line
## it was travelling on instead of swinging round with their body.
func _travel_dir(a) -> Vector3:
	if a.is_walking() or _travel == Vector3.ZERO:
		_travel = _facing(a)
	return _travel

## The actor's floor facing (front = +Z).
func _facing(a) -> Vector3:
	var f: Vector3 = a.global_basis.z
	f.y = 0
	return f.normalized() if f.length() > 0.01 else Vector3.BACK

## Over `fg`'s shoulder (camera side) onto `a`'s face.
func _ots(a: Actor3D, fg: Actor3D) -> Dictionary:
	var v := _lens_or(lens_fov(SIZES.ots.mm))
	var ah := a.head_position()
	var fh := fg.head_position()
	var axis := ah - fh
	axis.y = 0
	axis = axis.normalized()
	var side := _toward_camera_side(fg, a, PI * 0.5)   # perpendicular, toward the camera
	var pos := fh - axis * 0.55 + side * 0.42 + Vector3(0, 0.06, 0)
	var target := ah + Vector3(0, -0.12, 0) - side * 0.12
	return {"pos": pos, "target": target, "fov": v, "focus": pos.distance_to(ah)}

## Insert: look steeply down at a prop from the master's side, framed by its bounds.
func _insert(prop: Node3D) -> Dictionary:
	var v := _lens_or(lens_fov(SIZES.insert.mm))
	var box := _bounds(prop)
	var c := box.get_center()
	var size := maxf(box.size.length() * 1.4, 0.3)
	var flat := -_fwd
	flat.y = 0
	flat = flat.normalized()
	var dir := (flat * cos(1.0) + Vector3.UP * sin(1.0)).normalized()
	var dist := size * 0.5 / tan(minf(deg_to_rad(v), _hfov(v)) * 0.5)
	return {"pos": c + dir * dist, "target": c, "fov": v, "focus": dist}

## Unit floor direction from `a`, `angle` off the line a->b toward the master's side.
## Alone: toward the master camera.
func _toward_camera_side(a: Actor3D, b: Actor3D, angle: float) -> Vector3:
	var to_master := stage.master_position() - a.global_position
	to_master.y = 0
	if b == null or b == a:
		return to_master.normalized()
	var axis := b.global_position - a.global_position
	axis.y = 0
	if axis.length() < 0.01:
		return to_master.normalized()
	axis = axis.normalized()
	var d1 := axis.rotated(Vector3.UP, angle)
	var d2 := axis.rotated(Vector3.UP, -angle)
	return d1 if d1.dot(to_master) >= d2.dot(to_master) else d2

func _bounds(n: Node3D) -> AABB:
	var box := AABB(n.global_position, Vector3.ZERO)
	var first := true
	for c in n.find_children("*", "MeshInstance3D", true, false) + ([n] if n is MeshInstance3D else []):
		var mi := c as MeshInstance3D
		var b := mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box

func _inside(p: Vector3) -> bool:
	var b: AABB = stage.set_node.camera_bounds
	return b.size == Vector3.ZERO or b.grow(0.001).has_point(p)

func _clamp_to_set(p: Vector3) -> Vector3:
	var b: AABB = stage.set_node.camera_bounds
	if b.size == Vector3.ZERO:
		return p
	return p.clamp(b.position, b.end)
