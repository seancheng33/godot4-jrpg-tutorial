extends Node2D
## 隐藏暗墙：符文机关触发后擦掉指定格子的物体层图块。
## 擦掉后必须刷新寻路器的静态障碍缓存，否则人物仍然走不过去。

@export var flag_key: String = "b2_secret_open"
## 要擦掉的物体层格子（格坐标）
@export var wall_cells: Array[Vector2i] = []


func _ready() -> void:
	EventBus.secret_revealed.connect(_on_secret_revealed)
	if GameState.has_flag(flag_key):
		_reveal(false)


func _on_secret_revealed(revealed_flag: String) -> void:
	if revealed_flag == flag_key:
		_reveal(true)


func _reveal(announce: bool) -> void:
	var map := get_parent().get_node_or_null("TileMap") as TileMap
	if map == null:
		push_warning("SecretWall: 没找到 TileMap，无法打开暗墙")
		return
	for cell in wall_cells:
		map.set_cell(1, cell, -1)
	_refresh_pathfinder()
	if announce:
		AudioManager.play("menu_confirm")


func _refresh_pathfinder() -> void:
	var players := get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var finder: Variant = players[0].get("pathfinder")
	if finder is Node and (finder as Node).has_method("refresh_blocked"):
		(finder as Node).call("refresh_blocked")
