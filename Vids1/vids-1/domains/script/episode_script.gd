# EpisodeScript - the parsed form of an episode .md, fed to the Director.
# Beats are a flat, ordered list (scenes are recorded per-beat for later structure).
# Beat shapes (Dictionary):
#   {type:"say",  speaker:<cast id>, role:<alias as written>, text:String, emote:String, scene:String}
#   {type:"wait", seconds:float}
# Directives other than [wait] are parsed but not yet executed (M2/M3).
class_name EpisodeScript
extends Resource

@export var episode: String = ""
@export var title: String = ""
@export var language: String = ""     # episode default language ("" = inherit show/global)
@export var mood: String = ""         # episode default mood ("" = none / inherit)
@export var style: String = ""        # render style: resolution + post shader ("" = default)
@export var stage: String = "2d"      # "2d" (flat stage) | "3d" (sets/actors/cameras, docs/plan-3d.md)
@export var set_id: String = ""       # 3D set: sets/<id>/set.tscn ("" = void set)
@export var cast: Dictionary = {}     # alias -> cast id
@export var voices: Dictionary = {}   # role alias or cast id -> Piper voice, overriding the character's
@export var voiceover: Array = []     # aliases heard but not seen (a narrator)
@export var captions: String = "names"  # caption prefix: names (character) | roles (script alias) | off
@export var beats: Array = []
var problems: Array = []              # parser warnings (skipped directives), for the prep check
var data_errors: Array = []           # data-driven episodes: missing files / unknown {{names}}
var data_summary: Array = []          # "orders: 12 rows (orders.csv)" for the call sheet

## Resolve a dialogue alias to a cast id. Falls back to the alias itself.
func resolve(alias: String) -> String:
	return cast.get(alias, alias)
