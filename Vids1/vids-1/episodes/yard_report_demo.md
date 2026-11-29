---
title: "Week {{kpi.week}} at {{site}}"
language: en
stage: 3d
set: loading_yard
data: { orders: yard_orders.csv, kpi: yard_kpi.json }
vars: { site: "North Yard" }
cast: { leo: leo, lucas: lucas }
---

## EXT. LOADING YARD — DAY

> A weekly ops review written from data: change the CSV or JSON, re-render, get a new video.

[place: leo at office, lucas at yard, truck at gate]
leo: Week {{kpi.week}} at {{site}}. {{kpi.trucks}} trucks, {{orders.sum:qty | comma}} units on {{orders.count}} orders.
lucas: Revenue was {{kpi.revenue | money}} dollars.
{{#if kpi.on_time_rate >= 0.9}}
leo: On time {{kpi.on_time_rate | pct}}. A great week.
{{else}}
leo: On time {{kpi.on_time_rate | pct}}. We can do better.
{{/if}}
{{#each orders where status=late sort days_late desc}}
lucas: Late number {{index}}: order {{id}} for {{customer}}, {{days_late}} days.
{{/each}}
{{#each orders sort qty desc limit 1}}
leo: The biggest order is {{id}}, {{qty}} units. It goes to {{dock | words}}.
[camera: manual]
[shot: setup drone]
[move: truck along road fast]
[wait: arrive truck]
[camera: pan truck]
[move: truck to {{dock}} slow]
[wait: arrive truck]
[camera: auto]
{{/each}}
lucas: Unloading now.
