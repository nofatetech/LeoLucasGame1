# StageSet - root script of a 3D set (sets/<id>/set.tscn). Production design lives in the
# scene; the Director only reads named things from three child folders:
#   Marks/   Marker3D  - where actors stand (position + facing). Names are script words: `fridge`.
#   Setups/  Camera3D  - named camera setups (`master`, ...). Coverage uses these first.
#   Props/   Node3D    - things actors interact with or the camera can insert on (optional).
#                        Any prop can be driven: [move: truck to dock_2] (see Mover).
#   Paths/   Path3D    - routes for [move: truck along <path>] (optional).
# Anything else in the scene (geometry, lights, WorldEnvironment) is free-form.
# A set can also take its own directives: give the root script (extending StageSet)
#   func cue(verb: String, args: String) -> void
# and the script's [cue: <verb> <args>] / [viz: <args>] beats reach it (args raw).
# See docs/plan-3d.md §3.
class_name StageSet
extends Node3D

## Marks the cast starts on, in first-speaker order (role 1 → first entry, ...).
@export var start_marks: PackedStringArray = []
## How far the master may pull back from its subject before it leaves the set (metres).
## When the whole cast doesn't fit within this, the master frames the actor in focus.
@export var max_camera_distance := 8.0
## Navigation grid size (m). Rooms: 0.05; big outdoor sets bake much faster at 0.1–0.2.
@export var nav_cell_size := 0.05
## The volume the camera may stand in (inside the walls). Empty = anywhere.
@export var camera_bounds := AABB()

func mark(id: String) -> Marker3D:
	return get_node_or_null("Marks/" + id) as Marker3D

func setup(id: String) -> Camera3D:
	return get_node_or_null("Setups/" + id) as Camera3D

func path(id: String) -> Path3D:
	return get_node_or_null("Paths/" + id) as Path3D

func mark_ids() -> Array:
	return _names("Marks")

func setup_ids() -> Array:
	return _names("Setups")

func _names(folder: String) -> Array:
	var out := []
	var f := get_node_or_null(folder)
	if f:
		for c in f.get_children():
			out.append(String(c.name))
	return out
