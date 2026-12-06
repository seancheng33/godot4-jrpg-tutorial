extends Area2D
## 地图上的显式怪物：玩家碰到就发战斗请求。
## 自己不认识战斗场景，只认识 EventBus——这就是信号总线解耦的好处。
## 打赢后按 instance_key 记进 GameState，重进地图不会再刷出来。

@export var monster_id: String = "slime"
## 同一张地图里每只怪的唯一标识，例如 "cave_slime_1"
@export var instance_key: String = ""

var _cooldown := false


func _ready() -> void:
	add_to_group("monster_overworld")
	if instance_key != "" and GameState.is_monster_defeated(instance_key):
		queue_free()
		return
	# 格子移动下主角不会进入怪物格，战斗统一由主角“撞格”时发起。
	# 这里仍保留 Area2D 感应作为兜底，并用 current_monster_key 防止重复触发。
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node2D) -> void:
	if _cooldown or not body.is_in_group("player"):
		return
	if not GameState.is_explore():
		return
	if GameState.current_monster_key != "":
		return
	_cooldown = true
	GameState.current_monster_key = instance_key
	EventBus.battle_requested.emit(monster_id)
