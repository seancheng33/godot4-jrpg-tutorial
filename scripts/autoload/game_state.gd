extends Node
## 全局游戏状态：玩家数值、背包、任务旗标，以及四态互斥的状态机。
## 探索 / 对话 / 战斗 / 菜单 四种状态同一时刻只会有一个生效。

enum State { EXPLORE, DIALOGUE, BATTLE, MENU }

const STATE_NAMES := ["探索", "对话", "战斗", "菜单"]

## 初始玩家数值。后续会被存档覆盖。
const DEFAULT_PLAYER := {
	"name": "小勇者",
	"level": 1,
	"exp": 0,
	"hp": 60,
	"max_hp": 60,
	"mp": 20,
	"max_mp": 20,
	"atk": 12,
	"def": 6,
	"speed": 10,
	"gold": 100,
}

var state: State = State.EXPLORE
var player: Dictionary = DEFAULT_PLAYER.duplicate()
## 背包：物品 id -> 数量
var inventory: Dictionary = {"potion": 3}
## 任务状态：quest_id -> 0未接 1进行中 2已完成
var quests: Dictionary = {"cave_investigation": 0}
## 剧情旗标：供分支对话判断
var flags: Dictionary = {}
## 当前所在场景，供存档和战斗回程使用
var current_scene: String = "res://scenes/world/village.tscn"
## 战斗前的落点：战斗结束回地图时把主角放回这里
var return_position: Vector2 = Vector2.ZERO
## 下一张地图的主角落点，由传送点写入，地图 _ready 时读取
var pending_spawn: Vector2 = Vector2.ZERO
## 即将进入战斗的怪物 id，用于跨场景传参
var current_monster_id: String = ""
## 刚触发战斗的那只怪在地图上的唯一标识，打赢后置为已击败
var current_monster_key: String = ""
## 这只怪打倒后会不会刷新，由地图怪物在开战时写入
var current_monster_respawnable: bool = true
## 已击败的普通怪：原地倒计时重生，或切换地图时整批重置
var defeated_monsters: Dictionary = {}
## 已击败的剧情怪/Boss：永久保留，切地图也不会复活（宝箱封印靠它）
var permanent_defeated: Dictionary = {}


func is_monster_defeated(key: String) -> bool:
	return key != "" and (defeated_monsters.has(key) or permanent_defeated.has(key))


## respawnable=true 的怪进「可刷新」名单，false 的怪（Boss）进永久名单
func mark_monster_defeated(key: String, respawnable: bool = true) -> void:
	if key == "":
		return
	if respawnable:
		defeated_monsters[key] = true
	else:
		permanent_defeated[key] = true


## 怪物原地倒计时重生后清除击败标记，允许再次挑战
func unmark_monster_defeated(key: String) -> void:
	if key != "":
		defeated_monsters.erase(key)
		permanent_defeated.erase(key)


## 切到另一张地图时调用：普通怪全部复活，Boss/剧情怪维持原状
func respawn_field_monsters() -> void:
	defeated_monsters.clear()


func _ready() -> void:
	EventBus.battle_requested.connect(_on_battle_requested)


## 切换全局状态，同时广播变化。禁止重复切到同一状态。
func set_state(new_state: State) -> void:
	if new_state == state:
		return
	var old := state
	state = new_state
	EventBus.state_changed.emit(new_state, old)


func is_explore() -> bool:
	return state == State.EXPLORE


## 加经验，达到阈值就升级。返回本次升了几级。
func add_exp(amount: int) -> int:
	player["exp"] = int(player["exp"]) + amount
	var levels := 0
	while int(player["exp"]) >= exp_to_next_level():
		player["exp"] = int(player["exp"]) - exp_to_next_level()
		player["level"] = int(player["level"]) + 1
		player["max_hp"] = int(player["max_hp"]) + 8
		player["max_mp"] = int(player["max_mp"]) + 4
		player["atk"] = int(player["atk"]) + 2
		player["def"] = int(player["def"]) + 1
		player["hp"] = int(player["max_hp"])
		player["mp"] = int(player["max_mp"])
		levels += 1
	if levels > 0:
		EventBus.player_stats_changed.emit()
		EventBus.toast.emit("升级了！现在是 Lv.%d" % int(player["level"]))
	return levels


## 升到下一级所需经验：等级越高越多。
func exp_to_next_level() -> int:
	return 20 + int(player["level"]) * 10


## 治疗：加血但不能超过上限。返回实际回复量。
func heal_hp(amount: int) -> int:
	var before := int(player["hp"])
	player["hp"] = mini(before + amount, int(player["max_hp"]))
	var healed := int(player["hp"]) - before
	if healed > 0:
		EventBus.player_stats_changed.emit()
	return healed


## 回复 MP，不超过上限。返回实际回复量。
func heal_mp(amount: int) -> int:
	var before := int(player["mp"])
	player["mp"] = mini(before + amount, int(player["max_mp"]))
	var healed := int(player["mp"]) - before
	if healed > 0:
		EventBus.player_stats_changed.emit()
	return healed


## 装备道具：直接加永久属性并记旗标，避免重复购买反复叠加
func equip(item_id: String, stat: String, value: int) -> bool:
	if has_flag("equipped_" + item_id):
		return false
	if stat not in ["atk", "def", "max_hp"]:
		return false
	player[stat] = int(player.get(stat, 0)) + value
	if stat == "max_hp":
		player["hp"] = int(player["hp"]) + value
	set_flag("equipped_" + item_id)
	EventBus.player_stats_changed.emit()
	return true


## 受到伤害，返回实际扣血量。
func take_damage(amount: int) -> int:
	var before := int(player["hp"])
	player["hp"] = maxi(before - amount, 0)
	var lost := before - int(player["hp"])
	if lost > 0:
		EventBus.player_stats_changed.emit()
	return lost


## 加金币
func add_gold(amount: int) -> void:
	player["gold"] = maxi(int(player["gold"]) + amount, 0)
	EventBus.player_stats_changed.emit()


## 加物品，数量叠加
func add_item(item_id: String, count: int = 1) -> void:
	inventory[item_id] = int(inventory.get(item_id, 0)) + count
	EventBus.inventory_changed.emit()
	EventBus.toast.emit("获得 %s ×%d" % [item_id, count])


## 背包里有没有某物品
func has_item(item_id: String, count: int = 1) -> bool:
	return int(inventory.get(item_id, 0)) >= count


## 消耗物品，不够则返回 false
func consume_item(item_id: String, count: int = 1) -> bool:
	if not has_item(item_id, count):
		return false
	inventory[item_id] = int(inventory.get(item_id, 0)) - count
	EventBus.inventory_changed.emit()
	return true


## 设置任务状态（0未接 1进行中 2已完成）
func set_quest(quest_id: String, new_state: int) -> void:
	if int(quests.get(quest_id, 0)) == new_state:
		return
	quests[quest_id] = new_state
	EventBus.quest_changed.emit(quest_id, new_state)


## 剧情旗标置位
func set_flag(flag_id: String, value: bool = true) -> void:
	flags[flag_id] = value


func has_flag(flag_id: String) -> bool:
	return bool(flags.get(flag_id, false))


## 读档时一次性恢复全部状态。字典字段逐个赋值而不是替换引用，
## 避免已经 connect 到 EventBus 的对象持有旧字典。
func restore_from_save(data: Dictionary) -> void:
	var p: Dictionary = data.get("player", {})
	if not p.is_empty():
		player = p.duplicate(true)
	inventory = _dict_copy(data.get("inventory", {}))
	quests = _dict_copy(data.get("quests", {}))
	flags = _dict_copy(data.get("flags", {}))
	defeated_monsters = _dict_copy(data.get("defeated_monsters", {}))
	permanent_defeated = _dict_copy(data.get("permanent_defeated", {}))
	# 兼容旧存档：那时 Boss 也记在 defeated_monsters，切图后会被误刷新
	for key in defeated_monsters.keys():
		if String(key).ends_with("_boss"):
			permanent_defeated[key] = true
			defeated_monsters.erase(key)
	current_scene = String(data.get("current_scene", "res://scenes/world/village.tscn"))
	var pos: Variant = data.get("return_position", [0, 0])
	if pos is Array and (pos as Array).size() >= 2:
		return_position = Vector2(float(pos[0]), float(pos[1]))
	current_monster_id = ""
	current_monster_key = ""
	pending_spawn = Vector2.ZERO
	EventBus.player_stats_changed.emit()
	EventBus.inventory_changed.emit()
	for quest_id in quests.keys():
		EventBus.quest_changed.emit(String(quest_id), int(quests[quest_id]))


func _dict_copy(value: Variant) -> Dictionary:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	return {}


## 战斗请求进入时切到战斗态。战斗场景切换的实际工作在 Main 里监听。
func _on_battle_requested(_monster_id: String) -> void:
	set_state(State.BATTLE)
