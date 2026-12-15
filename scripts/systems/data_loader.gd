extends Node
## 数据表统一入口。所有 JSON 在 _ready 时一次性读入内存，之后按需查询。
## 数据驱动的好处：改数值不用动代码，教程后期加怪物/道具只改 JSON。

var monsters: Dictionary = {}
var skills: Dictionary = {}
var items: Dictionary = {}
var dialogues: Dictionary = {}
var quests: Dictionary = {}
var shops: Dictionary = {}
var companions: Dictionary = {}
## A3 异常状态定义（中毒/麻痹/虚弱），由 statuses.json 驱动。
var statuses: Dictionary = {}


func _ready() -> void:
	monsters = _load("res://data/monsters.json")
	skills = _load("res://data/skills.json")
	items = _load("res://data/items.json")
	dialogues = _load("res://data/dialogues.json")
	quests = _load("res://data/quests.json")
	shops = _load("res://data/shop.json")
	companions = _load("res://data/companions.json")
	statuses = _load("res://data/statuses.json")


func _load(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("DataLoader: 无法读取 %s，错误码 %d" % [path, FileAccess.get_open_error()])
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		return parsed
	push_error("DataLoader: %s 不是合法的 JSON 对象" % path)
	return {}


func get_monster(id: String) -> Dictionary:
	return monsters.get(id, {})


func get_skill(id: String) -> Dictionary:
	return skills.get(id, {})


func get_item(id: String) -> Dictionary:
	return items.get(id, {})


func get_status(id: String) -> Dictionary:
	return statuses.get(id, {})


func get_dialogue(id: String) -> Dictionary:
	return dialogues.get(id, {})


func get_quest(id: String) -> Dictionary:
	return quests.get(id, {})


func get_shop(id: String) -> Dictionary:
	return shops.get(id, {})


func get_companion(id: String) -> Dictionary:
	return companions.get(id, {})


func companion_name(id: String) -> String:
	if id == "hero":
		return "小勇者"
	return String(get_companion(id).get("name", id))


func item_name(id: String) -> String:
	var data := get_item(id)
	return String(data.get("name", id))


## 道具效果短文本：包裹格/战斗道具菜单/商店都用它标注具体数值。
## 消耗品写 HP/MP 回复量，装备写属性加成，任务/钥匙道具返回空串。
func item_effect_text(id: String) -> String:
	var data := get_item(id)
	if data.is_empty():
		return ""
	var value := int(data.get("value", 0))
	match String(data.get("type", "")):
		"heal":
			return "HP +%d" % value
		"heal_mp":
			return "MP +%d" % value
		"revive":
			return "复活 HP %d%%" % value
		"equipment":
			var stat := String(data.get("stat", ""))
			var label: String = String({
				"atk": "攻击", "def": "防御", "max_hp": "生命上限",
				"speed": "速度", "magic": "魔力", "spirit": "精神",
			}.get(stat, stat))
			return "%s +%d" % [String(label), value] if label != "" and value != 0 else ""
		_:
			return ""


## 是否可在包裹里出售：钥匙、任务道具等特殊物品不可卖。
func item_sellable(id: String) -> bool:
	var data := get_item(id)
	if data.is_empty():
		return false
	if String(data.get("type", "")) in ["key", "quest"]:
		return false
	return int(data.get("price", 0)) > 0


## 出售价：商店价的一半，至少 1 G。
func item_sell_price(id: String) -> int:
	if not item_sellable(id):
		return 0
	return maxi(1, int(int(get_item(id).get("price", 0)) / 2))
