extends Area2D
## 剧情 NPC：玩家靠近时自动触发一段对话。
## 切片阶段先做成自动触发，验证「对话态互斥」；正式版第 10 篇会改成按键交互。

@export var dialogue_id: String = "chief_intro"
@onready var sprite: Sprite2D = $Sprite2D

var _triggered := false


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node2D) -> void:
	if _triggered or not body.is_in_group("player"):
		return
	if not GameState.is_explore():
		return
	_triggered = true
	EventBus.dialogue_requested.emit(dialogue_id)
