extends Control
## 战斗场景：队伍回合制。己方立绘在左侧一列，怪物在右侧一列。
##
## 每回合：
##   1. 比较敌方最快速度和己方最快队员，快的先动；
##   2. 己方每名存活队员依次选指令（攻击类还要选打哪只怪）；
##   3. 每只存活怪物依次挑一名存活队员攻击；
##   4. 判胜负。全队倒下才算战败，所有怪物倒下才算胜利。
##
## 三名角色各有自己的状态数值（HP/MP/攻防）、准备数值（readiness）
## 和系统数值（等级/独立经验）。胜利经验按人头结算，不再全队共享。

enum Phase { PLAYER_TURN, RESOLVE, ENEMY_TURN, FINISHED }
enum MenuStep { NONE, ITEM_LIST, ITEM_TARGET, ENEMY_TARGET }

const BUTTON_SLOTS: Array[String] = ["BtnAttack", "BtnMagic", "BtnHeal", "BtnDefend", "BtnItem", "BtnRun"]
## 左列是队员，右列是怪物。1.5 倍缩放让四个人刚好排进一屏。
const ALLY_POSITIONS: Array[Vector2] = [
	Vector2(180, 64), Vector2(180, 172), Vector2(180, 280), Vector2(180, 388),
]
const ENEMY_POSITIONS: Array[Vector2] = [
	Vector2(720, 64), Vector2(720, 172), Vector2(720, 280), Vector2(720, 388),
]
const SPRITE_SCALE := 1.5
const LETTERS: Array[String] = ["A", "B", "C", "D"]

var ally_units: Array[Dictionary] = []
var enemy_units: Array[Dictionary] = []
var enemy_data: Dictionary = {}
var phase: Phase = Phase.PLAYER_TURN
var _monster_id: String = ""
var _busy := false
var _enemy_acted := false
var _enemy_target_index := 0
var _turn := 0
var _result_victory := false
var _result_reward: Dictionary = {}
var active_index := -1
var _acted: Array[bool] = []
var _menu_step: MenuStep = MenuStep.NONE
var _pending_item_id := ""
var _pending_skill_id := ""

var _slash: ColorRect = null
var _projectile: ColorRect = null

@onready var battle_layer: Node2D = $BattleLayer
@onready var background: TextureRect = $BattleLayer/Background
@onready var target_label: Label = $TargetWindow/Margin/TargetLabel
@onready var enemy_sprite: Sprite2D = $BattleLayer/EnemySprite
@onready var hero_sprite: Sprite2D = $BattleLayer/HeroSprite
@onready var ally_rows: VBoxContainer = $StatusWindow/Margin/StatusRows/AllyRows
@onready var enemy_rows: VBoxContainer = $EnemyWindow/Margin/EnemyRows
@onready var log_label: RichTextLabel = $MessageWindow/Margin/LogLabel
@onready var actor_label: Label = $CommandWindow/Margin/Rows/ActorLabel
@onready var command_menu: VBoxContainer = $CommandWindow/Margin/Rows/CommandMenu
@onready var item_menu: VBoxContainer = $CommandWindow/Margin/Rows/ItemMenu
@onready var result_panel: PanelContainer = $ResultPanel
@onready var result_label: Label = $ResultPanel/Margin/ResultRows/ResultLabel
@onready var btn_continue: Button = $ResultPanel/Margin/ResultRows/BtnContinue
@onready var hit_flash: ColorRect = $HitFlash


func _ready() -> void:
	_fit_to_viewport()
	get_viewport().size_changed.connect(_fit_to_viewport)
	_monster_id = GameState.current_monster_id
	if _monster_id.is_empty():
		_monster_id = "slime"
	enemy_data = DataLoader.get_monster(_monster_id)
	if enemy_data.is_empty():
		push_error("Battle: 未知怪物 id %s" % _monster_id)
		_show_result(false, {}, ["Unknown monster, battle cancelled."])
		return
	_setup_allies()
	_setup_enemies()
	_setup_ui()
	_connect_commands()
	GameState.set_state(GameState.State.BATTLE)
	_log("野生的 %s 出现了！" % _enemy_group_name())
	_start_turn()


func _fit_to_viewport() -> void:
	anchor_right = 0.0
	anchor_bottom = 0.0
	size = get_viewport_rect().size


## 己方数值全部来自 GameState 中每名角色自己那份，互不共用。
func _setup_allies() -> void:
	ally_units.clear()
	for i in range(mini(GameState.party.size(), GameState.PARTY_SLOTS)):
		var member_id := String(GameState.party[i])
		var st := GameState.member_state(member_id)
		if st.is_empty():
			continue
		var sprite: Sprite2D = hero_sprite if i == 0 else _create_ally_sprite(i, member_id)
		sprite.position = ALLY_POSITIONS[i]
		sprite.scale = Vector2(SPRITE_SCALE, SPRITE_SCALE)
		ally_units.append({
			"member_id": member_id,
			"name": DataLoader.companion_name(member_id),
			"role": GameState.role_of(member_id),
			"role_name": GameState.role_name_of(member_id),
			"level": int(st.get("level", 1)), "exp": int(st.get("exp", 0)),
			"hp": int(st.get("hp", 1)), "max_hp": int(st.get("max_hp", 1)),
			"mp": int(st.get("mp", 0)), "max_mp": int(st.get("max_mp", 0)),
			"atk": int(st.get("atk", 1)), "def": int(st.get("def", 0)),
			"speed": int(st.get("speed", 1)),
			"readiness": int(st.get("readiness", 0)),
			"defending": false,
			"sprite": sprite,
			"slot_skills": _build_slot_skills(member_id),
			"ui": {},
		})


## 每次战斗随机 2 或 4 只。Boss 战保留 Boss，其余位置补小怪。
func _setup_enemies() -> void:
	enemy_units.clear()
	var count := 2 if randf() < 0.5 else 4
	var ids: Array[String] = []
	if bool(enemy_data.get("is_boss", false)):
		ids.append(_monster_id)
		var minions: Array[String] = ["slime", "bat", "skeleton", "slime"]
		for i in range(count - 1):
			ids.append(minions[i % minions.size()])
	else:
		for _i in range(count):
			ids.append(_monster_id)
	for i in range(ids.size()):
		var data := DataLoader.get_monster(ids[i])
		if data.is_empty():
			continue
		var sprite: Sprite2D = enemy_sprite if i == 0 else _create_enemy_sprite(i)
		sprite.position = ENEMY_POSITIONS[i]
		var path := String(data.get("battle_sprite", ""))
		if path != "":
			sprite.texture = load(path)
		# 怪物战斗图是 128×128，主角是 64×64；统一缩到 96px 高才不会叠成一坨
		var tex: Texture2D = sprite.texture
		var size: Vector2 = tex.get_size() if tex != null else Vector2(64, 64)
		var fit := 96.0 / maxf(size.x, 1.0)
		sprite.scale = Vector2(fit, fit)
		var hp := int(data.get("hp", 1))
		var rank := String(data.get("rank", "boss" if bool(data.get("is_boss", false)) else "normal"))
		enemy_units.append({
			"id": ids[i], "index": i,
			"name": "%s %s" % [String(data.get("name", "怪物")), LETTERS[i % LETTERS.size()]],
			"base_name": String(data.get("name", "怪物")),
			"rank": rank,
			"hp": hp, "max_hp": hp,
			"atk": int(data.get("atk", 1)), "def": int(data.get("def", 0)),
			"speed": int(data.get("speed", 1)),
			"exp": int(data.get("exp", 0)), "gold": int(data.get("gold", 0)),
			"drop": String(data.get("drop", "")), "drop_rate": float(data.get("drop_rate", 0.0)),
			"is_boss": bool(data.get("is_boss", false)),
			"sprite": sprite, "ui": {},
		})


func _enemy_group_name() -> String:
	if enemy_units.is_empty():
		return "怪物"
	if enemy_units.size() == 1:
		return String(enemy_units[0]["base_name"])
	return "%s 等 %d 只" % [String(enemy_units[0]["base_name"]), enemy_units.size()]


func _build_slot_skills(member_id: String) -> Array[String]:
	var slots: Array[String] = ["", "", "", "", "", ""]
	var ids := GameState.skills_for(member_id)
	if ids.has("attack"):
		slots[0] = "attack"
	if ids.has("power_attack"):
		slots[1] = "power_attack"
	elif ids.has("fireball"):
		slots[1] = "fireball"
	if ids.has("heal"):
		slots[2] = "heal"
	if ids.has("defend"):
		slots[3] = "defend"
	if ids.has("item"):
		slots[4] = "item"
	if ids.has("run"):
		slots[5] = "run"
	return slots


func _create_ally_sprite(index: int, member_id: String) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = "AllySprite%d" % (index + 1)
	var path := String(DataLoader.get_companion(member_id).get("portrait", "res://assets/images/characters/hero.png"))
	var tex := load(path) as Texture2D
	if tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(0, 0, 64, 64)
		sprite.texture = atlas
	battle_layer.add_child(sprite)
	return sprite


func _create_enemy_sprite(index: int) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = "EnemySprite%d" % (index + 1)
	battle_layer.add_child(sprite)
	return sprite


func _connect_commands() -> void:
	for btn_name in BUTTON_SLOTS:
		var btn: Button = command_menu.get_node_or_null(btn_name) as Button
		if btn == null:
			continue
		var this_btn := btn
		this_btn.pressed.connect(func():
			var skill_id := String(this_btn.get_meta("skill_id", ""))
			if skill_id == "item":
				_toggle_item_menu()
			elif skill_id != "":
				on_command(skill_id))
	btn_continue.pressed.connect(on_result_continue)


func _setup_ui() -> void:
	_build_battle_background()
	var hero_tex := load("res://assets/images/characters/hero.png") as Texture2D
	var atlas := AtlasTexture.new()
	atlas.atlas = hero_tex
	atlas.region = Rect2(0, 0, 64, 64)
	hero_sprite.texture = atlas
	_setup_effects()
	_build_ally_ui()
	_build_enemy_ui()
	result_panel.visible = false
	item_menu.visible = false
	actor_label.text = ""
	_refresh_bars()
	_update_info()


## 参考图的洞窟横版战场：灰石砖墙 + 土地 + 几簇蓝光晶体。
## 画成 288×162 的小图再最近邻放大，保持像素风又不占资源文件。
func _build_battle_background() -> void:
	var w := 288
	var h := 162
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261208
	for y in range(h):
		for x in range(w):
			var c: Color
			if y < 104:
				var row := y / 8
				var shift := 8 if row % 2 == 1 else 0
				var v := rng.randf_range(-0.035, 0.035)
				var base := 0.15 + v
				if y % 8 == 0 or (x + shift) % 16 == 0:
					c = Color(0.07, 0.08, 0.12, 1)
				else:
					c = Color(base * 0.88, base * 0.92, base * 1.2, 1)
			else:
				var v2 := rng.randf_range(-0.03, 0.03)
				c = Color(0.32 + v2, 0.29 + v2, 0.27 + v2, 1)
			img.set_pixel(x, y, c)
	for origin in [[30, 86], [150, 92], [250, 80]]:
		for dy in range(14):
			for dx in range(9):
				var x := int(origin[0]) + dx
				var y := int(origin[1]) - dy
				if x < 0 or x >= w or y < 0 or y >= h:
					continue
				if absi(dx - 4) * 3 <= 14 - dy:
					img.set_pixel(x, y, Color(0.30, 0.72, 1.0, 1))
	var tex := ImageTexture.create_from_image(img)
	background.texture = tex
	background.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func _build_ally_ui() -> void:
	for child in ally_rows.get_children():
		ally_rows.remove_child(child)
		child.queue_free()
	for i in range(ally_units.size()):
		var unit: Dictionary = ally_units[i]
		var row := HBoxContainer.new()
		row.name = "AllyRow_%d" % i
		row.add_theme_constant_override("separation", 6)
		var portrait_path := "res://assets/images/characters/hero.png"
		if String(unit["member_id"]) != "hero":
			portrait_path = String(DataLoader.get_companion(String(unit["member_id"])).get("portrait", portrait_path))
		var tex := load(portrait_path) as Texture2D
		if tex != null:
			var atlas := AtlasTexture.new()
			atlas.atlas = tex
			atlas.region = Rect2(0, 0, 64, 64)
			var portrait := TextureRect.new()
			portrait.texture = atlas
			portrait.custom_minimum_size = Vector2(30, 30)
			portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			row.add_child(portrait)
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_theme_constant_override("separation", 0)
		var label := Label.new()
		box.add_child(label)
		var hp_bar := _make_bar(Color(0.85, 0.25, 0.25, 1))
		var mp_bar := _make_bar(Color(0.3, 0.5, 0.95, 1))
		var hp_num := Label.new()
		var mp_num := Label.new()
		hp_num.custom_minimum_size = Vector2(60, 0)
		mp_num.custom_minimum_size = Vector2(60, 0)
		var hp_row := HBoxContainer.new()
		hp_row.add_child(_small_label("HP"))
		hp_row.add_child(hp_bar)
		hp_row.add_child(hp_num)
		var mp_row := HBoxContainer.new()
		mp_row.add_child(_small_label("MP"))
		mp_row.add_child(mp_bar)
		mp_row.add_child(mp_num)
		box.add_child(hp_row)
		box.add_child(mp_row)
		row.add_child(box)
		ally_rows.add_child(row)
		unit["ui"] = {"label": label, "hp_bar": hp_bar, "hp_num": hp_num,
			"mp_bar": mp_bar, "mp_num": mp_num}


func _build_enemy_ui() -> void:
	for child in enemy_rows.get_children():
		enemy_rows.remove_child(child)
		child.queue_free()
	for i in range(enemy_units.size()):
		var unit: Dictionary = enemy_units[i]
		var label := Label.new()
		var bar := _make_bar(Color(0.4, 0.85, 0.4, 1))
		bar.custom_minimum_size = Vector2(0, 12)
		enemy_rows.add_child(label)
		enemy_rows.add_child(bar)
		unit["ui"] = {"label": label, "bar": bar}


func _small_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(24, 0)
	return label


func _make_bar(color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 12)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.show_percentage = false
	var style := StyleBoxFlat.new()
	style.bg_color = color
	bar.add_theme_stylebox_override("fill", style)
	return bar


func _setup_effects() -> void:
	_slash = ColorRect.new()
	_slash.size = Vector2(90, 8)
	_slash.color = Color(1, 1, 1, 0.95)
	_slash.pivot_offset = _slash.size * 0.5
	_slash.rotation = -0.55
	_slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slash.visible = false
	battle_layer.add_child(_slash)
	_projectile = ColorRect.new()
	_projectile.size = Vector2(14, 14)
	_projectile.color = Color(1.0, 0.45, 0.12, 1.0)
	_projectile.rotation = PI * 0.25
	_projectile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_projectile.visible = false
	battle_layer.add_child(_projectile)


func _animate_melee(attacker: Sprite2D, target: Sprite2D, dmg: int, sound: String = "") -> void:
	var from: Vector2 = attacker.position
	var delta: Vector2 = target.position - from
	var lunge: Vector2 = from + delta.normalized() * mini(delta.length() * 0.5, 160.0)
	var tween := create_tween()
	tween.tween_property(attacker, "position", lunge, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(func():
		_show_hit(target, dmg)
		if sound != "":
			AudioManager.play(sound))
	tween.tween_interval(0.10)
	tween.tween_property(attacker, "position", from, 0.16).set_trans(Tween.TRANS_QUAD)
	await tween.finished


func _animate_fireball(target: Sprite2D, dmg: int, caster: Sprite2D) -> void:
	if _projectile == null:
		return
	_projectile.position = caster.position - Vector2(7, 7)
	_projectile.modulate.a = 1.0
	_projectile.visible = true
	var tween := create_tween()
	tween.tween_property(_projectile, "position", target.position - Vector2(7, 7), 0.26).set_trans(Tween.TRANS_LINEAR)
	tween.parallel().tween_property(_projectile, "rotation", PI * 2.25, 0.26)
	tween.tween_callback(func():
		_projectile.visible = false
		_show_hit(target, dmg)
		AudioManager.play("hit_soft"))
	await tween.finished


func _show_hit(target: Sprite2D, dmg: int) -> void:
	if _slash != null:
		_slash.global_position = target.position + Vector2(-48, -70)
		_slash.modulate.a = 1.0
		_slash.visible = true
	var tween := create_tween()
	tween.tween_property(_slash, "modulate:a", 0.0, 0.16)
	tween.parallel().tween_property(target, "modulate", Color.WHITE, 0.20)
	tween.tween_callback(func(): _slash.visible = false)
	target.modulate = Color(1.0, 0.35, 0.35, 1.0)
	_spawn_float_text(target.position + Vector2(-18, -100), str(dmg), Color(1.0, 0.3, 0.3, 1.0))


func _animate_buff(target: Sprite2D, color: Color, text: String) -> void:
	target.modulate = color
	_spawn_float_text(target.position + Vector2(-18, -92), text, color)
	var tween := create_tween()
	tween.tween_property(target, "modulate", Color.WHITE, 0.36)
	await tween.finished


func _animate_shake(target: Sprite2D) -> void:
	var from: Vector2 = target.position
	var tween := create_tween()
	tween.tween_property(target, "position", from + Vector2(-12, 0), 0.06)
	tween.tween_property(target, "position", from + Vector2(12, 0), 0.10)
	tween.tween_property(target, "position", from, 0.06)
	await tween.finished


func _spawn_float_text(pos: Vector2, text: String, color: Color) -> void:
	var label := Label.new()
	label.text = text
	label.position = pos
	label.scale = Vector2(2.0, 2.0)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	battle_layer.add_child(label)
	var tween := create_tween()
	tween.tween_property(label, "position", pos + Vector2(0, -36), 0.50)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.50)
	tween.tween_callback(func(): label.queue_free())


func _start_turn() -> void:
	if _check_end():
		return
	_turn += 1
	_enemy_acted = false
	_acted.clear()
	for unit in ally_units:
		unit["defending"] = false
		_acted.append(false)
	phase = Phase.RESOLVE
	_set_menu_enabled(false)
	_log("—— 第 %d 回合 ——" % _turn)
	_update_info()
	var ally_fastest := 0
	for unit in ally_units:
		if int(unit["hp"]) > 0 and int(unit["speed"]) > ally_fastest:
			ally_fastest = int(unit["speed"])
	if _fastest_enemy_speed() > ally_fastest:
		_log("怪物速度更快，抢先出手！")
		await _enemy_turn()
		if _check_end():
			return
	active_index = -1
	_next_ally()


func _next_ally() -> void:
	if _check_end():
		return
	while true:
		active_index += 1
		if active_index >= ally_units.size():
			_after_ally_sequence()
			return
		var unit: Dictionary = ally_units[active_index]
		if int(unit["hp"]) > 0 and not _acted[active_index]:
			_open_player_menu(unit)
			return


func _open_player_menu(unit: Dictionary) -> void:
	phase = Phase.PLAYER_TURN
	actor_label.text = "轮到：%s（%s）" % [unit["name"], unit["role_name"]]
	_apply_slot_buttons(unit)
	_set_menu_enabled(true)
	_update_info()
	var first: Button = null
	for child in command_menu.get_children():
		var btn := child as Button
		if btn != null and btn.visible:
			first = btn
			break
	if first != null:
		first.grab_focus()


func _apply_slot_buttons(unit: Dictionary) -> void:
	var slots: Array[String] = unit["slot_skills"]
	for i in range(BUTTON_SLOTS.size()):
		var btn: Button = command_menu.get_node_or_null(BUTTON_SLOTS[i]) as Button
		if btn == null:
			continue
		var skill_id := slots[i]
		btn.visible = skill_id != ""
		btn.set_meta("skill_id", skill_id)
		if skill_id == "":
			continue
		var label := "道具" if skill_id == "item" else String(DataLoader.get_skill(skill_id).get("name", skill_id))
		btn.text = "%d %s" % [i + 1, label]


func _set_menu_enabled(enabled: bool) -> void:
	if not enabled:
		_close_item_menu()
	command_menu.visible = enabled
	_busy = not enabled


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var keycode: int = (event as InputEventKey).keycode
	if keycode == KEY_W or keycode == KEY_S:
		get_viewport().set_input_as_handled()
		_move_menu_focus(-1 if keycode == KEY_W else 1)
		return
	var digit := _key_digit(keycode)
	if digit < 0:
		return
	get_viewport().set_input_as_handled()
	if item_menu.visible:
		if digit == 0:
			if _menu_step == MenuStep.ENEMY_TARGET:
				_pending_skill_id = ""
				_close_item_menu()
			elif _menu_step == MenuStep.ITEM_TARGET:
				_open_item_list()
			else:
				_close_item_menu()
			return
		var btn := item_menu.get_child(digit - 1) as Button
		if btn != null:
			btn.pressed.emit()
		return
	if digit >= 1 and digit <= BUTTON_SLOTS.size():
		var active := _active_unit()
		if active.is_empty():
			return
		var slots: Array[String] = active["slot_skills"]
		var skill_id := slots[digit - 1]
		if skill_id == "":
			return
		if skill_id == "item":
			_toggle_item_menu()
		else:
			on_command(skill_id)


func _key_digit(keycode: int) -> int:
	if keycode >= KEY_1 and keycode <= KEY_9:
		return keycode - KEY_1 + 1
	if keycode == KEY_0 or keycode == KEY_KP_0:
		return 0
	if keycode >= KEY_KP_1 and keycode <= KEY_KP_9:
		return keycode - KEY_KP_1 + 1
	return -1


func _move_menu_focus(dir: int) -> void:
	var container: VBoxContainer = item_menu if item_menu.visible else command_menu
	if not container.visible:
		return
	var buttons: Array[Button] = []
	for child in container.get_children():
		var btn := child as Button
		if btn != null and btn.visible and not btn.disabled:
			buttons.append(btn)
	if buttons.is_empty():
		return
	var owner_btn := get_viewport().gui_get_focus_owner() as Button
	var idx := buttons.find(owner_btn)
	if idx < 0:
		idx = 0
	else:
		idx = clampi(idx + dir, 0, buttons.size() - 1)
	buttons[idx].grab_focus()
	AudioManager.play("menu_click")


func _active_unit() -> Dictionary:
	if active_index < 0 or active_index >= ally_units.size():
		return {}
	return ally_units[active_index]


## 攻击类指令要先选打哪只怪；防御/治疗/逃跑直接结算。
func on_command(skill_id: String) -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var unit := _active_unit()
	if unit.is_empty():
		return
	var skill := DataLoader.get_skill(skill_id)
	if skill.is_empty() or not (unit["slot_skills"] as Array[String]).has(skill_id):
		return
	if int(unit["mp"]) < int(skill.get("mp_cost", 0)):
		_log("MP 不够！")
		AudioManager.play("menu_error")
		return
	if String(skill.get("target", "enemy")) == "enemy":
		_pending_skill_id = skill_id
		_show_enemy_target_menu()
		return
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, skill, -1)


func _show_enemy_target_menu() -> void:
	_clear_menu_buttons()
	for enemy in enemy_units:
		if int(enemy["hp"]) <= 0:
			continue
		var idx := int(enemy["index"])
		var btn := Button.new()
		btn.text = "攻击 %s（HP %d/%d）" % [enemy["name"], int(enemy["hp"]), int(enemy["max_hp"])]
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(func(): on_enemy_target_picked(idx))
		item_menu.add_child(btn)
	var back := Button.new()
	back.text = "返回"
	back.flat = true
	back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	back.pressed.connect(func():
		_pending_skill_id = ""
		_close_item_menu())
	item_menu.add_child(back)
	_menu_step = MenuStep.ENEMY_TARGET
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


func on_enemy_target_picked(enemy_index: int) -> void:
	if phase != Phase.PLAYER_TURN or _busy or enemy_index < 0 or enemy_index >= enemy_units.size():
		return
	if int(enemy_units[enemy_index]["hp"]) <= 0:
		return
	var skill_id := _pending_skill_id
	if skill_id == "":
		return
	var unit := _active_unit()
	if unit.is_empty():
		return
	_pending_skill_id = ""
	_close_item_menu()
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, DataLoader.get_skill(skill_id), enemy_index)


func _resolve_action(unit: Dictionary, skill_id: String, skill: Dictionary, enemy_index: int) -> void:
	var cost := int(skill.get("mp_cost", 0))
	if cost > 0:
		unit["mp"] = int(unit["mp"]) - cost
	var kind := String(skill.get("type", "physical"))
	var sprite: Sprite2D = unit["sprite"]
	if kind == "run":
		if _has_boss():
			_log("Boss 战不能逃跑！")
			AudioManager.play("menu_error")
			_acted[active_index] = false
			_open_player_menu(unit)
			return
		var chance := escape_chance(int(unit["speed"]), _fastest_enemy_speed())
		if randf() <= chance:
			_log("成功逃走了！")
			_show_result(false, {"escaped": true}, ["成功逃走了！", "这次不算数，下次再来。"])
			return
		_log("逃跑失败！被挡住了。")
		await _animate_shake(sprite)
	elif kind == "defend":
		unit["defending"] = true
		var gain := GameState.add_readiness(String(unit["member_id"]), 30)
		unit["readiness"] = int(unit["readiness"]) + gain
		_log("%s 摆出防御姿态，准备值 +%d（当前 %d）。" % [
			unit["name"], gain, int(unit["readiness"]),
		])
		await _animate_buff(sprite, Color(0.45, 0.8, 1.0, 1.0), "准备+%d" % gain)
	elif kind == "heal":
		var heal := int(skill.get("power", 0))
		var before := int(unit["hp"])
		unit["hp"] = mini(before + heal, int(unit["max_hp"]))
		var restored := int(unit["hp"]) - before
		_log("%s 回复了 %d 点 HP。" % [unit["name"], restored])
		AudioManager.play("menu_confirm")
		await _animate_buff(sprite, Color(0.45, 1.0, 0.45, 1.0), "+%d" % restored)
	else:
		await _attack_enemy(unit, skill, enemy_index, sprite)
	_sync_units_to_state()
	_refresh_bars()
	_update_info()
	_next_ally()


## 准备值满 50 就消耗掉换 25% 伤害，鼓励玩家攒准备而不是一直平砍。
func _attack_enemy(unit: Dictionary, skill: Dictionary, enemy_index: int, sprite: Sprite2D) -> void:
	if enemy_index < 0 or enemy_index >= enemy_units.size():
		return
	var enemy: Dictionary = enemy_units[enemy_index]
	var element := String(skill.get("element", ""))
	if element == "fire" and String(enemy["base_name"]).contains("骷髅"):
		_log("火属性克制%s！" % enemy["base_name"])
	var dmg := calculate_damage(unit, enemy, skill)
	var charged := false
	if int(unit["readiness"]) >= 50:
		unit["readiness"] = int(unit["readiness"]) - 50
		dmg = maxi(roundi(float(dmg) * 1.25), 1)
		charged = true
	enemy["hp"] = maxi(int(enemy["hp"]) - dmg, 0)
	_log("%s 对 %s 造成 %d 点伤害！%s" % [
		unit["name"], enemy["name"], dmg, "（蓄势一击）" if charged else "",
	])
	if element == "fire":
		await _animate_fireball(enemy["sprite"], dmg, sprite)
	else:
		await _animate_melee(sprite, enemy["sprite"], dmg, "hit_soft")


static func escape_chance(player_speed: int, enemy_speed: int) -> float:
	return clampf(0.5 + float(player_speed - enemy_speed) * 0.02, 0.2, 0.9)


func _after_ally_sequence() -> void:
	if not _enemy_acted:
		await _enemy_turn()
	if _check_end():
		return
	_start_turn()


func calculate_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> int:
	var power := float(skill.get("power", 1.0))
	var dmg := float(attacker.get("atk", 1)) * power - float(defender.get("def", 0))
	var element := String(skill.get("element", "none"))
	if element == "fire" and String(defender.get("base_name", defender.get("name", ""))).contains("骷髅"):
		dmg *= 2.0
	return maxi(int(floor(dmg)), 1)


func _has_boss() -> bool:
	for enemy in enemy_units:
		if bool(enemy["is_boss"]):
			return true
	return false


func _fastest_enemy_speed() -> int:
	var fastest := 0
	for enemy in enemy_units:
		if int(enemy["hp"]) > 0 and int(enemy["speed"]) > fastest:
			fastest = int(enemy["speed"])
	return fastest


## 每只怪依次挑一名存活队员。准备值越高减伤越多，防御姿态再叠一层。
func _enemy_turn() -> void:
	phase = Phase.ENEMY_TURN
	_enemy_acted = true
	await get_tree().create_timer(0.35).timeout
	if phase == Phase.FINISHED:
		return
	for enemy in enemy_units:
		if int(enemy["hp"]) <= 0:
			continue
		var targets: Array[Dictionary] = []
		for unit in ally_units:
			if int(unit["hp"]) > 0:
				targets.append(unit)
		if targets.is_empty():
			return
		var target: Dictionary = targets[_enemy_target_index % targets.size()]
		_enemy_target_index += 1
		var dmg := calculate_damage(enemy, target, DataLoader.get_skill("attack"))
		var reduction := 0.30 if bool(target["defending"]) else 1.0
		reduction = maxf(0.20, reduction - float(target["readiness"]) * 0.003)
		dmg = maxi(roundi(float(dmg) * reduction), 1)
		if bool(target["defending"]):
			target["defending"] = false
		target["hp"] = maxi(int(target["hp"]) - dmg, 0)
		_log("%s 攻击 %s，造成 %d 点伤害！" % [enemy["name"], target["name"], dmg])
		_flash_hit()
		await _animate_melee(enemy["sprite"], target["sprite"], dmg, "hit_punch")
		if _check_end():
			return
	_sync_units_to_state()
	_refresh_bars()
	_update_info()


func _check_end() -> bool:
	var enemy_alive := false
	for enemy in enemy_units:
		if int(enemy["hp"]) > 0:
			enemy_alive = true
			break
	if not enemy_alive:
		_win()
		return true
	var ally_alive := false
	for unit in ally_units:
		if int(unit["hp"]) > 0:
			ally_alive = true
			break
	if not ally_alive:
		_lose()
		return true
	return false


func _sync_units_to_state() -> void:
	for unit in ally_units:
		var st := GameState.member_state(String(unit["member_id"]))
		if st.is_empty():
			continue
		st["hp"] = int(unit["hp"])
		st["mp"] = int(unit["mp"])
		st["readiness"] = int(unit["readiness"])


func _win() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	actor_label.text = ""
	_sync_units_to_state()
	_log("%s 被击败了！" % _enemy_group_name())
	AudioManager.play("victory")
	var old_level := int(GameState.player["level"])
	var total_exp := 0
	var total_gold := 0
	for enemy in enemy_units:
		total_exp += int(enemy["exp"])
		total_gold += int(enemy["gold"])
	var reward := {"exp": total_exp, "gold": total_gold}
	var drops: Array[String] = []
	for enemy in enemy_units:
		var drop := String(enemy["drop"])
		if drop != "" and randf() <= float(enemy["drop_rate"]):
			drops.append(drop)
	GameState.add_gold(total_gold)
	# 经验按人头发，每名角色用自己的职业表升级
	for unit in ally_units:
		GameState.add_member_exp(String(unit["member_id"]), total_exp)
	if int(GameState.player["level"]) > old_level:
		AudioManager.play("levelup")
	for drop in drops:
		GameState.add_item(drop)
	var lines: Array[String] = []
	lines.append("战斗胜利！")
	lines.append("获得 %d 经验、%d 金币" % [total_exp, total_gold])
	for drop in drops:
		lines.append("获得 %s ×1" % DataLoader.item_name(drop))
	if int(GameState.player["level"]) > old_level:
		lines.append("小勇者升级！Lv.%d → Lv.%d" % [old_level, int(GameState.player["level"])])
	_show_result(true, reward, lines)


func _lose() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	actor_label.text = ""
	_sync_units_to_state()
	_log("全队倒下了……")
	GameState.restore_party_full()
	_show_result(false, {"defeat": true}, ["全队倒下了……", "醒来时已在村里的旅馆，体力恢复如初。"])


func _show_result(victory: bool, reward: Dictionary, lines: Array[String]) -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	_result_victory = victory
	_result_reward = reward.duplicate()
	var text := ""
	for line in lines:
		text += line + "\n"
	result_label.text = text
	result_panel.visible = true
	btn_continue.grab_focus()


func on_result_continue() -> void:
	if phase != Phase.FINISHED or not result_panel.visible:
		return
	result_panel.visible = false
	EventBus.battle_finished.emit(_result_victory, _result_reward)


func _toggle_item_menu() -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	if _menu_step == MenuStep.ITEM_TARGET or _menu_step == MenuStep.ENEMY_TARGET:
		return
	if _menu_step == MenuStep.ITEM_LIST:
		_close_item_menu()
		return
	_open_item_list()


func _open_item_list() -> void:
	_clear_menu_buttons()
	var usable: Array[String] = []
	for item_id in GameState.inventory.keys():
		var data := DataLoader.get_item(item_id)
		var kind := String(data.get("type", ""))
		if kind != "heal" and kind != "heal_mp":
			continue
		if int(GameState.inventory.get(item_id, 0)) <= 0:
			continue
		usable.append(String(item_id))
	usable.sort()
	if usable.is_empty():
		_log("背包里没有能用的道具。")
		AudioManager.play("menu_error")
		return
	for item_id in usable:
		var this_id: String = item_id
		var btn := Button.new()
		btn.text = "%s ×%d" % [DataLoader.item_name(this_id), int(GameState.inventory[this_id])]
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(func(): _on_item_picked(this_id))
		item_menu.add_child(btn)
	_add_back_button(true)
	_menu_step = MenuStep.ITEM_LIST
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


func _show_item_target_menu() -> void:
	_clear_menu_buttons()
	for unit in ally_units:
		if int(unit["hp"]) <= 0:
			continue
		var member_id := String(unit["member_id"])
		var btn := Button.new()
		btn.text = "%s（HP %d/%d）" % [unit["name"], int(unit["hp"]), int(unit["max_hp"])]
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(func(): on_item_used(_pending_item_id, member_id))
		item_menu.add_child(btn)
	_add_back_button(false)
	_menu_step = MenuStep.ITEM_TARGET
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


func _on_item_picked(item_id: String) -> void:
	_pending_item_id = item_id
	_show_item_target_menu()


func _add_back_button(to_list: bool) -> void:
	var back := Button.new()
	back.text = "返回"
	back.flat = true
	back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	back.pressed.connect(func():
		if to_list:
			_open_item_list()
		else:
			_close_item_menu())
	item_menu.add_child(back)


func _clear_menu_buttons() -> void:
	for child in item_menu.get_children():
		item_menu.remove_child(child)
		child.queue_free()


func _focus_first_menu_button() -> void:
	var first: Button = item_menu.get_child(0) as Button
	if first != null:
		first.grab_focus()


func _close_item_menu() -> void:
	item_menu.visible = false
	_clear_menu_buttons()
	_menu_step = MenuStep.NONE
	_pending_item_id = ""
	_pending_skill_id = ""
	command_menu.visible = true


func on_item_used(item_id: String, target_id: String) -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var item := DataLoader.get_item(item_id)
	if item.is_empty() or not GameState.consume_item(item_id, 1):
		return
	var target := _unit_by_id(target_id)
	var user := _active_unit()
	if target.is_empty() or user.is_empty():
		return
	_close_item_menu()
	_set_menu_enabled(false)
	_acted[active_index] = true
	var value := int(item.get("value", 0))
	var restored := 0
	var unit := "HP"
	if String(item.get("type", "")) == "heal_mp":
		var before_mp := int(target["mp"])
		target["mp"] = mini(before_mp + value, int(target["max_mp"]))
		restored = int(target["mp"]) - before_mp
		unit = "MP"
	else:
		var before_hp := int(target["hp"])
		target["hp"] = mini(before_hp + value, int(target["max_hp"]))
		restored = int(target["hp"]) - before_hp
	_log("%s 对 %s 使用%s，回复 %d 点 %s。" % [
		user["name"], target["name"], DataLoader.item_name(item_id), restored, unit,
	])
	AudioManager.play("menu_confirm")
	await _animate_buff(target["sprite"], Color(0.45, 1.0, 0.45, 1.0), "+%d" % restored)
	_sync_units_to_state()
	_refresh_bars()
	_update_info()
	_next_ally()


func _unit_by_id(member_id: String) -> Dictionary:
	for unit in ally_units:
		if String(unit["member_id"]) == member_id:
			return unit
	return {}


func _flash_hit() -> void:
	if hit_flash == null:
		return
	hit_flash.visible = true
	hit_flash.modulate.a = 1.0
	var tween := create_tween()
	tween.tween_property(hit_flash, "modulate:a", 0.0, 0.22)
	tween.tween_callback(func(): hit_flash.visible = false)


func _refresh_bars() -> void:
	for unit in ally_units:
		var ui: Dictionary = unit["ui"]
		if ui.is_empty():
			continue
		var hp_bar: ProgressBar = ui["hp_bar"]
		var mp_bar: ProgressBar = ui["mp_bar"]
		hp_bar.max_value = maxf(float(unit["max_hp"]), 1.0)
		hp_bar.value = float(unit["hp"])
		mp_bar.max_value = maxf(float(unit["max_mp"]), 1.0)
		mp_bar.value = float(unit["mp"])
	for enemy in enemy_units:
		var ui: Dictionary = enemy["ui"]
		if ui.is_empty():
			continue
		var bar: ProgressBar = ui["bar"]
		bar.max_value = maxf(float(enemy["max_hp"]), 1.0)
		bar.value = float(enemy["hp"])


func _update_info() -> void:
	for i in range(ally_units.size()):
		var unit: Dictionary = ally_units[i]
		var ui: Dictionary = unit["ui"]
		if ui.is_empty():
			continue
		var label: Label = ui["label"]
		var marker := "▶ " if i == active_index and phase == Phase.PLAYER_TURN else "　"
		label.text = "%s%s [%s] Lv.%d 准备%d" % [
			marker, unit["name"], unit["role_name"], int(unit["level"]), int(unit["readiness"]),
		]
		var hp_num: Label = ui["hp_num"]
		var mp_num: Label = ui["mp_num"]
		hp_num.text = "%d/%d" % [int(unit["hp"]), int(unit["max_hp"])]
		mp_num.text = "%d/%d" % [int(unit["mp"]), int(unit["max_mp"])]
	var alive: Array[Dictionary] = []
	for enemy in enemy_units:
		var ui: Dictionary = enemy["ui"]
		if ui.is_empty():
			continue
		var label: Label = ui["label"]
		var badge := "[BOSS] " if bool(enemy["is_boss"]) else ("[精英] " if String(enemy["rank"]) == "elite" else "")
		label.text = "%s%s  HP %d/%d" % [badge, enemy["name"], int(enemy["hp"]), int(enemy["max_hp"])]
		if int(enemy["hp"]) > 0:
			alive.append(enemy)
	if alive.is_empty():
		target_label.text = "目标：战斗结束"
	else:
		var t: Dictionary = alive[0]
		target_label.text = "目标：%s\nHP %d/%d\n攻 %d　防 %d\n场上 %d 只" % [
			t["name"], int(t["hp"]), int(t["max_hp"]),
			int(t["atk"]), int(t["def"]), enemy_units.size(),
		]


func _log(text: String) -> void:
	log_label.add_text(text + "\n")
