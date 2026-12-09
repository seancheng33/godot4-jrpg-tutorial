extends CanvasLayer
## 屏幕提示条：EventBus.toast 的唯一显示出口。
## 消息排队逐条显示，避免开箱/任务/旅馆结算连发时被互相覆盖。

@onready var panel: PanelContainer = $Panel
@onready var message_label: Label = $Panel/Label

var _queue: Array[String] = []
var _showing := false


func _ready() -> void:
	visible = false
	# 黑底 + 白色线框，屏幕正中央弹出，跟 FF 的窗口一个味
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.04, 0.09, 0.94)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14)
	style.border_width_left = 3
	style.border_width_top = 3
	style.border_width_right = 3
	style.border_width_bottom = 3
	style.border_color = Color(0.92, 0.95, 1, 1)
	panel.add_theme_stylebox_override("panel", style)
	message_label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.96))
	message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	EventBus.toast.connect(_on_toast)


func _on_toast(text: String) -> void:
	if text == "":
		return
	_queue.append(text)
	if not _showing:
		_show_next()


func _show_next() -> void:
	if _queue.is_empty():
		_showing = false
		visible = false
		return
	_showing = true
	message_label.text = _queue.pop_front()
	visible = true
	await get_tree().create_timer(1.8).timeout
	_show_next()
