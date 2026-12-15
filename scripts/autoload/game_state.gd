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
	## B4 扩展属性：魔力加强法术、精神加强治疗、幸运提高逃跑成功率。
	"magic": 4,
	"spirit": 5,
	"luck": 5,
	## 准备数值：防御时积累，可用于减伤和强化下一击。每人一条，不共用。
	"readiness": 0,
	"gold": 100,
}

## 职业成长表：状态数值各自涨，魔法师 MP/魔力涨得快、战士 HP/攻击涨得快。
const ROLE_GROWTH: Dictionary = {
	"warrior": {"hp": 8, "mp": 3, "atk": 2, "def": 1, "speed": 0, "magic": 1, "spirit": 1, "luck": 1},
	"mage": {"hp": 5, "mp": 6, "atk": 1, "def": 1, "speed": 1, "magic": 3, "spirit": 2, "luck": 1},
}
const READINESS_MAX := 100
## B2 等级上限：到顶后不再升级，经验停在满级状态。教程规模定 20 级足够通关。
const MAX_LEVEL := 20
## B4 扩展属性清单与初始值：旧档缺字段时按职业补齐，不用重新练。
const EXTRA_STATS: Array[String] = ["magic", "spirit", "luck"]
const BASE_EXTRA_STATS: Dictionary = {
	"warrior": {"magic": 4, "spirit": 5, "luck": 5},
	"mage": {"magic": 14, "spirit": 10, "luck": 7},
}

var state: State = State.EXPLORE
var player: Dictionary = DEFAULT_PLAYER.duplicate()
## 背包：物品 id -> 数量
var inventory: Dictionary = {"potion": 3}
## 任务状态：quest_id -> 0未接 1进行中 2已完成
var quests: Dictionary = {"cave_investigation": 0}
## 剧情旗标：供分支对话判断
var flags: Dictionary = {}
## 装备槽：FF 式六格——左右手（武器/盾都能进）、身体、头盔、鞋子、饰品。
## 每名队员各自一份装备表，存 member_equipment[member_id]。
const EQUIPMENT_SLOTS: Array[String] = ["hand_r", "hand_l", "body", "head", "feet", "accessory"]
const SLOT_NAMES: Dictionary = {
	"hand_r": "右手",
	"hand_l": "左手",
	"body": "衣服",
	"head": "头盔",
	"feet": "鞋子",
	"accessory": "饰品",
}
## 队员装备表：member_id -> {槽位: 物品id}。主角和同伴各穿各的。
var member_equipment: Dictionary = {}
## 通用指令：人人都有，不参与装备，固定占战斗指令的攻击/防御/道具/逃跑四格。
const CORE_COMMANDS: Array[String] = ["attack", "defend", "item", "run"]
## 可装备技能槽：每名队员固定 3 格。初始技能也算在 3 格里，可以卸下换新。
const EQUIPPED_SKILL_CAP: int = 3
## 三个技能槽在战斗 slots 数组里的下标：魔法键(2) / 治疗键(3) / 扩展键(8)。
const SKILL_SLOT_INDICES: Array[int] = [1, 2, 6]
## 已拥有技能池：member_id -> Array[String]。初始技能 + 商店买到的技能都记这里。
## 买了不会自动上场，要玩家在状态栏手动装进 3 个技能槽。
var owned_skills: Dictionary = {}
## 当前装备的技能：member_id -> Array[String]，最多 3 个，顺序对应三个技能槽。
var equipped_skills: Dictionary = {}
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
var current_scene: String = ScenePaths.SCENE_VILLAGE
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


## 一份空装备表：六个槽位全空。
func _empty_equipment() -> Dictionary:
	return {"hand_r": "", "hand_l": "", "body": "", "head": "", "feet": "", "accessory": ""}


## 取某队员的装备表，没有就补一份空的再返回（引用，可直接改）。
func member_equipment_of(member_id: String) -> Dictionary:
	if not member_equipment.has(member_id):
		member_equipment[member_id] = _empty_equipment()
	return member_equipment[member_id]


## 某队员的已拥有技能池（初始 + 购买），没有就补空数组再返回引用。
func owned_skills_of(member_id: String) -> Array[String]:
	if not owned_skills.has(member_id):
		owned_skills[member_id] = [] as Array[String]
	return owned_skills[member_id]


## 某队员当前装备的技能（最多 3 个），没有就补空数组再返回引用。
func equipped_skills_of(member_id: String) -> Array[String]:
	if not equipped_skills.has(member_id):
		equipped_skills[member_id] = [] as Array[String]
	return equipped_skills[member_id]


## 队员的职业初始技能：主角是重击，同伴取 companions.json 的 skills 字段。
## 初始技能进「已拥有池」并默认装在技能槽里，之后可卸下换成新买的。
func initial_skills_of(member_id: String) -> Array[String]:
	var ids: Array[String] = []
	if member_id == "hero":
		ids.append("power_attack")
	else:
		for entry in DataLoader.get_companion(member_id).get("skills", []):
			var skill_id := String(entry)
			if not CORE_COMMANDS.has(skill_id) and not ids.has(skill_id):
				ids.append(skill_id)
	return ids


## 给队员补齐初始技能池与默认装备：入队/开局/读档都走这里，重复调用不会重复加。
func ensure_initial_skills(member_id: String) -> void:
	if member_state(member_id).is_empty():
		return
	var owned := owned_skills_of(member_id)
	var equipped := equipped_skills_of(member_id)
	for skill_id in initial_skills_of(member_id):
		if not owned.has(skill_id):
			owned.append(skill_id)
		if equipped.size() < EQUIPPED_SKILL_CAP and not equipped.has(skill_id):
			equipped.append(skill_id)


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
	member_equipment = {"hero": _empty_equipment()}
	owned_skills = {}
	equipped_skills = {}
	ensure_initial_skills("hero")
	defeated_monsters = {}
	permanent_defeated = {}
	current_scene = ScenePaths.SCENE_VILLAGE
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
## B2：满级后不再吃经验；B3：升级只按上限增量补 HP/MP，不再无条件回满。
func add_member_exp(member_id: String, amount: int) -> int:
	if amount <= 0:
		return 0
	var st := member_state(member_id)
	if st.is_empty():
		return 0
	if int(st.get("level", 1)) >= MAX_LEVEL:
		st["exp"] = 0
		return 0
	st["exp"] = int(st.get("exp", 0)) + amount
	var levels := 0
	var guard := 0
	while int(st["exp"]) >= exp_to_next_for(member_id) and int(st["level"]) < MAX_LEVEL and guard < 100:
		st["exp"] = int(st["exp"]) - exp_to_next_for(member_id)
		st["level"] = int(st.get("level", 1)) + 1
		var growth: Dictionary = ROLE_GROWTH.get(role_of(member_id), ROLE_GROWTH["warrior"])
		var hp_gain := 0
		var mp_gain := 0
		for stat in ["hp", "mp", "atk", "def", "speed", "magic", "spirit", "luck"]:
			var delta := int(growth.get(stat, 0))
			if delta == 0:
				continue
			if stat == "hp" or stat == "mp":
				st["max_" + stat] = int(st.get("max_" + stat, 0)) + delta
				if stat == "hp":
					hp_gain = delta
				else:
					mp_gain = delta
			else:
				st[stat] = int(st.get(stat, 0)) + delta
		# B3：升级不等于免费住旅馆。只把本次上限增量补给当前值，
		# 战斗中受的伤照旧留着，想回满还得去旅馆或用药。
		st["hp"] = mini(int(st.get("hp", 0)) + hp_gain, int(st.get("max_hp", 1)))
		st["mp"] = mini(int(st.get("mp", 0)) + mp_gain, int(st.get("max_mp", 0)))
		levels += 1
		guard += 1
	if int(st.get("level", 1)) >= MAX_LEVEL:
		st["exp"] = 0
	if levels > 0:
		EventBus.player_stats_changed.emit()
		EventBus.toast.emit("%s 升到 Lv.%d%s" % [
			DataLoader.companion_name(member_id), int(st["level"]),
			"（已满级）" if int(st["level"]) >= MAX_LEVEL else "",
		])
	return levels


## 每名角色自己的升级经验：魔法师略快，战士略慢。满级返回 0，UI 据此显示 MAX。
func exp_to_next_for(member_id: String) -> int:
	var st := member_state(member_id)
	var lv := int(st.get("level", 1)) if not st.is_empty() else 1
	if lv >= MAX_LEVEL:
		return 0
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
	return heal_member_hp("hero", amount)


## 回复 MP，不超过上限。返回实际回复量。
func heal_mp(amount: int) -> int:
	return heal_member_mp("hero", amount)


## 给指定队员回 HP/MP：菜单用药可选目标，战斗结算也走这里。
func heal_member_hp(member_id: String, amount: int) -> int:
	var st := member_state(member_id)
	if st.is_empty() or amount <= 0:
		return 0
	var before := int(st.get("hp", 0))
	st["hp"] = mini(before + amount, int(st.get("max_hp", 1)))
	var healed := int(st["hp"]) - before
	if healed > 0:
		EventBus.player_stats_changed.emit()
	return healed


func heal_member_mp(member_id: String, amount: int) -> int:
	var st := member_state(member_id)
	if st.is_empty() or amount <= 0:
		return 0
	var before := int(st.get("mp", 0))
	st["mp"] = mini(before + amount, int(st.get("max_mp", 1)))
	var healed := int(st["mp"]) - before
	if healed > 0:
		EventBus.player_stats_changed.emit()
	return healed


## 复活：只把倒下（HP<=0）的队员拉起来，直接设到 amount（不超过上限）。
## 站着的人用不了复活药，返回 0。返回实际回复量。
func revive_member(member_id: String, amount: int) -> int:
	var st := member_state(member_id)
	if st.is_empty() or amount <= 0 or int(st.get("hp", 0)) > 0:
		return 0
	st["hp"] = mini(amount, int(st.get("max_hp", 1)))
	EventBus.player_stats_changed.emit()
	return int(st["hp"])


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


## 这件装备属于哪类槽位：武器/盾 → "hand"（左右手都行），其余是身体/头盔/鞋子/饰品。
## 非装备或没配 slot 的返回空串。
func equipment_slot_of(item_id: String) -> String:
	var item := DataLoader.get_item(item_id)
	if String(item.get("type", "")) != "equipment":
		return ""
	return String(item.get("slot", ""))


## 装备是否允许该职业穿：物品表带 allowed_roles 就限这些职业，没写则人人可穿。
func can_wear_item(member_id: String, item_id: String) -> bool:
	var item := DataLoader.get_item(item_id)
	var roles: Variant = item.get("allowed_roles", [])
	if roles is Array and not (roles as Array).is_empty():
		var allowed: Array = roles as Array
		return allowed.has(role_of(member_id))
	return true


## 这件装备能穿进哪些具体槽位。武器和盾牌左右手都可以。
func item_slots_of(item_id: String) -> Array[String]:
	var slots: Array[String] = []
	var category := equipment_slot_of(item_id)
	if category == "":
		return slots
	if category == "hand":
		slots.append_array(["hand_r", "hand_l"])
	elif EQUIPMENT_SLOTS.has(category):
		slots.append(category)
	return slots


## 有没有任何队员穿着这件装备（商店"已装备"标签、出售前卸下都用它）
func is_item_equipped(item_id: String) -> bool:
	return equipped_count(item_id) > 0


## 这件装备被穿在几个槽位上。同种装备可以买多件，多人各穿一件也算合法。
func equipped_count(item_id: String) -> int:
	if item_id == "":
		return 0
	var used := 0
	for member_id in member_equipment.keys():
		var eq: Dictionary = member_equipment[member_id]
		for slot in EQUIPMENT_SLOTS:
			if String(eq.get(slot, "")) == item_id:
				used += 1
	return used


## 指定队员是否穿着这件装备
func is_item_equipped_by(member_id: String, item_id: String) -> bool:
	if item_id == "":
		return false
	var eq := member_equipment_of(member_id)
	for slot in EQUIPMENT_SLOTS:
		if String(eq.get(slot, "")) == item_id:
			return true
	return false


## 这件装备现在穿在谁身上，没人穿返回空串。
func wearer_of(item_id: String) -> String:
	if item_id == "":
		return ""
	for member_id in member_equipment.keys():
		if is_item_equipped_by(member_id, item_id):
			return member_id
	return ""


## 给指定队员穿上背包里的装备。
## 武器/盾默认先进空的那只手（右手优先），两手都满才替换右手；
## 其余类型只有唯一槽位，同槽已有别的装备会先脱下。
func equip_item(member_id: String, item_id: String, slot_hint: String = "") -> bool:
	if not can_wear_item(member_id, item_id):
		EventBus.toast.emit("%s穿不了%s（职业不符）" % [
			member_display_name(member_id), DataLoader.item_name(item_id),
		])
		return false
	var slots := item_slots_of(item_id)
	if slots.is_empty() or not has_item(item_id, 1) or member_state(member_id).is_empty():
		return false
	# 同种装备可买多件：穿在身上的件数不能超过背包持有数，保证卸下后能收回一件
	if equipped_count(item_id) >= int(inventory.get(item_id, 0)):
		EventBus.toast.emit("背包里没有多余的%s了" % DataLoader.item_name(item_id))
		return false
	# 选目标槽位：提示槽位合法就用提示，否则挑第一个空槽，全满退回第一格
	var slot := ""
	if slot_hint != "" and slots.has(slot_hint):
		slot = slot_hint
	else:
		for candidate in slots:
			if String(member_equipment_of(member_id).get(candidate, "")) == "":
				slot = candidate
				break
		if slot == "":
			slot = slots[0]
	var eq := member_equipment_of(member_id)
	var old_id := String(eq.get(slot, ""))
	if old_id != "":
		_apply_equipment_stat(member_id, old_id, -1)
	eq[slot] = item_id
	_apply_equipment_stat(member_id, item_id, 1)
	EventBus.player_stats_changed.emit()
	EventBus.inventory_changed.emit()
	EventBus.toast.emit("%s装备了%s（%s）" % [
		member_display_name(member_id), DataLoader.item_name(item_id),
		String(SLOT_NAMES.get(slot, slot)),
	])
	return true


## 指定队员卸下装备。
func unequip_item(member_id: String, item_id: String) -> bool:
	var eq := member_equipment_of(member_id)
	for slot in EQUIPMENT_SLOTS:
		if String(eq.get(slot, "")) != item_id:
			continue
		eq[slot] = ""
		_apply_equipment_stat(member_id, item_id, -1)
		EventBus.player_stats_changed.emit()
		EventBus.inventory_changed.emit()
		EventBus.toast.emit("%s卸下了%s" % [member_display_name(member_id), DataLoader.item_name(item_id)])
		return true
	return false


## 最多卸下 want 件穿在身上的同种装备：商店卖装备前调用，避免装备栏指向已消失的物品。
## 同种装备可买多件，卖几件就最多卸几件。
func unequip_item_everywhere(item_id: String, want: int = 1) -> int:
	var done := 0
	while done < want:
		var wearer := wearer_of(item_id)
		if wearer == "":
			break
		if not unequip_item(wearer, item_id):
			break
		done += 1
	return done


## 旧接口保留：装备先进背包，再由菜单选择给谁穿上。
func equip(item_id: String, _stat: String, _value: int) -> bool:
	return equip_item("hero", item_id)


## 队员显示名：主角用玩家改过的名字，同伴用 companions.json 的名字。
func member_display_name(member_id: String) -> String:
	if member_id == "hero":
		return String(player.get("name", "小勇者"))
	return DataLoader.companion_name(member_id)


## sign=1 穿上，sign=-1 脱下。生命上限变化时同步调整当前 HP。
func _apply_equipment_stat(member_id: String, item_id: String, sign: int) -> void:
	var st := member_state(member_id)
	if st.is_empty():
		return
	var item := DataLoader.get_item(item_id)
	var stat := String(item.get("stat", ""))
	var value := int(item.get("value", 0)) * sign
	if stat not in ["atk", "def", "max_hp", "speed", "magic", "spirit"] or value == 0:
		return
	st[stat] = maxi(0, int(st.get(stat, 0)) + value)
	if stat == "max_hp":
		if sign > 0:
			st["hp"] = int(st.get("hp", 0)) + value
		else:
			st["hp"] = mini(int(st.get("hp", 0)), int(st["max_hp"]))


## 队员职业：主角固定战士，同伴看 companions.json 的 role 字段
func role_of(member_id: String) -> String:
	if member_id == "hero":
		return HERO_ROLE
	return String(DataLoader.get_companion(member_id).get("role", "warrior"))


func role_name_of(member_id: String) -> String:
	return String(ROLE_NAMES.get(role_of(member_id), "战士"))


## 该队员在战斗里能用的全部指令：四个通用指令 + 已装备技能（最多 3 个）。
func skills_for(member_id: String) -> Array[String]:
	var ids: Array[String] = []
	ids.append_array(CORE_COMMANDS)
	for skill_id in equipped_skills_of(member_id):
		if not ids.has(skill_id):
			ids.append(skill_id)
	return ids


## 队员是否已拥有某技能（含通用指令）。买来没装也算拥有。
func knows_skill(member_id: String, skill_id: String) -> bool:
	if CORE_COMMANDS.has(skill_id):
		return true
	return owned_skills_of(member_id).has(skill_id)


## 队员当前是否把这个技能装在战斗槽里
func has_skill_equipped(member_id: String, skill_id: String) -> bool:
	return equipped_skills_of(member_id).has(skill_id)


## 商店购入技能：只进「已拥有池」，不会自动装备。队伍里没有对应职业时返回 false。
func learn_skill(member_id: String, skill_id: String) -> bool:
	if member_state(member_id).is_empty() or DataLoader.get_skill(skill_id).is_empty():
		return false
	var owned := owned_skills_of(member_id)
	if owned.has(skill_id):
		return false
	owned.append(skill_id)
	EventBus.toast.emit("%s买到了%s（到状态栏装备后才能用）" % [
		member_display_name(member_id), String(DataLoader.get_skill(skill_id).get("name", skill_id)),
	])
	EventBus.inventory_changed.emit()
	return true


## 技能是否允许该职业使用：技能表带 role 就限职业，没写则人人可用。
func can_use_skill(member_id: String, skill_id: String) -> bool:
	var skill := DataLoader.get_skill(skill_id)
	if skill.is_empty():
		return false
	var role := String(skill.get("role", ""))
	if role == "":
		return true
	return role_of(member_id) == role


## 把已拥有的技能装进战斗槽（最多 3 个）。没拥有/职业不符/已满/重复都拒绝。
func equip_skill(member_id: String, skill_id: String) -> bool:
	if not knows_skill(member_id, skill_id) or CORE_COMMANDS.has(skill_id):
		return false
	if not can_use_skill(member_id, skill_id):
		EventBus.toast.emit("%s用不了%s（职业不符）" % [
			member_display_name(member_id), String(DataLoader.get_skill(skill_id).get("name", skill_id)),
		])
		return false
	var equipped := equipped_skills_of(member_id)
	if equipped.has(skill_id):
		return false
	if equipped.size() >= EQUIPPED_SKILL_CAP:
		EventBus.toast.emit("技能位已满（最多 %d 个），先卸下一个" % EQUIPPED_SKILL_CAP)
		return false
	equipped.append(skill_id)
	EventBus.toast.emit("%s装备了%s" % [
		member_display_name(member_id), String(DataLoader.get_skill(skill_id).get("name", skill_id)),
	])
	EventBus.player_stats_changed.emit()
	return true


## 从战斗槽卸下技能，腾出位置换别的。通用指令不在槽里，卸不掉。
func unequip_skill(member_id: String, skill_id: String) -> bool:
	var equipped := equipped_skills_of(member_id)
	if not equipped.has(skill_id):
		return false
	equipped.erase(skill_id)
	EventBus.toast.emit("%s卸下了%s" % [
		member_display_name(member_id), String(DataLoader.get_skill(skill_id).get("name", skill_id)),
	])
	EventBus.player_stats_changed.emit()
	return true


## 队员数值字典：主角读 player，同伴读 companion_stats。
## 返回的是字典引用，战斗场景可以直接改 hp/mp，退出战斗就生效。
func member_state(member_id: String) -> Dictionary:
	if member_id == "hero":
		_ensure_extra_stats(player, "hero")
		return player
	if not companion_stats.has(member_id):
		_init_companion_state(member_id)
	if not companion_stats.has(member_id):
		return {}
	var st: Dictionary = companion_stats[member_id]
	_ensure_extra_stats(st, member_id)
	return st


## 旧档兼容：没有魔力/精神/幸运时按职业补初始值；
## 超出等级上限的旧档压回上限（已经长出来的属性保留，不倒扣）。
func _ensure_extra_stats(st: Dictionary, member_id: String) -> void:
	if st.is_empty():
		return
	var base: Dictionary = BASE_EXTRA_STATS.get(role_of(member_id), BASE_EXTRA_STATS["warrior"])
	for stat in EXTRA_STATS:
		if not st.has(stat):
			st[stat] = int(base.get(stat, 0))
	if int(st.get("level", 1)) > MAX_LEVEL:
		st["level"] = MAX_LEVEL
		st["exp"] = 0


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
	var base: Dictionary = BASE_EXTRA_STATS.get(role_of(member_id), BASE_EXTRA_STATS["warrior"])
	for stat in EXTRA_STATS:
		companion_stats[member_id][stat] = int(base.get(stat, 0))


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
	ensure_initial_skills(companion_id)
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
## 读档总入口：按职责分四步恢复，顺序不能乱（队伍要先建好，技能和装备才找得到人）。
func restore_from_save(data: Dictionary) -> void:
	_restore_core(data)
	_restore_party_and_companions(data)
	_restore_skills_and_equipment(data)
	_restore_scene_and_notify(data)


## 第一步：主角数值、背包、任务、旗标、击败记录（含 Boss 归档和重生计时迁移）。
func _restore_core(data: Dictionary) -> void:
	var p: Dictionary = data.get("player", {})
	if not p.is_empty():
		player = p.duplicate(true)
	_ensure_extra_stats(player, "hero")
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


## 第二步：队伍名单 + 每个同伴的独立状态（HP/MP 是战斗里真实扣过的，跟着存档走）。
func _restore_party_and_companions(data: Dictionary) -> void:
	party = ["hero"]
	companion_stats = {}
	var saved_party: Variant = data.get("party", [])
	if saved_party is Array:
		for entry in saved_party:
			var member := String(entry)
			if member != "hero" and not party.has(member) and party.size() < PARTY_SLOTS:
				party.append(member)
				_init_companion_state(member)
	# 旧档没有 companion_stats 时，上面已按数据表初始化成满状态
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
			_ensure_extra_stats(st, member_id)


## 第三步：技能池/已装技能 + 六槽装备。
## 存档可丢弃，所以只读新格式；缺字段时按职业补初始技能，不做旧档迁移。
func _restore_skills_and_equipment(data: Dictionary) -> void:
	owned_skills = {}
	equipped_skills = {}
	var saved_owned: Variant = data.get("owned_skills", {})
	if saved_owned is Dictionary:
		for key in (saved_owned as Dictionary).keys():
			var member_id := String(key)
			if member_id != "hero" and not party.has(member_id):
				continue
			var owned: Array[String] = []
			for entry in (saved_owned as Dictionary)[key]:
				owned.append(String(entry))
			owned_skills[member_id] = owned
	var saved_equipped: Variant = data.get("equipped_skills", {})
	if saved_equipped is Dictionary:
		for key in (saved_equipped as Dictionary).keys():
			var member_id := String(key)
			if member_id != "hero" and not party.has(member_id):
				continue
			var equipped: Array[String] = []
			for entry in (saved_equipped as Dictionary)[key]:
				var skill_id := String(entry)
				if equipped.size() < EQUIPPED_SKILL_CAP and not equipped.has(skill_id):
					equipped.append(skill_id)
			equipped_skills[member_id] = equipped
	# 队伍里每个成员都补齐初始技能（读档可能来自更早的版本）
	for member_id in party:
		ensure_initial_skills(member_id)
	member_equipment = {}
	var saved_eq: Variant = data.get("member_equipment", {})
	if saved_eq is Dictionary and not (saved_eq as Dictionary).is_empty():
		for key in (saved_eq as Dictionary).keys():
			var member_id := String(key)
			if member_id != "hero" and not party.has(member_id):
				continue
			var eq := _empty_equipment()
			var saved_slots: Dictionary = (saved_eq as Dictionary)[key]
			for slot in EQUIPMENT_SLOTS:
				var item_id := String(saved_slots.get(slot, ""))
				if item_id != "" and item_slots_of(item_id).has(slot):
					eq[slot] = item_id
			member_equipment[member_id] = eq
	if not member_equipment.has("hero"):
		member_equipment["hero"] = _empty_equipment()


## 第四步：地图与落点、清掉战斗临时状态，最后广播信号让 UI 刷新。
func _restore_scene_and_notify(data: Dictionary) -> void:
	current_scene = String(data.get("current_scene", ScenePaths.SCENE_VILLAGE))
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


func _dict_copy(value: Variant) -> Dictionary:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	return {}


## 战斗请求进入时切到战斗态。战斗场景切换的实际工作在 Main 里监听。
func _on_battle_requested(_monster_id: String) -> void:
	set_state(State.BATTLE)
