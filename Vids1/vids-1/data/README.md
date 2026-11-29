# data/

Data for data-driven episodes (`data:` in an episode's frontmatter; see
`domains/script/script_template.gd`). CSV (header row first), TSV or JSON. Files next to an
episode win over files here. CSVs need a `<file>.csv.import` with `importer="keep"` (render.sh
writes it), or Godot imports them as translation tables.

- `yard_orders.csv`, `yard_kpi.json` — sample week for `episodes/yard_report_demo.md`.
