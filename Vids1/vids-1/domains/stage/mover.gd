# Mover - drives a set prop that isn't a person: a box, a cart, a truck, a forklift. The prop
# stays whatever the set designer made it (any Node3D under Props/, with its own scripts);
# this node only moves it, so a set needs no special setup to have movers.
#   [move: truck to dock_2]          straight to a mark (or another prop / actor)
#   [move: truck along road fast]    along a Path3D in the set's Paths/ folder
#   [place: truck at gate]           put it there now
#   [wait: arrive truck]             hold the clock until it stops
# It eases in and out (acceleration), turns its nose toward where it goes, and spins child
# nodes named wheel* by the distance covered. Front = +Z, unless the prop has
# `metadata/forward` = "-z" | "+x" | "-x". `metadata/accel` (m/s²) sets how hard it speeds up
# and brakes (default 1.6, a loaded truck; a chase car wants 6–8). For the camera it looks like an actor:
# global_position, global_basis (+Z = front), head_position(), is_walking().
class_name Mover
extends Node

const ACCEL := 1.6             # m/s² to speed up and slow down (default; metadata/accel overrides)
const TURN_SPEED := 3.0        # nose easing toward the travel direction (1/s)
const SPEEDS := {"slow": 1.2, "walk": 1.4, "normal": 3.0, "fast": 6.0, "run": 6.0}

var prop: Node3D
var _path := PackedVector3Array()
var _speed := 3.0              # cruise speed (m/s)
var _accel := ACCEL
var _v := 0.0                  # current speed
var _yaw_offset := 0.0         # prop yaw that makes its front face +Z
var _yaw := 0.0                # front's yaw (world)
var _wheels: Array = []
var _wheel_r := 0.3
var _top := 1.0                # bounds height above the origin (for head_position)

var global_position: Vector3:
	get: return prop.global_position
## Rotation with +Z = the prop's front, whatever way its model was built.
var global_basis: Basis:
	get: return Basis(Vector3.UP, _yaw)

func setup(p: Node3D) -> void:
	prop = p
	name = "Mover_" + p.name
	match str(p.get_meta("forward", "+z")):
		"-z": _yaw_offset = PI
		"+x": _yaw_offset = -PI * 0.5
		"-x": _yaw_offset = PI * 0.5
	_yaw = p.global_rotation.y - _yaw_offset
	_accel = maxf(0.1, float(p.get_meta("accel", ACCEL)))
	for w in p.find_children("wheel*", "Node3D", true, false):
		_wheels.append(w)
	var box := _bounds()
	_top = box.end.y - p.global_position.y
	if not _wheels.is_empty():
		_wheel_r = maxf(0.05, _bounds_of(_wheels[0]).size.y * 0.5)

## Drive through these points (world), at `speed` m/s cruise.
func drive(points: PackedVector3Array, speed: float) -> void:
	_path = points
	_speed = speed

func place(at: Vector3, yaw := INF) -> void:
	_path = PackedVector3Array()
	_v = 0.0
	prop.global_position = Vector3(at.x, prop.global_position.y if at.y == 0.0 else at.y, at.z)
	if yaw != INF:
		_yaw = yaw
		prop.global_rotation.y = _yaw + _yaw_offset

func is_walking() -> bool:
	return not _path.is_empty() or _v > 0.01

## Where the camera looks on it: the top-middle of its bounds.
func head_position() -> Vector3:
	return prop.global_position + Vector3(0, _top * 0.8, 0)

## Width/height/length of the prop (for camera mounts).
func size() -> Vector3:
	return _bounds().size

func _process(delta: float) -> void:
	if prop == null:
		return
	if _path.is_empty():
		_v = 0.0
		return
	var remaining := 0.0
	var at := prop.global_position
	for i in _path.size():
		var flat := Vector3(_path[i].x, at.y, _path[i].z)
		remaining += (flat - (at if i == 0 else Vector3(_path[i - 1].x, at.y, _path[i - 1].z))).length()
	# Speed up to cruise, and slow down in time to stop on the last point.
	var stop_speed := sqrt(2.0 * _accel * maxf(remaining, 0.0))
	_v = minf(minf(_v + _accel * delta, _speed), maxf(stop_speed, 0.15))
	var left := _v * delta
	var moved := 0.0
	while left > 0.0 and not _path.is_empty():
		var goal := Vector3(_path[0].x, prop.global_position.y, _path[0].z)
		var to := goal - prop.global_position
		var dist := to.length()
		if dist <= left:
			prop.global_position = goal
			left -= dist
			moved += dist
			_path.remove_at(0)
		else:
			prop.global_position += to / dist * left
			moved += left
			left = 0.0
		if dist > 0.01:
			var want := atan2(to.x, to.z)
			_yaw = lerp_angle(_yaw, want, clampf(delta * TURN_SPEED * maxf(_v, 0.5), 0.0, 1.0))
	prop.global_rotation.y = _yaw + _yaw_offset
	for w in _wheels:
		(w as Node3D).rotate_object_local(Vector3.RIGHT, moved / _wheel_r)
	if _path.is_empty():
		_v = 0.0

func _bounds() -> AABB:
	return _bounds_of(prop)

static func _bounds_of(n: Node3D) -> AABB:
	var box := AABB(n.global_position, Vector3.ZERO)
	var first := true
	var meshes: Array = n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		meshes.append(n)
	for c in meshes:
		var mi := c as MeshInstance3D
		var b := mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box
