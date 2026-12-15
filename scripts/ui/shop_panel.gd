extends CanvasLayer
## 商店面板：从商店 NPC 触发。顶部切「购买/出售」两种模式。
## 购买：按 TabContainer 分页，每件选数量，底部统计金额一次买入。
## 出售：列出背包里可卖物品（钥匙/任务道具除外），选数量一次卖出，装备先卸下。
## 装备不可堆叠（0/1），金币不够整单买不了。卖出价是售价的一半。

enum Mode { BUY, SELL }

@onready var panel: PanelContainer = $Panel
@onready var title_label: Label = $Panel/Margin/Rows/TitleLabel
@onready var gold_label: Label = $Panel/Margin/Rows/GoldLabel
@onready var buy_mode_btn: Button = $Panel/Margin/Rows/ModeBar/BuyModeButton
@onready var sell_mode_btn: Button = $Panel/Margin/Rows/ModeBar/SellModeButton
@onready var tabs: TabContainer = $Panel/Margin/Rows/Tabs
@onready var total_label: Label = $Panel/Margin/Rows/TotalLabel
@onready var buy_button: Button = $Panel/Margin/Rows/BuyButton
@onready var shade: ColorRect = $Shade

var _shop_id: String = ""
var _mode: int = Mode.BUY
## item_id -> 选中数量（装备只有 0/1）。切页/切模式时清空，整单一起结算。
var _selections: Dictionary = {}


func _ready() -> void:
	visible = false
	EventBus.shop_requested.connect(_on_shop_requested)
	var close_btn := get_node_or_null("Panel/Margin/Rows/CloseButton") as Button
	if close_btn != null:
		close_btn.pressed.connect(close)
	buy_mode_btn.pressed.connect(func(): _set_mode(Mode.BUY))
	sell_mode_btn.pressed.connect(func(): _set_mode(Mode.SELL))
	buy_button.pressed.connect(_on_confirm)
	# 点面板外的暗色遮罩也算退出，跟点关闭按钮等价
	shade.gui_input.connect(_on_shade_input)


func _on_shade_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		close()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	var esc: bool = bool(event.is_action_pressed("ui_cancel")) or (event is InputEventKey and event.keycode == KEY_ESCAPE)
	if esc:
		get_viewport().set_input_as_handled()
		close()


func _on_shop_requested(shop_id: String) -> void:
	var shop := DataLoader.get_shop(shop_id)
	if shop.is_empty():
		push_warning("ShopPanel: 未知商店 %s" % shop_id)
		return
	_shop_id = shop_id
	title_label.text = String(shop.get("name", "商店"))
	visible = true
	GameState.set_state(GameState.State.MENU)
	_mode = Mode.BUY
	_refresh()
	AudioManager.play("menu_click")


func close() -> void:
	if not visible:
		return
	visible = false
	GameState.set_state(GameState.State.EXPLORE)
	AudioManager.play("menu_cancel")


func _set_mode(mode: int) -> void:
	if mode == _mode:
		return
	_mode = mode
	_selections.clear()
	_refresh()
	AudioManager.play("menu_click")


## 重新打开/切模式：清空选择再重建。
func _refresh() -> void:
	_selections.clear()
	buy_mode_btn.text = "▶ 购买" if _mode == Mode.BUY else "　购买"
	sell_mode_btn.text = "▶ 出售" if _mode == Mode.SELL else "　出售"
	gold_label.text = "金币：%d" % int(GameState.player.get("gold", 0))
	_rebuild_tabs()
	_refresh_total()


func _rebuild_tabs() -> void:
	for child in tabs.get_children():
		tabs.remove_child(child)
		child.queue_free()
	if _mode == Mode.SELL:
		_rebuild_sell_tab()
		return
	var shop := DataLoader.get_shop(_shop_id)
	var tab_defs: Array = shop.get("tabs", [])
	for tab_index in range(tab_defs.size()):
		var def: Dictionary = tab_defs[tab_index]
		var page := VBoxContainer.new()
		page.name = "Tab%d" % tab_index
		tabs.add_child(page)
		tabs.set_tab_title(tab_index, String(def.get("name", "商品")))
		for item_id in def.get("items", []):
			page.add_child(_make_buy_row(String(item_id)))
	# 魔法店：技能也能买，买到的技能直接进对应队员的已学列表
	if not shop.get("skills", []).is_empty():
		var page := VBoxContainer.new()
		page.name = "SkillTab"
		tabs.add_child(page)
		tabs.set_tab_title(tab_defs.size(), "技能")
		for entry in shop.get("skills", []):
			page.add_child(_make_skill_row(String(entry.get("id", "")), int(entry.get("price", 0))))


## 技能商品行：名称/售价/MP/职业在一行，说明另起一行自动换行。
## 买了只进「已拥有池」，不会自动装备；要玩家到状态栏的技能位手动装上。
## 选中键用 "skill:技能id" 与物品区分；队伍里没有对应职业时整行禁选。
## 旧版把说明拼进同一行，长描述会把 HBox 撑出面板，所以拆两行并限定宽度。
func _make_skill_row(skill_id: String, price: int) -> VBoxContainer:
	var skill := DataLoader.get_skill(skill_id)
	var row := VBoxContainer.new()
	row.name = "Skill_" + skill_id
	row.add_theme_constant_override("separation", 2)
	var head := HBoxContainer.new()
	head.name = "Head"
	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.custom_minimum_size = Vector2(32, 32)
	head.add_child(icon)
	var name_label := Label.new()
	name_label.name = "NameLabel"
	name_label.text = "%s　%d G　MP %d" % [
		String(skill.get("name", skill_id)), price, int(skill.get("mp_cost", 0)),
	]
	var learner := _skill_learner(skill_id)
	var role_name: String = String(GameState.ROLE_NAMES.get(String(skill.get("role", "")), "通用"))
	if learner == "":
		name_label.text += "（队伍里没有对应职业）"
	else:
		name_label.text += "（%s）" % role_name
		if GameState.knows_skill(learner, skill_id):
			name_label.text += "［已拥有］"
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.custom_minimum_size = Vector2(1, 0)
	head.add_child(name_label)
	if learner != "" and not GameState.knows_skill(learner, skill_id):
		head.add_child(_make_spin("skill:" + skill_id, 1))
	row.add_child(head)
	var desc_label := Label.new()
	desc_label.name = "DescLabel"
	desc_label.text = "　" + String(skill.get("description", ""))
	desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_label.custom_minimum_size = Vector2(1, 0)
	desc_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(desc_label)
	return row


## 谁能学这项技能：按技能的 role 找队伍里第一个该职业的队员。
func _skill_learner(skill_id: String) -> String:
	var role := String(DataLoader.get_skill(skill_id).get("role", ""))
	if role == "":
		return ""
	for member_id in GameState.party:
		if GameState.role_of(member_id) == role:
			return member_id
	return ""


## 出售模式只有一个页签：背包里所有可卖物品（钥匙/任务道具不列）。
func _rebuild_sell_tab() -> void:
	var page := VBoxContainer.new()
	page.name = "SellTab"
	tabs.add_child(page)
	tabs.set_tab_title(0, "出售物品")
	var ids: Array[String] = []
	for item_id in GameState.inventory.keys():
		var id := String(item_id)
		if int(GameState.inventory[id]) > 0 and DataLoader.item_sellable(id):
			ids.append(id)
	ids.sort()
	if ids.is_empty():
		var hint := Label.new()
		hint.text = "包裹里没有可以出售的物品。"
		page.add_child(hint)
		return
	for item_id in ids:
		page.add_child(_make_sell_row(item_id))


func _make_buy_row(item_id: String) -> HBoxContainer:
	var item := DataLoader.get_item(item_id)
	var price := int(item.get("price", 0))
	var kind := String(item.get("type", ""))
	var row := HBoxContainer.new()
	row.name = "Item_" + item_id
	row.add_child(_make_icon(item_id))
	var name_label := Label.new()
	name_label.name = "NameLabel"
	name_label.text = "%s　单价 %d G　%s　%s" % [
		String(item.get("name", item_id)), price,
		String(item.get("description", "")), DataLoader.item_effect_text(item_id),
	]
	# 同种装备可以买多件（两位队员各穿一件），因此装备也开放数量框
	var tag := ""
	if kind == "equipment":
		var owned := int(GameState.inventory.get(item_id, 0))
		tag = "[持有 %d]" % owned if owned > 0 else ""
	if tag != "":
		name_label.text += " " + tag
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	row.add_child(_make_spin(item_id, 9 if kind == "equipment" else 99))
	return row


func _make_sell_row(item_id: String) -> HBoxContainer:
	var item := DataLoader.get_item(item_id)
	var owned := int(GameState.inventory.get(item_id, 0))
	var sell_price := DataLoader.item_sell_price(item_id)
	var row := HBoxContainer.new()
	row.name = "Sell_" + item_id
	row.add_child(_make_icon(item_id))
	var name_label := Label.new()
	name_label.name = "NameLabel"
	name_label.text = "%s　持有 %d　回收 %d G　%s" % [
		DataLoader.item_name(item_id), owned, sell_price, DataLoader.item_effect_text(item_id),
	]
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	row.add_child(_make_spin(item_id, owned))
	return row


func _make_icon(item_id: String) -> TextureRect:
	var icon := TextureRect.new()
	icon.name = "Icon"
	var icon_path := String(DataLoader.get_item(item_id).get("icon", ""))
	if icon_path != "":
		var tex := load(icon_path) as Texture2D
		if tex != null:
			icon.texture = tex
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	return icon


func _make_spin(item_id: String, max_count: int) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = "CountSpin"
	spin.min_value = 0.0
	spin.max_value = float(maxi(max_count, 1))
	spin.step = 1.0
	spin.value = float(clampi(int(_selections.get(item_id, 0)), 0, max_count))
	spin.custom_minimum_size = Vector2(76, 0)
	# 先设值再连信号，避免重建时把旧选择写回去
	spin.value_changed.connect(func(value: float): _on_count_changed(item_id, int(value)))
	return spin


func _on_count_changed(item_id: String, count: int) -> void:
	if count <= 0:
		_selections.erase(item_id)
	else:
		_selections[item_id] = count
	_refresh_total()


## 底部合计：购买算支出（物品按单价、技能按标价），出售算收入；选中件数为 0 时确认键禁用。
func _refresh_total() -> void:
	var total := 0
	var pieces := 0
	for key in _selections.keys():
		var sel_id := String(key)
		var count := int(_selections[key])
		if count <= 0:
			continue
		pieces += count
		var unit := 0
		if sel_id.begins_with("skill:"):
			var shop := DataLoader.get_shop(_shop_id)
			for entry in shop.get("skills", []):
				if String(entry.get("id", "")) == sel_id.trim_prefix("skill:"):
					unit = int(entry.get("price", 0))
					break
		else:
			unit = DataLoader.item_sell_price(sel_id) if _mode == Mode.SELL \
				else int(DataLoader.get_item(sel_id).get("price", 0))
		total += unit * count
	var gold := int(GameState.player.get("gold", 0))
	total_label.text = "合计：%d G（%d 件）　持有：%d G" % [total, pieces, gold]
	buy_button.text = "购买选中商品（%d G）" % total if _mode == Mode.BUY \
		else "卖出选中物品（%d G）" % total
	buy_button.disabled = pieces == 0 or (_mode == Mode.BUY and total > gold)


func _on_confirm() -> void:
	if _mode == Mode.BUY:
		_buy_all()
	else:
		_sell_all()


func _buy_all() -> void:
	if _selections.is_empty():
		return
	var total := 0
	var bought: Array[String] = []
	var skills_to_learn: Array[String] = []
	for key in _selections.keys():
		var sel_id := String(key)
		var count := int(_selections[key])
		if count <= 0:
			continue
		if sel_id.begins_with("skill:"):
			var skill_id := sel_id.trim_prefix("skill:")
			if skills_to_learn.has(skill_id):
				continue
			var learner := _skill_learner(skill_id)
			if learner == "":
				continue
			# 技能一次只能学一项，数量框最大值就是 1
			var shop := DataLoader.get_shop(_shop_id)
			for entry in shop.get("skills", []):
				if String(entry.get("id", "")) == skill_id:
					total += int(entry.get("price", 0))
					break
			skills_to_learn.append(skill_id)
			bought.append(String(DataLoader.get_skill(skill_id).get("name", skill_id)))
			continue
		var item := DataLoader.get_item(sel_id)
		if item.is_empty():
			continue
		total += int(item.get("price", 0)) * count
		bought.append("%s×%d" % [DataLoader.item_name(sel_id), count])
	if bought.is_empty():
		AudioManager.play("menu_error")
		EventBus.toast.emit("没有可买的商品")
		return
	if int(GameState.player.get("gold", 0)) < total:
		AudioManager.play("menu_error")
		EventBus.toast.emit("金币不够，买不了这么多")
		return
	GameState.add_gold(-total)
	for skill_id in skills_to_learn:
		GameState.learn_skill(_skill_learner(skill_id), skill_id)
	for key in _selections.keys():
		var sel_id := String(key)
		if sel_id.begins_with("skill:"):
			continue
		var count := int(_selections[key])
		if count <= 0:
			continue
		GameState.add_item(sel_id, count, true)
	AudioManager.play("coin")
	EventBus.toast.emit("买下了%s，共 %d G" % ["、".join(bought), total])
	_selections.clear()
	_refresh()
	_refresh_total()


func _sell_all() -> void:
	if _selections.is_empty():
		return
	var total := 0
	var sold: Array[String] = []
	for item_id in _selections.keys():
		var id := String(item_id)
		var count := int(_selections[id])
		if count <= 0 or not DataLoader.item_sellable(id):
			continue
		count = mini(count, int(GameState.inventory.get(id, 0)))
		if count <= 0:
			continue
		total += DataLoader.item_sell_price(id) * count
		sold.append("%s×%d" % [DataLoader.item_name(id), count])
	if sold.is_empty():
		AudioManager.play("menu_error")
		EventBus.toast.emit("没有可卖的物品")
		return
	for key in _selections.keys():
		var id := String(key)
		var count := int(_selections[key])
		if count <= 0 or not DataLoader.item_sellable(id):
			continue
		# 同种装备可能有多件、穿在不同人身上：卖几件就卸几件，避免装备栏指向已消失物品
		GameState.unequip_item_everywhere(id, count)
		GameState.consume_item(id, mini(count, int(GameState.inventory.get(id, 0))))
	GameState.add_gold(total)
	AudioManager.play("coin")
	EventBus.toast.emit("卖出了%s，得到 %d G" % ["、".join(sold), total])
	_selections.clear()
	_refresh()
	_refresh_total()
