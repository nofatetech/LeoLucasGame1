# VoiceOver - a speaking role that isn't on screen (a narrator). It has the same contract as a
# cast member (data, speak, stop_speaking), so the Director plays its lines like anyone
# else's: voice, captions, and the clock. No body is built, and the 3D editor keeps whatever
# shot is up while it talks. Roles become voice-over through the frontmatter's `voiceover:`.
class_name VoiceOver
extends Node

var data: CharacterData
var _player: AudioStreamPlayer

func _ready() -> void:
	_player = AudioStreamPlayer.new()
	add_child(_player)

func speak(wav: AudioStreamWAV) -> void:
	_player.stream = wav
	_player.play()

func stop_speaking() -> void:
	_player.stop()
