# loading_yard

A plain loading yard built from primitives, under a Poly Haven sky (CC0, listed in
`assets.json`; run `tools/fetch_assets.py sets/loading_yard` once after cloning): a warehouse with two dock
doors, an office block, a road (`Paths/road`) from the `gate` to the docks, a box truck and a
crate in `Props/` that scripts can drive (`[move: truck along road]`, `[move: truck to dock_2]`).
The truck's `wheel_*` nodes spin as it drives. Marks: gate, dock_1, dock_2, office, yard, bay.
Setups: master, drone. A starting point for the digital-twin showcase (swap the boxes for
real models later; the marks, paths and props keep their names).

Set cues (`loading_yard.gd`): `[cue: counter Shipped today=38]` (top-right counters that count
up; units like `%` kept; `[cue: counter off]` hides them), `[cue: carry forklift crate]` /
`[cue: carry truck crate]` (rides on the carrier's `Hold` node), `[cue: drop crate]`.
Props: truck, forklift (accel 2.5), crate. Paths: road (gate → docks), exit (dock → gate),
to_truck (scan → behind the truck at dock_2). Episodes: loading_yard_demo, yard_report_demo,
order_journey.
