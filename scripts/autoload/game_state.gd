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
## 装备槽：武器 / 盾牌（防具位） / 饰品，值是 items.json 里的物品 id
const EQUIPMENT_SLOTS: Array[String] = ["weapon", "shield", "accessory"]
const SLOT_NAMES: Dictionary = {
	"weapon": "武器",
	"shield": "盾牌",
	"accessory": "饰品",
}
var equipment: Dictionary = {"weapon": "", "shield": "", "accessory": ""}
## 队伍：主角永远在 0 号位，同伴按加入顺序填满四个横向位置
const PARTY_SLOTS: int = 4
var party: Array[String] = ["hero"]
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


## 旅馆休息：HP/MP 全恢复，并登记旅馆为复活点。
## 恢复量直接写进 player 字典，只广播一次状态变化，避免 UI 连刷两遍。
func rest_at_inn() -> void:
	var hp_before := int(player.get("hp", 0))
	var mp_before := int(player.get("mp", 0))
	player["hp"] = int(player.get("max_hp", 0))
	player["mp"] = int(player.get("max_mp", 0))
	flags["inn_checkpoint"] = true
	EventBus.player_stats_changed.emit()
	var hp_gain := int(player["hp"]) - hp_before
	var mp_gain := int(player["mp"]) - mp_before
	if hp_gain > 0 or mp_gain > 0:
		EventBus.toast.emit("旅馆休息：HP +%d，MP +%d" % [hp_gain, mp_gain])
	else:
		EventBus.toast.emit("旅馆休息：状态已经满满了")


## 这件装备属于哪个槽位；非装备或没配 slot 的返回空串。
func equipment_slot_of(item_id: String) -> String:
	var item := DataLoader.get_item(item_id)
	if String(item.get("type", "")) != "equipment":
		return ""
	var slot := String(item.get("slot", ""))
	return slot if EQUIPMENT_SLOTS.has(slot) else ""


func is_item_equipped(item_id: String) -> bool:
	return item_id != "" and String(equipment.get(equipment_slot_of(item_id), "")) == item_id


## 穿上背包里的装备。同槽位已有装备会先脱下，属性一减一增，不会叠加。
func equip_item(item_id: String) -> bool:
	var slot := equipment_slot_of(item_id)
	if slot == "" or not has_item(item_id, 1):
		return false
	var old_id := String(equipment.get(slot, ""))
	if old_id == item_id:
		return false
	if old_id != "":
		_apply_equipment_stat(old_id, -1)
		flags.erase("equipped_" + old_id)
	equipment[slot] = item_id
	_apply_equipment_stat(item_id, 1)
	flags["equipped_" + item_id] = true
	EventBus.player_stats_changed.emit()
	EventBus.inventory_changed.emit()
	EventBus.toast.emit("装备了%s" % DataLoader.item_name(item_id))
	return true


## 卸下指定装备，只处理真正穿在身上的那件。
func unequip_item(item_id: String) -> bool:
	var slot := equipment_slot_of(item_id)
	if slot == "" or String(equipment.get(slot, "")) != item_id:
		return false
	equipment[slot] = ""
	flags.erase("equipped_" + item_id)
	_apply_equipment_stat(item_id, -1)
	EventBus.player_stats_changed.emit()
	EventBus.inventory_changed.emit()
	EventBus.toast.emit("卸下了%s" % DataLoader.item_name(item_id))
	return true


## 旧接口保留：现在装备先进入背包，再由菜单选择穿上。
func equip(item_id: String, _stat: String, _value: int) -> bool:
	return equip_item(item_id)


## sign=1 穿上，sign=-1 脱下。生命上限变化时同步调整当前 HP。
func _apply_equipment_stat(item_id: String, sign: int) -> void:
	var item := DataLoader.get_item(item_id)
	var stat := String(item.get("stat", ""))
	var value := int(item.get("value", 0)) * sign
	if stat not in ["atk", "def", "max_hp"] or value == 0:
		return
	player[stat] = maxi(0, int(player.get(stat, 0)) + value)
	if stat == "max_hp":
		if sign > 0:
			player["hp"] = int(player.get("hp", 0)) + value
		else:
			player["hp"] = mini(int(player.get("hp", 0)), int(player["max_hp"]))


## 队伍里是否已有某个同伴
func has_companion(companion_id: String) -> bool:
	return companion_id != "" and party.has(companion_id)


## 加入同伴。队伍满四人后不再加，重复加入也不会占位。
func add_companion(companion_id: String) -> bool:
	if companion_id == "" or companion_id == "hero" or has_companion(companion_id):
		return false
	if party.size() >= PARTY_SLOTS:
		return false
	party.append(companion_id)
	EventBus.toast.emit("%s加入了队伍" % DataLoader.companion_name(companion_id))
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


## 加物品，数量叠加。silent 用于宝箱/任务自己拼更具体的提示。
func add_item(item_id: String, count: int = 1, silent: bool = false) -> void:
	inventory[item_id] = int(inventory.get(item_id, 0)) + count
	EventBus.inventory_changed.emit()
	if not silent:
		EventBus.toast.emit("获得 %s ×%d" % [DataLoader.item_name(item_id), count])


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
	party = ["hero"]
	var saved_party: Variant = data.get("party", [])
	if saved_party is Array:
		for entry in saved_party:
			var member := String(entry)
			if member != "hero" and not party.has(member) and party.size() < PARTY_SLOTS:
				party.append(member)
	_restore_equipment(_dict_copy(data.get("equipment", {})))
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


## 读档时重建装备槽。旧存档没有 equipment 字段，只有 equipped_xxx 旗标，
## 这里顺手迁移；属性值已经在存档的 player 里，绝不能再加一次。
func _restore_equipment(saved: Dictionary) -> void:
	equipment = {"weapon": "", "shield": "", "accessory": ""}
	for slot in EQUIPMENT_SLOTS:
		var item_id := String(saved.get(slot, ""))
		if equipment_slot_of(item_id) == slot:
			equipment[slot] = item_id
	for key in flags.keys():
		var flag := String(key)
		if not flag.begins_with("equipped_"):
			continue
		var old_id := flag.trim_prefix("equipped_")
		var old_slot := equipment_slot_of(old_id)
		if old_slot != "" and String(equipment.get(old_slot, "")) == "":
			equipment[old_slot] = old_id
	# 装备必须留在背包里，否则卸下来就凭空消失
	for slot in EQUIPMENT_SLOTS:
		var equipped_id := String(equipment.get(slot, ""))
		if equipped_id != "" and not has_item(equipped_id, 1):
			inventory[equipped_id] = maxi(1, int(inventory.get(equipped_id, 0)))
	for key in flags.keys():
		if String(key).begins_with("equipped_"):
			flags.erase(key)
	for slot in EQUIPMENT_SLOTS:
		var final_id := String(equipment.get(slot, ""))
		if final_id != "":
			flags["equipped_" + final_id] = true


func _dict_copy(value: Variant) -> Dictionary:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	return {}


## 战斗请求进入时切到战斗态。战斗场景切换的实际工作在 Main 里监听。
func _on_battle_requested(_monster_id: String) -> void:
	set_state(State.BATTLE)
