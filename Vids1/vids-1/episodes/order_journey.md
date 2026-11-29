---
title: "Order {{order.id}}: from dock to truck"
language: en
stage: 3d
set: loading_yard
data: { order: order_1042.json, kpi: yard_kpi.json }
vars: { site: "North Yard" }
voiceover: narrator
voices: { narrator: en_US-ljspeech-high, dispatcher: en_US-joe-medium, picker: en_US-norman-medium }
captions: roles
cast: { narrator: sage, dispatcher: leo, picker: lucas }
---

## EXT. LOADING YARD — DAY

> One order's day, told from its data. Swap order_1042.json for another order and re-render.

[place: dispatcher at office, picker at scanner, forklift at fl_park, truck at gate]
[cue: counter Shipped today={{order.shipped_today}}]
[cue: counter On time={{kpi.on_time_rate | mul:100 | int}}%]
[camera: manual]
[shot: setup drone]
narrator: This is order {{order.id}}. {{order.units}} units for {{order.customer}}, due out of {{site}} at {{order.due}}.
[shot: track forklift]
[move: forklift to pickup slow]
narrator: At {{order.picked}}, the forklift picks it up at inbound.
[wait: arrive forklift]
[cue: carry forklift crate]
[wait: 0.4]
[shot: setup scan_cam]
[move: forklift to scan slow]
[wait: arrive forklift]
[camera: auto]
picker: Scanning {{order.id}}. {{order.units}} units, all there.
dispatcher: Good. The truck is at the gate.
[camera: manual]
[shot: follow truck]
[move: truck along road fast]
narrator: The truck pulls up to {{order.dock | words}}.
[wait: arrive truck]
[shot: pan truck]
[move: truck to {{order.dock}} slow]
[wait: arrive truck]
[shot: setup dock_cam]
[move: forklift along to_truck]
narrator: At {{order.loaded}}, it goes on board.
[wait: arrive forklift]
[cue: carry truck crate]
[cue: counter Shipped today={{order.shipped_today | add:1}}]
[move: forklift to fl_rest]
[wait: 1]
[camera: auto]
dispatcher: You're loaded. Go.
[camera: manual]
[shot: setup drone]
[move: truck along exit fast]
narrator: Out the gate at {{order.departed}}, {{order.minutes_early}} minutes early.
[wait: 2.5]
narrator: Order {{order.id}} is on its way.
[wait: 1]
