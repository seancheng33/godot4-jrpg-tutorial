extends Area2D
## 地图上的显式怪物 NPC：玩家碰到就发战斗请求。
## 自己不认识战斗场景，只认识 EventBus——这就是信号总线解耦的好处。

@export var monster_id: String = "slime"

var _cooldown := false


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node2D) -> void:
	if _cooldown or not body.is_in_group("player"):
		return
	if not GameState.is_explore():
		return
	_cooldown = true
	EventBus.battle_requested.emit(monster_id)


## 战斗结束回到地图时调用，避免刚回来又立刻触发
func reset_cooldown() -> void:
	_cooldown = false
