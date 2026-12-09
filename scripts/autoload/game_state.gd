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
	## 准备数值：防御时积累，可用于减伤和强化下一击。每人一条，不共用。
	"readiness": 0,
	"gold": 100,
}

## 职业成长表：状态数值各自涨，魔法师 MP 涨得快、战士 HP/攻击涨得快。
const ROLE_GROWTH: Dictionary = {
	"warrior": {"hp": 8, "mp": 3, "atk": 2, "def": 1, "speed": 0},
	"mage": {"hp": 5, "mp": 6, "atk": 1, "def": 1, "speed": 1},
}
const READINESS_MAX := 100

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
## 职业定位：主角是战士，同伴由 companions.json 的 role 决定。
## 战士走物理路线（攻击/重击），魔法师走法术路线（火球/治疗）。
const HERO_ROLE := "warrior"
const HERO_SKILLS: Array[String] = ["attack", "power_attack", "defend", "item", "run"]
const ROLE_NAMES: Dictionary = {"warrior": "战士", "mage": "魔法师"}
## 同伴在战斗中的实时数值。地图/菜单/存档都读这里，
## 不能每次进战斗都从 companions.json 重造，否则受伤和 MP 消耗会丢失。
var companion_stats: Dictionary = {}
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
## 已击败的普通怪：记录消失坐标和剩余重生秒数。过图不再整批清空，
## 战斗中和菜单打开时倒计时暂停（由 _process 按状态门控）。
const FIELD_RESPAWN_SEC := 60.0
var defeated_monsters: Dictionary = {}
## 刚触发战斗的那只怪消失时的格子，战斗结算写回它的击败记录
var current_monster_cell: Vector2i = Vector2i.ZERO
## 已击败的剧情怪/Boss：永久保留，切地图也不会复活（宝箱封印靠它）
var permanent_defeated: Dictionary = {}


func is_monster_defeated(key: String) -> bool:
	return key != "" and (defeated_monsters.has(key) or permanent_defeated.has(key))


## respawnable=true 的怪记下消失坐标和 60 秒倒计时，false 的怪（Boss）进永久名单
func mark_monster_defeated(key: String, respawnable: bool = true, cell: Vector2i = Vector2i.ZERO) -> void:
	if key == "":
		return
	if respawnable:
		defeated_monsters[key] = {
			"cell": [cell.x, cell.y],
			"remaining": FIELD_RESPAWN_SEC,
		}
	else:
		permanent_defeated[key] = true


## 怪物消失时站在哪一格。旧档只存了 true，没有坐标时返回零向量。
func defeated_monster_cell(key: String) -> Vector2i:
	var rec: Variant = defeated_monsters.get(key, {})
	if rec is Dictionary:
		var cell: Variant = (rec as Dictionary).get("cell", [])
		if cell is Array and (cell as Array).size() >= 2:
			return Vector2i(int(cell[0]), int(cell[1]))
	return Vector2i.ZERO


## 剩余刷新秒数；<=0 表示可以立刻出现，-1 表示没有这条记录
func defeated_monster_remaining(key: String) -> float:
	if not defeated_monsters.has(key):
		return -1.0
	var rec: Variant = defeated_monsters[key]
	if rec is Dictionary:
		return maxf(0.0, float((rec as Dictionary).get("remaining", FIELD_RESPAWN_SEC)))
	return FIELD_RESPAWN_SEC


## 战斗/菜单期间冻结所有原地刷新倒计时；菜单本身会暂停场景树，这里再显式门控一次。
func is_respawn_paused() -> bool:
	return state == State.BATTLE or state == State.MENU


func _process(delta: float) -> void:
	if is_respawn_paused():
		return
	for key in defeated_monsters.keys():
		var rec: Variant = defeated_monsters[key]
		if rec is Dictionary:
			(rec as Dictionary)["remaining"] = maxf(0.0, float((rec as Dictionary).get("remaining", 0.0)) - delta)


## 旧档用绝对时间戳 respawn_at，新档用剩余秒数 remaining；读档时一次性换算。
func _migrate_respawn_records() -> void:
	for key in defeated_monsters.keys():
		var rec: Variant = defeated_monsters[key]
		if not rec is Dictionary:
			continue
		var d := rec as Dictionary
		if d.has("respawn_at"):
			var left := (float(d["respawn_at"]) - float(Time.get_ticks_msec())) / 1000.0
			d["remaining"] = maxf(0.0, left)
			d.erase("respawn_at")
		elif not d.has("remaining"):
			d["remaining"] = FIELD_RESPAWN_SEC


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
	_migrate_respawn_records()


## 新游戏：把内存状态清回初始值。标题画面选「新游戏」时调用，
## 这样即使之前在内存里读过档也不会把旧进度带进新局。
func reset_to_new() -> void:
	player = DEFAULT_PLAYER.duplicate()
	inventory = {"potion": 3}
	quests = {"cave_investigation": 0}
	flags = {}
	party = ["hero"]
	companion_stats = {}
	equipment = {"weapon": "", "shield": "", "accessory": ""}
	defeated_monsters = {}
	permanent_defeated = {}
	current_scene = "res://scenes/world/village.tscn"
	return_position = Vector2.ZERO
	pending_spawn = Vector2.ZERO
	current_monster_id = ""
	current_monster_key = ""
	current_monster_cell = Vector2i.ZERO
	current_monster_respawnable = true
	state = State.EXPLORE
	EventBus.player_stats_changed.emit()
	EventBus.inventory_changed.emit()


## 切换全局状态，同时广播变化。禁止重复切到同一状态。
func set_state(new_state: State) -> void:
	if new_state == state:
		return
	var old := state
	state = new_state
	EventBus.state_changed.emit(new_state, old)


func is_explore() -> bool:
	return state == State.EXPLORE


## 加经验（主角快捷入口）。每名角色各自升级，胜利经验不再全队共享。
func add_exp(amount: int) -> int:
	return add_member_exp("hero", amount)


## 给指定队员加经验，按他自己的职业表和成长数值升级。返回升了几级。
func add_member_exp(member_id: String, amount: int) -> int:
	if amount <= 0:
		return 0
	var st := member_state(member_id)
	if st.is_empty():
		return 0
	st["exp"] = int(st.get("exp", 0)) + amount
	var levels := 0
	var guard := 0
	while int(st["exp"]) >= exp_to_next_for(member_id) and guard < 100:
		st["exp"] = int(st["exp"]) - exp_to_next_for(member_id)
		st["level"] = int(st.get("level", 1)) + 1
		var growth: Dictionary = ROLE_GROWTH.get(role_of(member_id), ROLE_GROWTH["warrior"])
		for stat in ["hp", "mp", "atk", "def", "speed"]:
			var delta := int(growth.get(stat, 0))
			if delta == 0:
				continue
			if stat == "hp" or stat == "mp":
				st["max_" + stat] = int(st.get("max_" + stat, 0)) + delta
			else:
				st[stat] = int(st.get(stat, 0)) + delta
		st["hp"] = int(st.get("max_hp", 1))
		st["mp"] = int(st.get("max_mp", 0))
		levels += 1
		guard += 1
	if levels > 0:
		EventBus.player_stats_changed.emit()
		EventBus.toast.emit("%s 升到 Lv.%d" % [
			DataLoader.companion_name(member_id), int(st["level"]),
		])
	return levels


## 每名角色自己的升级经验：魔法师略快，战士略慢。
func exp_to_next_for(member_id: String) -> int:
	var st := member_state(member_id)
	var lv := int(st.get("level", 1)) if not st.is_empty() else 1
	if role_of(member_id) == "mage":
		return 16 + lv * 8
	return 20 + lv * 10


func exp_to_next_level() -> int:
	return exp_to_next_for("hero")


## 准备数值：只在战斗中积累，上限 100，旅馆休息后清零。
func add_readiness(member_id: String, amount: int) -> int:
	var st := member_state(member_id)
	if st.is_empty():
		return 0
	var before := int(st.get("readiness", 0))
	st["readiness"] = clampi(before + amount, 0, READINESS_MAX)
	return int(st["readiness"]) - before


func readiness_of(member_id: String) -> int:
	return int(member_state(member_id).get("readiness", 0))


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
	var hp_before := _party_hp_total()
	var mp_before := _party_mp_total()
	restore_party_full()
	flags["inn_checkpoint"] = true
	EventBus.player_stats_changed.emit()
	var hp_gain := _party_hp_total() - hp_before
	var mp_gain := _party_mp_total() - mp_before
	if hp_gain > 0 or mp_gain > 0:
		EventBus.toast.emit("旅馆休息：全队 HP +%d，MP +%d" % [hp_gain, mp_gain])
	else:
		EventBus.toast.emit("旅馆休息：状态已经满满了")


## 战败/旅馆共用的全队恢复。主角和所有已入队同伴一次回满。
func restore_party_full() -> void:
	player["hp"] = int(player.get("max_hp", 0))
	player["mp"] = int(player.get("max_mp", 0))
	player["readiness"] = 0
	for id in companion_stats.keys():
		var st: Dictionary = companion_stats[id]
		st["hp"] = int(st.get("max_hp", 0))
		st["mp"] = int(st.get("max_mp", 0))
		st["readiness"] = 0


func _party_hp_total() -> int:
	var total := int(player.get("hp", 0))
	for st in companion_stats.values():
		total += int((st as Dictionary).get("hp", 0))
	return total


func _party_mp_total() -> int:
	var total := int(player.get("mp", 0))
	for st in companion_stats.values():
		total += int((st as Dictionary).get("mp", 0))
	return total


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


## 队员职业：主角固定战士，同伴看 companions.json 的 role 字段
func role_of(member_id: String) -> String:
	if member_id == "hero":
		return HERO_ROLE
	return String(DataLoader.get_companion(member_id).get("role", "warrior"))


func role_name_of(member_id: String) -> String:
	return String(ROLE_NAMES.get(role_of(member_id), "战士"))


## 该队员在战斗里能用的指令 id 列表。道具/逃跑人人都有，攻击人人都有。
func skills_for(member_id: String) -> Array[String]:
	if member_id == "hero":
		return HERO_SKILLS.duplicate()
	var data := DataLoader.get_companion(member_id)
	var ids: Array[String] = ["attack", "defend", "item", "run"]
	if data.has("skills"):
		ids.clear()
		for entry in data.get("skills", []):
			ids.append(String(entry))
	return ids


## 队员数值字典：主角读 player，同伴读 companion_stats。
## 返回的是字典引用，战斗场景可以直接改 hp/mp，退出战斗就生效。
func member_state(member_id: String) -> Dictionary:
	if member_id == "hero":
		return player
	if not companion_stats.has(member_id):
		_init_companion_state(member_id)
	if not companion_stats.has(member_id):
		return {}
	return companion_stats[member_id]


## 同伴首次入队时按数据表建立一份可变的战斗数值，之后不再从表里重造
func _init_companion_state(member_id: String) -> void:
	if member_id == "hero" or companion_stats.has(member_id):
		return
	var data := DataLoader.get_companion(member_id)
	if data.is_empty():
		return
	var max_hp := int(data.get("max_hp", 1))
	var max_mp := int(data.get("max_mp", 0))
	companion_stats[member_id] = {
		"level": int(data.get("level", 1)),
		"exp": 0,
		"readiness": 0,
		"hp": max_hp, "max_hp": max_hp,
		"mp": max_mp, "max_mp": max_mp,
		"atk": int(data.get("atk", 1)), "def": int(data.get("def", 0)),
		"speed": int(data.get("speed", 1)),
	}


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
	_init_companion_state(companion_id)
	EventBus.toast.emit("%s（%s）加入了队伍" % [
		DataLoader.companion_name(companion_id), role_name_of(companion_id),
	])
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
	_migrate_respawn_records()
	permanent_defeated = _dict_copy(data.get("permanent_defeated", {}))
	# 兼容旧存档：那时 Boss 也记在 defeated_monsters，切图后会被误刷新
	for key in defeated_monsters.keys():
		if String(key).ends_with("_boss"):
			permanent_defeated[key] = true
			defeated_monsters.erase(key)
	party = ["hero"]
	companion_stats = {}
	var saved_party: Variant = data.get("party", [])
	if saved_party is Array:
		for entry in saved_party:
			var member := String(entry)
			if member != "hero" and not party.has(member) and party.size() < PARTY_SLOTS:
				party.append(member)
				_init_companion_state(member)
	# 同伴的 HP/MP 是战斗中真实消耗过的数值，必须跟着存档走。
	# 旧档没有这个字段时上面已经按数据表初始化成满状态。
	var saved_stats: Variant = data.get("companion_stats", {})
	if saved_stats is Dictionary:
		for key in (saved_stats as Dictionary).keys():
			var member_id := String(key)
			if not party.has(member_id):
				continue
			var st := member_state(member_id)
			var saved: Dictionary = (saved_stats as Dictionary)[key]
			for field in saved.keys():
				st[field] = saved[field]
	_restore_equipment(_dict_copy(data.get("equipment", {})))
	current_scene = String(data.get("current_scene", "res://scenes/world/village.tscn"))
	var pos: Variant = data.get("return_position", [0, 0])
	if pos is Array and (pos as Array).size() >= 2:
		return_position = Vector2(float(pos[0]), float(pos[1]))
	current_monster_id = ""
	current_monster_key = ""
	current_monster_cell = Vector2i.ZERO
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
