extends Area2D
## 地图上的敌对怪物 NPC：进入感知范围会主动追击，追上/贴身就发战斗请求。
## 自己不认识战斗场景，只认识 EventBus——这就是信号总线解耦的好处。
##
## 行为：
## - 沿 patrol_points 逐格巡逻（留空则站着不动）
## - 主角进入 chase_radius 格后用 A* 绕障追击；默认 0，只有撞到怪物本身那一格才开战
## - 主角主动撞怪也走同一个 request_battle 入口
## - 打赢后按 instance_key 记进 GameState，respawn_sec 秒后在出生点刷新（0=永不刷新）；
##   倒计时在战斗和菜单中暂停
## - 精英怪头顶金色光环，Boss 额外放大一圈，和普通怪一眼分开

@export var monster_id: String = "slime"
## 同一张地图里每只怪的唯一标识，例如 "cave_slime_1"
@export var instance_key: String = ""
## 地图形象贴图。用根节点导出属性而不是直接改子节点，
## 这样 PackedScene.pack 才能把覆盖保存进生成的 .tscn。
@export var sprite_texture: Texture2D = null
## 巡逻路线（格坐标，逐格相邻）。留空则不巡逻。
@export var patrol_points: Array[Vector2i] = []
## 被击败后多少秒在出生点重生；0 表示打完就不再出现（剧情怪/Boss 用 0）。
@export var respawn_sec: float = 60.0
## 感知半径（曼哈顿距离）：默认 0，不主动追击；只有撞到怪物本身那一格才开战
@export var chase_radius: int = 0

const TILE_SIZE := 64.0
const STEP_TIME := 0.32  # 走一格用时，比主角和村民都慢一点

@onready var sprite: Sprite2D = get_node_or_null("Sprite2D") as Sprite2D

var _cooldown := false
var _spawn_cell: Vector2i = Vector2i.ZERO
var _respawn_left := -1.0     # >0 正在倒计时；<0 不需要刷新
var _hidden_by_defeat := false
var _base_texture: Texture2D = null
var pathfinder: Node = null

# 巡逻/追击状态（两者共用同一套逐格插值）
var _patrol_idx := 0
var _moving := false
var _step_t := 0.0
var _step_from := Vector2.ZERO
var _step_to := Vector2.ZERO


func _ready() -> void:
	add_to_group("monster_overworld")
	# 追击用同一套四方向 A*：地图物块当静态障碍，其他 NPC/怪当动态障碍
	var map := get_parent().get_node_or_null("TileMap") as TileMap
	if map != null:
		pathfinder = Node.new()
		pathfinder.set_script(load("res://scripts/systems/grid_pathfinder.gd"))
		add_child(pathfinder)
		pathfinder.setup(map)
	_spawn_cell = _world_to_cell(global_position)
	if sprite_texture != null:
		_base_texture = _crop_first_frame(sprite_texture)
		if sprite != null:
			sprite.texture = _base_texture
	_apply_rank_style()
	# 已击败且不再刷新的怪直接移除；可刷新的隐藏起来等倒计时
	if instance_key != "" and GameState.is_monster_defeated(instance_key):
		if respawn_sec <= 0.0:
			queue_free()
			return
		# 倒计时跨地图继续走：过图回来时已经过了 60 秒就直接复活
		var remain := GameState.defeated_monster_remaining(instance_key)
		if remain <= 0.0:
			GameState.unmark_monster_defeated(instance_key)
		else:
			_hide_for_respawn(remain)
		return
	# 主角撞格由 player 调用 request_battle；怪物主动追上由 _advance_patrol 调用。
	# Area2D 感应再留一道兜底，current_monster_key 防止同一次战斗重复触发。
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	if _respawn_left > 0.0:
		# 战斗/菜单时冻结倒计时；剩余秒数以 GameState 为准，回地图时重新对齐
		if not GameState.is_respawn_paused():
			_respawn_left -= delta
			if _respawn_left <= 0.0:
				_do_respawn()
		return
	if _hidden_by_defeat:
		return
	_advance_step(delta)


## 行走图是 3×4 帧（192×256）整图，地图上只显示「下」方向第 0 帧。
func _crop_first_frame(tex: Texture2D) -> Texture2D:
	if tex.get_size().x <= 64 or tex.get_size().y <= 64:
		return tex
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(0, 0, 64, 64)
	return atlas


## 精英怪：头顶金色光环；Boss：更深红光环 + 放大 1.25 倍。
## 光环用一个子 Sprite2D 画纯色圆角块，不依赖额外素材。
func _apply_rank_style() -> void:
	var data := DataLoader.get_monster(monster_id)
	var rank := String(data.get("rank", "normal"))
	if rank == "normal" or rank == "":
		return
	if sprite == null:
		return
	if rank == "boss":
		sprite.scale = Vector2(1.25, 1.25)
	_make_aura(Color(1.0, 0.78, 0.22, 0.9) if rank == "elite" else Color(1.0, 0.32, 0.32, 0.95))


func _make_aura(color: Color) -> void:
	var aura := Sprite2D.new()
	aura.name = "RankAura"
	var img := Image.create(48, 12, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for x in range(48):
		for y in range(12):
			var edge := x < 3 or x >= 45 or y < 2 or y >= 10
			img.set_pixel(x, y, color if edge else Color(color.r, color.g, color.b, 0.18))
	var tex := ImageTexture.create_from_image(img)
	aura.texture = tex
	aura.position = Vector2(0, -34)
	add_child(aura)


## 逐格移动：不主动追击，只有和主角占同一格才开战；其余时间巡逻。
## 一次只走一格，走完停格中心。
func _advance_step(delta: float) -> void:
	if not GameState.is_explore():
		return
	var player := _get_player()
	if player == null:
		return
	var my_cell := _world_to_cell(global_position)
	var player_cell := _world_to_cell(player.global_position)
	var dist := absi(my_cell.x - player_cell.x) + absi(my_cell.y - player_cell.y)
	if dist == 0:
		# 主动接战范围就是怪物自己这一格，不再隔空/贴身开打
		request_battle()
		return
	if _moving:
		_step_t += delta / STEP_TIME
		if _step_t >= 1.0:
			global_position = _step_to
			_moving = false
		else:
			global_position = _step_from.lerp(_step_to, _step_t)
		return
	var target := Vector2.ZERO
	var chasing := false
	if pathfinder != null and chase_radius > 0 and dist <= chase_radius:
		_set_dynamic_blocked()
		var route: Array[Vector2] = pathfinder.find_path(global_position, player.global_position)
		if not route.is_empty() and route.size() <= chase_radius:
			target = route[0]
			chasing = true
			# 下一步就踩到主角所在格：开战，不真的站上去
			if pathfinder.world_to_cell(target) == player_cell:
				request_battle()
				return
	if not chasing:
		if patrol_points.is_empty():
			return
		var next_cell: Vector2i = patrol_points[_patrol_idx]
		_patrol_idx = (_patrol_idx + 1) % patrol_points.size()
		if next_cell == player_cell:
			request_battle()
			return
		target = _cell_to_world(next_cell)
	if target.distance_to(global_position) < 1.0:
		return
	_step_from = global_position
	_step_to = target
	_step_t = 0.0
	_moving = true


## A* 动态障碍：其他 NPC/怪挡路，自己和主角不挡（主角格是追击终点）
func _set_dynamic_blocked() -> void:
	if pathfinder == null:
		return
	var cells: Array[Vector2i] = []
	for group_name in ["npc", "monster_overworld", "chest"]:
		for node in get_tree().get_nodes_in_group(group_name):
			if node == self or not is_instance_valid(node):
				continue
			var other := node as Node2D
			if other == null or other.is_in_group("player"):
				continue
			# 被击败后隐藏的怪不再占位，否则它的格子里明明没人却走不过去
			if not (other as CanvasItem).visible:
				continue
			cells.append(_world_to_cell(other.global_position))
	pathfinder.set_dynamic_blocked(cells)


## 战斗胜利后由 main 通过 GameState 记录 instance_key；这里在重进地图时读它。
## 同一场内被打死的怪：main 换回地图时会重建场景，所以走 _ready 的分支即可。
func _hide_for_respawn(sec: float) -> void:
	_hidden_by_defeat = true
	_respawn_left = sec
	visible = false
	monitoring = false
	var aura := get_node_or_null("RankAura")
	if aura != null:
		aura.visible = false


func _do_respawn() -> void:
	_hidden_by_defeat = false
	_respawn_left = -1.0
	# 回到消失时记录的格子，而不是最初出生点——这才是真正的「原地刷新」
	var cell := GameState.defeated_monster_cell(instance_key)
	if cell == Vector2i.ZERO:
		cell = _spawn_cell
	global_position = _cell_to_world(cell)
	_moving = false
	visible = true
	monitoring = true
	var aura := get_node_or_null("RankAura")
	if aura != null:
		aura.visible = true
	# 已打过的实例重新计为未击败，允许再次挑战
	if instance_key != "":
		GameState.unmark_monster_defeated(instance_key)


func _on_body_entered(body: Node2D) -> void:
	if not body.is_in_group("player"):
		return
	request_battle()


## 开战统一入口：玩家撞格和 Area2D 兜底都走这里。
## 把「这只怪能不能刷新」交给 GameState，战斗结算才知道该写哪份名单。
func request_battle() -> void:
	if _cooldown or _hidden_by_defeat or not GameState.is_explore():
		return
	if GameState.current_monster_key != "":
		return
	_cooldown = true
	GameState.current_monster_key = instance_key
	# 记下消失位置，结算时连同 60 秒倒计时一起写进击败记录
	GameState.current_monster_cell = _world_to_cell(global_position)
	GameState.current_monster_respawnable = respawn_sec > 0.0
	EventBus.battle_requested.emit(monster_id)


func _get_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	return null if nodes.is_empty() else nodes[0] as Node2D


func _is_adjacent(player_pos: Vector2) -> bool:
	var a := _world_to_cell(global_position)
	var b := _world_to_cell(player_pos)
	var d := a - b
	return absi(d.x) + absi(d.y) <= 1


func _world_to_cell(world: Vector2) -> Vector2i:
	return Vector2i(floor(world.x / TILE_SIZE), floor(world.y / TILE_SIZE))


func _cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE_SIZE + TILE_SIZE * 0.5, cell.y * TILE_SIZE + TILE_SIZE * 0.5)
