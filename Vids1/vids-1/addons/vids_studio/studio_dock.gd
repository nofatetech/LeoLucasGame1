# Studio dock - browse a Show's seasons/episodes and Check, Preview, Draft or Render them.
# Pure tooling: Check/Draft/Render run render.sh, the same CLI we use by hand, so the panel
# gets the prep check, previs tier, 3D renderer, override.cfg, MP4 transcode and loudness
# normalization without a second copy of any of it. UI is built in code (no fragile .tscn).
@tool
extends VBoxContainer

const MAIN_SCENE := "res://scenes/main.tscn"
const LOG := "res://output/.studio_render.log"   # render.sh's output for the running job

var _tree: Tree
var _status: Label
var _show: Show

var _render_pid: int = -1
var _render_target: EpisodeRef = null
var _render_label := ""          # "Render" / "Draft"
var _report: AcceptDialog         # call sheet / failure output
var _queue: Array = []
var _poll: Timer
var _ffmpeg_checked := false
var _ffmpeg_ok := false
var _new_menu: PopupMenu
var _template_paths: Array = []
var _media_dialog   # EditorFileDialog (lazy)
var _media_menu: PopupMenu
var _media_src := ""
var _media_presets: Array = []

const _VIDEO_IN := ["mp4", "mov", "mkv", "webm", "avi", "m4v", "ogv", "gif"]

func _enter_tree() -> void:
	_build_ui()
	_reload()

# --- UI ---

func _build_ui() -> void:
	custom_minimum_size = Vector2(300, 0)
	var header := HBoxContainer.new()
	add_child(header)
	var title := Label.new()
	title.text = "🎬 Studio"
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)
	_add_button(header, "Reload", _reload)

	_tree = Tree.new()
	_tree.hide_root = true
	_tree.size_flags_vertical = SIZE_EXPAND_FILL
	_tree.custom_minimum_size = Vector2(0, 220)
	add_child(_tree)

	var actions := HBoxContainer.new()
	add_child(actions)
	_add_button(actions, "New…", _on_new_from_template)
	_add_button(actions, "Add media…", _on_add_media)
	_add_button(actions, "Preview", _on_preview)
	var actions2 := HBoxContainer.new()
	add_child(actions2)
	_add_button(actions2, "Check", _on_check)
	_add_button(actions2, "Draft", _on_draft)
	_add_button(actions2, "Render", _on_render)
	_add_button(actions2, "Render all", _on_render_all)
	_add_button(actions2, "Open output", _on_open_output)

	_report = AcceptDialog.new()
	_report.title = "Vids1"
	_report.min_size = Vector2i(760, 460)
	var text := TextEdit.new()
	text.name = "Text"
	text.editable = false
	text.custom_minimum_size = Vector2(740, 400)
	_report.add_child(text)
	add_child(_report)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)

	_poll = Timer.new()
	_poll.wait_time = 1.0
	_poll.timeout.connect(_check_render)
	add_child(_poll)

func _add_button(parent: Node, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)

func _reload() -> void:
	_show = _find_show()
	_tree.clear()
	if _show == null:
		_status.text = "No Show .tres found under res://shows/"
		return
	var root := _tree.create_item()
	var show_item := _tree.create_item(root)
	show_item.set_text(0, "%s   (lang=%s, %dfps)" % [_show.title, _show.default_language, _show.fps])
	for season in _show.seasons:
		var s_item := _tree.create_item(show_item)
		s_item.set_text(0, "S%02d  %s" % [season.number, season.title])
		for ep in season.episodes:
			var e_item := _tree.create_item(s_item)
			var mark := "✅" if ep.status == "rendered" else "•"
			e_item.set_text(0, "%s E%02d  %s" % [mark, ep.number, ep.title])
			e_item.set_metadata(0, ep)
	_status.text = "Loaded '%s'" % _show.title

# --- actions ---

func _on_preview() -> void:
	var ep := _selected_episode()
	if ep == null:
		return
	# Preview shows shaders at the default window size (resolution/aspect is a render-time concern).
	OS.create_process(_godot_bin(), [
		"--path", _project_dir(), MAIN_SCENE,
		"--", "--episode", ep.md_path, "--language", _structural_language(ep),
		"--style", _structural_style(ep)])
	_status.text = "Preview: %s" % ep.title

func _on_render() -> void:
	var ep := _selected_episode()
	if ep:
		_render_one(ep)

## Draft: render.sh --tier previs (half size, grey-box 3D, shot + timecode slate).
func _on_draft() -> void:
	var ep := _selected_episode()
	if ep:
		_render_one(ep, ["--tier", "previs"], "Draft")

## Check: the prep check alone (a second or two); shows the call sheet and any problems.
func _on_check() -> void:
	var ep := _selected_episode()
	if ep == null:
		return
	var out: Array = []
	var code := OS.execute("bash", ["-c", _render_cmd(ep, ["--check"]) + " 2>&1"], out, true)
	var text := "\n".join(out).strip_edges()
	_show_report("Check: %s" % ep.title, text)
	_status.text = "Check %s: %s" % [ep.title, "OK" if code == 0 else "problems found (see the report)"]

func _on_render_all() -> void:
	if _show == null:
		return
	_queue.clear()
	for season in _show.seasons:
		for ep in season.episodes:
			_queue.append(ep)
	_status.text = "Queued %d episodes" % _queue.size()
	_next_in_queue()

func _on_open_output() -> void:
	var ep := _selected_episode()
	if ep and ep.last_output != "" and FileAccess.file_exists(ep.last_output):
		OS.shell_open(ep.last_output.get_base_dir())
	elif _show:
		var dir := ProjectSettings.globalize_path(_show.output_dir)
		DirAccess.make_dir_recursive_absolute(dir)
		OS.shell_open(dir)

# --- new from template ---

# Pop a menu of the format skeletons in templates/episodes/; choosing one copies it into
# episodes/ and registers an EpisodeRef so it shows in the tree, ready to edit + render.
func _on_new_from_template() -> void:
	_template_paths = _list_templates()
	if _template_paths.is_empty():
		_status.text = "No templates in res://templates/episodes/"
		return
	if _show == null:
		_status.text = "Load a Show first (none under res://shows/)"
		return
	if _new_menu == null:
		_new_menu = PopupMenu.new()
		_new_menu.id_pressed.connect(_create_from_template)
		add_child(_new_menu)
	_new_menu.clear()
	for idx in _template_paths.size():
		_new_menu.add_item(_template_paths[idx].get_file().get_basename().capitalize(), idx)
	_new_menu.reset_size()
	_new_menu.popup(Rect2i(DisplayServer.mouse_get_position(), Vector2i.ZERO))

func _create_from_template(idx: int) -> void:
	var src: String = _template_paths[idx]
	var format := src.get_file().get_basename()
	# Pick a unique destination so repeated "New" calls never clobber an existing episode.
	var dest := "res://episodes/new_%s.md" % format
	var n := 2
	while FileAccess.file_exists(dest):
		dest = "res://episodes/new_%s_%d.md" % [format, n]
		n += 1
	var f := FileAccess.open(dest, FileAccess.WRITE)
	if f == null:
		_status.text = "Could not write " + dest
		return
	f.store_string(FileAccess.get_file_as_string(src))
	f.close()
	var season = _show.seasons[0] if not _show.seasons.is_empty() else _new_season()
	var ep := EpisodeRef.new()
	ep.md_path = dest
	ep.title = "New %s" % format.capitalize()
	ep.number = season.episodes.size() + 1
	season.episodes.append(ep)
	_save_show()
	_reload()
	_status.text = "Created %s — edit it, then Render" % dest.get_file()

func _new_season() -> Season:
	var s := Season.new()
	s.title = "Season 1"
	_show.seasons.append(s)
	return s

# --- add media (import a slide/clip into res://media/ in a Godot-friendly format) ---

# Pick any image/video, transcode it via ffmpeg to a format the presentation layer plays
# (images -> png, video -> Ogg Theora .ogv), optionally scaled/letterboxed to a target ratio.
# Reuses the same ffmpeg the render transcode uses; drops the asset into res://media/ by name.
func _on_add_media() -> void:
	if not _ffmpeg_available():
		_status.text = "ffmpeg not on PATH — needed to convert media"
		return
	if _media_dialog == null:
		_media_dialog = EditorFileDialog.new()
		_media_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_media_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_media_dialog.add_filter("*.mp4, *.mov, *.mkv, *.webm, *.avi, *.m4v, *.gif", "Video")
		_media_dialog.add_filter("*.png, *.jpg, *.jpeg, *.webp, *.bmp", "Image")
		_media_dialog.file_selected.connect(_on_media_chosen)
		add_child(_media_dialog)
	_media_dialog.popup_centered_ratio(0.6)

func _on_media_chosen(path: String) -> void:
	_media_src = path
	_media_presets = [
		{"label": "Keep source size", "size": Vector2i.ZERO},
		{"label": "1920×1080 (16:9)", "size": Vector2i(1920, 1080)},
		{"label": "1080×1920 (9:16)", "size": Vector2i(1080, 1920)},
		{"label": "1080×1080 (1:1)", "size": Vector2i(1080, 1080)},
	]
	var s: Style = StyleLibrary.get_style(_show.style) if _show else null
	if s and s.has_resolution():
		_media_presets.append({
			"label": "Show style (%d×%d)" % [s.resolution.x, s.resolution.y], "size": s.resolution})
	if _media_menu == null:
		_media_menu = PopupMenu.new()
		_media_menu.id_pressed.connect(_on_media_preset)
		add_child(_media_menu)
	_media_menu.clear()
	for i in _media_presets.size():
		_media_menu.add_item(_media_presets[i].label, i)
	_media_menu.reset_size()
	_media_menu.popup(Rect2i(DisplayServer.mouse_get_position(), Vector2i.ZERO))

func _on_media_preset(id: int) -> void:
	_convert_media(_media_src, _media_presets[id].size)

func _convert_media(src: String, size: Vector2i) -> void:
	var media_dir := ProjectSettings.globalize_path("res://media")
	DirAccess.make_dir_recursive_absolute(media_dir)
	var base := src.get_file().get_basename().to_lower().replace(" ", "_")
	var is_video := src.get_extension().to_lower() in _VIDEO_IN
	var out := media_dir.path_join(base + (".ogv" if is_video else ".png"))
	var args := ["-y", "-i", src]
	if size != Vector2i.ZERO:
		# Fit inside the target box, then letterbox-pad to exactly it (keeps aspect, no crop).
		args += ["-vf", "scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2:color=black" % [
			size.x, size.y, size.x, size.y]]
	if is_video:
		args += ["-c:v", "libtheora", "-q:v", "8", "-c:a", "libvorbis"]
	else:
		args += ["-frames:v", "1"]
	args.append(out)
	_status.text = "Converting %s…" % src.get_file()
	var code := OS.execute("ffmpeg", args, [], true)
	if code == 0 and FileAccess.file_exists(out):
		_status.text = "Added media/%s — use  [slide: %s]" % [out.get_file(), base]
		var efs := EditorInterface.get_resource_filesystem()
		if efs:
			efs.scan()   # import the new asset so renders can load it
	else:
		_status.text = "ffmpeg failed (code %d) for %s" % [code, src.get_file()]

func _list_templates() -> Array:
	var out := []
	var dir := "res://templates/episodes"
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if not d.current_is_dir() and name.ends_with(".md") and name != "README.md":
			out.append(dir.path_join(name))
		name = d.get_next()
	d.list_dir_end()
	out.sort()
	return out

# --- render plumbing ---

func _render_one(ep: EpisodeRef, extra: Array = [], label := "Render") -> void:
	if _render_pid != -1 and OS.is_process_running(_render_pid):
		_status.text = "Render busy — wait for the current one"
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://output"))
	var log := ProjectSettings.globalize_path(LOG)
	_render_pid = OS.create_process("bash", ["-c", _render_cmd(ep, extra) + " > '%s' 2>&1" % log])
	if _render_pid <= 0:
		_status.text = "Failed to launch render.sh"
		return
	_render_target = ep
	_render_label = label
	_status.text = "%s '%s' (prep check, then render)…" % [label, ep.title]
	_poll.start()

func _check_render() -> void:
	if _render_pid == -1:
		_poll.stop()
		return
	if OS.is_process_running(_render_pid):
		return
	# finished: render.sh prints "render.sh: done → output/<name>.mp4" on success
	_render_pid = -1
	var log := FileAccess.get_file_as_string(ProjectSettings.globalize_path(LOG))
	var m := RegEx.create_from_string("render\\.sh: done → (\\S+)").search(log)
	var done_msg := ""
	if _render_target:
		if m:
			_render_target.last_output = ProjectSettings.globalize_path("res://" + m.get_string(1))
			if _render_label == "Render":
				_render_target.status = "rendered"
				_save_show()
			done_msg = "%s done: %s" % [_render_label, m.get_string(1).get_file()]
		else:
			done_msg = "%s failed: %s" % [_render_label, _render_target.title]
			_show_report("%s failed: %s" % [_render_label, _render_target.title], log.strip_edges())
			_queue.clear()   # don't keep going after a failure (fix it first)
		_render_target = null
		_reload()
		_status.text = done_msg   # (after _reload, which writes its own status)
	if _queue.is_empty():
		_poll.stop()
	else:
		_next_in_queue()

## The render.sh command line for an episode (style/language from the show, as before).
func _render_cmd(ep: EpisodeRef, extra: Array) -> String:
	var args := [ep.md_path.trim_prefix("res://")]
	var style := _structural_style(ep)
	if style != "":
		args.append(style)
	var lang := _structural_language(ep)
	if lang != "":
		args += ["--lang", lang]
	args += extra
	var quoted := args.map(func(a): return "'" + str(a).replace("'", "'\\''") + "'")
	return "cd '%s' && GODOT_BIN='%s' ./render.sh %s" % [_project_dir(), _godot_bin(), " ".join(quoted)]

func _show_report(title: String, text: String) -> void:
	_report.title = title
	(_report.get_node("Text") as TextEdit).text = text
	_report.popup_centered()

func _next_in_queue() -> void:
	if not _queue.is_empty():
		_render_one(_queue.pop_front())

# --- helpers ---

# Structural language fallback (below the .md's own `language:`): episode -> season -> show.
func _structural_language(ep: EpisodeRef) -> String:
	if ep.language != "":
		return ep.language
	for season in _show.seasons:
		if season.episodes.has(ep):
			return season.language if season.language != "" else _show.default_language
	return _show.default_language

# Render style: episode override else show default.
func _structural_style(ep: EpisodeRef) -> String:
	return ep.style if ep.style != "" else _show.style

func _ffmpeg_available() -> bool:
	if not _ffmpeg_checked:
		_ffmpeg_checked = true
		_ffmpeg_ok = OS.execute("ffmpeg", ["-version"]) == 0
	return _ffmpeg_ok

func _selected_episode() -> EpisodeRef:
	var item := _tree.get_selected()
	if item == null:
		_status.text = "Select an episode first"
		return null
	var meta = item.get_metadata(0)
	if meta is EpisodeRef:
		return meta
	_status.text = "Select an episode (not a show/season row)"
	return null

func _save_show() -> void:
	if _show and _show.resource_path != "":
		ResourceSaver.save(_show, _show.resource_path)

func _godot_bin() -> String:
	return OS.get_executable_path()

func _project_dir() -> String:
	return ProjectSettings.globalize_path("res://")

func _find_show() -> Show:
	for path in _tres_under("res://shows"):
		var r = load(path)
		if r is Show:
			return r
	return null

func _tres_under(dir: String) -> Array:
	var out := []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		var path := dir.path_join(name)
		if d.current_is_dir():
			if not name.begins_with("."):
				out += _tres_under(path)
		elif name.ends_with(".tres"):
			out.append(path)
		name = d.get_next()
	d.list_dir_end()
	return out
