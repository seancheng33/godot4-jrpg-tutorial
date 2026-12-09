extends CharacterBody2D
## 主角：FC 风格四方向格子移动。
##
## 核心规则（和红白机时代日式 RPG 一致）：
##   1. 静止时永远停在格中心，不会停在半格；
##   2. 只走上下左右，没有斜线；
##   3. 按一次方向键走一格，按住则逐格连续走；
##   4. 目标格有屋顶/树/墙/NPC → 停下不动；有怪物 → 发战斗请求。
## 行走图是 3 列(帧) × 4 行(方向)，每格 64×64，整张 192×256。
## 行顺序从上到下：下、左、右、上。

const TILE_SIZE := 64.0
const STEP_TIME := 0.13  # 走一格用时（秒），FC 手感偏快
const FRAME_SIZE := Vector2(64, 64)
enum Facing { DOWN, LEFT, RIGHT, UP }

@export var sprite_sheet: Texture2D
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

var facing: Facing = Facing.DOWN
var _anim_prefix := "down"
## 站立时的呼吸感：待机动画在两张静止帧之间切换，再叠一点上下浮动。
## 像素画只浮整像素，避免 NEAREST 缩放下出现半像素糊边。
const IDLE_FRAME := ["idle_down", "idle_left", "idle_right", "idle_up"]

var pathfinder: Node = null
var _grid_pos := Vector2i.ZERO       # 当前所在格
var _target_cell := Vector2i.ZERO    # 正在走向的格
var _step_t := 0.0                   # 本格移动进度 0~1
var _step_from := Vector2.ZERO
var _step_to := Vector2.ZERO
var _moving := false

## 鼠标点击自动寻路（同样是四方向逐格走）
var _path: Array[Vector2] = []
## 动态障碍：主角从场景里的 NPC/怪物收集，供寻路器绕开
var _occupancy: Dictionary = {}  # Vector2i -> Node2D


func _ready() -> void:
	_build_sprite_frames()
	pathfinder = Node.new()
	pathfinder.set_script(load("res://scripts/systems/grid_pathfinder.gd"))
	add_child(pathfinder)
	var map := get_parent().get_node_or_null("TileMap") as TileMap
	if map != null:
		pathfinder.setup(map)
		_set_camera_limits(map)
	else:
		push_warning("Player: 没找到 TileMap，移动与寻路不可用")
	# 出生点吸附到格中心
	global_position = pathfinder.cell_to_world(pathfinder.world_to_cell(global_position))
	_grid_pos = pathfinder.world_to_cell(global_position)
	_refresh_occupancy()


## 相机范围跟着 TileMap 实际大小走。地图比视口还小的时候（新商店 12×8 的室内），
## 把界限向四周对称外扩，让相机始终停在地图中心——小地图居中显示，四周留黑边。
func _set_camera_limits(map: TileMap) -> void:
	var cam := get_node_or_null("Camera2D") as Camera2D
	if cam == null:
		return
	var rect := map.get_used_rect()
	var view := get_viewport_rect().size
	var map_size := Vector2(rect.size.x * TILE_SIZE, rect.size.y * TILE_SIZE)
	var pad := Vector2(maxf(0.0, (view.x - map_size.x) * 0.5), maxf(0.0, (view.y - map_size.y) * 0.5))
	cam.limit_left = int(rect.position.x * TILE_SIZE - pad.x)
	cam.limit_top = int(rect.position.y * TILE_SIZE - pad.y)
	cam.limit_right = int(rect.end.x * TILE_SIZE + pad.x)
	cam.limit_bottom = int(rect.end.y * TILE_SIZE + pad.y)


## 每帧刷新一次动态障碍（NPC/怪物所在格）。实体不多，遍历成本可忽略。
func _refresh_occupancy() -> void:
	_occupancy.clear()
	var cells: Array[Vector2i] = []
	# 宝箱（含已打开的）也算固定障碍，开箱后碰撞不能消失
	for group_name in ["npc", "monster_overworld", "chest"]:
		for node in get_tree().get_nodes_in_group(group_name):
			if not is_instance_valid(node):
				continue
			# 隐藏的（被击败等待刷新的）怪不占位，玩家能直接走过它原来的格子
			if not (node as CanvasItem).visible:
				continue
			var cell: Vector2i = pathfinder.world_to_cell((node as Node2D).global_position)
			_occupancy[cell] = node as Node2D
			cells.append(cell)
	pathfinder.set_dynamic_blocked(cells)


## 鼠标左键点地面 → A* 四方向寻路 → 逐格走过去
func _unhandled_input(event: InputEvent) -> void:
	if not GameState.is_explore() or pathfinder == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var target := get_global_mouse_position()
			var path: Array[Vector2] = pathfinder.find_path(global_position, target)
			if not path.is_empty():
				_path = path
				get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not GameState.is_explore():
		velocity = Vector2.ZERO
		return

	_refresh_occupancy()

	# 正在走某一格：按时间插值，一格走完立即停在格中心
	if _moving:
		_step_t += delta / STEP_TIME
		if _step_t >= 1.0:
			global_position = _step_to
			_grid_pos = _target_cell
			_moving = false
			AudioManager.play("step")
			# 到达后看这一格是不是传送点（Area2D 会自己发信号）
		else:
			global_position = _step_from.lerp(_step_to, _step_t)
		sprite.position.y = 0.0
		if not sprite.is_playing() or sprite.animation != _anim_prefix:
			sprite.play(_anim_prefix)
		return

	# 手动方向键优先：按下就打断自动寻路
	var dir := _read_direction()
	if dir != Vector2i.ZERO:
		_path.clear()
		_try_step(dir)
	elif not _path.is_empty():
		# 自动寻路：一次走一格
		var next_cell: Vector2i = pathfinder.world_to_cell(_path[0])
		_path.remove_at(0)
		_try_step(next_cell - _grid_pos)

	if not _moving:
		_play_idle()


## 读四方向输入。同时按多个方向时只取“最后按下的那个”语义由 Input 决定，
## 这里按固定优先级取一个主轴，保证绝不出现斜线移动。
func _read_direction() -> Vector2i:
	var input := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if input == Vector2.ZERO:
		return Vector2i.ZERO
	if absf(input.x) > absf(input.y):
		return Vector2i(1 if input.x > 0 else -1, 0)
	return Vector2i(0, 1 if input.y > 0 else -1)


## 尝试朝某方向走一格。目标格被占则不走；是怪物则发战斗请求。
func _try_step(dir: Vector2i) -> void:
	if dir == Vector2i.ZERO or pathfinder == null:
		return
	# 防御：无论调用方给什么方向，都归一到单一主轴，绝不斜走
	if dir.x != 0 and dir.y != 0:
		if absi(dir.x) >= absi(dir.y):
			dir = Vector2i(1 if dir.x > 0 else -1, 0)
		else:
			dir = Vector2i(0, 1 if dir.y > 0 else -1)
	var next_cell: Vector2i = _grid_pos + dir
	_update_facing(dir)

	if pathfinder.is_tile_blocked(next_cell):
		return  # 屋顶、树、墙、水、边界：挡住
	if _occupancy.has(next_cell):
		var node: Node2D = _occupancy[next_cell]
		if node != null and node.is_in_group("monster_overworld") and GameState.is_explore() and node.has_method("request_battle"):
			# 撞怪 → 交给怪物自己的开战入口，顺带记下它是否可刷新
			node.call("request_battle")
		return  # NPC 或怪物格：不可进入

	_step_from = global_position
	_step_to = pathfinder.cell_to_world(next_cell)
	_target_cell = next_cell
	_step_t = 0.0
	_moving = true


## 从整张行走图裁出 3×4=12 帧，建成动画资源。
func _build_sprite_frames() -> void:
	if sprite_sheet == null:
		push_error("Player: 没有设置 sprite_sheet 行走图")
		return
	var tex: Texture2D = sprite_sheet
	var frames := SpriteFrames.new()
	var dirs: Array[String] = ["down", "left", "right", "up"]
	for row in range(4):
		var anim: String = dirs[row]
		frames.add_animation(anim)
		frames.set_animation_speed(anim, 10.0)
		frames.set_animation_loop(anim, true)
		# 行走：0→1→2→1，中间帧是抬脚，来回走才不会只有两条腿交替闪
		for col in [0, 1, 2, 1]:
			frames.add_frame(anim, _frame_atlas(tex, int(col), row))
		# 待机：第 0、2 帧都是站立姿势，慢速交替形成轻微呼吸感
		var idle_name: String = "idle_" + anim
		frames.add_animation(idle_name)
		frames.set_animation_speed(idle_name, 2.5)
		frames.set_animation_loop(idle_name, true)
		for col in [0, 2]:
			frames.add_frame(idle_name, _frame_atlas(tex, int(col), row))
	frames.remove_animation("default")
	sprite.sprite_frames = frames
	sprite.play("idle_down")


func _update_facing(dir: Vector2i) -> void:
	if dir.x < 0:
		facing = Facing.LEFT
	elif dir.x > 0:
		facing = Facing.RIGHT
	elif dir.y > 0:
		facing = Facing.DOWN
	else:
		facing = Facing.UP
	var dirs: Array[String] = ["down", "left", "right", "up"]
	_anim_prefix = dirs[facing]


## 单帧取图工具：行走图是 3 列 × 4 行，每格 64×64
func _frame_atlas(tex: Texture2D, col: int, row: int) -> AtlasTexture:
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(Vector2(col, row) * FRAME_SIZE, FRAME_SIZE)
	return atlas


## 静止也播动画：待机帧 + 两像素呼吸浮动。
func _play_idle() -> void:
	var idle_name: String = IDLE_FRAME[facing]
	if sprite.animation != idle_name:
		sprite.play(idle_name)
	var t := Time.get_ticks_msec() * 0.004
	sprite.position.y = -roundf(absf(sin(t)) * 2.0)


## 供存档落点用：把主角放到指定世界坐标并吸附到格中心、清掉正在走的步子
func teleport(world: Vector2) -> void:
	_moving = false
	_path.clear()
	_grid_pos = pathfinder.world_to_cell(world)
	global_position = pathfinder.cell_to_world(_grid_pos)
