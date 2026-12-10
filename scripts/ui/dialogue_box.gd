extends CanvasLayer
## 对话框：监听 EventBus 的对话请求，从 JSON 读台词逐句显示。
## 打开时切到 DIALOGUE 态（主角锁住），关闭时回 EXPLORE 态。
## 对话数据可带 effect 字段：接任务、交任务、给钱等，全部在关闭时一次性结算。
## 也可带 options 字段（FC FF3 式分支对话）：台词播完后弹出选项，方向键选、空格定，
## 每个选项可 next 跳到另一段对话，或带自己的 effect 覆盖默认效果。

@onready var speaker_label: Label = $Panel/Margin/Rows/SpeakerLabel
@onready var text_label: RichTextLabel = $Panel/Margin/Rows/TextLabel
@onready var hint_label: Label = $Panel/Margin/Rows/HintLabel
@onready var options_box: VBoxContainer = $Panel/Margin/Rows/Options
@onready var dialog_panel: PanelContainer = $Panel

const PANEL_TOP_NORMAL := -210.0
const PANEL_TOP_CHOICE := -300.0

var _lines: Array = []
var _index := 0
var _effect: Dictionary = {}
var _options: Array = []
var _current_id: String = ""
var _choosing := false
var _option_idx := 0
## 跨图传送确认框：复用同一块对话框，但选项和关闭逻辑与普通剧情对话分开
var _confirm_mode := false
var _confirm_target: String = ""
var _confirm_spawn := Vector2.ZERO


func _ready() -> void:
	visible = false
	EventBus.dialogue_requested.connect(_on_dialogue_requested)
	EventBus.teleport_confirm_requested.connect(_on_teleport_confirm_requested)


func _on_dialogue_requested(dialogue_id: String) -> void:
	var data := DataLoader.get_dialogue(dialogue_id)
	if data.is_empty():
		push_warning("DialogueBox: 未知对话 %s" % dialogue_id)
		return
	_current_id = dialogue_id
	_confirm_mode = false
	_lines = data.get("lines", [])
	_options = data.get("options", [])
	_index = 0
	_effect = data.get("effect", {})
	_choosing = false
	_option_idx = 0
	_clear_options()
	dialog_panel.offset_top = PANEL_TOP_NORMAL
	speaker_label.text = String(data.get("speaker", ""))
	visible = true
	GameState.set_state(GameState.State.DIALOGUE)
	_show_current()
	AudioManager.play("menu_click")


## 洞口/楼梯的传送确认：显示两块选项，不读 dialogues.json，也不触发剧情 effect。
func _on_teleport_confirm_requested(text: String, target: String, spawn: Vector2) -> void:
	_confirm_mode = true
	_confirm_target = target
	_confirm_spawn = spawn
	_lines = []
	_index = 0
	_effect = {}
	_options = [{"text": "前往"}, {"text": "取消"}]
	_choosing = false
	_option_idx = 0
	_clear_options()
	dialog_panel.offset_top = PANEL_TOP_CHOICE
	speaker_label.text = "传送点"
	text_label.text = text
	visible = true
	GameState.set_state(GameState.State.DIALOGUE)
	_show_options()


func _show_current() -> void:
	if _index < _lines.size():
		text_label.text = String(_lines[_index])
		hint_label.text = "空格 继续" if _index < _lines.size() - 1 else "空格 结束"
	else:
		_finish_lines()


## 台词播完：有选项就弹分支菜单，没有就按原流程结算关闭
func _finish_lines() -> void:
	if not _options.is_empty():
		_show_options()
		return
	_close()


func _show_options() -> void:
	_choosing = true
	dialog_panel.offset_top = PANEL_TOP_CHOICE  # 选项出现时加高面板，避免选项被屏幕裁切
	_clear_options()
	for i in range(_options.size()):
		var entry: Variant = _options[i]
		var text := String(entry.get("text", "？")) if entry is Dictionary else String(entry)
		var btn := Button.new()
		btn.name = "Option%d" % i
		btn.text = "▸ %s" % text
		btn.custom_minimum_size = Vector2(0, 40)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var idx := i
		btn.pressed.connect(func():
			if _choosing:
				call_deferred("_pick_option", idx)
		)
		options_box.add_child(btn)
	options_box.visible = true
	hint_label.text = "↑ ↓ 选择　空格 确认"
	_highlight_option()
	AudioManager.play("menu_click")


func _option_text(idx: int) -> String:
	var entry: Variant = _options[idx]
	return String(entry.get("text", "？")) if entry is Dictionary else String(entry)


func _highlight_option() -> void:
	for i in range(options_box.get_child_count()):
		var btn := options_box.get_child(i) as Button
		if btn == null:
			continue
		btn.text = ("▸ " if i == _option_idx else "　") + _option_text(i)
		btn.add_theme_color_override("font_color", Color(0.95, 0.85, 0.35) if i == _option_idx else Color(0.85, 0.88, 0.95))


func _clear_options() -> void:
	for child in options_box.get_children():
		options_box.remove_child(child)
		child.queue_free()
	options_box.visible = false


func _pick_option(idx: int) -> void:
	if not _choosing or idx < 0 or idx >= _options.size():
		return
	if _confirm_mode:
		var go := idx == 0
		_choosing = false
		_confirm_mode = false
		_clear_options()
		visible = false
		GameState.set_state(GameState.State.EXPLORE)
		if go:
			EventBus.scene_change_requested.emit(_confirm_target, _confirm_spawn)
		else:
			EventBus.teleport_confirm_cancelled.emit()
		return
	_choosing = false
	var entry: Variant = _options[idx]
	var next_id := String(entry.get("next", "")) if entry is Dictionary else ""
	# 选项自带 effect 则覆盖本段默认 effect（可为空字典=不触发默认效果）
	if entry is Dictionary and entry.has("effect"):
		_effect = entry.get("effect", {})
	_clear_options()
	if next_id != "":
		# 跳到下一段：先结算本段 effect（若有），再播新对话；下一段的 effect 与本段叠加
		var carried: Dictionary = _effect.duplicate()
		_effect = {}
		_on_dialogue_requested(next_id)
		for k in carried.keys():
			_effect[k] = carried[k]
	else:
		_close()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	# 传送确认框按 ESC 等同「取消」，普通剧情对话不拦截 ESC（菜单另有处理）
	if _confirm_mode and (event.is_action_pressed("ui_cancel") or (event is InputEventKey and event.keycode == KEY_ESCAPE)):
		get_viewport().set_input_as_handled()
		call_deferred("_pick_option", 1)
		return
	if _choosing:
		if event.is_action_pressed("ui_up") or event.is_action_pressed("ui_down"):
			get_viewport().set_input_as_handled()
			var step := -1 if event.is_action_pressed("ui_up") else 1
			_option_idx = wrapi(_option_idx + step, 0, _options.size())
			_highlight_option()
			AudioManager.play("menu_click")
		elif event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
			get_viewport().set_input_as_handled()
			_pick_option(_option_idx)
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		_index += 1
		_show_current()


func _close() -> void:
	visible = false
	_choosing = false
	_clear_options()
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
