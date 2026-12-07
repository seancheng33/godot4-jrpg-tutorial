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


func _ready() -> void:
	monsters = _load("res://data/monsters.json")
	skills = _load("res://data/skills.json")
	items = _load("res://data/items.json")
	dialogues = _load("res://data/dialogues.json")
	quests = _load("res://data/quests.json")
	shops = _load("res://data/shop.json")
	companions = _load("res://data/companions.json")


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
