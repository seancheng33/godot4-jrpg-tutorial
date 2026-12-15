extends CanvasLayer
## 主菜单：ESC 开关，暂停游戏，页签显示状态、背包、任务、存档、设置。
##
## 列表项数量不固定（背包有多少东西、任务有几条都是运行时决定的），
## 所以内容由脚本动态生成；场景文件只提供骨架容器。
## process_mode=1 表示菜单打开、游戏暂停时它自己仍然能响应输入。

@onready var status_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/StatusScroll
@onready var items_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/ItemsScroll
@onready var status_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/StatusScroll/StatusTab
@onready var items_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/ItemsScroll/ItemsTab
@onready var quests_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/QuestsScroll
@onready var save_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/SaveScroll
@onready var load_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/LoadScroll
@onready var settings_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/SettingsScroll
@onready var quit_scroll: ScrollContainer = $Panel/Margin/Rows/Body/Tabs/QuitScroll
@onready var quests_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/QuestsScroll/QuestsTab
@onready var save_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/SaveScroll/SaveTab
@onready var load_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/LoadScroll/LoadTab
@onready var settings_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/SettingsScroll/SettingsTab
@onready var quit_tab: VBoxContainer = $Panel/Margin/Rows/Body/Tabs/QuitScroll/QuitTab
@onready var command_list: VBoxContainer = $Panel/Margin/Rows/Body/CommandPanel/CommandList
@onready var party_strip: HBoxContainer = $Panel/Margin/Rows/PartyStrip
@onready var header_gold: Label = $Panel/Margin/Rows/Header/GoldLabel
@onready var header_place: Label = $Panel/Margin/Rows/Header/PlaceLabel
@onready var header_time: Label = $Panel/Margin/Rows/Header/TimeLabel

var _gold_label: Label = null
var _waiting_rebind: String = ""  # 正在等玩家按键的动作名，空串表示没在等
## FC FF3 式菜单：左侧竖排命令，右侧内容子窗口，底部队伍摘要
const COMMANDS: Array[String] = ["状态", "道具", "任务", "存档", "读取", "设置", "退出游戏"]
var _sub_pages: Array[Control] = []
var _current_tab: int = 0
var _cmd_normal_style: StyleBoxFlat = null
var _cmd_active_style: StyleBoxFlat = null
## 状态页当前查看的队员（点队伍卡或左右方向键切换），默认主角
var _selected_member: String = "hero"


func _ready() -> void:
	visible = false
	_sub_pages = [status_scroll, items_scroll, quests_scroll, save_scroll, load_scroll, settings_scroll, quit_scroll]
	_build_commands()
	_show_tab(0)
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
	# 状态页：左右方向键切换当前查看的队员（FC FF3 的做法）——必须在 ESC 的 return 之前
	if visible and _current_tab == 0:
		if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
			get_viewport().set_input_as_handled()
			var step := -1 if event.is_action_pressed("ui_left") else 1
			_cycle_member(step)
			return
	var esc: bool = bool(event.is_action_pressed("ui_cancel")) or (event is InputEventKey and event.keycode == KEY_ESCAPE)
	if not esc:
		return
	# 装备槽/技能选择窗开着时，ESC 只关选择窗，不关整个菜单
	if _pick_popup != null and is_instance_valid(_pick_popup):
		get_viewport().set_input_as_handled()
		_close_pick_popup()
		AudioManager.play("menu_cancel")
		return
	# 用药/装备目标选择窗开着时，ESC 只取消选择，不关整个菜单
	if _member_picker != null and is_instance_valid(_member_picker):
		get_viewport().set_input_as_handled()
		_cancel_use()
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


## 左侧竖排命令：选中项反白，右侧只显示当前子窗口（FC FF3 的做法）
func _build_commands() -> void:
	for child in command_list.get_children():
		command_list.remove_child(child)
		child.queue_free()
	_cmd_normal_style = StyleBoxFlat.new()
	_cmd_normal_style.bg_color = Color(0, 0, 0, 0)
	_cmd_normal_style.set_content_margin_all(6)
	_cmd_active_style = StyleBoxFlat.new()
	_cmd_active_style.bg_color = Color(0.88, 0.92, 1, 1)
	_cmd_active_style.set_content_margin_all(6)
	for i in range(COMMANDS.size()):
		var idx := i
		var btn := Button.new()
		btn.name = "Cmd%d" % idx
		btn.text = "▸ " + COMMANDS[i]
		btn.custom_minimum_size = Vector2(0, 46)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_stylebox_override("normal", _cmd_normal_style)
		var hover := StyleBoxFlat.new()
		hover.bg_color = Color(0.48, 0.6, 0.86, 1)
		hover.set_content_margin_all(6)
		btn.add_theme_stylebox_override("hover", hover)
		btn.add_theme_color_override("font_color", Color(0.9, 0.93, 1))
		btn.add_theme_color_override("font_hover_color", Color(0.02, 0.02, 0.08))
		btn.pressed.connect(func(): _show_tab(idx))
		command_list.add_child(btn)


func _show_tab(index: int) -> void:
	_current_tab = clampi(index, 0, _sub_pages.size() - 1)
	for i in range(_sub_pages.size()):
		_sub_pages[i].visible = (i == _current_tab)
	for i in range(command_list.get_child_count()):
		var btn := command_list.get_child(i) as Button
		if btn == null:
			continue
		var active := i == _current_tab
		btn.add_theme_stylebox_override("normal", _cmd_active_style if active else _cmd_normal_style)
		btn.add_theme_color_override("font_color", Color(0.02, 0.02, 0.08) if active else Color(0.9, 0.93, 1))
	_refresh_all()


## 顶部状态条：金币 / 所在地点 / 系统时间，对应 FF3 的 GP·STEPS·TIME
func _refresh_header() -> void:
	header_gold.text = "G %d" % int(GameState.player.get("gold", 0))
	header_place.text = SaveSystem.scene_display_name(GameState.current_scene)
	header_time.text = Time.get_time_string_from_system(false).substr(0, 5)


## 底部队伍摘要：四人横排，每人名字等级 + HP/MP
func _refresh_party_strip() -> void:
	_clear(party_strip)
	for i in range(GameState.PARTY_SLOTS):
		var member := GameState.party[i] if i < GameState.party.size() else ""
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(210, 64)
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.04, 0.05, 0.12, 1)
		style.border_width_left = 2
		style.border_width_top = 2
		style.border_width_right = 2
		style.border_width_bottom = 2
		style.border_color = Color(0.35, 0.5, 0.8, 1)
		style.set_content_margin_all(6)
		card.add_theme_stylebox_override("panel", style)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		card.add_child(box)
		var name_label := Label.new()
		name_label.custom_minimum_size = Vector2(1, 0)
		var st: Dictionary = GameState.member_state(member) if member != "" else {}
		if member == "":
			name_label.text = "—— 空位 ——"
		elif member == "hero":
			name_label.text = "%s　Lv.%d" % [String(GameState.player.get("name", "小勇者")), int(GameState.player.get("level", 1))]
		else:
			name_label.text = "%s　Lv.%d" % [DataLoader.companion_name(member), int(st.get("level", 1))]
		box.add_child(name_label)
		if member != "":
			var hp := Label.new()
			hp.text = "HP %d/%d" % [int(st.get("hp", 0)), int(st.get("max_hp", 0))]
			hp.custom_minimum_size = Vector2(1, 0)
			box.add_child(hp)
			var mp := Label.new()
			mp.text = "MP %d/%d" % [int(st.get("mp", 0)), int(st.get("max_mp", 0))]
			mp.custom_minimum_size = Vector2(1, 0)
			box.add_child(mp)
		party_strip.add_child(card)


func _refresh_all() -> void:
	_refresh_header()
	_refresh_party_strip()
	_refresh_status()
	_refresh_items()
	_refresh_quests()
	_refresh_save()
	_refresh_load()
	_refresh_settings()
	_refresh_quit()


## 状态页：顶部四个角色横向站位（可点选/左右键切换），下面显示「当前查看队员」的独立数值。
## 每个队员都有自己的 HP/MP/攻防速/准备/经验，战斗升级后同步刷新。
## 状态页总入口：校验选中项 → 队伍站位 → 当前队员数值 → 装备区。
func _refresh_status() -> void:
	_clear(status_tab)
	# 校验选中项仍在队伍里（读档/离队后可能失效）
	if not GameState.party.has(_selected_member):
		_selected_member = "hero"
	var member := _selected_member
	_append_status_party(member)
	_append_status_stats(member)
	_append_status_equipment(member)
	_append_status_skills(member)


## 顶部四人横排，可点选/左右键切换查看谁。
func _append_status_party(member: String) -> void:
	status_tab.add_child(_hint("队伍（点角色卡或按 ← → 切换查看）："))
	var party_row := HBoxContainer.new()
	party_row.name = "PartyRow"
	party_row.add_theme_constant_override("separation", 6)
	for i in range(GameState.PARTY_SLOTS):
		var m := GameState.party[i] if i < GameState.party.size() else ""
		party_row.add_child(_party_card(m, m == member))
	status_tab.add_child(party_row)


## 当前查看队员：名字 + 八项属性 + 经验/职业 + HP/MP 条，第一屏全可见。
func _append_status_stats(member: String) -> void:
	var st: Dictionary = GameState.member_state(member)
	var is_hero := member == "hero"
	var display_name := String(GameState.player.get("name", "小勇者")) if is_hero else DataLoader.companion_name(member)
	var maxed := int(st.get("level", 1)) >= GameState.MAX_LEVEL

	var who := Label.new()
	who.name = "SelectedName"
	who.text = "▸ %s · %s　Lv.%d%s" % [
		display_name, GameState.role_name_of(member), int(st.get("level", 1)),
		"（MAX）" if maxed else "",
	]
	status_tab.add_child(who)

	# 八项属性排 4 列 2 行，紧跟角色名，不必滚动才看到魔力/精神/幸运
	var stats := GridContainer.new()
	stats.columns = 4
	for pair in [
		["攻击", int(st.get("atk", 0))], ["防御", int(st.get("def", 0))],
		["速度", int(st.get("speed", 0))], ["准备", int(st.get("readiness", 0))],
		["魔力", int(st.get("magic", 0))], ["精神", int(st.get("spirit", 0))],
		["幸运", int(st.get("luck", 0))], ["等级上限", GameState.MAX_LEVEL],
	]:
		var label := Label.new()
		label.text = "%s　%d" % [pair[0], pair[1]]
		stats.add_child(label)
	status_tab.add_child(stats)

	var info := HBoxContainer.new()
	info.add_child(_hint("经验 MAX" if maxed else "经验 %d/%d" % [
		int(st.get("exp", 0)), GameState.exp_to_next_for(member),
	]))
	info.add_child(_hint("职业：%s" % GameState.role_name_of(member)))
	status_tab.add_child(info)
	status_tab.add_child(_stat_bar("HP", int(st.get("hp", 0)), int(st.get("max_hp", 1)), Color(0.85, 0.25, 0.25)))
	status_tab.add_child(_stat_bar("MP", int(st.get("mp", 0)), int(st.get("max_mp", 1)), Color(0.25, 0.5, 0.95)))


## 装备区：当前队员的六槽（点槽位选穿哪件）+ 背包里他能穿的装备。
## 职业不符的装备不会列出来；点某个槽位可精确指定穿进去的格子。
func _append_status_equipment(member: String) -> void:
	status_tab.add_child(_hint("装备（点槽位选择穿哪件；武器 / 盾左右手都能放）："))
	var eq := GameState.member_equipment_of(member)
	for slot in GameState.EQUIPMENT_SLOTS:
		var eq_id := String(eq.get(slot, ""))
		var row := HBoxContainer.new()
		var btn := Button.new()
		btn.name = "SlotBtn_" + slot
		btn.text = "　%s：%s" % [
			String(GameState.SLOT_NAMES.get(slot, slot)),
			DataLoader.item_name(eq_id) if eq_id != "" else "空（点击装备）",
		]
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 0)
		btn.pressed.connect(func(): _on_slot_pressed(slot))
		row.add_child(btn)
		if eq_id != "":
			var off := Button.new()
			off.text = "卸下"
			off.pressed.connect(func(): _on_slot_unequipped(slot))
			row.add_child(off)
		status_tab.add_child(row)

	status_tab.add_child(_hint("背包里的装备（只列当前职业能穿的）："))
	var owned: Array[String] = []
	for key in GameState.inventory.keys():
		var this_id := String(key)
		if int(GameState.inventory[key]) > 0 \
			and GameState.equipment_slot_of(this_id) != "" \
			and GameState.can_wear_item(member, this_id):
			owned.append(this_id)
	owned.sort_custom(func(a: String, b: String) -> bool:
		var a_wearing := GameState.is_item_equipped_by(member, a)
		var b_wearing := GameState.is_item_equipped_by(member, b)
		if a_wearing != b_wearing:
			return a_wearing
		return a < b
	)
	if owned.is_empty():
		status_tab.add_child(_hint("　暂时没有这名队员能穿的装备。去村里商店看看。"))
	else:
		for this_id in owned:
			status_tab.add_child(_equipment_row(this_id, member))


## 背包里每件装备一行：显示能放的槽位与职业，点「装备」穿到当前查看队员身上。
func _equipment_row(item_id: String, member: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var item := DataLoader.get_item(item_id)
	var category := GameState.equipment_slot_of(item_id)
	var slot_text := "右手/左手" if category == "hand" else String(GameState.SLOT_NAMES.get(category, category))
	row.add_child(_item_icon(item_id, 28))
	var label := Label.new()
	label.text = "　· %s（%s）%s" % [
		DataLoader.item_name(item_id), slot_text, String(item.get("description", "")),
	]
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(1, 0)
	row.add_child(label)
	var btn := Button.new()
	btn.text = "装备"
	btn.pressed.connect(func(): _on_equipment_pressed(item_id, member))
	row.add_child(btn)
	return row


## 点背包里的「装备」：按物品类别挑第一个空槽穿上；双手都满则替换右手。
func _on_equipment_pressed(item_id: String, member: String) -> void:
	var slot_hint := ""
	for candidate in GameState.item_slots_of(item_id):
		if String(GameState.member_equipment_of(member).get(candidate, "")) == "":
			slot_hint = candidate
			break
	if not GameState.equip_item(member, item_id, slot_hint):
		AudioManager.play("menu_error")
		_refresh_status()
		return
	AudioManager.play("menu_confirm")
	_refresh_all()


## 点某个装备槽：弹出这个槽能穿的装备供选择，也能直接卸下当前这件。
func _on_slot_pressed(slot: String) -> void:
	var member := _selected_member
	var current := String(GameState.member_equipment_of(member).get(slot, ""))
	var candidates: Array[String] = []
	for key in GameState.inventory.keys():
		var item_id := String(key)
		if int(GameState.inventory[key]) <= 0:
			continue
		if not GameState.item_slots_of(item_id).has(slot):
			continue
		if not GameState.can_wear_item(member, item_id):
			continue
		candidates.append(item_id)
	candidates.sort()
	var popup := _make_pick_popup("选择要装进「%s」的装备" % String(GameState.SLOT_NAMES.get(slot, slot)))
	var box := popup.get_child(0) as VBoxContainer
	if current != "":
		var off := Button.new()
		off.text = "卸下当前：%s" % DataLoader.item_name(current)
		off.pressed.connect(func(): call_deferred("_on_slot_unequipped", slot))
		box.add_child(off)
	if candidates.is_empty():
		box.add_child(_hint("　这件槽位暂时没有能穿的装备"))
	else:
		for item_id in candidates:
			var label := "%s　%s" % [DataLoader.item_name(item_id), DataLoader.item_effect_text(item_id)]
			box.add_child(_pick_button(label, func(): call_deferred("_on_slot_equipped", slot, item_id)))
	_show_pick_popup(popup)


func _on_slot_equipped(slot: String, item_id: String) -> void:
	_close_pick_popup()
	if GameState.equip_item(_selected_member, item_id, slot):
		AudioManager.play("menu_confirm")
		_refresh_all()
	else:
		AudioManager.play("menu_error")
		_refresh_status()


func _on_slot_unequipped(slot: String) -> void:
	_close_pick_popup()
	var item_id := String(GameState.member_equipment_of(_selected_member).get(slot, ""))
	if item_id == "":
		return
	if GameState.unequip_item(_selected_member, item_id):
		AudioManager.play("menu_confirm")
		_refresh_all()
	else:
		AudioManager.play("menu_error")


## 技能区：3 个已装备技能槽（可卸）+ 已拥有但未装备的技能（可装）。
## 买来的技能先进「已拥有池」，只有装进这里的槽才会在战斗中出现。
func _append_status_skills(member: String) -> void:
	status_tab.add_child(_hint("技能（最多装 %d 个；战斗只认这里装上的）：" % GameState.EQUIPPED_SKILL_CAP))
	var equipped := GameState.equipped_skills_of(member)
	for i in range(GameState.EQUIPPED_SKILL_CAP):
		var row := HBoxContainer.new()
		var label := Label.new()
		if i < equipped.size():
			var sid := String(equipped[i])
			var skill := DataLoader.get_skill(sid)
			label.text = "　技能%d：%s　MP %d" % [
				i + 1, String(skill.get("name", sid)), int(skill.get("mp_cost", 0)),
			]
		else:
			label.text = "　技能%d：空" % (i + 1)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.custom_minimum_size = Vector2(1, 0)
		row.add_child(label)
		if i < equipped.size():
			var off := Button.new()
			var sid_i := String(equipped[i])
			off.text = "卸下"
			off.pressed.connect(func(): _on_skill_unequipped(sid_i))
			row.add_child(off)
		status_tab.add_child(row)

	var pool: Array[String] = []
	for entry in GameState.owned_skills_of(member):
		var sid := String(entry)
		if not equipped.has(sid):
			pool.append(sid)
	pool.sort()
	if pool.is_empty():
		status_tab.add_child(_hint("　没有待装备的技能。去村里魔法店买新技能。"))
	else:
		status_tab.add_child(_hint("已拥有、未装备的技能："))
		for sid in pool:
			var skill := DataLoader.get_skill(sid)
			var usable := GameState.can_use_skill(member, sid)
			var row := HBoxContainer.new()
			var label := Label.new()
			label.text = "　· %s　MP %d　%s" % [
				String(skill.get("name", sid)), int(skill.get("mp_cost", 0)),
				String(skill.get("description", "")),
			]
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.custom_minimum_size = Vector2(1, 0)
			row.add_child(label)
			var btn := Button.new()
			btn.text = "装备" if usable else "职业不符"
			btn.disabled = not usable
			btn.pressed.connect(func(): _on_skill_equipped(sid))
			row.add_child(btn)
			status_tab.add_child(row)


func _on_skill_equipped(skill_id: String) -> void:
	if GameState.equip_skill(_selected_member, skill_id):
		AudioManager.play("menu_confirm")
		_refresh_all()
	else:
		AudioManager.play("menu_error")


func _on_skill_unequipped(skill_id: String) -> void:
	if GameState.unequip_skill(_selected_member, skill_id):
		AudioManager.play("menu_confirm")
		_refresh_all()
	else:
		AudioManager.play("menu_error")


## 左右方向键切换状态页查看的队员：在队伍非空槽之间循环
func _cycle_member(step: int) -> void:
	var slots: Array[String] = []
	for m in GameState.party:
		if m != "":
			slots.append(m)
	if slots.is_empty():
		return
	var idx := slots.find(_selected_member)
	if idx < 0:
		idx = 0
	else:
		idx = wrapi(idx + step, 0, slots.size())
	_select_member(slots[idx])


func _select_member(member_id: String) -> void:
	if member_id == "" or not GameState.party.has(member_id):
		return
	if _selected_member == member_id:
		return
	_selected_member = member_id
	AudioManager.play("menu_click")
	_refresh_status()


## 四人横排中的一张角色卡：头像、名字、等级和简要 HP/MP。选中的卡描边高亮，可点击切换。
## 空位也给固定宽度，保证队伍位置一眼看得出。
func _party_card(member_id: String, selected: bool = false) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "PartySlot_" + (member_id if member_id != "" else "empty")
	card.custom_minimum_size = Vector2(154, 148)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.18, 0.24, 0.40, 0.98) if selected else (
		Color(0.10, 0.11, 0.15, 0.94) if member_id != "" else Color(0.08, 0.08, 0.10, 0.8))
	style.set_corner_radius_all(6)
	style.set_content_margin_all(6)
	if selected:
		style.border_width_left = 3
		style.border_width_top = 3
		style.border_width_right = 3
		style.border_width_bottom = 3
		style.border_color = Color(0.9, 0.93, 1, 1)
	card.add_theme_stylebox_override("panel", style)
	if member_id != "":
		# 整卡可点击：mouse_filter 让 PanelContainer 接收点击，gui_input 转按下事件
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed \
				and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				call_deferred("_select_member", member_id)
		)
	else:
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 2)
	card.add_child(box)
	if member_id == "":
		var empty := Label.new()
		empty.text = "空位"
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(empty)
		return card

	var portrait := _portrait(member_id)
	portrait.custom_minimum_size = Vector2(48, 48)
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(portrait)
	var name_label := Label.new()
	name_label.text = "%s·%s" % [
		DataLoader.companion_name(member_id), GameState.role_name_of(member_id),
	]
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(name_label)
	# 同伴的 HP/MP 是战斗里真实扣过的，不能拿 companions.json 的初始值冒充当前值
	var st := GameState.member_state(member_id)
	var hp_text := "%d/%d" % [int(st.get("hp", 0)), int(st.get("max_hp", 1))]
	var mp_text := "%d/%d" % [int(st.get("mp", 0)), int(st.get("max_mp", 1))]
	var lv := int(st.get("level", 1))
	var lv_label := Label.new()
	lv_label.text = "Lv.%d  HP %s" % [lv, hp_text]
	lv_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(lv_label)
	var mp_label := Label.new()
	mp_label.text = "MP %s  准备%d" % [mp_text, int(st.get("readiness", 0))]
	mp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(mp_label)
	return card


## 角色头像：行走图朝下的第 0 帧，和地图上看到的形象一致。
func _portrait(member_id: String = "hero") -> TextureRect:
	var rect := TextureRect.new()
	var path := "res://assets/images/characters/hero.png"
	if member_id != "hero":
		path = String(DataLoader.get_companion(member_id).get("portrait", path))
	var tex: Texture2D = load(path) as Texture2D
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


## 包裹页：传统 JRPG 的图标格子，道具和装备都带图标。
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
		items_tab.add_child(_hint("包裹是空的。出去逛逛吧。"))
		return
	var grid := GridContainer.new()
	grid.name = "ItemGrid"
	grid.columns = 4
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	items_tab.add_child(grid)
	for this_id in ids:
		grid.add_child(_item_slot(this_id))


## 包裹里的一格：图标 + 名称数量 + 效果说明 + 使用/装备按钮。
## 卖出只在商店 NPC 对话时进行，包裹里不提供出售入口。
func _item_slot(item_id: String) -> PanelContainer:
	var slot := PanelContainer.new()
	slot.name = "Slot_" + item_id
	slot.custom_minimum_size = Vector2(140, 172)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.11, 0.15, 0.92)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(6)
	slot.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 3)
	slot.add_child(box)

	var item := DataLoader.get_item(item_id)
	box.add_child(_item_icon(item_id, 40))
	var name_label := Label.new()
	var equipped_tag := "［已装备］" if GameState.is_item_equipped(item_id) else ""
	name_label.text = "%s ×%d%s" % [
		DataLoader.item_name(item_id), int(GameState.inventory[item_id]), equipped_tag,
	]
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.clip_text = true
	box.add_child(name_label)

	# 效果说明：消耗品写 HP/MP 回复量，装备写属性加成；
	# 特殊道具只写短标签，长描述会把 140px 的格子撑到几百像素高。
	var effect_text := DataLoader.item_effect_text(item_id)
	if effect_text == "":
		var item_kind := String(item.get("type", ""))
		if item_kind == "quest":
			effect_text = "任务道具"
		elif item_kind == "key":
			effect_text = "钥匙"
		else:
			effect_text = String(item.get("description", "")).substr(0, 12)
	var effect_label := Label.new()
	effect_label.name = "EffectLabel"
	effect_label.text = effect_text
	effect_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	effect_label.clip_text = true
	effect_label.custom_minimum_size = Vector2(1, 0)
	box.add_child(effect_label)

	var kind := String(item.get("type", ""))
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.add_theme_constant_override("separation", 4)
	box.add_child(actions)
	if kind == "heal" or kind == "heal_mp" or kind == "revive":
		var use_btn := Button.new()
		use_btn.name = "UseButton"
		use_btn.text = "使用"
		use_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		use_btn.pressed.connect(func(): _use_item(item_id))
		actions.add_child(use_btn)
	elif kind == "equipment":
		var equip_btn := Button.new()
		equip_btn.name = "EquipButton"
		equip_btn.text = "更换" if GameState.is_item_equipped(item_id) else "装备"
		equip_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# 装备也要选人：弹出队员列表，而不是默认穿到最近查看的角色身上
		equip_btn.pressed.connect(func(): _show_member_picker(item_id, true))
		actions.add_child(equip_btn)
	return slot


## 统一生成物品图标，商店/包裹/装备列表共用。
func _item_icon(item_id: String, size: int) -> TextureRect:
	var rect := TextureRect.new()
	rect.name = "Icon"
	var path := String(DataLoader.get_item(item_id).get("icon", ""))
	var tex: Texture2D = null
	if path != "":
		tex = load(path) as Texture2D
	if tex != null:
		rect.texture = tex
	rect.custom_minimum_size = Vector2(size, size)
	rect.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	return rect


## 使用回复道具：队伍多于一人时先弹「给谁用」选择，单人直接用。
func _use_item(item_id: String) -> void:
	var item := DataLoader.get_item(item_id)
	if item.is_empty() or not GameState.has_item(item_id, 1):
		return
	if GameState.party.size() <= 1:
		_apply_item_to(GameState.party[0], item_id)
		return
	_show_member_picker(item_id)


var _pending_use_item: String = ""
var _pending_equip_item: String = ""  # 非空表示这个选择窗是给装备选人的
var _member_picker: PanelContainer = null
## 装备槽位选择窗：比队员选择窗更通用，选项文字和回调由调用方给。
var _pick_popup: PanelContainer = null


func _make_pick_popup(title_text: String) -> PanelContainer:
	var popup := PanelContainer.new()
	popup.name = "SlotPickPopup"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.04, 0.10, 0.98)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14)
	style.border_width_left = 3
	style.border_width_top = 3
	style.border_width_right = 3
	style.border_width_bottom = 3
	style.border_color = Color(0.88, 0.92, 1, 1)
	popup.add_theme_stylebox_override("panel", style)
	popup.anchor_left = 0.5
	popup.anchor_top = 0.5
	popup.anchor_right = 0.5
	popup.anchor_bottom = 0.5
	popup.grow_horizontal = Control.GROW_DIRECTION_BOTH
	popup.grow_vertical = Control.GROW_DIRECTION_BOTH
	var box := VBoxContainer.new()
	box.name = "Options"
	box.add_theme_constant_override("separation", 6)
	popup.add_child(box)
	var title := Label.new()
	title.text = title_text
	box.add_child(title)
	return popup


func _pick_button(text_value: String, callback: Callable) -> Button:
	var btn := Button.new()
	btn.text = text_value
	btn.custom_minimum_size = Vector2(1, 0)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(callback)
	return btn


func _show_pick_popup(popup: PanelContainer) -> void:
	_close_pick_popup()
	var box := popup.get_child(0) as VBoxContainer
	var cancel := Button.new()
	cancel.text = "取消（ESC）"
	cancel.pressed.connect(func():
		_close_pick_popup()
		AudioManager.play("menu_cancel"))
	box.add_child(cancel)
	add_child(popup)
	_pick_popup = popup


func _close_pick_popup() -> void:
	if _pick_popup != null and is_instance_valid(_pick_popup):
		_pick_popup.queue_free()
	_pick_popup = null


## 弹出目标选择小窗：列队伍成员各自当前的 HP/MP，选中就用药。
func _show_member_picker(item_id: String, for_equip: bool = false) -> void:
	_close_member_picker()
	_pending_use_item = item_id
	_pending_equip_item = item_id if for_equip else ""
	var picker := PanelContainer.new()
	picker.name = "MemberPicker"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.04, 0.10, 0.98)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14)
	style.border_width_left = 3
	style.border_width_top = 3
	style.border_width_right = 3
	style.border_width_bottom = 3
	style.border_color = Color(0.88, 0.92, 1, 1)
	picker.add_theme_stylebox_override("panel", style)
	picker.anchor_left = 0.5
	picker.anchor_top = 0.5
	picker.anchor_right = 0.5
	picker.anchor_bottom = 0.5
	picker.grow_horizontal = Control.GROW_DIRECTION_BOTH
	picker.grow_vertical = Control.GROW_DIRECTION_BOTH
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	picker.add_child(box)
	var title := Label.new()
	title.text = "%s：%s" % [DataLoader.item_name(item_id), "给谁装备？" if _pending_equip_item != "" else "给谁使用？"]
	box.add_child(title)
	for member_id in GameState.party:
		var st := GameState.member_state(member_id)
		var btn := Button.new()
		if _pending_equip_item != "":
			# 装备：显示这名队员会穿进哪个槽（已穿则提示卸下，方便换人）
			var worn := GameState.is_item_equipped_by(member_id, item_id)
			var slots := GameState.item_slots_of(item_id)
			var slot_text := ""
			if not worn:
				for candidate in slots:
					if String(GameState.member_equipment_of(member_id).get(candidate, "")) == "":
						slot_text = String(GameState.SLOT_NAMES.get(candidate, candidate))
						break
				if slot_text == "" and not slots.is_empty():
					slot_text = String(GameState.SLOT_NAMES.get(slots[0], slots[0]))
			var can_wear := GameState.can_wear_item(member_id, item_id)
			btn.text = "%s（%s）%s" % [
				GameState.member_display_name(member_id), GameState.role_name_of(member_id),
				"　已穿着·点击卸下" if worn else ("　装备到" + slot_text if can_wear else "　职业不符"),
			]
			btn.disabled = not can_wear and not worn
			btn.pressed.connect(func(): call_deferred("_apply_equip_to", member_id, _pending_equip_item))
		else:
			btn.text = "%s（%s　HP %d/%d　MP %d/%d）" % [
				GameState.member_display_name(member_id), GameState.role_name_of(member_id),
				int(st.get("hp", 0)), int(st.get("max_hp", 1)),
				int(st.get("mp", 0)), int(st.get("max_mp", 0)),
			]
			btn.pressed.connect(func(): call_deferred("_apply_item_to", member_id, _pending_use_item))
		box.add_child(btn)
	var cancel := Button.new()
	cancel.text = "取消（ESC）"
	cancel.pressed.connect(_cancel_use)
	box.add_child(cancel)
	add_child(picker)
	_member_picker = picker


func _close_member_picker() -> void:
	if _member_picker != null and is_instance_valid(_member_picker):
		_member_picker.queue_free()
	_member_picker = null
	_pending_use_item = ""
	_pending_equip_item = ""


## 装备选择窗里点某队员：已穿着就卸下，否则穿上（含左右手选择）
func _apply_equip_to(member_id: String, item_id: String) -> void:
	_close_member_picker()
	if item_id == "":
		return
	if GameState.is_item_equipped_by(member_id, item_id):
		var ok_off: bool = GameState.unequip_item(member_id, item_id)
		if not ok_off:
			AudioManager.play("menu_error")
			return
	else:
		var slot_hint := ""
		var slots := GameState.item_slots_of(item_id)
		for candidate in slots:
			if String(GameState.member_equipment_of(member_id).get(candidate, "")) == "":
				slot_hint = candidate
				break
		var ok_on: bool = GameState.equip_item(member_id, item_id, slot_hint)
		if not ok_on:
			AudioManager.play("menu_error")
			return
	AudioManager.play("menu_confirm")
	_refresh_all()


func _cancel_use() -> void:
	_close_member_picker()
	AudioManager.play("menu_cancel")


## 把回复道具用到指定队员身上。
func _apply_item_to(member_id: String, item_id: String) -> void:
	_close_member_picker()
	var item := DataLoader.get_item(item_id)
	if item.is_empty() or not GameState.consume_item(item_id, 1):
		return
	var value := int(item.get("value", 0))
	var healed := 0
	var unit := "HP"
	var kind := String(item.get("type", ""))
	var tip := ""
	if kind == "revive":
		var st := GameState.member_state(member_id)
		var gained := maxi(1, roundi(float(int(st.get("max_hp", 1))) * float(value) / 100.0))
		healed = GameState.revive_member(member_id, gained)
		tip = "%s 复活了，回复 %d 点 HP" % [GameState.member_display_name(member_id), healed]
	elif kind == "heal_mp":
		healed = GameState.heal_member_mp(member_id, value)
		unit = "MP"
	else:
		healed = GameState.heal_member_hp(member_id, value)
	AudioManager.play("menu_confirm")
	if tip == "":
		tip = "%s回复了 %d 点 %s" % [GameState.member_display_name(member_id), healed, unit]
	EventBus.toast.emit(tip)
	_refresh_items()
	_refresh_status()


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


## 存档页：九个手动槽，只放「保存/删除」；读取搬到了独立的「读取」页。
func _refresh_save() -> void:
	_clear(save_tab)
	save_tab.add_child(_hint("选择存档槽保存当前进度（自动存档由游戏自己写，不在这里操作）："))
	for slot in range(1, SaveSystem.SLOT_COUNT + 1):
		save_tab.add_child(_save_slot_row(slot))


func _save_slot_row(slot: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	var exists := SaveSystem.has_save_slot(slot)
	box.add_child(_hint(_slot_summary(slot, "存档%d" % slot)))
	var btns := HBoxContainer.new()
	var save_btn := Button.new()
	save_btn.text = "保存到存档%d" % slot
	save_btn.pressed.connect(func(): _on_save_pressed(slot))
	btns.add_child(save_btn)
	var del_btn := Button.new()
	del_btn.text = "删除"
	del_btn.disabled = not exists
	del_btn.pressed.connect(func(): _on_delete_pressed(slot))
	btns.add_child(del_btn)
	box.add_child(btns)
	return box


## 读取页：0 号自动存档排在最前，随后是 1~9 手动槽。
## 以前读取按钮混在存档页、且只遍历 1~9，自动存档那一档根本没列出来，所以读不到。
func _refresh_load() -> void:
	_clear(load_tab)
	load_tab.add_child(_hint("选择要读取的存档，读取后会回到存档时的地图："))
	load_tab.add_child(_load_slot_row(SaveSystem.AUTO_SLOT, "自动存档"))
	for slot in range(1, SaveSystem.SLOT_COUNT + 1):
		load_tab.add_child(_load_slot_row(slot, "存档%d" % slot))


func _load_slot_row(slot: int, label: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	var exists := SaveSystem.has_save_slot(slot)
	box.add_child(_hint(_slot_summary(slot, label)))
	var load_btn := Button.new()
	load_btn.name = "LoadButton_%d" % slot
	load_btn.text = "读取%s" % label
	load_btn.disabled = not exists
	load_btn.pressed.connect(func(): _on_load_pressed(slot))
	box.add_child(load_btn)
	return box


## 槽位摘要：时间取 "MM-DD HH:MM" 段，短一点好读。空槽直接写空。
func _slot_summary(slot: int, label: String) -> String:
	if not SaveSystem.has_save_slot(slot):
		return "%s：空" % label
	var info := SaveSystem.peek_slot(slot)
	var saved_at := String(info.get("saved_at", ""))
	var short_time := ""
	if saved_at.length() >= 16:
		short_time = saved_at.substr(5, 11).replace("T", " ")
	return "%s：Lv.%d　金币 %d　%s　%s" % [
		label, int(info.get("level", 0)), int(info.get("gold", 0)),
		SaveSystem.scene_display_name(String(info.get("scene", ""))), short_time,
	]


func _on_save_pressed(slot: int) -> void:
	if SaveSystem.save_game(slot):
		AudioManager.play("menu_confirm")
		EventBus.toast.emit("进度已保存到存档%d" % slot)
	_refresh_save()


func _on_load_pressed(slot: int) -> void:
	if not SaveSystem.load_game(slot):
		return
	AudioManager.play("menu_confirm")
	EventBus.toast.emit("已读取%s" % ("自动存档" if slot == SaveSystem.AUTO_SLOT else "存档%d" % slot))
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
	var vol_title := _hint("主音量")
	vol_title.custom_minimum_size = Vector2(80, 0)  # 固定标签宽度，滑块起点不压字
	volume_row.add_child(vol_title)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = Settings.master_volume
	slider.custom_minimum_size = Vector2(160, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float): Settings.set_volume(v))
	volume_row.add_child(slider)
	var vol_label := Label.new()
	vol_label.text = "%d%%" % roundi(Settings.master_volume * 100.0)
	vol_label.custom_minimum_size = Vector2(56, 0)
	vol_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	volume_row.add_child(vol_label)
	# 右侧留白：百分比不贴着子窗口的滚动条
	var vol_pad := Control.new()
	vol_pad.custom_minimum_size = Vector2(16, 0)
	volume_row.add_child(vol_pad)
	settings_tab.add_child(volume_row)

	var full_btn := CheckButton.new()
	full_btn.text = "全屏显示"
	full_btn.button_pressed = Settings.fullscreen
	full_btn.toggled.connect(func(on: bool): Settings.set_fullscreen(on))
	settings_tab.add_child(full_btn)

	var speed_row := HBoxContainer.new()
	speed_row.add_child(_hint("战斗速度"))
	var speed := OptionButton.new()
	speed.add_item("1 倍速")
	speed.add_item("2 倍速")
	speed.add_item("4 倍速")
	var speed_idx := 0
	if Settings.battle_speed >= 4.0:
		speed_idx = 2
	elif Settings.battle_speed >= 2.0:
		speed_idx = 1
	speed.selected = speed_idx
	speed.item_selected.connect(func(idx: int): Settings.set_battle_speed([1.0, 2.0, 4.0][idx]))
	speed_row.add_child(speed)
	settings_tab.add_child(speed_row)

	var anime_btn := CheckButton.new()
	anime_btn.text = "战斗动画（关闭则跳过演出）"
	anime_btn.button_pressed = Settings.battle_animation
	anime_btn.toggled.connect(func(on: bool): Settings.set_battle_animation(on))
	settings_tab.add_child(anime_btn)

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


## 退出游戏页：提示先存档，再确认退出（菜单打开时游戏是暂停的，退出要先恢复）
func _refresh_quit() -> void:
	_clear(quit_tab)
	quit_tab.add_child(_hint("退出后回到桌面。未保存的进度会丢失，建议先去存档页保存。"))
	var save_hint := _hint("当前地图：%s　金币：%d" % [
		SaveSystem.scene_display_name(GameState.current_scene),
		int(GameState.player.get("gold", 0)),
	])
	quit_tab.add_child(save_hint)
	var quit_btn := Button.new()
	quit_btn.name = "QuitGameButton"
	quit_btn.text = "确认退出游戏"
	quit_btn.custom_minimum_size = Vector2(260, 48)
	quit_btn.pressed.connect(_on_quit_game)
	quit_tab.add_child(quit_btn)
	var back_btn := Button.new()
	back_btn.text = "取消（返回状态页）"
	back_btn.custom_minimum_size = Vector2(260, 44)
	back_btn.pressed.connect(func(): _show_tab(0))
	quit_tab.add_child(back_btn)


func _on_quit_game() -> void:
	AudioManager.play("menu_cancel")
	get_tree().paused = false
	get_tree().quit()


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
