extends Area2D
## 剧情 NPC：玩家站在相邻格时出现提示，按空格交谈。
## 村长会根据任务进度自动挑合适的台词——这就是第 15 篇的分支对话。
##
## 交互用格子邻接判定而不是物理范围：格子移动下角色永远停在格中心，
## 相邻格中心相距 64 像素，物理感应圈够不着，按格子算才稳。

## 角色类型：chief 村长 / shop 商店老板 / villager 村民
@export_enum("chief", "shop", "villager") var role: String = "villager"
@export var dialogue_id: String = "villager_chat"

@onready var prompt_label: Label = get_node_or_null("Prompt")

const TILE_SIZE := 64.0
var _player_in_range := false


func _ready() -> void:
	add_to_group("npc")
	_setup_sprite()
	if prompt_label != null:
		prompt_label.visible = false


## 行走图是 3×4 帧整图（192×256），NPC 站着不动，只取「下」方向第 0 帧。
## 不裁的话整张表会直接贴在地图上，看起来像一大块图片而不是一个人。
func _setup_sprite() -> void:
	var sprite := get_node_or_null("Sprite2D") as Sprite2D
	if sprite == null or sprite.texture == null:
		return
	var tex: Texture2D = sprite.texture
	var size: Vector2 = tex.get_size()
	if size.x <= TILE_SIZE or size.y <= TILE_SIZE:
		return  # 已经是单张图，不用裁
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(Vector2.ZERO, Vector2(TILE_SIZE, TILE_SIZE))
	sprite.texture = atlas


func _process(_delta: float) -> void:
	var player := _get_player()
	_player_in_range = player != null and _is_adjacent(player.global_position)
	if prompt_label != null:
		prompt_label.visible = _player_in_range and GameState.is_explore()


func _get_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	if nodes.is_empty():
		return null
	return nodes[0] as Node2D


## 上下左右相邻一格（含同格）才算靠近；斜角不算，符合四方向移动
func _is_adjacent(player_pos: Vector2) -> bool:
	var a := Vector2i(floor(global_position.x / TILE_SIZE), floor(global_position.y / TILE_SIZE))
	var b := Vector2i(floor(player_pos.x / TILE_SIZE), floor(player_pos.y / TILE_SIZE))
	var d := a - b
	return absi(d.x) + absi(d.y) <= 1


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or not GameState.is_explore():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		if role == "shop":
			EventBus.shop_requested.emit("village_shop")
		else:
			EventBus.dialogue_requested.emit(_resolve_dialogue_id())


## 村长三阶段：没接任务→介绍，接了但没证物→提醒，有证物→交差，交完→感谢
func _resolve_dialogue_id() -> String:
	if role != "chief":
		return dialogue_id
	var quest_state := int(GameState.quests.get("cave_investigation", 0))
	if quest_state == 0:
		return "chief_intro"
	if quest_state >= 2:
		return "chief_done"
	if GameState.has_item("monster_horn"):
		return "chief_turnin"
	return "chief_accepted"
