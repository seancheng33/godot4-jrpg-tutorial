extends Node2D
## 主控制器：常驻不销毁，负责在地图和战斗之间切换子场景。
##
## 关键设计：不能用 get_tree().change_scene_to_file() 切场景——
## 那会销毁整个场景树，包括这个 main 节点自己，信号监听就断了。
## 正确做法是保留 main，只替换 SceneHost 下面的子场景。

const FIELD_SCENE := "res://scenes/world/test_field.tscn"
const BATTLE_SCENE := "res://scenes/battle/battle.tscn"

@onready var scene_host: Node2D = $SceneHost


func _ready() -> void:
	EventBus.battle_requested.connect(_on_battle_requested)
	EventBus.battle_finished.connect(_on_battle_finished)
	_swap_scene(FIELD_SCENE)


func _on_battle_requested(monster_id: String) -> void:
	GameState.current_monster_id = monster_id
	_swap_scene(BATTLE_SCENE)


func _on_battle_finished(_victory: bool, _reward: Dictionary) -> void:
	GameState.current_monster_id = ""
	GameState.set_state(GameState.State.EXPLORE)
	_swap_scene(FIELD_SCENE)


## 换掉当前子场景。旧场景先从树上摘下再释放，避免残留一帧。
func _swap_scene(path: String) -> void:
	for child in scene_host.get_children():
		scene_host.remove_child(child)
		child.queue_free()
	var packed: PackedScene = load(path)
	if packed == null:
		push_error("Main: 无法加载场景 %s" % path)
		return
	var instance := packed.instantiate()
	scene_host.add_child(instance)
	GameState.current_scene = path
