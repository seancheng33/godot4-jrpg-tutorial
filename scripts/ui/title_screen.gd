extends CanvasLayer
## 标题画面：新游戏 / 继续 / 删除存档 / 系统设置 / 退出。
## 窗口样式走 FC 版 FF3 那套——黑底、白蓝双层边框、白字反白选中。
## 读档先把状态恢复进 GameState，再切到 Main；Main 会按存档里的地图落点开局。

const MAIN_SCENE := "res://scenes/main.tscn"
## 0 号自动存档 + 1~9 手动存档，共十项；标签由槽位序号生成，跟 SaveSystem 保持一致。
var slot_labels: Array[String] = []

@onready var menu: VBoxContainer = $MenuPanel/Margin/Menu
@onready var sub_panel: PanelContainer = $SubPanel
@onready var sub_box: VBoxContainer = $SubPanel/Margin/Scroll/Box
@onready var continue_btn: Button = $MenuPanel/Margin/Menu/ContinueButton

var _busy := false


func _ready() -> void:
	slot_labels = ["自动存档"]
	for slot in range(1, SaveSystem.SLOT_COUNT + 1):
		slot_labels.append("存档 %d" % slot)
	AudioManager.play_bgm("title")
	_connect_button("NewGameButton", _on_new_game)
	_connect_button("ContinueButton", _on_continue)
	_connect_button("DeleteButton", _on_delete)
	_connect_button("SettingsButton", _on_settings)
	_connect_button("QuitButton", _on_quit)
	sub_panel.visible = false
	_refresh_menu()


func _connect_button(button_name: String, callback: Callable) -> void:
	var btn := menu.get_node_or_null(button_name) as Button
	if btn != null:
		btn.pressed.connect(callback)


func _refresh_menu() -> void:
	continue_btn.disabled = not (SaveSystem.has_auto_save() or _has_manual_save())
	continue_btn.text = "继续游戏" if not continue_btn.disabled else "继续游戏（无存档）"


func _has_manual_save() -> bool:
	for slot in range(1, SaveSystem.SLOT_COUNT + 1):
		if SaveSystem.has_save_slot(slot):
			return true
	return false


## 从槽位列表进入游戏：slot=-1 是新游戏。
func _enter_game(slot: int) -> void:
	if _busy:
		return
	_busy = true
	if slot < 0:
		GameState.reset_to_new()
	elif not SaveSystem.load_game(slot):
		_busy = false
		return
	AudioManager.play("menu_confirm")
	get_tree().change_scene_to_file(MAIN_SCENE)


func _on_new_game() -> void:
	_enter_game(-1)


func _on_continue() -> void:
	_show_slots("load")


func _on_delete() -> void:
	_show_slots("delete")


## 列出自动存档 + 三个手动槽。空槽也显示，方便玩家确认哪些槽是空的。
func _show_slots(mode: String) -> void:
	_clear_sub()
	for slot in range(0, SaveSystem.SLOT_COUNT + 1):
		var exists := SaveSystem.has_save_slot(slot)
		var text := slot_labels[slot]
		if exists:
			var info := SaveSystem.peek_slot(slot)
			text += "　Lv.%d　%d G　%s　%s" % [
				int(info.get("level", 1)), int(info.get("gold", 0)),
				SaveSystem.scene_display_name(String(info.get("scene", ""))),
				String(info.get("saved_at", "")).substr(5, 11),
			]
		else:
			text += "　—— 空 ——"
		var btn := _sub_button(text)
		if not exists:
			btn.disabled = true
		else:
			var this_slot := slot
			btn.pressed.connect(func():
				if mode == "load":
					_enter_game(this_slot)
				else:
					SaveSystem.delete_slot(this_slot)
					AudioManager.play("menu_cancel")
					_show_slots("delete")
					_refresh_menu()
			)
		sub_box.add_child(btn)
	sub_box.add_child(_sub_button("返回", func(): sub_panel.visible = false))
	sub_panel.visible = true


func _on_settings() -> void:
	_clear_sub()
	var vol_row := HBoxContainer.new()
	vol_row.add_child(_sub_label("主音量"))
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = Settings.master_volume
	slider.custom_minimum_size = Vector2(240, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float): Settings.set_volume(v))
	vol_row.add_child(slider)
	sub_box.add_child(vol_row)

	var full := CheckButton.new()
	full.text = "全屏显示"
	full.button_pressed = Settings.fullscreen
	full.toggled.connect(func(on: bool): Settings.set_fullscreen(on))
	sub_box.add_child(full)

	var speed_row := HBoxContainer.new()
	speed_row.add_child(_sub_label("战斗速度"))
	var speed := OptionButton.new()
	speed.add_item("1 倍速", 1)
	speed.add_item("2 倍速", 2)
	speed.add_item("4 倍速", 4)
	speed.selected = _speed_index(Settings.battle_speed)
	speed.item_selected.connect(func(idx: int): Settings.set_battle_speed([1.0, 2.0, 4.0][idx]))
	speed_row.add_child(speed)
	sub_box.add_child(speed_row)

	var anime := CheckButton.new()
	anime.text = "战斗动画"
	anime.button_pressed = Settings.battle_animation
	anime.toggled.connect(func(on: bool): Settings.set_battle_animation(on))
	sub_box.add_child(anime)

	sub_box.add_child(_sub_button("恢复默认设置", func():
		Settings.reset_to_defaults()
		_on_settings()
	))
	sub_box.add_child(_sub_button("返回", func(): sub_panel.visible = false))
	sub_panel.visible = true


func _speed_index(value: float) -> int:
	if value >= 4.0:
		return 2
	if value >= 2.0:
		return 1
	return 0


func _on_quit() -> void:
	AudioManager.play("menu_cancel")
	get_tree().quit()


func _clear_sub() -> void:
	for child in sub_box.get_children():
		sub_box.remove_child(child)
		child.queue_free()


func _sub_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(96, 0)
	return label


func _sub_button(text: String, callback: Callable = Callable()) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(600, 40)
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	if callback.is_valid():
		btn.pressed.connect(callback)
	return btn
