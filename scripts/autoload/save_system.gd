extends Node
## 存档系统：把 GameState 的完整状态序列化成 JSON，写到 user://。
## 读档时反向恢复所有字段，并广播信号让 UI 刷新。
##
## 九个独立手动存档槽（save_1..9.json），互不覆盖；加上 0 号自动存档共十项。
## user:// 是每个平台的可写用户目录，游戏安装目录通常不可写，
## 所以存档必须放这里，不能放 res://。

signal save_written()
signal save_loaded()

const SLOT_COUNT := 9
## 0 号槽专门给自动存档，手动存档是 1~9，互不覆盖。
const AUTO_SLOT := 0
const SAVE_VERSION := 2

## 存档版本迁移链：键是"旧版本"，值是把该版本升到下一级的函数名。
## 以后提高 SAVE_VERSION 时，只要在这里补一条 vN→v(N+1)，老档就不会作废。
## restore_from_save 本身对缺字段有容错，所以 v1→v2 主要是补字段占位。
const MIN_VERSION := 1


func slot_path(slot: int) -> String:
	if slot == AUTO_SLOT:
		return "user://auto_save.json"
	return "user://save_%d.json" % slot


## 玩家数值、背包、任务、旗标、已击败怪物、当前地图与落点全部落盘。
func save_game(slot: int) -> bool:
	# 落点必须取场景里 player 节点的真实坐标：GameState.return_position 只在开战前一刻写入，
	# 平时在地图上走动不会更新，直接用它会把角色存到上次战斗的旧位置（读档看起来"被移位"）。
	var pos := _capture_player_position()
	var data := {
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(false, true),  # "2026-12-07T03:21:45"
		"player": GameState.player.duplicate(true),
		"inventory": GameState.inventory.duplicate(true),
		"quests": GameState.quests.duplicate(true),
		"flags": GameState.flags.duplicate(true),
		"party": GameState.party.duplicate(true),
		"companion_stats": GameState.companion_stats.duplicate(true),
		"member_equipment": GameState.member_equipment.duplicate(true),
		"known_skills": GameState.known_skills.duplicate(true),
		"defeated_monsters": GameState.defeated_monsters.duplicate(true),
		"permanent_defeated": GameState.permanent_defeated.duplicate(true),
		"current_scene": GameState.current_scene,
		"return_position": [pos.x, pos.y],
	}
	var file := FileAccess.open(slot_path(slot), FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写存档槽 %d，错误码 %d" % [slot, FileAccess.get_open_error()])
		return false
	file.store_string(JSON.stringify(data, "  "))
	file.close()
	save_written.emit()
	return true


## 读档：只接受字段齐全的存档，避免旧版本/损坏文件把游戏搞崩。
func load_game(slot: int) -> bool:
	var data := _read_slot(slot)
	if data.is_empty():
		return false
	GameState.restore_from_save(data)
	save_loaded.emit()
	return true


## 供存档页显示：读出槽位摘要，不改动内存里的 GameState。
func peek_slot(slot: int) -> Dictionary:
	var data := _read_slot(slot)
	if data.is_empty():
		return {}
	var p: Dictionary = data.get("player", {})
	var scene := String(data.get("current_scene", ""))
	return {
		"level": int(p.get("level", 0)),
		"gold": int(p.get("gold", 0)),
		"scene": scene,
		"saved_at": String(data.get("saved_at", "")),
	}


func has_save_slot(slot: int) -> bool:
	return FileAccess.file_exists(slot_path(slot))


## 取当前地图里主角的真实位置。战斗/标题场景没有 player 节点时回退到 return_position。
## 顺手把 GameState.return_position 同步成真实位置，供读档后的 teleport 使用。
func _capture_player_position() -> Vector2:
	var players := get_tree().get_nodes_in_group("player")
	if not players.is_empty() and players[0] is Node2D:
		var p := players[0] as Node2D
		if is_instance_valid(p):
			GameState.return_position = p.global_position
			return p.global_position
	return GameState.return_position


## 自动存档：过图、战斗胜利、任务完成时静默写 0 号槽，不弹提示。
func save_auto() -> bool:
	if GameState.state != GameState.State.EXPLORE:
		return false
	return save_game(AUTO_SLOT)


func has_auto_save() -> bool:
	return has_save_slot(AUTO_SLOT)


func peek_auto() -> Dictionary:
	return peek_slot(AUTO_SLOT)


func delete_slot(slot: int) -> void:
	if has_save_slot(slot):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(slot_path(slot)))


func _read_slot(slot: int) -> Dictionary:
	if not has_save_slot(slot):
		return {}
	var file := FileAccess.open(slot_path(slot), FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		return {}
	var data: Dictionary = parsed
	if not data.has("player"):
		push_error("SaveSystem: 存档槽 %d 缺少玩家数据" % slot)
		return {}
	var version := int(data.get("version", MIN_VERSION))
	if version > SAVE_VERSION:
		push_error("SaveSystem: 存档槽 %d 版本 %d 高于当前 %d，无法读取" % [slot, version, SAVE_VERSION])
		return {}
	if version < MIN_VERSION:
		push_error("SaveSystem: 存档槽 %d 版本 %d 过旧" % [slot, version])
		return {}
	# 旧档逐级升到当前版本；每级只补结构，数值交给 GameState.restore_from_save 的容错逻辑
	while version < SAVE_VERSION:
		data = _migrate_step(data, version)
		version += 1
	data["version"] = SAVE_VERSION
	return data


## 把 from_version 的存档升一级。加新版本时在这里补一个 match 分支即可。
func _migrate_step(data: Dictionary, from_version: int) -> Dictionary:
	match from_version:
		1:
			# v1（六槽装备之前）：那时只有 hero 的 equipment 三槽或 equipped_ 旗标。
			# 补齐后来新增的空字段，restore_from_save 会按旧字段自动迁移装备和属性。
			if not data.has("member_equipment"):
				data["member_equipment"] = {}
			if not data.has("known_skills"):
				data["known_skills"] = {}
			if not data.has("companion_stats"):
				data["companion_stats"] = {}
			if not data.has("permanent_defeated"):
				data["permanent_defeated"] = {}
			if not data.has("defeated_monsters"):
				data["defeated_monsters"] = {}
	return data


## 地图场景路径转中文显示名
static func scene_display_name(path: String) -> String:
	match path.get_file().get_basename():
		"village": return "村庄"
		"world_map": return "大地图"
		"cave": return "山洞一层"
		"cave_b2": return "山洞二层"
		"house_chief": return "村长家"
		"house_shop": return "商店"
	return "未知"
