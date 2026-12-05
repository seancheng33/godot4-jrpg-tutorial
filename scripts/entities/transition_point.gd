extends Area2D
## 传送点：踩上去切到另一张地图。
## 只发信号，不认识 Main——场景切换由常驻的 Main 统一处理。

@export_file("*.tscn") var target_scene: String = ""
## 进入目标地图后主角站的位置（世界坐标）
@export var spawn_position: Vector2 = Vector2.ZERO
## 提示文字，靠近时可显示在 HUD
@export var hint: String = "前往下一张地图"


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node2D) -> void:
	if not body.is_in_group("player"):
		return
	if not GameState.is_explore():
		return
	if target_scene.is_empty():
		push_warning("TransitionPoint: 没设置 target_scene")
		return
	EventBus.scene_change_requested.emit(target_scene, spawn_position)
