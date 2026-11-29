# loading_yard - set script. A StageSet (marks, setups, props, paths as usual) that also takes
# its own directives through set cues, so this set's on-screen counters and carrying live
# here, not in core:
#   [cue: counter Shipped today=38]     a counter in the top-right panel (counts up to it);
#                                       "On time=82%" keeps its unit; `[cue: counter off]` hides all
#   [cue: carry forklift crate]         the crate rides on the forklift (its Hold point)
#   [cue: carry truck crate]            ...or goes into the truck
#   [cue: drop crate]                   put it down where it is
# Everything advances on the frame clock, so renders stay deterministic.
extends StageSet

const COUNT_TIME := 0.8        # seconds a counter takes to count up to its new value

var _panel: VBoxContainer
var _rows := {}                # label -> {label: Label, from, to, t, unit}

func cue(verb: String, args: String) -> void:
	match verb:
		"counter": _counter(args)
		"carry":
			var w := args.split(" ", false)
			if w.size() >= 2:
				_carry(w[0], w[1])
		"drop": _drop(args.strip_edges())
		_: Log.warning("loading_yard: unknown cue '%s'" % verb, "Set")

# --- counters (top-right panel) ---

func _counter(args: String) -> void:
	if args.strip_edges() == "off":
		if _panel:
			_panel.get_parent().visible = false
		return
	var eq := args.rfind("=")
	if eq == -1:
		Log.warning("loading_yard: counter needs 'Label=value': %s" % args, "Set")
		return
	var label := args.substr(0, eq).strip_edges()
	var raw := args.substr(eq + 1).strip_edges()
	var unit := ""
	while raw != "" and not raw.is_valid_float():
		unit = raw.right(1) + unit
		raw = raw.left(raw.length() - 1)
	_ensure_panel()
	_panel.get_parent().visible = true
	if not _rows.has(label):
		var l := Label.new()
		l.add_theme_font_size_override("font_size", _font())
		l.add_theme_color_override("font_color", Color(1, 1, 1))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_panel.add_child(l)
		_rows[label] = {"label": l, "from": float(raw), "to": float(raw), "t": COUNT_TIME, "unit": unit}
	else:
		var r: Dictionary = _rows[label]
		r.from = _shown(r)
		r.to = float(raw)
		r.t = 0.0
		r.unit = unit
	_draw_row(label)

func _process(delta: float) -> void:
	for label in _rows:
		var r: Dictionary = _rows[label]
		if r.t < COUNT_TIME:
			r.t = minf(r.t + delta, COUNT_TIME)
			_draw_row(label)

func _shown(r: Dictionary) -> float:
	return lerpf(r.from, r.to, smoothstep(0.0, 1.0, r.t / COUNT_TIME))

func _draw_row(label: String) -> void:
	var r: Dictionary = _rows[label]
	var v := _shown(r)
	var whole := is_equal_approx(r.to, round(r.to))
	r.label.text = "%s   %s%s" % [label, str(int(round(v))) if whole else String.num(v, 1), r.unit]

func _ensure_panel() -> void:
	if _panel:
		return
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	var box := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.1, 0.72)
	style.set_corner_radius_all(10)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	box.add_theme_stylebox_override("panel", style)
	box.anchor_left = 1.0
	box.anchor_right = 1.0
	box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var vp := get_viewport().get_visible_rect().size
	box.offset_right = -vp.y * 0.03
	box.offset_top = vp.y * 0.03
	layer.add_child(box)
	_panel = VBoxContainer.new()
	box.add_child(_panel)

func _font() -> int:
	return int(get_viewport().get_visible_rect().size.y * 0.032)

# --- carrying ---

func _carry(carrier_name: String, load_name: String) -> void:
	var carrier := get_node_or_null("Props/" + carrier_name) as Node3D
	var item := get_node_or_null("Props/" + load_name) as Node3D
	if item == null:
		item = find_child(load_name, true, false) as Node3D
	if carrier == null or item == null:
		Log.warning("loading_yard: carry needs props '%s' and '%s'" % [carrier_name, load_name], "Set")
		return
	var hold := carrier.get_node_or_null("Hold") as Node3D
	var at := hold if hold else carrier
	var keep := item.global_basis
	item.get_parent().remove_child(item)
	at.add_child(item)
	item.position = Vector3.ZERO
	item.global_basis = keep

func _drop(load_name: String) -> void:
	var item := find_child(load_name, true, false) as Node3D
	if item == null:
		return
	var t := item.global_transform
	item.get_parent().remove_child(item)
	get_node("Props").add_child(item)
	t.origin.y = 0.0
	item.global_transform = t
