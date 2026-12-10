extends Area2D
## 剧情 NPC：玩家站在相邻格时出现提示，按空格交谈。
## 村长会根据任务进度自动挑合适的台词——这就是第 15 篇的分支对话。
##
## 交互用格子邻接判定而不是物理范围：格子移动下角色永远停在格中心，
## 相邻格中心相距 64 像素，物理感应圈够不着，按格子算才稳。
##
## 村民会沿 preset 路线逐格巡逻（村长/商店老板站着不动）。
## 玩家走近就停下，方便对话；巡逻路线只走已确认无障碍的格子。

## 角色类型：chief 村长 / shop 商店老板 / villager 村民 / companion 可招募同伴 / inn 旅馆老板 / guard 大地图出口守卫
@export_enum("chief", "shop", "villager", "companion", "inn", "guard") var role: String = "villager"
## 商店老板卖的货：对应 shop.json 里的商店 id（道具店/武器店/防具店/魔法店）。
@export var shop_id: String = ""
@export var dialogue_id: String = "villager_chat"
## 交互半径（曼哈顿距离）：普通 NPC 相邻一格；店主隔柜台也能说话，设 2。
@export var interact_radius: int = 1
## 巡逻路线（格坐标，逐格相邻）。留空则不巡逻。
@export var patrol_points: Array[Vector2i] = []
## 形象贴图。用根节点导出属性而不是直接改子节点，
## 这样 PackedScene.pack 才能把覆盖保存进生成的 .tscn。
@export var sprite_texture: Texture2D = null

@onready var prompt_label: Label = get_node_or_null("Prompt")
@onready var sprite: Sprite2D = get_node_or_null("Sprite2D") as Sprite2D

const TILE_SIZE := 64.0
const STEP_TIME := 0.28  # 走一格用时，比主角慢一点
var _player_in_range := false

# 巡逻状态
var _patrol_idx := 0
var _moving := false
var _step_t := 0.0
var _step_from := Vector2.ZERO
var _step_to := Vector2.ZERO


func _ready() -> void:
	add_to_group("npc")
	# 店主站在柜台后，主角站柜台前（隔一格）就该能搭话，不用绕到背后
	if role == "shop" and interact_radius < 2:
		interact_radius = 2
	if sprite_texture != null:
		sprite.texture = sprite_texture
	_setup_sprite()
	if prompt_label != null:
		prompt_label.visible = false
	# 出生点吸附到格中心，和主角对齐同一套网格
	global_position = _cell_to_world(_world_to_cell(global_position))


## 行走图是 3×4 帧整图（192×256），裁出「下」方向第 0 帧。
## 不裁的话整张表会直接贴在地图上，看起来像一大块图片而不是一个人。
func _setup_sprite() -> void:
	if sprite == null or sprite.texture == null:
		return
	var tex: Texture2D = sprite.texture
	var size: Vector2 = tex.get_size()
	if size.x <= TILE_SIZE or size.y <= TILE_SIZE:
		return  # 已经是单张图，不用裁
	_set_facing_row(0)


func _set_facing_row(row: int) -> void:
	if sprite == null or sprite.texture == null:
		return
	var tex: Texture2D = sprite.texture
	# 已经裁过就先还回整图，避免反复套 AtlasTexture
	if tex is AtlasTexture:
		tex = (tex as AtlasTexture).atlas
	if tex == null or tex.get_size().y < TILE_SIZE * 4:
		return
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(0, row * TILE_SIZE, TILE_SIZE, TILE_SIZE)
	sprite.texture = atlas


func _process(delta: float) -> void:
	var player := _get_player()
	_player_in_range = player != null and _is_adjacent(player.global_position)
	if prompt_label != null:
		prompt_label.visible = _player_in_range and GameState.is_explore()
	_advance_patrol(delta, player)


## 逐格巡逻：一次只走一格，走完停在格中心。玩家在旁边就停下来。
func _advance_patrol(delta: float, player: Node2D) -> void:
	if patrol_points.is_empty() or not GameState.is_explore():
		return
	if _player_in_range:
		# 对话中站定，但保持当前插值不中断（下次再走）
		return
	if _moving:
		_step_t += delta / STEP_TIME
		if _step_t >= 1.0:
			global_position = _step_to
			_moving = false
		else:
			global_position = _step_from.lerp(_step_to, _step_t)
		return
	var next_cell: Vector2i = patrol_points[_patrol_idx]
	_patrol_idx = (_patrol_idx + 1) % patrol_points.size()
	# 玩家占着目标格就不踩上去，等下一帧换下一个点
	if player != null and _world_to_cell(player.global_position) == next_cell:
		return
	var target := _cell_to_world(next_cell)
	if target.distance_to(global_position) < 1.0:
		return
	# 朝移动方向换行走图行：下0 左1 右2 上3
	var d := next_cell - _world_to_cell(global_position)
	if d.x < 0:
		_set_facing_row(1)
	elif d.x > 0:
		_set_facing_row(2)
	elif d.y < 0:
		_set_facing_row(3)
	else:
		_set_facing_row(0)
	_step_from = global_position
	_step_to = target
	_step_t = 0.0
	_moving = true


func _world_to_cell(world: Vector2) -> Vector2i:
	return Vector2i(floor(world.x / TILE_SIZE), floor(world.y / TILE_SIZE))


func _cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE_SIZE + TILE_SIZE * 0.5, cell.y * TILE_SIZE + TILE_SIZE * 0.5)


func _get_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	if nodes.is_empty():
		return null
	return nodes[0] as Node2D


## 曼哈顿距离内算靠近；斜角不算，符合四方向移动。
## 默认 1 格；店主用 2 格，这样隔着柜台（桌前）也能触发对话。
func _is_adjacent(player_pos: Vector2) -> bool:
	var a := _world_to_cell(global_position)
	var b := _world_to_cell(player_pos)
	var d := a - b
	return absi(d.x) + absi(d.y) <= interact_radius


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or not GameState.is_explore() or not event.is_pressed():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		if role == "shop":
			EventBus.shop_requested.emit(shop_id if shop_id != "" else "village_shop")
		else:
			EventBus.dialogue_requested.emit(_resolve_dialogue_id())


## 村长三阶段：没接任务→介绍，接了但没遗物→提醒，有遗物→交差，交完→感谢
func _resolve_dialogue_id() -> String:
	if role == "companion" and GameState.has_companion("xiaoling"):
		return "companion_joined"
	if role == "inn":
		return "inn_rest"
	if role == "guard":
		# 大地图上的指路守卫/北关隘守卫用各自的 dialogue_id
		return dialogue_id if dialogue_id != "villager_chat" else "gate_guard"
	if role != "chief":
		return dialogue_id
	var quest_state := int(GameState.quests.get("cave_investigation", 0))
	if quest_state == 0:
		return "chief_intro"
	if quest_state >= 2:
		return "chief_done"
	if GameState.has_item("ancient_relic"):
		return "chief_turnin"
	return "chief_accepted"
