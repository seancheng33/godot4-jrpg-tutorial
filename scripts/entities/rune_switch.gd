extends Node2D
## 迷宫机关：站在符文石板旁按空格触发，打开对应的隐藏暗墙。
## 机关状态存进 GameState.flags，读档/重进地图后保持开启。

@export var flag_key: String = "b2_secret_open"
## 靠近时显示的提示文字
@export var hint: String = "符文石板"
## 触发成功后的提示
@export var activate_text: String = "咔嗒……墙后传来空洞的回声。"

const TILE_SIZE := 64.0

@onready var prompt_label: Label = get_node_or_null("Prompt")

var _player_in_range := false


func _ready() -> void:
	add_to_group("rune_switch")
	global_position = Vector2(
		floor(global_position.x / TILE_SIZE) * TILE_SIZE + TILE_SIZE * 0.5,
		floor(global_position.y / TILE_SIZE) * TILE_SIZE + TILE_SIZE * 0.5)
	if prompt_label != null:
		prompt_label.visible = false
		prompt_label.text = "空格 调查" + hint
	if GameState.has_flag(flag_key):
		modulate = Color(0.55, 0.62, 0.72)


func _process(_delta: float) -> void:
	var player := _get_player()
	_player_in_range = player != null and _is_adjacent(player.global_position)
	if prompt_label != null:
		prompt_label.visible = _player_in_range and GameState.is_explore()


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or not GameState.is_explore() or not event.is_pressed():
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.keycode == KEY_SPACE):
		get_viewport().set_input_as_handled()
		activate()


func activate() -> void:
	if GameState.has_flag(flag_key):
		EventBus.toast.emit("石板上的符文早就暗下去了。")
		return
	GameState.set_flag(flag_key)
	EventBus.secret_revealed.emit(flag_key)
	modulate = Color(0.55, 0.62, 0.72)
	AudioManager.play("menu_confirm")
	EventBus.toast.emit(activate_text)


func _get_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	if nodes.is_empty():
		return null
	return nodes[0] as Node2D


func _is_adjacent(player_pos: Vector2) -> bool:
	var a := Vector2i(floor(global_position.x / TILE_SIZE), floor(global_position.y / TILE_SIZE))
	var b := Vector2i(floor(player_pos.x / TILE_SIZE), floor(player_pos.y / TILE_SIZE))
	var d := a - b
	return absi(d.x) + absi(d.y) <= 1
