extends CanvasLayer
## 商店面板：从商店 NPC 触发，三类商品用 TabContainer 分页。
## 消耗品/魔法买进背包；装备直接加永久属性，用旗标防止重复购买。
## 金币不够时按钮禁用并给提示，不扣钱。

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
	var row := HBoxContainer.new()
	var name_label := Label.new()
	var tag := "[已装备]" if String(item.get("type", "")) == "equipment" and GameState.has_flag("equipped_" + item_id) else ""
	name_label.text = "%s　%d G　%s" % [
		String(item.get("name", item_id)), int(item.get("price", 0)), String(item.get("description", "")),
	]
	if tag != "":
		name_label.text += " " + tag
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	var btn := Button.new()
	btn.text = "购买"
	btn.disabled = int(GameState.player.get("gold", 0)) < int(item.get("price", 0)) or tag != ""
	btn.pressed.connect(func(): _buy(item_id))
	row.add_child(btn)
	return row


func _buy(item_id: String) -> void:
	var item := DataLoader.get_item(item_id)
	var price := int(item.get("price", 0))
	if int(GameState.player["gold"]) < price:
		AudioManager.play("menu_error")
		return
	GameState.add_gold(-price)
	var kind := String(item.get("type", ""))
	if kind == "equipment":
		GameState.equip(item_id, String(item.get("stat", "")), int(item.get("value", 0)))
	else:
		GameState.add_item(item_id, 1)
	AudioManager.play("coin")
	EventBus.toast.emit("买下了%s" % DataLoader.item_name(item_id))
	_refresh()
