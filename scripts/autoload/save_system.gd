extends Node
## 存档系统：把 GameState 的完整状态序列化成 JSON，写到 user://。
## 读档时反向恢复所有字段，并广播信号让 UI 刷新。
##
## user:// 是每个平台的可写用户目录，游戏安装目录通常不可写，
## 所以存档必须放这里，不能放 res://。

signal save_written()
signal save_loaded()

const SAVE_FILE := "user://save.json"
const SAVE_VERSION := 1


func save_path() -> String:
	return ProjectSettings.globalize_path(SAVE_FILE)


func has_save() -> bool:
	return FileAccess.file_exists(SAVE_FILE)


## 玩家数值、背包、任务、旗标、已击败怪物、当前地图与落点全部落盘。
func save_game() -> bool:
	var data := {
		"version": SAVE_VERSION,
		"player": GameState.player.duplicate(true),
		"inventory": GameState.inventory.duplicate(true),
		"quests": GameState.quests.duplicate(true),
		"flags": GameState.flags.duplicate(true),
		"defeated_monsters": GameState.defeated_monsters.duplicate(true),
		"current_scene": GameState.current_scene,
		"return_position": [GameState.return_position.x, GameState.return_position.y],
	}
	var file := FileAccess.open(SAVE_FILE, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写存档，错误码 %d" % FileAccess.get_open_error())
		return false
	file.store_string(JSON.stringify(data, "  "))
	file.close()
	save_written.emit()
	return true


## 读档：只接受字段齐全的存档，避免旧版本/损坏文件把游戏搞崩。
func load_game() -> bool:
	if not has_save():
		return false
	var file := FileAccess.open(SAVE_FILE, FileAccess.READ)
	if file == null:
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		push_error("SaveSystem: 存档不是合法的 JSON 对象")
		return false
	var data: Dictionary = parsed
	if int(data.get("version", 0)) != SAVE_VERSION or not data.has("player"):
		push_error("SaveSystem: 存档版本不兼容")
		return false
	GameState.restore_from_save(data)
	save_loaded.emit()
	return true


## 供存档页显示：读出存档里的等级和金币，不改动内存里的 GameState。
func peek() -> Dictionary:
	if not has_save():
		return {}
	var file := FileAccess.open(SAVE_FILE, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		return {}
	var data: Dictionary = parsed
	var p: Dictionary = data.get("player", {})
	return {
		"level": int(p.get("level", 0)),
		"gold": int(p.get("gold", 0)),
		"scene": String(data.get("current_scene", "")),
	}


func delete_save() -> void:
	if has_save():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_FILE))
