extends CanvasLayer
## 商店面板：从商店 NPC 触发，三类商品用 TabContainer 分页。
## 消耗品可以选数量，按单价 × 数量扣钱；装备按件买进背包，
## 之后在菜单 → 状态里穿脱更换。金币不够时按钮禁用，不扣钱。

@onready var panel: PanelContainer = $Panel
@onready var title_label: Label = $Panel/Margin/Rows/TitleLabel
@onready var gold_label: Label = $Panel/Margin/Rows/GoldLabel
@onready var tabs: TabContainer = $Panel/Margin/Rows/Tabs
@onready var shade: ColorRect = $Shade

var _shop_id: String = ""
var _item_ids: Array = []


func _ready() -> void:
	visible = false
	EventBus.shop_requested.connect(_on_shop_requested)
	var close_btn := get_node_or_null("Panel/Margin/Rows/CloseButton") as Button
	if close_btn != null:
		close_btn.pressed.connect(close)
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


func _refresh() -> void:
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
	var gold := int(GameState.player.get("gold", 0))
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
	name_label.text = "%s　单价 %d G　%s" % [
		String(item.get("name", item_id)), price, String(item.get("description", "")),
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

	# 装备不可堆叠，一次只能买一件；消耗品给数量输入框
	if kind == "equipment":
		var equip_btn := Button.new()
		equip_btn.name = "BuyButton"
		equip_btn.text = "购买"
		equip_btn.disabled = gold < price or tag != ""
		equip_btn.pressed.connect(func(): _buy(item_id, 1))
		row.add_child(equip_btn)
		return row

	var affordable := maxi(1, mini(99, int(floor(float(gold) / float(maxi(price, 1))))))
	var spin := SpinBox.new()
	spin.name = "CountSpin"
	spin.min_value = 1.0
	spin.max_value = float(affordable)
	spin.step = 1.0
	spin.value = 1.0
	spin.custom_minimum_size = Vector2(76, 0)
	row.add_child(spin)
	var buy_btn := Button.new()
	buy_btn.name = "BuyButton"
	var update_btn := func(_value: float = 0.0) -> void:
		var count := int(spin.value)
		buy_btn.text = "购买 ×%d（%d G）" % [count, price * count]
		buy_btn.disabled = gold < price * count
	update_btn.call()
	spin.value_changed.connect(update_btn)
	buy_btn.pressed.connect(func(): _buy(item_id, int(spin.value)))
	row.add_child(buy_btn)
	return row


func _buy(item_id: String, count: int) -> void:
	var item := DataLoader.get_item(item_id)
	if item.is_empty():
		return
	var kind := String(item.get("type", ""))
	if kind == "equipment":
		count = 1
		if GameState.has_item(item_id, 1) or GameState.is_item_equipped(item_id):
			AudioManager.play("menu_error")
			EventBus.toast.emit("这件装备已经有了")
			return
	count = maxi(1, count)
	var total := int(item.get("price", 0)) * count
	if int(GameState.player.get("gold", 0)) < total:
		AudioManager.play("menu_error")
		return
	GameState.add_gold(-total)
	GameState.add_item(item_id, count)
	AudioManager.play("coin")
	if kind == "equipment":
		EventBus.toast.emit("买下了%s，去菜单→状态里装备" % DataLoader.item_name(item_id))
	else:
		EventBus.toast.emit("买下了%s ×%d" % [DataLoader.item_name(item_id), count])
	_refresh()
