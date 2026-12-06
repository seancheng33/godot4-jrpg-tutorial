extends CanvasLayer
## 主菜单：ESC 开关，暂停游戏，三个页签分别显示背包、任务、存档。
##
## 列表项数量不固定（背包有多少东西、任务有几条都是运行时决定的），
## 所以内容由脚本动态生成；场景文件只提供骨架容器。
## process_mode=1 表示菜单打开、游戏暂停时它自己仍然能响应输入。

@onready var tabs: TabContainer = $Panel/Margin/Rows/Tabs
@onready var items_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/ItemsTab
@onready var quests_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/QuestsTab
@onready var save_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/SaveTab
@onready var settings_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/SettingsTab

var _gold_label: Label = null
var _waiting_rebind: String = ""  # 正在等玩家按键的动作名，空串表示没在等


func _ready() -> void:
	visible = false
	tabs.set_tab_title(0, "物品")
	tabs.set_tab_title(1, "任务")
	tabs.set_tab_title(2, "存档")
	tabs.set_tab_title(3, "设置")
	tabs.tab_changed.connect(_on_tab_changed)


func _unhandled_input(event: InputEvent) -> void:
	# 改键模式：吃掉所有按键，ESC 取消，其余键绑到正在等待的动作
	if _waiting_rebind != "":
		if not (event is InputEventKey):
			return
		get_viewport().set_input_as_handled()
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_ESCAPE:
			_waiting_rebind = ""
		else:
			var code: int = key.physical_keycode
			if code != 0:
				Settings.rebind(_waiting_rebind, code)
			_waiting_rebind = ""
		_refresh_settings()
		return
	# 只认按下沿：InputEventKey 的 released 事件 keycode 相同，不拦会一开一关频闪
	if not event.is_pressed():
		return
	var esc: bool = bool(event.is_action_pressed("ui_cancel")) or (event is InputEventKey and event.keycode == KEY_ESCAPE)
	if not esc:
		return
	# 只有探索态能开菜单；对话/战斗/菜单态的 ESC 一律当作关闭
	if visible:
		get_viewport().set_input_as_handled()
		close()
	elif GameState.is_explore():
		get_viewport().set_input_as_handled()
		open()


func open() -> void:
	if visible:
		return
	visible = true
	GameState.set_state(GameState.State.MENU)
	get_tree().paused = true
	_refresh_all()
	AudioManager.play("menu_click")


func close() -> void:
	if not visible:
		return
	visible = false
	GameState.set_state(GameState.State.EXPLORE)
	get_tree().paused = false
	AudioManager.play("menu_cancel")


func _on_tab_changed(_tab: int) -> void:
	_refresh_all()


func _refresh_all() -> void:
	_refresh_items()
	_refresh_quests()
	_refresh_save()
	_refresh_settings()


## 物品页：每个道具一行，治疗类附带「使用」按钮
func _refresh_items() -> void:
	_clear(items_tab)
	_gold_label = Label.new()
	_gold_label.text = "金币：%d" % int(GameState.player.get("gold", 0))
	items_tab.add_child(_gold_label)
	var ids: Array[String] = []
	for id in GameState.inventory.keys():
		if int(GameState.inventory[id]) > 0:
			ids.append(String(id))
	ids.sort()
	if ids.is_empty():
		items_tab.add_child(_hint("背包是空的。出去逛逛吧。"))
		return
	for id in ids:
		var this_id: String = id
		var row := HBoxContainer.new()
		var name_label := Label.new()
		name_label.text = "%s ×%d" % [DataLoader.item_name(this_id), int(GameState.inventory[this_id])]
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var item := DataLoader.get_item(this_id)
		var kind := String(item.get("type", ""))
		if kind == "heal" or kind == "heal_mp":
			var btn := Button.new()
			btn.text = "使用"
			btn.pressed.connect(func(): _use_item(this_id))
			row.add_child(btn)
		items_tab.add_child(row)


func _use_item(item_id: String) -> void:
	var item := DataLoader.get_item(item_id)
	if item.is_empty() or not GameState.consume_item(item_id, 1):
		return
	var value := int(item.get("value", 0))
	var healed := 0
	var unit := "HP"
	if String(item.get("type", "")) == "heal_mp":
		healed = GameState.heal_mp(value)
		unit = "MP"
	else:
		healed = GameState.heal_hp(value)
	AudioManager.play("menu_confirm")
	EventBus.toast.emit("回复了 %d 点 %s" % [healed, unit])
	_refresh_items()


## 任务页：读 quests.json 的阶段文本，显示当前进度
func _refresh_quests() -> void:
	_clear(quests_tab)
	var any := false
	for quest_id in GameState.quests.keys():
		var id := String(quest_id)
		var data := DataLoader.get_quest(id)
		if data.is_empty():
			continue
		any = true
		var state := int(GameState.quests[id])
		var title := Label.new()
		title.text = "【%s】%s" % ["已完成" if state >= 2 else "进行中" if state == 1 else "未接取", String(data.get("name", id))]
		quests_tab.add_child(title)
		var stages: Dictionary = data.get("stages", {})
		var text := String(stages.get(str(state), String(data.get("summary", ""))))
		var detail := RichTextLabel.new()
		detail.text = text
		detail.custom_minimum_size = Vector2(0, 60)
		detail.fit_content = true
		detail.scroll_active = false
		quests_tab.add_child(detail)
	if not any:
		quests_tab.add_child(_hint("目前没有任务。"))


## 存档页：存档/读档/删档，显示档位摘要
func _refresh_save() -> void:
	_clear(save_tab)
	if SaveSystem.has_save():
		var info := SaveSystem.peek()
		save_tab.add_child(_hint("已有存档：Lv.%d　金币 %d" % [int(info.get("level", 0)), int(info.get("gold", 0))]))
	else:
		save_tab.add_child(_hint("还没有存档。"))
	var btns := HBoxContainer.new()
	var save_btn := Button.new()
	save_btn.text = "保存进度"
	save_btn.pressed.connect(_on_save_pressed)
	btns.add_child(save_btn)
	var load_btn := Button.new()
	load_btn.text = "读取进度"
	load_btn.disabled = not SaveSystem.has_save()
	load_btn.pressed.connect(_on_load_pressed)
	btns.add_child(load_btn)
	var del_btn := Button.new()
	del_btn.text = "删除存档"
	del_btn.disabled = not SaveSystem.has_save()
	del_btn.pressed.connect(_on_delete_pressed)
	btns.add_child(del_btn)
	save_tab.add_child(btns)


func _on_save_pressed() -> void:
	if SaveSystem.save_game():
		AudioManager.play("menu_confirm")
		EventBus.toast.emit("进度已保存")
	_refresh_save()


func _on_load_pressed() -> void:
	if not SaveSystem.load_game():
		return
	AudioManager.play("menu_confirm")
	EventBus.toast.emit("进度已读取")
	# 读档后回到存档时的地图；用传送信号走现成的淡入淡出流程
	var target := GameState.current_scene
	close()
	EventBus.scene_change_requested.emit(target, GameState.return_position)


func _on_delete_pressed() -> void:
	SaveSystem.delete_save()
	AudioManager.play("menu_cancel")
	_refresh_save()


## 设置页：音量滑条、全屏开关、四个方向键重映射、恢复默认
func _refresh_settings() -> void:
	_clear(settings_tab)
	var volume_row := HBoxContainer.new()
	volume_row.add_child(_hint("主音量"))
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = Settings.master_volume
	slider.custom_minimum_size = Vector2(260, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float): Settings.set_volume(v))
	volume_row.add_child(slider)
	var vol_label := Label.new()
	vol_label.text = "%d%%" % roundi(Settings.master_volume * 100.0)
	vol_label.custom_minimum_size = Vector2(50, 0)
	volume_row.add_child(vol_label)
	settings_tab.add_child(volume_row)

	var full_btn := CheckButton.new()
	full_btn.text = "全屏显示"
	full_btn.button_pressed = Settings.fullscreen
	full_btn.toggled.connect(func(on: bool): Settings.set_fullscreen(on))
	settings_tab.add_child(full_btn)

	settings_tab.add_child(_hint("移动按键（点按钮后按新键，ESC 取消）"))
	for action in Settings.REBINDABLE_ACTIONS:
		var row := HBoxContainer.new()
		row.add_child(_hint(Settings.action_display_name(action)))
		var btn := Button.new()
		if _waiting_rebind == action:
			btn.text = "按新键…"
			btn.disabled = true
		else:
			btn.text = Settings.key_name(int(Settings.key_bindings.get(action, 0)))
			var this_action: String = action
			btn.pressed.connect(func(): _start_rebind(this_action))
		row.add_child(btn)
		settings_tab.add_child(row)

	var reset_btn := Button.new()
	reset_btn.text = "恢复默认设置"
	reset_btn.pressed.connect(func(): Settings.reset_to_defaults())
	settings_tab.add_child(reset_btn)


func _start_rebind(action: String) -> void:
	_waiting_rebind = action
	_refresh_settings()


func _clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label
