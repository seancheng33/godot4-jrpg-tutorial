extends Area2D
## 剧情 NPC：玩家进入范围出现提示，按空格交谈。
## 村长会根据任务进度自动挑合适的台词——这就是第 15 篇的分支对话。

## 角色类型：chief 村长 / shop 商店老板 / villager 村民
@export_enum("chief", "shop", "villager") var role: String = "villager"
@export var dialogue_id: String = "villager_chat"

@onready var prompt_label: Label = get_node_or_null("Prompt")

var _player_in_range := false


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	if prompt_label != null:
		prompt_label.visible = false


func _on_body_entered(body: Node2D) -> void:
	if not body.is_in_group("player"):
		return
	_player_in_range = true
	if prompt_label != null:
		prompt_label.visible = true


func _on_body_exited(body: Node2D) -> void:
	if not body.is_in_group("player"):
		return
	_player_in_range = false
	if prompt_label != null:
		prompt_label.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or not GameState.is_explore():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		if role == "shop":
			EventBus.shop_requested.emit("village_shop")
		else:
			EventBus.dialogue_requested.emit(_resolve_dialogue_id())


## 村长三阶段：没接任务→介绍，接了但没证物→提醒，有证物→交差，交完→感谢
func _resolve_dialogue_id() -> String:
	if role != "chief":
		return dialogue_id
	var quest_state := int(GameState.quests.get("cave_investigation", 0))
	if quest_state == 0:
		return "chief_intro"
	if quest_state >= 2:
		return "chief_done"
	if GameState.has_item("monster_horn"):
		return "chief_turnin"
	return "chief_accepted"
