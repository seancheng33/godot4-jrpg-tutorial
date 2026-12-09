extends Node
## 系统设置：主音量、全屏、按键重映射，用 ConfigFile 存到 user://。
##
## 和存档分开：设置是「玩家的环境偏好」，换存档也不该丢，所以单独一个文件。
## 启动时自动读取并应用；每次修改立即落盘，不用点保存。

signal settings_changed()

const CONFIG_FILE := "user://settings.cfg"
const DEFAULT_VOLUME := 0.8
const REBINDABLE_ACTIONS: Array[String] = ["move_left", "move_right", "move_up", "move_down"]

var master_volume: float = DEFAULT_VOLUME
var fullscreen: bool = false
## 战斗演出速度：1.0 原速 / 2.0 两倍 / 4.0 四倍
var battle_speed: float = 1.0
## 关闭后跳过攻击前摇、飘字等演出，只保留必要的回合推进
var battle_animation: bool = true
## 动作名 -> 物理键码（int）。只记 WASD 那一个主键，方向键兼容绑定不动。
var key_bindings: Dictionary = {}

var _config := ConfigFile.new()


func _ready() -> void:
	_load()
	_apply_all()


func config_path() -> String:
	return ProjectSettings.globalize_path(CONFIG_FILE)


func _load() -> void:
	var err := _config.load(CONFIG_FILE)
	if err != OK:
		_reset_defaults()
		return
	master_volume = clampf(float(_config.get_value("audio", "master_volume", DEFAULT_VOLUME)), 0.0, 1.0)
	fullscreen = bool(_config.get_value("display", "fullscreen", false))
	battle_speed = clampf(float(_config.get_value("battle", "speed", 1.0)), 1.0, 4.0)
	battle_animation = bool(_config.get_value("battle", "animation", true))
	var stored: Dictionary = _config.get_value("input", "key_bindings", {})
	for action in REBINDABLE_ACTIONS:
		# 没存过的动作用项目里现有的默认键，不硬编码 WASD
		var code := int(stored.get(action, _default_keycode(action)))
		key_bindings[action] = code


func _reset_defaults() -> void:
	master_volume = DEFAULT_VOLUME
	fullscreen = false
	battle_speed = 1.0
	battle_animation = true
	key_bindings.clear()
	for action in REBINDABLE_ACTIONS:
		key_bindings[action] = _default_keycode(action)


func _default_keycode(action: String) -> int:
	var events := InputMap.action_get_events(action)
	for event in events:
		if event is InputEventKey:
			var code: int = (event as InputEventKey).physical_keycode
			if code != 0:
				return code
	return 0


func _apply_all() -> void:
	_apply_volume()
	_apply_fullscreen()
	_apply_bindings()


func _apply_volume() -> void:
	var db: float = -40.0 if master_volume <= 0.0 else linear_to_db(master_volume)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Master"), db)
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Master"), master_volume <= 0.0)


func _apply_fullscreen() -> void:
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	DisplayServer.window_set_mode(mode)


func _apply_bindings() -> void:
	for action in REBINDABLE_ACTIONS:
		var code := int(key_bindings.get(action, 0))
		if code == 0:
			continue
		# 只替换第一个键事件（WASD 主键），保留方向键兼容事件
		var events := InputMap.action_get_events(action)
		var replaced := false
		for event in events:
			if event is InputEventKey:
				var new_event := InputEventKey.new()
				new_event.physical_keycode = code
				InputMap.action_erase_event(action, event)
				InputMap.action_add_event(action, new_event)
				replaced = true
				break
		if not replaced:
			var new_event := InputEventKey.new()
			new_event.physical_keycode = code
			InputMap.action_add_event(action, new_event)


func set_volume(value: float) -> void:
	master_volume = clampf(value, 0.0, 1.0)
	_apply_volume()
	_save()
	settings_changed.emit()


func set_fullscreen(value: bool) -> void:
	fullscreen = value
	_apply_fullscreen()
	_save()
	settings_changed.emit()


func set_battle_speed(value: float) -> void:
	battle_speed = clampf(value, 1.0, 4.0)
	_save()
	settings_changed.emit()


func set_battle_animation(value: bool) -> void:
	battle_animation = value
	_save()
	settings_changed.emit()


## 战斗场景统一换算演出时长：关闭动画时用极大倍率把补间压到一帧内。
func battle_speed_scale() -> float:
	var speed: float = battle_speed if battle_speed > 0.0 else 1.0
	return speed * (100.0 if not battle_animation else 1.0)


## 改键：code 是 physical_keycode；传 0 表示取消。
func rebind(action: String, code: int) -> void:
	if not REBINDABLE_ACTIONS.has(action) or code <= 0:
		return
	# 若这个键已绑到别的方向，交换过来，避免出现两个动作争一个键
	for other in REBINDABLE_ACTIONS:
		if other != action and int(key_bindings.get(other, 0)) == code:
			key_bindings[other] = int(key_bindings.get(action, 0))
			break
	key_bindings[action] = code
	_apply_bindings()
	_save()
	settings_changed.emit()


func reset_to_defaults() -> void:
	_reset_defaults()
	_apply_all()
	_save()
	settings_changed.emit()


func action_display_name(action: String) -> String:
	match action:
		"move_left": return "向左"
		"move_right": return "向右"
		"move_up": return "向上"
		"move_down": return "向下"
	return action


func key_name(code: int) -> String:
	if code == 0:
		return "未设置"
	var event := InputEventKey.new()
	event.physical_keycode = code
	return OS.get_keycode_string(code)


func _save() -> void:
	_config.set_value("audio", "master_volume", master_volume)
	_config.set_value("display", "fullscreen", fullscreen)
	_config.set_value("battle", "speed", battle_speed)
	_config.set_value("battle", "animation", battle_animation)
	_config.set_value("input", "key_bindings", key_bindings)
	var err := _config.save(CONFIG_FILE)
	if err != OK:
		push_error("Settings: 无法保存设置，错误码 %d" % err)
