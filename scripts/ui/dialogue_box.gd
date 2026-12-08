extends CanvasLayer
## 对话框：监听 EventBus 的对话请求，从 JSON 读台词逐句显示。
## 打开时切到 DIALOGUE 态（主角锁住），关闭时回 EXPLORE 态。
## 对话数据可带 effect 字段：接任务、交任务、给钱等，全部在关闭时一次性结算。

@onready var speaker_label: Label = $Panel/Margin/Rows/SpeakerLabel
@onready var text_label: RichTextLabel = $Panel/Margin/Rows/TextLabel
@onready var hint_label: Label = $Panel/Margin/Rows/HintLabel

var _lines: Array = []
var _index := 0
var _effect: Dictionary = {}


func _ready() -> void:
	visible = false
	EventBus.dialogue_requested.connect(_on_dialogue_requested)


func _on_dialogue_requested(dialogue_id: String) -> void:
	var data := DataLoader.get_dialogue(dialogue_id)
	if data.is_empty():
		push_warning("DialogueBox: 未知对话 %s" % dialogue_id)
		return
	_lines = data.get("lines", [])
	_index = 0
	_effect = data.get("effect", {})
	speaker_label.text = String(data.get("speaker", ""))
	visible = true
	GameState.set_state(GameState.State.DIALOGUE)
	_show_current()
	AudioManager.play("menu_click")


func _show_current() -> void:
	if _index < _lines.size():
		text_label.text = String(_lines[_index])
		hint_label.text = "空格 继续" if _index < _lines.size() - 1 else "空格 结束"
	else:
		_close()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		_index += 1
		_show_current()


func _close() -> void:
	visible = false
	_apply_effect()
	GameState.set_state(GameState.State.EXPLORE)
	EventBus.dialogue_closed.emit()


## 对话附带的效果：任务、旗标、物品、金币。
## 放在关闭时结算，避免玩家中途关窗导致任务状态不一致。
func _apply_effect() -> void:
	if _effect.is_empty():
		return
	var quest_id := String(_effect.get("quest", ""))
	if quest_id != "" and _effect.has("quest_state"):
		var quest_state := int(_effect["quest_state"])
		GameState.set_quest(quest_id, quest_state)
		# 交任务时补一道宝箱封印：遗物已经交出去，宝箱绝不能再开第二次
		if quest_state == 2:
			GameState.flags["b2_chest_opened"] = true
	var flag_id := String(_effect.get("flag", ""))
	if flag_id != "":
		GameState.set_flag(flag_id)
	var companion := String(_effect.get("join_companion", ""))
	if companion != "":
		GameState.add_companion(companion)
	var consume := String(_effect.get("consume_item", ""))
	if consume != "":
		GameState.consume_item(consume)
	var give := String(_effect.get("give_item", ""))
	if give != "":
		GameState.add_item(give, int(_effect.get("give_count", 1)))
	var gold := int(_effect.get("gold", 0))
	if gold != 0:
		GameState.add_gold(gold)
		if gold > 0:
			EventBus.toast.emit("任务奖励：金币 ×%d" % gold)
	# 旅馆对话：关窗时一次性回满，和任务奖励同一套结算时机
	if bool(_effect.get("heal_full", false)):
		GameState.rest_at_inn()
	_effect = {}
