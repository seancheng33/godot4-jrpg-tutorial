extends Node
## 音效统一入口。各场景只管喊 AudioManager.play("名字")，
## 不用自己 new AudioStreamPlayer，也不用记文件路径。

const SFX_DIR := "res://assets/audio/"

## 音效名 -> 文件名
const SFX := {
	"menu_click": "menu_click.ogg",
	"menu_confirm": "menu_confirm.ogg",
	"menu_cancel": "menu_cancel.ogg",
	"menu_error": "menu_error.ogg",
	"hit_soft": "hit_soft.ogg",
	"hit_metal": "hit_metal.ogg",
	"hit_punch": "hit_punch.ogg",
	"victory": "victory.ogg",
	"levelup": "levelup.ogg",
	"defeat": "defeat.ogg",
	"coin": "coin.ogg",
	"step": "step_grass.ogg",
}

var _players: Dictionary = {}
var _streams: Dictionary = {}


func _ready() -> void:
	# 预建一个播放器池，每种音效一个，避免同时播放互相打断
	for key in SFX.keys():
		var stream := load(SFX_DIR + String(SFX[key]))
		if stream == null:
			push_warning("AudioManager: 音效缺失 %s" % key)
			continue
		_streams[key] = stream
		var player := AudioStreamPlayer.new()
		player.stream = stream
		player.bus = "Master"
		add_child(player)
		_players[key] = player


func play(sfx_name: String) -> void:
	var player: AudioStreamPlayer = _players.get(sfx_name)
	if player == null:
		return
	player.play()
