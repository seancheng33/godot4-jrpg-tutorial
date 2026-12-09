extends CanvasLayer
## 商店面板：从商店 NPC 触发，商品按 TabContainer 分页。
## 每件商品只选数量，面板底部统一统计金额，点一次「购买选中商品」整单结算。
## 装备不可堆叠（0/1），钥匙/任务道具不出现在商店。金币不够整单买不了。

@onready var panel: PanelContainer = $Panel
@onready var title_label: Label = $Panel/Margin/Rows/TitleLabel
@onready var gold_label: Label = $Panel/Margin/Rows/GoldLabel
@onready var tabs: TabContainer = $Panel/Margin/Rows/Tabs
@onready var total_label: Label = $Panel/Margin/Rows/TotalLabel
@onready var buy_button: Button = $Panel/Margin/Rows/BuyButton
@onready var shade: ColorRect = $Shade

var _shop_id: String = ""
## item_id -> 选中数量（装备只有 0/1）。切换页签时保留，整单一起结算。
var _selections: Dictionary = {}


func _ready() -> void:
	visible = false
	EventBus.shop_requested.connect(_on_shop_requested)
	var close_btn := get_node_or_null("Panel/Margin/Rows/CloseButton") as Button
	if close_btn != null:
		close_btn.pressed.connect(close)
	buy_button.pressed.connect(_buy_all)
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
	_refresh()
	AudioManager.play("menu_click")


func close() -> void:
	if not visible:
		return
	visible = false
	GameState.set_state(GameState.State.EXPLORE)
	AudioManager.play("menu_cancel")


## 首次打开商店：清空上次的选择再重建。
func _refresh() -> void:
	_selections.clear()
	_rebuild_tabs()
	_refresh_total()


## 只重建页签，不清选择（购买成功/切页后调用）。
func _rebuild_tabs() -> void:
	gold_label.text = "金币：%d" % int(GameState.player.get("gold", 0))
	for child in tabs.get_children():
		tabs.remove_child(child)
		child.queue_free()
	var shop := DataLoader.get_shop(_shop_id)
	var tab_defs: Array = shop.get("tabs", [])
	for tab_index in range(tab_defs.size()):
		var def: Dictionary = tab_defs[tab_index]
		var page := VBoxContainer.new()
		page.name = "Tab%d" % tab_index
		tabs.add_child(page)
		tabs.set_tab_title(tab_index, String(def.get("name", "商品")))
		for item_id in def.get("items", []):
			page.add_child(_make_row(String(item_id)))


func _make_row(item_id: String) -> HBoxContainer:
	var item := DataLoader.get_item(item_id)
	var price := int(item.get("price", 0))
	var kind := String(item.get("type", ""))
	var row := HBoxContainer.new()
	row.name = "Item_" + item_id
	var icon := TextureRect.new()
	icon.name = "Icon"
	var icon_path := String(item.get("icon", ""))
	if icon_path != "":
		var tex := load(icon_path) as Texture2D
		if tex != null:
			icon.texture = tex
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)

	var name_label := Label.new()
	name_label.name = "NameLabel"
	name_label.text = "%s　单价 %d G　%s　%s" % [
		String(item.get("name", item_id)), price,
		String(item.get("description", "")), DataLoader.item_effect_text(item_id),
	]
	var tag := ""
	if kind == "equipment":
		if GameState.is_item_equipped(item_id):
			tag = "[已装备]"
		elif GameState.has_item(item_id, 1):
			tag = "[已拥有]"
	if tag != "":
		name_label.text += " " + tag
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)

	# 已拥有的装备不能再买，只展示；其他商品统一用数量框，整单结算。
	if tag == "":
		var spin := SpinBox.new()
		spin.name = "CountSpin"
		spin.min_value = 0.0
		spin.max_value = 1.0 if kind == "equipment" else 99.0
		spin.step = 1.0
		spin.value = float(int(_selections.get(item_id, 0)))
		spin.custom_minimum_size = Vector2(76, 0)
		spin.value_changed.connect(func(value: float): _on_count_changed(item_id, int(value)))
		row.add_child(spin)
	return row


func _on_count_changed(item_id: String, count: int) -> void:
	if count <= 0:
		_selections.erase(item_id)
	else:
		_selections[item_id] = count
	_refresh_total()


## 底部合计：所有页签的选中数量一起算，金币不足时按钮禁用。
func _refresh_total() -> void:
	var total := 0
	var pieces := 0
	for item_id in _selections.keys():
		var count := int(_selections[item_id])
		if count <= 0:
			continue
		pieces += count
		total += int(DataLoader.get_item(String(item_id)).get("price", 0)) * count
	var gold := int(GameState.player.get("gold", 0))
	total_label.text = "合计：%d G（%d 件）　持有：%d G" % [total, pieces, gold]
	buy_button.text = "购买选中商品（%d G）" % total
	buy_button.disabled = pieces == 0 or total > gold


func _buy_all() -> void:
	if _selections.is_empty():
		return
	var total := 0
	var bought: Array[String] = []
	for item_id in _selections.keys():
		var id := String(item_id)
		var count := int(_selections[id])
		if count <= 0:
			continue
		var item := DataLoader.get_item(id)
		if item.is_empty():
			continue
		if String(item.get("type", "")) == "equipment":
			count = 1
			if GameState.has_item(id, 1) or GameState.is_item_equipped(id):
				continue
		total += int(item.get("price", 0)) * count
		bought.append("%s×%d" % [DataLoader.item_name(id), count])
	if bought.is_empty():
		AudioManager.play("menu_error")
		EventBus.toast.emit("没有可买的商品")
		return
	if int(GameState.player.get("gold", 0)) < total:
		AudioManager.play("menu_error")
		EventBus.toast.emit("金币不够，买不了这么多")
		return
	GameState.add_gold(-total)
	for item_id in _selections.keys():
		var id := String(item_id)
		var count := int(_selections[id])
		if count <= 0:
			continue
		if String(DataLoader.get_item(id).get("type", "")) == "equipment":
			count = 1
		if GameState.has_item(id, 1) and String(DataLoader.get_item(id).get("type", "")) == "equipment":
			continue
		GameState.add_item(id, count, true)
	AudioManager.play("coin")
	EventBus.toast.emit("买下了%s，共 %d G" % ["、".join(bought), total])
	_selections.clear()
	_rebuild_tabs()
	_refresh_total()
