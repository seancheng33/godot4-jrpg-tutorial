extends CanvasLayer
## 主菜单：ESC 开关，暂停游戏，页签显示状态、背包、任务、存档、设置。
##
## 列表项数量不固定（背包有多少东西、任务有几条都是运行时决定的），
## 所以内容由脚本动态生成；场景文件只提供骨架容器。
## process_mode=1 表示菜单打开、游戏暂停时它自己仍然能响应输入。

@onready var tabs: TabContainer = $Panel/Margin/Rows/Tabs
@onready var status_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/StatusScroll/StatusTab
@onready var items_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/ItemsTab
@onready var quests_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/QuestsTab
@onready var save_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/SaveTab
@onready var settings_tab: VBoxContainer = $Panel/Margin/Rows/Tabs/SettingsTab

var _gold_label: Label = null
var _waiting_rebind: String = ""  # 正在等玩家按键的动作名，空串表示没在等


func _ready() -> void:
	visible = false
	tabs.set_tab_title(0, "状态")
	tabs.set_tab_title(1, "物品")
	tabs.set_tab_title(2, "任务")
	tabs.set_tab_title(3, "存档")
	tabs.set_tab_title(4, "设置")
	tabs.tab_changed.connect(_on_tab_changed)
	var close_btn := get_node_or_null("Panel/Margin/Rows/CloseButton") as Button
	if close_btn != null:
		close_btn.pressed.connect(close)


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
	_refresh_status()
	_refresh_items()
	_refresh_quests()
	_refresh_save()
	_refresh_settings()


## 状态页：等级、经验、HP/MP 条、三维属性和已装备物品。
## 数值全从 GameState 读，战斗升级后会同步刷新。
func _refresh_status() -> void:
	_clear(status_tab)
	var p: Dictionary = GameState.player
	var top := HBoxContainer.new()
	top.add_child(_portrait())
	var info := VBoxContainer.new()
	var name_label := Label.new()
	name_label.text = "%s　Lv.%d" % [String(p.get("name", "小勇者")), int(p.get("level", 1))]
	info.add_child(name_label)
	var exp_label := Label.new()
	exp_label.text = "经验 %d/%d" % [int(p.get("exp", 0)), GameState.exp_to_next_level()]
	info.add_child(exp_label)
	info.add_child(_hint("金币：%d" % int(p.get("gold", 0))))
	top.add_child(info)
	status_tab.add_child(top)

	status_tab.add_child(_stat_bar("HP", int(p.get("hp", 0)), int(p.get("max_hp", 1)), Color(0.85, 0.25, 0.25)))
	status_tab.add_child(_stat_bar("MP", int(p.get("mp", 0)), int(p.get("max_mp", 1)), Color(0.25, 0.5, 0.95)))

	var stats := GridContainer.new()
	stats.columns = 2
	for pair in [["攻击", int(p.get("atk", 0))], ["防御", int(p.get("def", 0))], ["速度", int(p.get("speed", 0))]]:
		var label := Label.new()
		label.text = "%s　%d" % [pair[0], pair[1]]
		stats.add_child(label)
	status_tab.add_child(stats)

	status_tab.add_child(_hint("装备（同槽位换装会自动替换）："))
	for slot in GameState.EQUIPMENT_SLOTS:
		var eq_id := String(GameState.equipment.get(slot, ""))
		var slot_label := Label.new()
		slot_label.text = "　%s：%s" % [
			String(GameState.SLOT_NAMES.get(slot, slot)),
			DataLoader.item_name(eq_id) if eq_id != "" else "空",
		]
		status_tab.add_child(slot_label)

	status_tab.add_child(_hint("背包里的装备："))
	var owned: Array[String] = []
	for key in GameState.inventory.keys():
		var this_id := String(key)
		if int(GameState.inventory[key]) > 0 and GameState.equipment_slot_of(this_id) != "":
			owned.append(this_id)
	# 正在穿的排前面，剩下按名字排，打开状态页就能看到当前装备
	owned.sort_custom(func(a: String, b: String) -> bool:
		var a_wearing := GameState.is_item_equipped(a)
		var b_wearing := GameState.is_item_equipped(b)
		if a_wearing != b_wearing:
			return a_wearing
		return a < b
	)
	if owned.is_empty():
		status_tab.add_child(_hint("　暂时没有装备。去村里杂货铺看看。"))
	else:
		for this_id in owned:
			status_tab.add_child(_equipment_row(this_id))


## 每件背包装备一行：没穿就给「装备」，穿着就给「卸下」。
## 同槽位已有别的装备时，GameState.equip_item 会自动换下来。
func _equipment_row(item_id: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var item := DataLoader.get_item(item_id)
	var slot := String(GameState.SLOT_NAMES.get(GameState.equipment_slot_of(item_id), ""))
	var label := Label.new()
	label.text = "　· %s（%s）%s" % [
		DataLoader.item_name(item_id), slot, String(item.get("description", "")),
	]
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var btn := Button.new()
	var wearing := GameState.is_item_equipped(item_id)
	btn.text = "卸下" if wearing else "装备"
	btn.pressed.connect(func(): _on_equipment_pressed(item_id, wearing))
	row.add_child(btn)
	return row


func _on_equipment_pressed(item_id: String, wearing: bool) -> void:
	var ok: bool = GameState.unequip_item(item_id) if wearing else GameState.equip_item(item_id)
	if not ok:
		return
	AudioManager.play("menu_confirm")
	_refresh_all()


## 状态页头像：行走图朝下的第 0 帧，和地图上看到的形象一致
func _portrait() -> TextureRect:
	var rect := TextureRect.new()
	var tex: Texture2D = load("res://assets/images/characters/hero.png") as Texture2D
	if tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(0, 0, 64, 64)
		rect.texture = atlas
	rect.custom_minimum_size = Vector2(64, 64)
	rect.stretch_mode = TextureRect.STRETCH_KEEP
	return rect


func _stat_bar(title: String, value: int, maximum: int, color: Color) -> HBoxContainer:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "%s %d/%d" % [title, value, maximum]
	label.custom_minimum_size = Vector2(96, 0)
	row.add_child(label)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = maxf(float(maximum), 1.0)
	bar.value = float(value)
	bar.show_percentage = false
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.custom_minimum_size = Vector2(120, 0)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	bar.add_theme_stylebox_override("fill", fill)
	row.add_child(bar)
	return row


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
		var equipped_tag := "［已装备］" if GameState.is_item_equipped(this_id) else ""
		name_label.text = "%s ×%d%s" % [DataLoader.item_name(this_id), int(GameState.inventory[this_id]), equipped_tag]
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


## 存档页：三个存档槽各自一行，显示摘要与保存/读取/删除按钮
func _refresh_save() -> void:
	_clear(save_tab)
	for slot in range(1, SaveSystem.SLOT_COUNT + 1):
		save_tab.add_child(_save_slot_row(slot))


func _save_slot_row(slot: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	var exists := SaveSystem.has_save_slot(slot)
	if exists:
		var info := SaveSystem.peek_slot(slot)
		var saved_at := String(info.get("saved_at", ""))
		# ISO 时间串取 "MM-DD HH:MM" 段，短一点好读
		var short_time := ""
		if saved_at.length() >= 16:
			short_time = saved_at.substr(5, 11).replace("T", " ")
		box.add_child(_hint("存档%d：Lv.%d　金币 %d　%s　%s" % [
			slot, int(info.get("level", 0)), int(info.get("gold", 0)),
			SaveSystem.scene_display_name(String(info.get("scene", ""))), short_time,
		]))
	else:
		box.add_child(_hint("存档%d：空" % slot))
	var btns := HBoxContainer.new()
	var save_btn := Button.new()
	save_btn.text = "保存"
	save_btn.pressed.connect(func(): _on_save_pressed(slot))
	btns.add_child(save_btn)
	var load_btn := Button.new()
	load_btn.text = "读取"
	load_btn.disabled = not exists
	load_btn.pressed.connect(func(): _on_load_pressed(slot))
	btns.add_child(load_btn)
	var del_btn := Button.new()
	del_btn.text = "删除"
	del_btn.disabled = not exists
	del_btn.pressed.connect(func(): _on_delete_pressed(slot))
	btns.add_child(del_btn)
	box.add_child(btns)
	return box


func _on_save_pressed(slot: int) -> void:
	if SaveSystem.save_game(slot):
		AudioManager.play("menu_confirm")
		EventBus.toast.emit("进度已保存到存档%d" % slot)
	_refresh_save()


func _on_load_pressed(slot: int) -> void:
	if not SaveSystem.load_game(slot):
		return
	AudioManager.play("menu_confirm")
	EventBus.toast.emit("已读取存档%d" % slot)
	# 读档后回到存档时的地图；用传送信号走现成的淡入淡出流程
	var target := GameState.current_scene
	close()
	EventBus.scene_change_requested.emit(target, GameState.return_position)


func _on_delete_pressed(slot: int) -> void:
	SaveSystem.delete_slot(slot)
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
