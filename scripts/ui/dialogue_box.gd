extends CanvasLayer
## 对话框：监听 EventBus 的对话请求，从 JSON 读台词逐句显示。
## 打开时切到 DIALOGUE 态（主角锁住），关闭时回 EXPLORE 态。

@onready var speaker_label: Label = $Panel/Margin/Rows/SpeakerLabel
@onready var text_label: RichTextLabel = $Panel/Margin/Rows/TextLabel
@onready var hint_label: Label = $Panel/Margin/Rows/HintLabel

var _lines: Array = []
var _index := 0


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
	speaker_label.text = String(data.get("speaker", ""))
	visible = true
	GameState.set_state(GameState.State.DIALOGUE)
	_show_current()
	AudioManager.play("menu_click")


func _show_current() -> void:
	if _index < _lines.size():
		text_label.text = String(_lines[_index])
		hint_label.text = "空格 继续"
	else:
		_close()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		_index += 1
		_show_current()


func _close() -> void:
	visible = false
	GameState.set_state(GameState.State.EXPLORE)
	EventBus.dialogue_closed.emit()
