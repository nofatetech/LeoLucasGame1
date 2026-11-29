# ScriptTemplate - data-driven episodes. An episode names its data in the frontmatter and uses
# {{…}} placeholders; this expands them into a plain script before parsing, so everything
# downstream (Director, stages, prep check) sees an ordinary episode. Same data, same video.
#
#   data: { orders: orders.csv, kpi: kpi.json }     # next to the episode, else res://data/
#   vars: { client: "Acme", month: "March" }
#
#   {{client}}  {{kpi.sales | money}}  {{kpi.regions.north}}
#   {{orders.count}}  {{orders.sum:qty | comma}}  {{orders.avg:days | round:1}}  {{orders.1.id}}
#   {{#each orders where status=late sort qty desc limit 3}}     (one copy per row; inside:
#   narrator: Order {{id}} is {{days}} days late.                 the row's fields, {{index}},
#   {{/each}}                                                     {{count}})
#   {{#if kpi.sales > 1000}} … {{else}} … {{/if}}
#
# Filters: int, round:N, comma (1,234), money (1,234.50), pct (0.153 -> 15%), upper, lower,
# words (dock_2 -> "dock 2", for ids that are spoken), add:N, sub:N, mul:N, div:N (chain them:
# {{kpi.shipped | add:1 | comma}}).
# Block tags ({{#each}}, {{#if}}, {{else}}, {{/each}}, {{/if}}) sit on their own lines.
# Unknown names and missing files are errors (the prep check stops the render), so a voice
# never reads "{{typo}}" aloud.
class_name ScriptTemplate
extends RefCounted

const DATA_DIR := "res://data"

var errors: Array = []
var summary: Array = []        # "orders: 12 rows" lines for the call sheet
var _ctx := {}

## Expand `text` (a whole episode) with the frontmatter's `data:` / `vars:`. `base_dir`: the
## episode's folder (data paths are relative to it first).
func expand(text: String, data_spec: Dictionary, vars: Dictionary, base_dir: String) -> String:
	for k in vars:
		_ctx[k] = _unquote(str(vars[k]))
	for name in data_spec:
		var v: Variant = _load(str(name), _unquote(str(data_spec[name])), base_dir)
		if v != null:
			_ctx[name] = v
	var out := []
	_render(text.split("\n"), [], out)
	return "\n".join(out)

# --- data files ---

func _load(name: String, file: String, base_dir: String) -> Variant:
	var path := _find(file, base_dir)
	if path == "":
		errors.append("Data: no file '%s' for '%s' (looked next to the episode and in %s/)" % [file, name, DATA_DIR])
		return null
	var ext := path.get_extension().to_lower()
	if ext == "csv" or ext == "tsv":
		var rows := _csv(path, "\t" if ext == "tsv" else ",")
		summary.append("%s: %d rows (%s)" % [name, rows.size(), file])
		return rows
	if ext == "json":
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if v == null:
			errors.append("Data: %s is not valid JSON" % file)
			return null
		summary.append("%s: %s (%s)" % [name, ("%d rows" % v.size()) if v is Array else "values", file])
		return v
	errors.append("Data: %s: use .csv, .tsv or .json" % file)
	return null

func _find(file: String, base_dir: String) -> String:
	for p in [file if file.begins_with("res://") else base_dir.path_join(file), DATA_DIR.path_join(file)]:
		if FileAccess.file_exists(p):
			return p
	return ""

## Rows as dictionaries keyed by the header row. Values stay text; numbers are read as
## numbers where a filter, sum or comparison needs them.
static func _csv(path: String, delim: String) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	var rows := []
	if f == null:
		return rows
	var header := f.get_csv_line(delim)
	while not f.eof_reached():
		var cells := f.get_csv_line(delim)
		if cells.size() == 1 and cells[0].strip_edges() == "":
			continue
		var row := {}
		for c in header.size():
			row[header[c].strip_edges()] = cells[c].strip_edges() if c < cells.size() else ""
		rows.append(row)
	return rows

# --- blocks ---

func _render(lines: Array, scopes: Array, out: Array) -> void:
	var i := 0
	while i < lines.size():
		var s: String = lines[i].strip_edges()
		if s.begins_with("{{#each ") and s.ends_with("}}"):
			var end := _match(lines, i)
			_each(s.substr(8, s.length() - 10).strip_edges(), lines.slice(i + 1, end[1]), scopes, out)
			i = end[1] + 1
		elif s.begins_with("{{#if ") and s.ends_with("}}"):
			var end := _match(lines, i)
			var yes: bool = _truth(s.substr(6, s.length() - 8).strip_edges(), scopes)
			if end[0] != -1:
				_render(lines.slice(i + 1, end[0]) if yes else lines.slice(end[0] + 1, end[1]), scopes, out)
			elif yes:
				_render(lines.slice(i + 1, end[1]), scopes, out)
			i = end[1] + 1
		elif s in ["{{/each}}", "{{/if}}", "{{else}}"]:
			errors.append("Data: %s without its opening tag" % s)
			i += 1
		else:
			out.append(_subst(lines[i], scopes))
			i += 1

## [else index or -1, end index] for the block opened at `start`.
func _match(lines: Array, start: int) -> Array:
	var depth := 0
	var else_at := -1
	for k in range(start + 1, lines.size()):
		var s: String = lines[k].strip_edges()
		if s.begins_with("{{#each ") or s.begins_with("{{#if "):
			depth += 1
		elif s == "{{/each}}" or s == "{{/if}}":
			if depth == 0:
				return [else_at, k]
			depth -= 1
		elif s == "{{else}}" and depth == 0:
			else_at = k
	errors.append("Data: %s is never closed" % lines[start].strip_edges())
	return [else_at, lines.size()]

func _each(spec: String, body: Array, scopes: Array, out: Array) -> void:
	var name := spec.split(" ", false)[0]
	var got := _lookup(name, scopes)
	if not got[0] or not got[1] is Array:
		errors.append("Data: {{#each %s}}: '%s' is not a table" % [spec, name])
		return
	var rows: Array = got[1].duplicate()
	var re := RegEx.create_from_string("where\\s+([\\w.]+)\\s*(==|!=|>=|<=|=|>|<)\\s*(\"[^\"]*\"|\\S+)")
	var m := re.search(spec)
	if m:
		rows = rows.filter(func(r): return _compare(_field(r, m.get_string(1)), m.get_string(2), _unquote(m.get_string(3))))
	m = RegEx.create_from_string("sort\\s+([\\w.]+)(\\s+(asc|desc))?").search(spec)
	if m:
		var key := m.get_string(1)
		var desc := m.get_string(3) == "desc"
		rows.sort_custom(func(a, b):
			var x: Variant = _num_or_text(_field(a, key))
			var y: Variant = _num_or_text(_field(b, key))
			if typeof(x) != typeof(y):
				x = str(x)
				y = str(y)
			return x > y if desc else x < y)
	m = RegEx.create_from_string("limit\\s+(\\d+)").search(spec)
	if m:
		rows = rows.slice(0, int(m.get_string(1)))
	for n in rows.size():
		var row: Variant = rows[n]
		var scope: Dictionary = row.duplicate() if row is Dictionary else {"value": row}
		scope["index"] = n + 1
		scope["count"] = rows.size()
		_render(body, scopes + [scope], out)

func _truth(cond: String, scopes: Array) -> bool:
	var m := RegEx.create_from_string("^(.+?)\\s*(==|!=|>=|<=|=|>|<)\\s*(.+)$").search(cond)
	if m == null:
		var got := _lookup(cond, scopes)
		if not got[0]:
			errors.append("Data: {{#if %s}}: unknown '%s'" % [cond, cond])
			return false
		var v: Variant = got[1]
		return not (v == null or str(v) in ["", "0", "false", "no"] or (v is Array and v.is_empty()))
	var left := _lookup(m.get_string(1).strip_edges(), scopes)
	if not left[0]:
		errors.append("Data: {{#if %s}}: unknown '%s'" % [cond, m.get_string(1).strip_edges()])
		return false
	var rhs := m.get_string(3).strip_edges()
	var right := _lookup(rhs, scopes)
	return _compare(left[1], m.get_string(2), right[1] if right[0] else _unquote(rhs))

func _compare(a: Variant, op: String, b: Variant) -> bool:
	var sa := str(a)
	var sb := str(b)
	if sa.is_valid_float() and sb.is_valid_float():
		var x := float(sa)
		var y := float(sb)
		match op:
			"=", "==": return is_equal_approx(x, y)
			"!=": return not is_equal_approx(x, y)
			">": return x > y
			"<": return x < y
			">=": return x >= y
			"<=": return x <= y
	match op:
		"=", "==": return sa.to_lower() == sb.to_lower()
		"!=": return sa.to_lower() != sb.to_lower()
		">": return sa > sb
		"<": return sa < sb
		">=": return sa >= sb
		"<=": return sa <= sb
	return false

# --- values ---

func _subst(line: String, scopes: Array) -> String:
	if not line.contains("{{"):
		return line
	var re := RegEx.create_from_string("\\{\\{\\s*([^}#/][^}]*?)\\s*\\}\\}")
	var out := ""
	var at := 0
	for m in re.search_all(line):
		out += line.substr(at, m.get_start() - at)
		var parts := m.get_string(1).split("|")
		var path := parts[0].strip_edges()
		var got := _lookup(path, scopes)
		if not got[0]:
			errors.append("Data: unknown {{%s}} in: %s" % [path, line.strip_edges()])
		else:
			var v: Variant = got[1]
			for k in range(1, parts.size()):
				v = _filter(v, parts[k].strip_edges())
			out += _text(v)
		at = m.get_end()
	return out + line.substr(at)

## [found, value]: loop rows first (innermost), then the episode's data and vars.
func _lookup(path: String, scopes: Array) -> Array:
	var segs := path.split(".")
	var cur: Variant = null
	var found := false
	for k in range(scopes.size() - 1, -1, -1):
		if scopes[k].has(segs[0]):
			cur = scopes[k][segs[0]]
			found = true
			break
	if not found:
		if not _ctx.has(segs[0]):
			return [false, null]
		cur = _ctx[segs[0]]
	for k in range(1, segs.size()):
		var seg: String = segs[k]
		if cur is Array:
			var rows: Array = cur
			if seg == "count":
				cur = rows.size()
			elif seg == "first" or seg == "last":
				if rows.is_empty():
					return [false, null]
				cur = rows[0] if seg == "first" else rows[rows.size() - 1]
			elif seg.is_valid_int():
				var n := int(seg)
				if n < 1 or n > rows.size():
					return [false, null]
				cur = rows[n - 1]
			elif seg.contains(":"):
				var agg := seg.split(":")
				var nums := []
				for r in rows:
					var t := str(_field(r, agg[1]))
					if t.is_valid_float():
						nums.append(float(t))
				match agg[0]:
					"sum": cur = nums.reduce(func(a, b): return a + b, 0.0)
					"avg": cur = (nums.reduce(func(a, b): return a + b, 0.0) / nums.size()) if not nums.is_empty() else 0.0
					"min": cur = nums.min() if not nums.is_empty() else 0.0
					"max": cur = nums.max() if not nums.is_empty() else 0.0
					_: return [false, null]
			else:
				return [false, null]
		elif cur is Dictionary and cur.has(seg):
			cur = cur[seg]
		else:
			return [false, null]
	return [true, cur]

static func _field(row: Variant, key: String) -> Variant:
	if row is Dictionary:
		var cur: Variant = row
		for seg in key.split("."):
			if cur is Dictionary and cur.has(seg):
				cur = cur[seg]
			else:
				return ""
		return cur
	return row if key == "value" else ""

static func _num_or_text(v: Variant) -> Variant:
	var s := str(v)
	return float(s) if s.is_valid_float() else s.to_lower()

static func _filter(v: Variant, f: String) -> Variant:
	var name := f.split(":")[0].strip_edges()
	var arg := f.split(":")[1].strip_edges() if f.contains(":") else ""
	var s := str(v)
	match name:
		"upper": return s.to_upper()
		"lower": return s.to_lower()
		"words": return s.replace("_", " ").replace("-", " ")   # dock_2 -> "dock 2" (for speech)
	if not s.is_valid_float():
		return v
	var x := float(s)
	match name:
		"int": return str(int(round(x)))
		"round": return String.num(x, int(arg) if arg.is_valid_int() else 0)
		"comma": return _commas(x, -1)
		"money": return _commas(x, 2)
		"pct": return str(int(round(x * 100.0))) + "%"
		"add": return x + float(arg)
		"sub": return x - float(arg)
		"mul": return x * float(arg)
		"div": return x / float(arg) if float(arg) != 0.0 else x
	return v

## 1234567.891 -> "1,234,567.89" (decimals: -1 = as few as needed, up to 2).
static func _commas(x: float, decimals: int) -> String:
	var neg := x < 0.0
	x = absf(x)
	var whole := int(floor(x + 0.005))
	var frac := x - float(whole)
	var digits := str(whole)
	var out := ""
	for k in digits.length():
		if k > 0 and (digits.length() - k) % 3 == 0:
			out += ","
		out += digits[k]
	if decimals == 2:
		out += "." + ("%02d" % int(round(maxf(frac, 0.0) * 100.0)) ).substr(0, 2)
	elif decimals == -1 and frac > 0.005:
		out += String.num(frac, 2).substr(1)
	return ("-" if neg else "") + out

## Display text: whole numbers without ".0", others up to two decimals.
static func _text(v: Variant) -> String:
	if v is float:
		return str(int(v)) if is_equal_approx(v, round(v)) else String.num(v, 2)
	return str(v)

static func _unquote(s: String) -> String:
	s = s.strip_edges()
	if s.length() >= 2 and ((s.begins_with("\"") and s.ends_with("\"")) or (s.begins_with("'") and s.ends_with("'"))):
		return s.substr(1, s.length() - 2)
	return s
