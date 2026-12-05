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


func _ready() -> void:
	_build_sprite_frames()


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

	var input := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if input == Vector2.ZERO:
		velocity = Vector2.ZERO
		if sprite.is_playing():
			sprite.stop()
		_set_idle_frame()
		return

	velocity = input * SPEED
	_update_facing(input)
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
