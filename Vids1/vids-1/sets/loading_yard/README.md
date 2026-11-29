# loading_yard

A plain loading yard built from primitives, under a Poly Haven sky (CC0, listed in
`assets.json`; run `tools/fetch_assets.py sets/loading_yard` once after cloning): a warehouse with two dock
doors, an office block, a road (`Paths/road`) from the `gate` to the docks, a box truck and a
crate in `Props/` that scripts can drive (`[move: truck along road]`, `[move: truck to dock_2]`).
The truck's `wheel_*` nodes spin as it drives. Marks: gate, dock_1, dock_2, office, yard, bay.
Setups: master, drone. A starting point for the digital-twin showcase (swap the boxes for
real models later; the marks, paths and props keep their names).
