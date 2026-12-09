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

## 场景背景音乐：标题 / 村庄 / 山洞 / 战斗，循环播放。
## BGM 和音效分开：音效每种一个播放器防止打断，BGM 同时只有一首。
const BGM := {
	"title": "bgm_title.wav",
	"village": "bgm_village.wav",
	"cave": "bgm_cave.wav",
	"battle": "bgm_battle.wav",
}

var _players: Dictionary = {}
var _streams: Dictionary = {}
var _bgm_streams: Dictionary = {}
var _bgm_player: AudioStreamPlayer = null
var _current_bgm: String = ""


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
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.bus = "Master"
	# BGM 比音效压低一档，避免盖住提示音
	_bgm_player.volume_db = -8.0
	add_child(_bgm_player)


func play(sfx_name: String) -> void:
	var player: AudioStreamPlayer = _players.get(sfx_name)
	if player == null:
		return
	player.play()


## 切换 BGM：同一首不重头播，避免过图时音乐被截断。
func play_bgm(bgm_name: String) -> void:
	if not BGM.has(bgm_name) or _bgm_player == null:
		return
	if _current_bgm == bgm_name and _bgm_player.playing:
		return
	var stream: AudioStream = _bgm_streams.get(bgm_name)
	if stream == null:
		var path := SFX_DIR + String(BGM[bgm_name])
		stream = load(path)
		if stream == null:
			push_warning("AudioManager: BGM 缺失 %s" % path)
			return
		if stream is AudioStreamWAV:
			(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
		_bgm_streams[bgm_name] = stream
	_bgm_player.stream = stream
	_bgm_player.play()
	_current_bgm = bgm_name


func stop_bgm() -> void:
	if _bgm_player != null:
		_bgm_player.stop()
	_current_bgm = ""


func current_bgm() -> String:
	return _current_bgm
