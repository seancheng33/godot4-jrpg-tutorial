extends Area2D
## 宝箱：靠近出提示，按空格开箱拿东西。
## 可以要求先击败指定怪物（Boss 守宝箱），没打完就给提示。
## 开箱状态记进 GameState.flags，重进地图不会重置。

## 开箱后获得的道具 id
@export var item_id: String = "ancient_relic"
## 道具数量
@export var item_count: int = 1
## 守箱怪的 instance_key；留空表示不需要打 Boss
@export var boss_key: String = "cave_b2_boss"
## 开箱标记（存进 GameState.flags 的键名）
@export var flag_key: String = "b2_chest_opened"
## 开箱提示前缀，后面会自动拼「物品名 ×数量」
@export var open_text: String = "宝箱获得"
## 主线遗物箱交差后要彻底封死；隐藏宝箱等额外奖励不受主线完成影响
@export var sealed_after_quest: bool = true

const TILE_SIZE := 64.0

@onready var sprite: Sprite2D = $Sprite2D
@onready var prompt_label: Label = get_node_or_null("Prompt")

var _opened := false
var _player_in_range := false


func _ready() -> void:
	add_to_group("chest")
	# 严格按布尔判断；任务已交（遗物已交出去）时一律视为开过，杜绝重复领奖
	_opened = bool(GameState.flags.get(flag_key, false)) or (sealed_after_quest and GameState.has_flag("quest_done"))
	_refresh_texture()
	if prompt_label != null:
		prompt_label.visible = false
	global_position = Vector2(
		floor(global_position.x / TILE_SIZE) * TILE_SIZE + TILE_SIZE * 0.5,
		floor(global_position.y / TILE_SIZE) * TILE_SIZE + TILE_SIZE * 0.5)


func _process(_delta: float) -> void:
	var player := _get_player()
	_player_in_range = player != null and _is_adjacent(player.global_position)
	if prompt_label != null:
		prompt_label.visible = _player_in_range and GameState.is_explore() and not _opened


func _refresh_texture() -> void:
	var path := "res://assets/images/tiles/chest_open.png" if _opened else "res://assets/images/tiles/chest.png"
	sprite.texture = load(path)


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or _opened or not GameState.is_explore() or not event.is_pressed():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		_try_open()


func _try_open() -> void:
	if _opened or (sealed_after_quest and GameState.has_flag("quest_done")):
		return
	if boss_key != "" and not GameState.is_monster_defeated(boss_key):
		EventBus.toast.emit("宝箱被强大的气息封印着……先打败守卫！")
		AudioManager.play("menu_error")
		return
	_opened = true
	GameState.flags[flag_key] = true
	GameState.add_item(item_id, item_count, true)
	_refresh_texture()
	AudioManager.play("menu_confirm")
	EventBus.toast.emit("%s：%s ×%d" % [
		open_text, DataLoader.item_name(item_id), item_count,
	])


func _world_to_cell(world: Vector2) -> Vector2i:
	return Vector2i(floor(world.x / TILE_SIZE), floor(world.y / TILE_SIZE))


func _get_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	if nodes.is_empty():
		return null
	return nodes[0] as Node2D


func _is_adjacent(player_pos: Vector2) -> bool:
	var a := _world_to_cell(global_position)
	var b := _world_to_cell(player_pos)
	var d := a - b
	return absi(d.x) + absi(d.y) <= 1
