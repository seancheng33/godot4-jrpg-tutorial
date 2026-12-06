extends CharacterBody2D
## 主角：八方向移动 + 四方向行走动画。
## 行走图是 3 列(帧) × 4 行(方向)，每格 64×64，整张 192×256。
## 行顺序从上到下：下、左、右、上（和 gen_assets.py 的绘制顺序一致）。

const SPEED := 220.0
const FRAME_SIZE := Vector2(64, 64)
## 方向行号
enum Facing { DOWN, LEFT, RIGHT, UP }

@export var sprite_sheet: Texture2D
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

var facing: Facing = Facing.DOWN
var _anim_prefix := "down"

## 鼠标点击自动寻路
const PATH_ARRIVE_DIST := 6.0
var pathfinder: Node = null
var _path: Array[Vector2] = []


func _ready() -> void:
	_build_sprite_frames()
	# 寻路器作为主角子节点，随主角一起被场景释放，不用手动清理
	pathfinder = Node.new()
	pathfinder.set_script(load("res://scripts/systems/grid_pathfinder.gd"))
	add_child(pathfinder)
	# 地图的 TileMap 是主角的兄弟节点
	var map := get_parent().get_node_or_null("TileMap") as TileMap
	if map != null:
		pathfinder.setup(map)
	else:
		push_warning("Player: 没找到 TileMap，鼠标寻路不可用")


## 鼠标左键点地面 → 自动走到那里。点 UI 时事件被 Control 吃掉，这里收不到。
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


## 沿路径点走，返回本帧速度。到达最后一个点后清空路径。
func _follow_path() -> Vector2:
	if _path.is_empty():
		return Vector2.ZERO
	var target: Vector2 = _path[0]
	var delta := target - global_position
	if delta.length() <= PATH_ARRIVE_DIST:
		_path.remove_at(0)
		if _path.is_empty():
			return Vector2.ZERO
		target = _path[0]
		delta = target - global_position
	return delta.normalized() * SPEED


## 从整张行走图裁出 3×4=12 帧，建成动画资源。
## 教程第 3 篇会讲这一步；这里先封装好，主逻辑保持干净。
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
		frames.set_animation_speed(anim, 8.0)
		frames.set_animation_loop(anim, true)
		for col in range(3):
			var atlas := AtlasTexture.new()
			atlas.atlas = tex
			atlas.region = Rect2(Vector2(col, row) * FRAME_SIZE, FRAME_SIZE)
			frames.add_frame(anim, atlas)
	frames.remove_animation("default")
	sprite.sprite_frames = frames
	sprite.play("down")


func _physics_process(_delta: float) -> void:
	# 探索态才能移动：对话/战斗/菜单时角色锁住
	if not GameState.is_explore():
		velocity = Vector2.ZERO
		return

	# 手动按键优先，按下就打断自动寻路
	var input := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if input != Vector2.ZERO:
		_path.clear()
	velocity = input * SPEED
	if input == Vector2.ZERO and not _path.is_empty():
		velocity = _follow_path()
	if velocity == Vector2.ZERO:
		if sprite.is_playing():
			sprite.stop()
		_set_idle_frame()
		return

	_update_facing(velocity)
	if not sprite.is_playing() or sprite.animation != _anim_prefix:
		sprite.play(_anim_prefix)
	move_and_slide()


## 按移动方向决定播放哪一行动画；斜向移动时取主轴。
func _update_facing(input: Vector2) -> void:
	if absf(input.x) > absf(input.y):
		facing = Facing.LEFT if input.x < 0 else Facing.RIGHT
	else:
		facing = Facing.DOWN if input.y > 0 else Facing.UP
	var dirs: Array[String] = ["down", "left", "right", "up"]
	_anim_prefix = dirs[facing]


## 站立时显示该方向第 0 帧（避免停在半步动画上）
func _set_idle_frame() -> void:
	sprite.frame = 0
