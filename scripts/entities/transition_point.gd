extends Node2D
## 传送点：踩到洞口格就切到另一张地图。
##
## 用格子判定而不是 Area2D 物理感应：格子移动下角色永远停在格中心，
## 一个感应圈只罩得住一格；洞口画了两格就必须两个入口都能进。
## 判定区是以自身所在格为左上角的矩形，trigger_size 可指定宽高。

@export_file("*.tscn") var target_scene: String = ""
## 进入目标地图后主角站的位置（世界坐标）
@export var spawn_position: Vector2 = Vector2.ZERO
## 提示文字，靠近时可显示在 HUD，也用于确认框文案
@export var hint: String = "前往下一张地图"
## 触发区大小（宽×高格数），默认 1 格；两格宽的洞口设为 (2, 1) 或 (2, 2)
@export var trigger_size: Vector2i = Vector2i(1, 1)
## 跨图洞口/楼梯要确认；屋门保持踩上即进，避免每次进商店都多按一次
@export var confirm_required: bool = false

const TILE_SIZE := 64.0

var _cells: Array[Vector2i] = []
var _fired := false
var _awaiting_confirm := false
var _wait_leave := false


func _ready() -> void:
	var origin := Vector2i(floor(global_position.x / TILE_SIZE), floor(global_position.y / TILE_SIZE))
	for dy in range(maxi(trigger_size.y, 1)):
		for dx in range(maxi(trigger_size.x, 1)):
			_cells.append(origin + Vector2i(dx, dy))
	EventBus.teleport_confirm_cancelled.connect(_on_confirm_cancelled)


func _process(_delta: float) -> void:
	var players := get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var player := players[0] as Node2D
	if player == null:
		return
	var cell := Vector2i(floor(player.global_position.x / TILE_SIZE), floor(player.global_position.y / TILE_SIZE))

	# 取消后先等玩家离开传送格，再允许重新触发，
	# 否则站在洞口按「取消」会被下一帧立刻再弹一次。
	if _wait_leave:
		if not _cells.has(cell):
			_wait_leave = false
			_fired = false
		return
	if _fired or _awaiting_confirm or not GameState.is_explore() or target_scene.is_empty():
		return
	if _cells.has(cell):
		_fired = true
		if confirm_required:
			_awaiting_confirm = true
			EventBus.teleport_confirm_requested.emit(
				"要%s吗？" % hint, target_scene, spawn_position)
		else:
			# 过图不再整批刷新怪物：击败记录带 60 秒倒计时，走到哪都继续算。
			EventBus.scene_change_requested.emit(target_scene, spawn_position)


func _on_confirm_cancelled() -> void:
	if not _awaiting_confirm:
		return
	_awaiting_confirm = false
	_wait_leave = true
