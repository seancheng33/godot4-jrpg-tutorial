extends Control
## 战斗场景：队伍回合制核心循环。
##
## 一个回合的流程：
##   1. 比较敌方速度和己方最快队员的速度，快的先动；
##   2. 玩家方按队伍顺序，让每名存活队员各选一条指令（战士和魔法师的指令不同）；
##   3. 玩家方全部行动完后，敌人攻击一名存活队员；
##   4. 判断敌人是否倒下、己方是否全员倒下，没有就进入下一回合。
##
## 关键点：同伴不是装饰。他有独立的 HP/MP、独立的行动轮次，
## 也能从共享背包里拿道具给任意队友用。
## 敌人先手时这一回合敌人已经在回合开头打过了，_enemy_acted 防止它再打一次。

enum Phase { PLAYER_TURN, RESOLVE, ENEMY_TURN, FINISHED }
enum ItemStep { NONE, LIST, TARGET }

## 六个按钮槽位固定，具体装什么技能按当前行动者的职业动态填。
## 战士：攻击 / 重击 / （隐藏）/ 防御 / 道具 / 逃跑
## 魔法师：攻击 / 火球术 / 治疗术 / 防御 / 道具 / 逃跑
const BUTTON_SLOTS: Array[String] = ["BtnAttack", "BtnMagic", "BtnHeal", "BtnDefend", "BtnItem", "BtnRun"]
## 队伍站位：主角在左，后续同伴依次往右/下错开，避免立绘互相盖住。
const ALLY_POSITIONS: Array[Vector2] = [
	Vector2(240, 280), Vector2(430, 330), Vector2(120, 360), Vector2(520, 270),
]

var ally_units: Array[Dictionary] = []
var enemy_unit: Dictionary = {}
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
var _item_step: ItemStep = ItemStep.NONE
var _pending_item_id := ""

## 战斗特效：运行时生成，避免场景文件里堆一堆只用于一瞬间的节点。
var _slash: ColorRect = null
var _projectile: ColorRect = null

@onready var battle_layer: Node2D = $BattleLayer
@onready var enemy_sprite: Sprite2D = $BattleLayer/EnemySprite
@onready var hero_sprite: Sprite2D = $BattleLayer/HeroSprite
@onready var ally_rows: VBoxContainer = $StatusWindow/Margin/StatusRows/AllyRows
@onready var enemy_label: Label = $EnemyWindow/Margin/EnemyRows/EnemyLabel
@onready var enemy_hp_bar: ProgressBar = $EnemyWindow/Margin/EnemyRows/EnemyHpBar
@onready var log_label: RichTextLabel = $MessageWindow/Margin/LogLabel
@onready var actor_label: Label = $CommandWindow/Margin/Rows/ActorLabel
@onready var command_menu: VBoxContainer = $CommandWindow/Margin/Rows/CommandMenu
@onready var item_menu: VBoxContainer = $CommandWindow/Margin/Rows/ItemMenu
@onready var result_panel: PanelContainer = $ResultPanel
@onready var result_label: Label = $ResultPanel/Margin/ResultRows/ResultLabel
@onready var btn_continue: Button = $ResultPanel/Margin/ResultRows/BtnContinue
@onready var hit_flash: ColorRect = $HitFlash


func _ready() -> void:
	# 战斗场景根节点挂在 SceneHost（Node2D）下，锚点不会自动撑满视口，
	# 底部锚定的指令窗/状态窗会被算到屏幕外，这里显式对齐并跟随窗口变化。
	_fit_to_viewport()
	get_viewport().size_changed.connect(_fit_to_viewport)
	_monster_id = GameState.current_monster_id
	if _monster_id.is_empty():
		_monster_id = "slime"  # 单独测试战斗场景时的兜底
	enemy_data = DataLoader.get_monster(_monster_id)
	if enemy_data.is_empty():
		push_error("Battle: 未知怪物 id %s" % _monster_id)
		_show_result(false, {}, ["Unknown monster, battle cancelled."])
		return
	_setup_units()
	_setup_ui()
	_connect_commands()
	GameState.set_state(GameState.State.BATTLE)
	_log("野生的 %s 出现了！" % enemy_data.get("name", "怪物"))
	_start_turn()


func _fit_to_viewport() -> void:
	anchor_right = 0.0
	anchor_bottom = 0.0
	size = get_viewport_rect().size


## 按 GameState.party 建立战斗单位。数值从 GameState.member_state 取，
## 所以上一场战斗扣掉的 HP/MP 会延续到这一场，而不是每次满血重来。
func _setup_units() -> void:
	ally_units.clear()
	for i in range(mini(GameState.party.size(), GameState.PARTY_SLOTS)):
		var member_id := String(GameState.party[i])
		var st := GameState.member_state(member_id)
		if st.is_empty():
			continue
		var sprite: Sprite2D = hero_sprite if i == 0 else _create_ally_sprite(i, member_id)
		ally_units.append({
			"member_id": member_id,
			"name": DataLoader.companion_name(member_id),
			"role": GameState.role_of(member_id),
			"role_name": GameState.role_name_of(member_id),
			"level": int(st.get("level", 1)),
			"hp": int(st.get("hp", 1)), "max_hp": int(st.get("max_hp", 1)),
			"mp": int(st.get("mp", 0)), "max_mp": int(st.get("max_mp", 0)),
			"atk": int(st.get("atk", 1)), "def": int(st.get("def", 0)),
			"speed": int(st.get("speed", 1)),
			"defending": false,
			"sprite": sprite,
			"slot_skills": _build_slot_skills(member_id),
			"ui": {},
		})
	enemy_unit = {
		"name": enemy_data.get("name", "怪物"),
		"hp": int(enemy_data.get("hp", 1)), "max_hp": int(enemy_data.get("hp", 1)),
		"mp": 0, "max_mp": 0,
		"atk": int(enemy_data.get("atk", 1)), "def": int(enemy_data.get("def", 0)),
		"speed": int(enemy_data.get("speed", 1)), "is_player": false,
	}


## 把队员的技能 id 摆进六个按钮槽，空串表示该槽位对这名队员隐藏。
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


## 同伴立绘运行时创建：场景文件只预置主角，队伍增员不用改 tscn。
func _create_ally_sprite(index: int, member_id: String) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = "AllySprite%d" % (index + 1)
	sprite.scale = Vector2(3, 3)
	sprite.position = ALLY_POSITIONS[index % ALLY_POSITIONS.size()]
	var path := String(DataLoader.get_companion(member_id).get("portrait", "res://assets/images/characters/hero.png"))
	var tex := load(path) as Texture2D
	if tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(0, 0, 64, 64)
		sprite.texture = atlas
	battle_layer.add_child(sprite)
	return sprite


## 指令按钮只连一次信号，具体执行哪条技能由按钮上的 meta 决定，
## 换人行动时刷新 meta 和文字即可。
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
	var sprite_path := String(enemy_data.get("battle_sprite", ""))
	if sprite_path != "":
		enemy_sprite.texture = load(sprite_path)
	# 主角行走图是 3×4，这里只显示朝下的第 0 帧。
	# 场景里的 HeroSprite 没有预设 texture，必须先 load 再包 AtlasTexture，
	# 否则 atlas.atlas 为空，战斗时主角会整个人消失。
	var hero_tex := load("res://assets/images/characters/hero.png") as Texture2D
	var atlas := AtlasTexture.new()
	atlas.atlas = hero_tex
	atlas.region = Rect2(0, 0, 64, 64)
	hero_sprite.texture = atlas
	_setup_effects()
	_build_ally_ui()
	result_panel.visible = false
	item_menu.visible = false
	actor_label.text = ""
	_refresh_bars()
	_update_info()


## 每名队员一行状态：头像 + 名字/职业 + HP 条 + MP 条。
## 轮到谁行动就在名字前加箭头，玩家一眼看得到当前是谁在选指令。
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
			portrait.custom_minimum_size = Vector2(36, 36)
			portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			row.add_child(portrait)

		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_theme_constant_override("separation", 1)
		var label := Label.new()
		label.text = String(unit["name"])
		box.add_child(label)
		var hp_row := HBoxContainer.new()
		var hp_title := Label.new()
		hp_title.text = "HP"
		hp_title.custom_minimum_size = Vector2(28, 0)
		hp_row.add_child(hp_title)
		var hp_bar := ProgressBar.new()
		hp_bar.custom_minimum_size = Vector2(0, 14)
		hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hp_bar.max_value = maxf(float(unit["max_hp"]), 1.0)
		hp_bar.value = float(unit["hp"])
		hp_bar.show_percentage = false
		var hp_style := StyleBoxFlat.new()
		hp_style.bg_color = Color(0.85, 0.25, 0.25, 1)
		hp_bar.add_theme_stylebox_override("fill", hp_style)
		hp_row.add_child(hp_bar)
		var hp_num := Label.new()
		hp_num.custom_minimum_size = Vector2(74, 0)
		hp_row.add_child(hp_num)
		box.add_child(hp_row)

		var mp_row := HBoxContainer.new()
		var mp_title := Label.new()
		mp_title.text = "MP"
		mp_title.custom_minimum_size = Vector2(28, 0)
		mp_row.add_child(mp_title)
		var mp_bar := ProgressBar.new()
		mp_bar.custom_minimum_size = Vector2(0, 14)
		mp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mp_bar.max_value = maxf(float(unit["max_mp"]), 1.0)
		mp_bar.value = float(unit["mp"])
		mp_bar.show_percentage = false
		var mp_style := StyleBoxFlat.new()
		mp_style.bg_color = Color(0.3, 0.5, 0.95, 1)
		mp_bar.add_theme_stylebox_override("fill", mp_style)
		mp_row.add_child(mp_bar)
		var mp_num := Label.new()
		mp_num.custom_minimum_size = Vector2(74, 0)
		mp_row.add_child(mp_num)
		box.add_child(mp_row)

		row.add_child(box)
		ally_rows.add_child(row)
		unit["ui"] = {
			"label": label, "hp_bar": hp_bar, "hp_num": hp_num,
			"mp_bar": mp_bar, "mp_num": mp_num,
		}


## 两个一次性特效节点：白色斩击光条 + 火球方块
func _setup_effects() -> void:
	_slash = ColorRect.new()
	_slash.size = Vector2(120, 10)
	_slash.color = Color(1, 1, 1, 0.95)
	_slash.pivot_offset = _slash.size * 0.5
	_slash.rotation = -0.55
	_slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slash.visible = false
	battle_layer.add_child(_slash)

	_projectile = ColorRect.new()
	_projectile.size = Vector2(18, 18)
	_projectile.color = Color(1.0, 0.45, 0.12, 1.0)
	_projectile.rotation = PI * 0.25
	_projectile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_projectile.visible = false
	battle_layer.add_child(_projectile)


## 近身攻击：冲上去 → 命中闪光/跳伤害数字 → 退回原位。
func _animate_melee(attacker: Sprite2D, target: Sprite2D, dmg: int, sound: String = "") -> void:
	var from: Vector2 = attacker.position
	var delta: Vector2 = target.position - from
	var lunge: Vector2 = from + delta.normalized() * mini(delta.length() * 0.55, 170.0)
	var tween := create_tween()
	tween.tween_property(attacker, "position", lunge, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(func():
		_show_hit(target, dmg)
		if sound != "":
			AudioManager.play(sound))
	tween.tween_interval(0.12)
	tween.tween_property(attacker, "position", from, 0.18).set_trans(Tween.TRANS_QUAD)
	await tween.finished


## 火球：从施法者飞到目标，落点再走通用命中特效
func _animate_fireball(target: Sprite2D, dmg: int, caster: Sprite2D) -> void:
	if _projectile == null:
		return
	var from: Vector2 = caster.position
	_projectile.position = from - Vector2(9, 9)
	_projectile.modulate.a = 1.0
	_projectile.visible = true
	var tween := create_tween()
	tween.tween_property(_projectile, "position", target.position - Vector2(9, 9), 0.30).set_trans(Tween.TRANS_LINEAR)
	tween.parallel().tween_property(_projectile, "rotation", PI * 2.25, 0.30)
	tween.tween_callback(func():
		_projectile.visible = false
		_show_hit(target, dmg)
		AudioManager.play("hit_soft"))
	await tween.finished


## 命中瞬间：斩击白光 + 目标泛红 + 伤害数字上浮
func _show_hit(target: Sprite2D, dmg: int) -> void:
	if _slash != null:
		_slash.global_position = target.position + Vector2(-60, -80)
		_slash.modulate.a = 1.0
		_slash.visible = true
	var tween := create_tween()
	tween.tween_property(_slash, "modulate:a", 0.0, 0.16)
	tween.parallel().tween_property(target, "modulate", Color.WHITE, 0.22)
	tween.tween_callback(func(): _slash.visible = false)
	target.modulate = Color(1.0, 0.35, 0.35, 1.0)
	_spawn_float_text(target.position + Vector2(-22, -130), str(dmg), Color(1.0, 0.3, 0.3, 1.0))


## 治疗/防御/逃跑失败这类没有位移的动作，用颜色脉冲和飘字给反馈
func _animate_buff(target: Sprite2D, color: Color, text: String) -> void:
	target.modulate = color
	_spawn_float_text(target.position + Vector2(-22, -120), text, color)
	var tween := create_tween()
	tween.tween_property(target, "modulate", Color.WHITE, 0.40)
	await tween.finished


func _animate_shake(target: Sprite2D) -> void:
	var from: Vector2 = target.position
	var tween := create_tween()
	tween.tween_property(target, "position", from + Vector2(-14, 0), 0.06)
	tween.tween_property(target, "position", from + Vector2(14, 0), 0.10)
	tween.tween_property(target, "position", from, 0.06)
	await tween.finished


## 伤害数字用放大代替改字号：Fusion Pixel 是 12px 点阵，字号调大会渲染成空白
func _spawn_float_text(pos: Vector2, text: String, color: Color) -> void:
	var label := Label.new()
	label.text = text
	label.position = pos
	label.scale = Vector2(2.0, 2.0)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	battle_layer.add_child(label)
	var tween := create_tween()
	tween.tween_property(label, "position", pos + Vector2(0, -40), 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.55)
	tween.tween_callback(func(): label.queue_free())


## 回合开始：按速度决定敌我先手，然后队员依次行动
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
	var fastest := 0
	for unit in ally_units:
		if int(unit["hp"]) > 0 and int(unit["speed"]) > fastest:
			fastest = int(unit["speed"])
	if int(enemy_unit["speed"]) > fastest:
		_log("%s 速度更快，抢先出手！" % enemy_unit["name"])
		await _enemy_turn()
		if _check_end():
			return
	active_index = -1
	_next_ally()


## 找下一个还没行动的存活队员。全部行动完就轮到敌人。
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
	var btn: Button = command_menu.get_node_or_null("BtnAttack") as Button
	if btn == null or not btn.visible:
		for child in command_menu.get_children():
			var candidate := child as Button
			if candidate != null and candidate.visible:
				btn = candidate
				break
	if btn != null:
		btn.grab_focus()


## 按职业把技能填进按钮：魔法师有火球/治疗，战士有重击。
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
		_close_item_menu()  # 先收道具子菜单，它会把指令菜单亮回来
	command_menu.visible = enabled
	_busy = not enabled


## 键盘快捷操作：1–6 选指令，道具/目标菜单里 1–9 选项、0 返回。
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
			if _item_step == ItemStep.TARGET:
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


## 当前队员选了一条指令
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
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, skill)


func _resolve_action(unit: Dictionary, skill_id: String, skill: Dictionary) -> void:
	var cost := int(skill.get("mp_cost", 0))
	if cost > 0:
		unit["mp"] = int(unit["mp"]) - cost
	var kind := String(skill.get("type", "physical"))
	var sprite: Sprite2D = unit["sprite"]

	if kind == "run":
		if bool(enemy_data.get("is_boss", false)):
			_log("Boss 战不能逃跑！")
			AudioManager.play("menu_error")
			_acted[active_index] = false
			_open_player_menu(unit)  # 不消耗回合，让玩家重新选
			return
		var chance := escape_chance(int(unit["speed"]), int(enemy_unit["speed"]))
		if randf() <= chance:
			_log("成功逃走了！（成功率 %d%%）" % roundi(chance * 100.0))
			_show_result(false, {"escaped": true}, ["成功逃走了！", "这次不算数，下次再来。"])
			return
		_log("逃跑失败！被挡住了。（成功率 %d%%）" % roundi(chance * 100.0))
		await _animate_shake(sprite)
	elif kind == "defend":
		unit["defending"] = true
		_log("%s 摆出防御姿态。" % unit["name"])
		await _animate_buff(sprite, Color(0.45, 0.8, 1.0, 1.0), "防御")
	elif kind == "heal":
		var heal := int(skill.get("power", 0))
		var before := int(unit["hp"])
		unit["hp"] = mini(before + heal, int(unit["max_hp"]))
		var restored := int(unit["hp"]) - before
		_log("%s 回复了 %d 点 HP。" % [unit["name"], restored])
		AudioManager.play("menu_confirm")
		await _animate_buff(sprite, Color(0.45, 1.0, 0.45, 1.0), "+%d" % restored)
	else:
		var element := String(skill.get("element", ""))
		if element == "fire" and String(enemy_unit["name"]).contains("骷髅"):
			_log("火属性克制骷髅兵！")
		var dmg := calculate_damage(unit, enemy_unit, skill)
		enemy_unit["hp"] = maxi(int(enemy_unit["hp"]) - dmg, 0)
		_log("%s 对 %s 造成 %d 点伤害！" % [unit["name"], enemy_unit["name"], dmg])
		if element == "fire":
			await _animate_fireball(enemy_sprite, dmg, sprite)
		else:
			await _animate_melee(sprite, enemy_sprite, dmg, "hit_soft")
	_sync_units_to_state()
	_refresh_bars()
	_update_info()
	_next_ally()


## 逃跑成功率：基础 50%，速度每高 1 点加 2%，限制在 20%–90%
static func escape_chance(player_speed: int, enemy_speed: int) -> float:
	return clampf(0.5 + float(player_speed - enemy_speed) * 0.02, 0.2, 0.9)


func _after_ally_sequence() -> void:
	if not _enemy_acted:
		await _enemy_turn()
	if _check_end():
		return
	_start_turn()


## 纯函数：伤害公式 = 攻击力 × 技能倍率 × 属性克制 - 防御力，最低 1
func calculate_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> int:
	var power := float(skill.get("power", 1.0))
	var dmg := float(attacker.get("atk", 1)) * power - float(defender.get("def", 0))
	var element := String(skill.get("element", "none"))
	if element == "fire" and String(defender.get("name", "")).contains("骷髅"):
		dmg *= 2.0
	return maxi(int(floor(dmg)), 1)


## 敌人从存活队员里轮流挑目标，不会追着一个已经倒下的人打
func _enemy_turn() -> void:
	phase = Phase.ENEMY_TURN
	_enemy_acted = true
	await get_tree().create_timer(0.5).timeout
	if phase == Phase.FINISHED:
		return
	var targets: Array[Dictionary] = []
	for unit in ally_units:
		if int(unit["hp"]) > 0:
			targets.append(unit)
	if targets.is_empty():
		return
	var target: Dictionary = targets[_enemy_target_index % targets.size()]
	_enemy_target_index += 1
	var skill := DataLoader.get_skill("attack")
	var dmg := calculate_damage(enemy_unit, target, skill)
	if bool(target["defending"]):
		dmg = maxi(roundi(dmg * 0.5), 1)
		target["defending"] = false
	target["hp"] = maxi(int(target["hp"]) - dmg, 0)
	_log("%s 攻击 %s，造成 %d 点伤害！" % [enemy_unit["name"], target["name"], dmg])
	_flash_hit()
	await _animate_melee(enemy_sprite, target["sprite"], dmg, "hit_punch")
	_sync_units_to_state()
	_refresh_bars()
	_update_info()


func _check_end() -> bool:
	if int(enemy_unit["hp"]) <= 0:
		_win()
		return true
	var alive := 0
	for unit in ally_units:
		if int(unit["hp"]) > 0:
			alive += 1
	if alive == 0:
		_lose()
		return true
	return false


## 战斗数值写回 GameState：同伴的伤势和 MP 消耗必须带出战斗场景
func _sync_units_to_state() -> void:
	for unit in ally_units:
		var st := GameState.member_state(String(unit["member_id"]))
		if st.is_empty():
			continue
		st["hp"] = int(unit["hp"])
		st["mp"] = int(unit["mp"])


func _win() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	actor_label.text = ""
	_sync_units_to_state()
	_log("%s 被击败了！" % enemy_unit["name"])
	AudioManager.play("victory")
	var old_level := int(GameState.player["level"])
	var reward := {
		"exp": int(enemy_data.get("exp", 0)),
		"gold": int(enemy_data.get("gold", 0)),
	}
	var drop := String(enemy_data.get("drop", ""))
	var rate := float(enemy_data.get("drop_rate", 0.0))
	if drop != "" and randf() <= rate:
		reward["drop"] = drop
	GameState.add_gold(int(reward["gold"]))
	var levels := GameState.add_exp(int(reward["exp"]))
	# 经验全队共享，同伴按职业成长，不会永远停在加入时的数值
	for unit in ally_units:
		if String(unit["member_id"]) != "hero":
			GameState.level_up_companion(String(unit["member_id"]), levels)
	if levels > 0:
		AudioManager.play("levelup")
	if reward.has("drop"):
		GameState.add_item(drop)
	var lines: Array[String] = []
	lines.append("战斗胜利！")
	lines.append("获得 %d 经验、%d 金币" % [int(reward["exp"]), int(reward["gold"])])
	if reward.has("drop"):
		lines.append("获得 %s ×1" % DataLoader.item_name(drop))
	if levels > 0:
		lines.append("升级！Lv.%d → Lv.%d" % [old_level, int(GameState.player["level"])])
	_show_result(true, reward, lines)


func _lose() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	actor_label.text = ""
	_sync_units_to_state()
	var names := ""
	for unit in ally_units:
		names += String(unit["name"]) + " "
	_log("%s全队倒下了……" % names)
	GameState.restore_party_full()
	# 必须显式告诉 main「这是战败」：逃跑/未知怪物也会发 victory=false，
	# 而这里提前把 HP 回满了，main 靠 hp<=0 判断会漏掉真正的战败。
	_show_result(false, {"defeat": true}, ["全队倒下了……", "醒来时已在村里的旅馆，体力恢复如初。"])


## 显示结算面板，等玩家点「继续」再发战斗结束信号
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


## 道具子菜单：只列背包里数量大于 0 的治疗道具，按钮运行时生成。
## 两名队员都能打开，选完道具还要选给谁用——这才是双人战斗该有的样子。
func _toggle_item_menu() -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	if _item_step == ItemStep.TARGET:
		return
	if _item_step == ItemStep.LIST:
		_close_item_menu()
		return
	_open_item_list()


func _open_item_list() -> void:
	_clear_item_buttons()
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
	_add_item_back_button(false)
	_item_step = ItemStep.LIST
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_item_button()


## 道具目标菜单：列出所有存活队员，谁都能被治疗，包括施法者自己
func _show_target_menu() -> void:
	_clear_item_buttons()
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
	_add_item_back_button(true)
	_item_step = ItemStep.TARGET
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_item_button()


func _on_item_picked(item_id: String) -> void:
	_pending_item_id = item_id
	_show_target_menu()


func _add_item_back_button(to_list: bool) -> void:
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


func _clear_item_buttons() -> void:
	for child in item_menu.get_children():
		item_menu.remove_child(child)
		child.queue_free()


func _focus_first_item_button() -> void:
	var first: Button = item_menu.get_child(0) as Button
	if first != null:
		first.grab_focus()


func _close_item_menu() -> void:
	item_menu.visible = false
	_clear_item_buttons()
	_item_step = ItemStep.NONE
	_pending_item_id = ""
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


## 受击红屏：一闪而过，不挡视线
func _flash_hit() -> void:
	if hit_flash == null:
		return
	hit_flash.visible = true
	hit_flash.modulate.a = 1.0
	var tween := create_tween()
	tween.tween_property(hit_flash, "modulate:a", 0.0, 0.25)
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
	enemy_hp_bar.max_value = maxf(float(enemy_unit.get("max_hp", 1)), 1.0)
	enemy_hp_bar.value = float(enemy_unit.get("hp", 0))


## 敌我状态分区显示：右上角是敌人窗，右下角是全体队员窗。
func _update_info() -> void:
	for i in range(ally_units.size()):
		var unit: Dictionary = ally_units[i]
		var ui: Dictionary = unit["ui"]
		if ui.is_empty():
			continue
		var label: Label = ui["label"]
		var marker := "▶ " if i == active_index and phase == Phase.PLAYER_TURN else "　"
		label.text = "%s%s  [%s] Lv.%d" % [
			marker, unit["name"], unit["role_name"], int(unit["level"]),
		]
		var hp_num: Label = ui["hp_num"]
		var mp_num: Label = ui["mp_num"]
		hp_num.text = "%d/%d" % [int(unit["hp"]), int(unit["max_hp"])]
		mp_num.text = "%d/%d" % [int(unit["mp"]), int(unit["max_mp"])]
	enemy_label.text = "%s  HP %d/%d" % [_enemy_display_name(), int(enemy_unit["hp"]), int(enemy_unit["max_hp"])]


func _enemy_display_name() -> String:
	var rank := String(enemy_data.get("rank", "boss" if bool(enemy_data.get("is_boss", false)) else "normal"))
	if rank == "boss":
		return "[BOSS] " + String(enemy_unit["name"])
	if rank == "elite":
		return "[精英] " + String(enemy_unit["name"])
	return String(enemy_unit["name"])


func _log(text: String) -> void:
	log_label.add_text(text + "\n")
