extends Node2D
## 传送点：踩到洞口格就切到另一张地图。
##
## 用格子判定而不是 Area2D 物理感应：格子移动下角色永远停在格中心，
## 一个感应圈只罩得住一格；洞口画了两格就必须两个入口都能进。
## 判定区是以自身所在格为左上角的矩形，trigger_size 可指定宽高。

@export_file("*.tscn") var target_scene: String = ""
## 进入目标地图后主角站的位置（世界坐标）
@export var spawn_position: Vector2 = Vector2.ZERO
## 提示文字，靠近时可显示在 HUD
@export var hint: String = "前往下一张地图"
## 触发区大小（宽×高格数），默认 1 格；两格宽的洞口设为 (2, 1) 或 (2, 2)
@export var trigger_size: Vector2i = Vector2i(1, 1)

const TILE_SIZE := 64.0

var _cells: Array[Vector2i] = []
var _fired := false


func _ready() -> void:
	var origin := Vector2i(floor(global_position.x / TILE_SIZE), floor(global_position.y / TILE_SIZE))
	for dy in range(maxi(trigger_size.y, 1)):
		for dx in range(maxi(trigger_size.x, 1)):
			_cells.append(origin + Vector2i(dx, dy))


func _process(_delta: float) -> void:
	if _fired or not GameState.is_explore() or target_scene.is_empty():
		return
	var players := get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var player := players[0] as Node2D
	if player == null:
		return
	var cell := Vector2i(floor(player.global_position.x / TILE_SIZE), floor(player.global_position.y / TILE_SIZE))
	if _cells.has(cell):
		_fired = true
		# 走传送点换地图算一次「整批刷新」：普通怪重新出现，Boss 不算。
		# 读档走的是别的入口，不会到这里，存档里的击败记录不会被清掉。
		GameState.respawn_field_monsters()
		EventBus.scene_change_requested.emit(target_scene, spawn_position)
