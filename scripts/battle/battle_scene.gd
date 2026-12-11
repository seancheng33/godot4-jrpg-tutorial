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
enum MenuStep { NONE, ITEM_LIST, ITEM_TARGET, ENEMY_TARGET, ALLY_TARGET }

const BUTTON_SLOTS: Array[String] = ["BtnAttack", "BtnMagic", "BtnHeal", "BtnDefend", "BtnItem", "BtnRun"]
## 商店买来的扩展技能槽：放不下六个固定槽的已学技能，按键 8 / 9。
const EXTRA_SLOTS: Array[String] = ["BtnExtra1", "BtnExtra2"]
## 左列是队员（贴左）；怪物按"每列 2 只、从左到右"的网格站位。
const ALLY_X := 90.0
const ALLY_SPACING := 84.0
const ALLY_FIT := 96.0
const ENEMY_FIT := 96.0
## 普通怪数量权重：4 只 50%、6 只 30%、8 只 20%；精英怪：2 只 70%、4 只 30%。
const BOSS_MINIONS: Array[String] = ["slime", "bat", "skeleton", "b2_slime"]
const LETTERS: Array[String] = ["A", "B", "C", "D", "E", "F", "G", "H"]

var ally_units: Array[Dictionary] = []
var enemy_units: Array[Dictionary] = []
var enemy_data: Dictionary = {}
var phase: Phase = Phase.PLAYER_TURN
var _monster_id: String = ""
var _busy := false
var _enemy_acted := false
var _enemy_target_index := 0
var _turn := 0
## #6 速度排位：敌我全体共用一条按 speed 降序的行动队列，快者先动。
## 每项为 {"unit": Dictionary, "side": "ally"/"enemy", "index": int}；
## active_index 仍是 ally_units 的真实下标，供指令菜单与标记使用。
var _turn_order: Array[Dictionary] = []
var _turn_cursor := -1
var _result_victory := false
var _result_reward: Dictionary = {}
var active_index := -1
var _acted: Array[bool] = []
var _menu_step: MenuStep = MenuStep.NONE
var _pending_item_id := ""
var _pending_skill_id := ""
## 自动战斗：开启后整场战斗按各角色最后一次的进攻方式自动行动。
var auto_mode := false
var last_attack: Dictionary = {}  # member_id -> skill_id
var _auto_gen := 0
var _detail_index := -1  # 状态栏当前展开详情的角色，-1 表示不显示

var _slash: ColorRect = null
var _projectile: ColorRect = null
var _target_markers: Array[Control] = []

@onready var battle_layer: Node2D = $BattleLayer
@onready var background: TextureRect = $BattleLayer/Background
@onready var enemy_sprite: Sprite2D = $BattleLayer/EnemySprite
@onready var hero_sprite: Sprite2D = $BattleLayer/HeroSprite
@onready var ally_rows: VBoxContainer = $StatusWindow/Margin/StatusRows/AllyRows
@onready var detail_label: Label = $StatusWindow/Margin/StatusRows/DetailLabel
@onready var enemy_rows: GridContainer = $EnemyWindow/Margin/EnemyBox/EnemyRows
@onready var log_label: RichTextLabel = $EnemyWindow/Margin/EnemyBox/LogLabel
@onready var actor_label: Label = $CommandWindow/Margin/Rows/ActorLabel
@onready var command_menu: GridContainer = $CommandWindow/Margin/Rows/CommandMenu
@onready var item_menu: VBoxContainer = $CommandWindow/Margin/Rows/ItemMenu
@onready var result_panel: PanelContainer = $ResultPanel
@onready var result_label: Label = $ResultPanel/Margin/ResultRows/ResultLabel
@onready var btn_continue: Button = $ResultPanel/Margin/ResultRows/BtnContinue
@onready var hit_flash: ColorRect = $HitFlash


## 演出速度统一从设置读：关闭动画时补间压到一帧、等待缩到极短。
func _make_tween() -> Tween:
	var t := create_tween()
	t.set_speed_scale(Settings.battle_speed_scale())
	return t


func _wait(seconds: float) -> void:
	if seconds <= 0.0:
		return
	await get_tree().create_timer(seconds / Settings.battle_speed_scale()).timeout


func _ready() -> void:
	# 窄状态栏里详情长文本要换行，不能用文字最小宽度把窗口撑大去压指令栏
	detail_label.custom_minimum_size = Vector2(1, 0)
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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


## 一列 unit 的纵向坐标：按数量在屏幕中部居中，避开顶部信息窗和底部三栏。
func _column_y(count: int, spacing: float, center: float) -> Array[float]:
	var ys: Array[float] = []
	var start := center - float(count - 1) * spacing * 0.5
	for i in range(count):
		ys.append(start + float(i) * spacing)
	return ys


## 己方数值全部来自 GameState 中每名角色自己那份，互不共用。
func _setup_allies() -> void:
	ally_units.clear()
	var ys := _column_y(mini(GameState.party.size(), GameState.PARTY_SLOTS), ALLY_SPACING, 220.0)
	var i := 0
	for member_id in GameState.party:
		if i >= GameState.PARTY_SLOTS:
			break
		var st := GameState.member_state(String(member_id))
		if st.is_empty():
			continue
		var sprite: Sprite2D = hero_sprite if i == 0 else _create_ally_sprite(i, String(member_id))
		sprite.position = Vector2(ALLY_X, ys[i])
		sprite.scale = Vector2(ALLY_FIT / 64.0, ALLY_FIT / 64.0)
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
			"magic": int(st.get("magic", 0)), "spirit": int(st.get("spirit", 0)),
			"luck": int(st.get("luck", 0)),
			"readiness": int(st.get("readiness", 0)),
			## A3 战斗内的异常状态：status_id -> 剩余回合数，战后清空不进存档。
			"statuses": {},
			"defending": false,
			"sprite": sprite,
			"slot_skills": _build_slot_skills(member_id),
			"ui": {},
		})
		i += 1


## 数量规则：普通怪 4/6/8（50%/30%/20%），精英怪 2/4（70%/30%）。
## Boss 战固定 Boss + 3 只小怪，保住"守箱必打 Boss"的节奏。
func _roll_enemy_count() -> int:
	var rank := String(enemy_data.get("rank", "boss" if bool(enemy_data.get("is_boss", false)) else "normal"))
	if rank == "elite":
		return 2 if randf() < 0.7 else 4
	var r := randf()
	if r < 0.5:
		return 4
	return 6 if r < 0.8 else 8


## 怪物站位：每列竖着排 2 只，列从左到右铺开；1 列时贴右，多列时整体居中。
func _enemy_grid_positions(count: int) -> Array[Vector2]:
	var cols := ceili(count / 2.0)
	var spacing := 104.0
	var start_x := 940.0 - float(cols - 1) * spacing * 0.5
	# 底部三列窗口上沿在 y=332，怪物整体往上挪，避免立绘被底栏压住
	var row_y := [136.0, 256.0]
	var out: Array[Vector2] = []
	for i in range(count):
		var col := i / 2
		var row := i % 2
		out.append(Vector2(start_x + float(col) * spacing, row_y[row]))
	return out


func _setup_enemies() -> void:
	var ids: Array[String] = []
	if bool(enemy_data.get("is_boss", false)):
		ids.append(_monster_id)
		# #3 Boss 跟班从 3 只减到 1 只：实测原配置 Lv1 必败；减到 1 只后
		# Lv1 用技能约 5-10 回合可胜，Boss 仍有压迫感又不拖沓。
		for i in range(1):
			ids.append(BOSS_MINIONS[i % BOSS_MINIONS.size()])
	else:
		# A7：数量规则不变（4/6/8 或 2/4），但组里掺入同层系别的怪，
		# 不再是清一色同一只贴 A/B/C 后缀，更接近传统 JRPG 的混编队伍。
		var count := _roll_enemy_count()
		var raw_pool: Array = enemy_data.get("mix_with", [])
		var pool: Array[String] = []
		for item in raw_pool:
			pool.append(String(item))
		for i in range(count):
			if not pool.is_empty() and i > 0 and randf() < 0.35:
				ids.append(pool[randi() % pool.size()])
			else:
				ids.append(_monster_id)
	_spawn_enemy_ids(ids)


## 按给定怪物 id 列表铺怪并摆好网格站位（_setup_enemies 与验证脚本共用）。
func _spawn_enemy_ids(ids: Array[String]) -> void:
	enemy_units.clear()
	var positions := _enemy_grid_positions(ids.size())
	for i in range(ids.size()):
		var data := DataLoader.get_monster(ids[i])
		if data.is_empty():
			continue
		var sprite: Sprite2D = enemy_sprite if i == 0 else _create_enemy_sprite(i)
		sprite.position = positions[i]
		var path := String(data.get("battle_sprite", ""))
		if path != "":
			sprite.texture = load(path)
		# 怪物战斗图是 128×128，主角是 64×64；按 ENEMY_FIT 统一缩放
		var tex: Texture2D = sprite.texture
		var size: Vector2 = tex.get_size() if tex != null else Vector2(64, 64)
		var fit := ENEMY_FIT / maxf(size.x, 1.0)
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
			"weakness": (data.get("weakness", {}) as Dictionary).duplicate(),
			"magic": int(data.get("magic", 4)),
			"luck": int(data.get("luck", 0)),
			"skill_defs": (data.get("skills", []) as Array).duplicate(),
			## #7 每项敌人技能在本场战斗已用次数，超过 data 里的 max_uses 就不再放
			"skill_uses": {},
			"statuses": {},
			"sprite": sprite, "ui": {},
		})


## 测试辅助：按指定数量铺同一种怪（验证网格站位用）。
func _setup_enemies_for_test(count: int) -> void:
	var ids: Array[String] = []
	for i in range(count):
		ids.append(_monster_id)
	_spawn_enemy_ids(ids)


## #1 混编队伍播报：列出所有不同种类，而不是只报第一种。
## 全同一种怪显示「史莱姆 ×4」，混编显示「骷髅兵、史莱姆 等 4 只」。
func _enemy_group_name() -> String:
	if enemy_units.is_empty():
		return "怪物"
	var names: Array[String] = []
	for enemy in enemy_units:
		var n := String(enemy["base_name"])
		if not names.has(n):
			names.append(n)
	if names.size() == 1:
		if enemy_units.size() == 1:
			return names[0]
		return "%s ×%d" % [names[0], enemy_units.size()]
	return "%s 等 %d 只" % ["、".join(names), enemy_units.size()]


func _build_slot_skills(member_id: String) -> Array[String]:
	var slots: Array[String] = ["", "", "", "", "", "", "", ""]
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
	# 商店买来的技能进扩展槽（按键 8/9），固定槽装不下的顺位往后排
	var standard := ["attack", "power_attack", "fireball", "heal", "defend", "item", "run"]
	var extra_idx := 6
	for skill_id in ids:
		if skill_id in standard or extra_idx >= slots.size():
			continue
		slots[extra_idx] = skill_id
		extra_idx += 1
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
	# 固定槽与扩展槽都要接点击：买来的技能就放在扩展槽，漏接会点不动
	for btn_name in BUTTON_SLOTS + EXTRA_SLOTS:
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
	var btn_auto := command_menu.get_node_or_null("BtnAuto") as Button
	if btn_auto != null:
		btn_auto.pressed.connect(_on_auto_pressed)
	btn_continue.pressed.connect(on_result_continue)


## 自动战斗开关：开一次管整场（本场景内），随时可再点一次关掉。
func _on_auto_pressed() -> void:
	if phase != Phase.PLAYER_TURN:
		return
	auto_mode = not auto_mode
	_auto_gen += 1  # 让还在等待的自动动作作废
	AudioManager.play("menu_confirm" if auto_mode else "menu_click")
	if auto_mode:
		_log("自动战斗开启：各角色按上次的进攻方式自动行动，MP 不够就普攻。")
	var unit := _active_unit()
	if not unit.is_empty():
		_open_player_menu(unit)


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
		# 名字做成按钮：点击展开/收起该角色的详细数值
		var label := Button.new()
		label.flat = true
		label.custom_minimum_size = Vector2(1, 0)  # 窄状态栏：别用名字文字撑宽窗口
		label.alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		var idx := i
		label.pressed.connect(func(): _toggle_detail(idx))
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


## 点击状态栏某个角色的名字：展开该角色的详细数值，再点收起，点别人则切换。
func _toggle_detail(index: int) -> void:
	if index < 0 or index >= ally_units.size():
		return
	_detail_index = -1 if _detail_index == index else index
	_update_info()
	AudioManager.play("menu_click")


func _build_enemy_ui() -> void:
	for child in enemy_rows.get_children():
		enemy_rows.remove_child(child)
		child.queue_free()
	for i in range(enemy_units.size()):
		var unit: Dictionary = enemy_units[i]
		var label := Label.new()
		label.custom_minimum_size = Vector2(1, 0)  # 双列窄格：文字不撑宽整窗
		enemy_rows.add_child(label)
		unit["ui"] = {"label": label}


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
	var tween := _make_tween()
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
	var tween := _make_tween()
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
	var tween := _make_tween()
	tween.tween_property(_slash, "modulate:a", 0.0, 0.16)
	tween.parallel().tween_property(target, "modulate", Color.WHITE, 0.20)
	tween.tween_callback(func(): _slash.visible = false)
	target.modulate = Color(1.0, 0.35, 0.35, 1.0)
	_spawn_float_text(target.position + Vector2(-18, -100), str(dmg), Color(1.0, 0.3, 0.3, 1.0))


func _animate_buff(target: Sprite2D, color: Color, text: String) -> void:
	target.modulate = color
	_spawn_float_text(target.position + Vector2(-18, -92), text, color)
	var tween := _make_tween()
	tween.tween_property(target, "modulate", Color.WHITE, 0.36)
	await tween.finished


func _animate_shake(target: Sprite2D) -> void:
	var from: Vector2 = target.position
	var tween := _make_tween()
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
	var tween := _make_tween()
	tween.tween_property(label, "position", pos + Vector2(0, -36), 0.50)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.50)
	tween.tween_callback(func(): label.queue_free())


## #6 新回合：敌我全体按 speed 排一条队列，快者先动（同速己方优先）。
func _start_turn() -> void:
	if _check_end():
		return
	_turn += 1
	_enemy_acted = false
	_acted.clear()
	for unit in ally_units:
		unit["defending"] = false
		_acted.append(false)
	# 敌我混排：alive 的队员与怪物都进队列，按速度降序，同速己方在前
	_turn_order.clear()
	for i in range(ally_units.size()):
		var u: Dictionary = ally_units[i]
		if int(u["hp"]) > 0:
			_turn_order.append({"unit": u, "side": "ally", "index": i, "speed": int(u["speed"])})
	for i in range(enemy_units.size()):
		var e: Dictionary = enemy_units[i]
		if int(e["hp"]) > 0:
			_turn_order.append({"unit": e, "side": "enemy", "index": i, "speed": int(e["speed"])})
	_turn_order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["speed"]) != int(b["speed"]):
			return int(a["speed"]) > int(b["speed"])
		return String(a["side"]) == "ally"
	)
	phase = Phase.RESOLVE
	_set_menu_enabled(false)
	_log("—— 第 %d 回合 ——" % _turn)
	_update_info()
	active_index = -1
	_turn_cursor = -1
	_advance_turn()


## #6 统一推进：按队列逐个行动，己方停下等玩家指令，敌方自动出手。
func _advance_turn() -> void:
	if _check_end():
		return
	while true:
		_turn_cursor += 1
		if _turn_cursor >= _turn_order.size():
			_after_ally_sequence()
			return
		var entry: Dictionary = _turn_order[_turn_cursor]
		var unit: Dictionary = entry["unit"]
		if int(unit["hp"]) <= 0:
			continue
		if String(entry["side"]) == "ally":
			var idx := int(entry["index"])
			if _acted[idx]:
				continue
			active_index = idx
			if (unit["statuses"] as Dictionary).has("paralyze"):
				_log("%s 处于麻痹，无法行动！" % unit["name"])
				_tick_status(unit)
				_update_info()
				continue
			_tick_status(unit)
			_open_player_menu(unit)
			return
		else:
			# 敌方一次行动：复用敌方回合的单体出手逻辑
			await _enemy_act_one(unit)
			if _check_end():
				return


func _open_player_menu(unit: Dictionary) -> void:
	phase = Phase.PLAYER_TURN
	if auto_mode:
		# 自动战斗：菜单里只留一个"停止"按钮，短暂停顿后替当前角色行动
		actor_label.text = "自动战斗：%s（%s）" % [unit["name"], unit["role_name"]]
		_apply_auto_menu()
		_set_menu_enabled(true)
		_update_info()
		var gen := _auto_gen
		await _wait(0.45)
		if gen != _auto_gen or phase != Phase.PLAYER_TURN:
			return
		await _auto_act(unit)
		return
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


func _apply_auto_menu() -> void:
	for btn_name in BUTTON_SLOTS:
		var btn := command_menu.get_node_or_null(btn_name) as Button
		if btn != null:
			btn.visible = false
	var btn_auto := command_menu.get_node_or_null("BtnAuto") as Button
	if btn_auto != null:
		btn_auto.visible = true
		btn_auto.text = "停止自动战斗"


## 自动行动决策（谁都能用道具，不限职业）：
##   1. 有队友倒下且背包有复活道具 → 优先复活；
##   2. 有队友 HP 低于 1/3：会治疗术且 MP 够就治疗；否则有治疗道具就用药；
##   3. 其余情况按该角色"最后一次的进攻方式"攻击，MP 不够降级为普通攻击；
##   4. 攻击目标按存活顺序取第一只怪。
func _auto_act(unit: Dictionary) -> void:
	var fallen := _first_fallen_ally()
	if not fallen.is_empty():
		var revive_id := _find_item_of_kind("revive")
		if revive_id != "" and GameState.consume_item(revive_id, 1):
			_acted[active_index] = true
			_set_menu_enabled(false)
			await _apply_item(revive_id, DataLoader.get_item(revive_id), fallen, unit)
			return
	var skill_id := _auto_pick_skill(unit)
	if skill_id == "__heal__":
		_acted[active_index] = true
		_set_menu_enabled(false)
		await _resolve_action(unit, "heal", DataLoader.get_skill("heal"), -1, _most_injured_ally())
		return
	# 没人倒下、也没法治疗时，重伤队友交给治疗道具
	var injured := _most_injured_ally()
	if not injured.is_empty() and float(injured["hp"]) < float(injured["max_hp"]) / 3.0:
		var heal_item := _find_item_of_kind("heal")
		if heal_item != "" and GameState.consume_item(heal_item, 1):
			_acted[active_index] = true
			_set_menu_enabled(false)
			await _apply_item(heal_item, DataLoader.get_item(heal_item), injured, unit)
			return
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, DataLoader.get_skill(skill_id), _first_alive_enemy_index())


func _first_fallen_ally() -> Dictionary:
	for unit in ally_units:
		if int(unit["hp"]) <= 0:
			return unit
	return {}


## 背包里找一件指定类别、还有存货的道具，返回道具 id（空串表示没有）。
func _find_item_of_kind(kind: String) -> String:
	for item_id in GameState.inventory.keys():
		if int(GameState.inventory.get(item_id, 0)) <= 0:
			continue
		if String(DataLoader.get_item(String(item_id)).get("type", "")) == kind:
			return String(item_id)
	return ""


func _auto_pick_skill(unit: Dictionary) -> String:
	var slots: Array[String] = unit["slot_skills"]
	# 辅助角色：有人重伤先奶一口
	if slots.has("heal"):
		var injured := _most_injured_ally()
		if not injured.is_empty() and float(injured["hp"]) < float(injured["max_hp"]) / 3.0:
			var heal := DataLoader.get_skill("heal")
			if int(unit["mp"]) >= int(heal.get("mp_cost", 0)):
				return "__heal__"
	var skill_id := String(last_attack.get(String(unit["member_id"]), "attack"))
	if not slots.has(skill_id):
		skill_id = "attack"
	var cost := int(DataLoader.get_skill(skill_id).get("mp_cost", 0))
	if cost > int(unit["mp"]):
		skill_id = "attack"
	return skill_id


func _most_injured_ally() -> Dictionary:
	var worst := {}
	var worst_ratio := 1.0
	for unit in ally_units:
		if int(unit["hp"]) <= 0:
			continue
		var ratio := float(unit["hp"]) / maxf(float(unit["max_hp"]), 1.0)
		if ratio < worst_ratio:
			worst_ratio = ratio
			worst = unit
	return worst


func _first_alive_enemy_index() -> int:
	for enemy in enemy_units:
		if int(enemy["hp"]) > 0:
			return int(enemy["index"])
	return -1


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
	# 扩展槽：按键 8 / 9
	for i in range(EXTRA_SLOTS.size()):
		var btn: Button = command_menu.get_node_or_null(EXTRA_SLOTS[i]) as Button
		if btn == null:
			continue
		var slot_idx := BUTTON_SLOTS.size() + i
		var skill_id := slots[slot_idx] if slot_idx < slots.size() else ""
		btn.visible = skill_id != ""
		btn.set_meta("skill_id", skill_id)
		if skill_id == "":
			continue
		# 自动战斗固定占 7，扩展槽从 8 起编号，避免两个技能都显示成 7
		btn.text = "%d %s" % [slot_idx + 2, String(DataLoader.get_skill(skill_id).get("name", skill_id))]
	var btn_auto := command_menu.get_node_or_null("BtnAuto") as Button
	if btn_auto != null:
		btn_auto.visible = true
		btn_auto.text = "7 自动战斗"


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
	# A1：治疗选人时 ESC/0 取消回指令菜单
	if _menu_step == MenuStep.ALLY_TARGET and (keycode == KEY_ESCAPE or keycode == KEY_0 or keycode == KEY_KP_0):
		get_viewport().set_input_as_handled()
		_cancel_heal_target()
		return
	if keycode == KEY_W or keycode == KEY_S:
		get_viewport().set_input_as_handled()
		_move_menu_focus(-1 if keycode == KEY_W else 1)
		return
	var digit := _key_digit(keycode)
	# 选目标模式：数字键按存活顺序选怪，0/Esc 取消
	if _menu_step == MenuStep.ENEMY_TARGET:
		if keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_cancel_enemy_target()
			return
		if digit < 0:
			return
		get_viewport().set_input_as_handled()
		if digit == 0:
			_cancel_enemy_target()
			return
		var alive := _alive_enemies()
		if digit <= alive.size():
			on_enemy_target_picked(int(alive[digit - 1]["index"]))
		return
	if digit < 0:
		return
	get_viewport().set_input_as_handled()
	if digit == 7:
		_on_auto_pressed()
		return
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
	# 1~6 是固定槽；7 留给自动战斗；8/9 对应两个扩展槽
	if digit >= 1 and digit <= 9 and digit != 7:
		var slot_idx := digit - 1 if digit <= BUTTON_SLOTS.size() else digit - 2
		var active := _active_unit()
		if active.is_empty():
			return
		var slots: Array[String] = active["slot_skills"]
		if slot_idx >= slots.size():
			return
		var skill_id := slots[slot_idx]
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
	var container: Container = item_menu if item_menu.visible else command_menu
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


## 取消选目标：清掉头顶指示，回到当前角色的指令菜单。
func _cancel_enemy_target() -> void:
	_pending_skill_id = ""
	_menu_step = MenuStep.NONE
	_clear_target_markers()
	_close_item_menu()
	var unit := _active_unit()
	if not unit.is_empty():
		_open_player_menu(unit)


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
	var target_kind := String(skill.get("target", "enemy"))
	if target_kind == "enemy":
		_pending_skill_id = skill_id
		_show_enemy_target_menu()
		return
	# A1：治疗从「只能自奶」改为选一名队友；在指令区复用队友列表。
	if target_kind == "ally":
		_pending_skill_id = skill_id
		_show_heal_target_menu()
		return
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, skill, -1)


## 选目标不再弹按钮列表：每只存活怪盖上可点击热区，单个 ▼ 指示标
## 默认悬在第一只怪上方，鼠标悬停/方向键移动时跟随到对应怪头顶；
## 数字键 1–9 按存活顺序选，0/Esc 取消。
func _show_enemy_target_menu() -> void:
	_menu_step = MenuStep.ENEMY_TARGET
	command_menu.visible = false
	item_menu.visible = false
	_clear_target_markers()
	var alive := _alive_enemies()
	var arrow := Label.new()
	arrow.name = "TargetArrow"
	arrow.text = "▼"
	arrow.add_theme_color_override("font_color", Color(1.0, 0.9, 0.3))
	arrow.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	arrow.add_theme_constant_override("outline_size", 4)
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.position = _arrow_pos(alive[0]["sprite"])
	add_child(arrow)
	_target_markers.append(arrow)
	for i in range(alive.size()):
		var enemy: Dictionary = alive[i]
		var sprite: Sprite2D = enemy["sprite"]
		var btn := Button.new()
		btn.flat = true
		btn.name = "TargetHit%d" % i
		btn.position = sprite.position - Vector2(34, 34)
		btn.size = Vector2(68, 68)
		btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		btn.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		var idx := int(enemy["index"])
		btn.pressed.connect(func(): on_enemy_target_picked(idx))
		btn.mouse_entered.connect(func(): arrow.position = _arrow_pos(sprite))
		btn.focus_entered.connect(func(): arrow.position = _arrow_pos(sprite))
		add_child(btn)
		_target_markers.append(btn)
	# 初始焦点给第一只怪，方向键也能选
	var first_btn := _target_markers[1] as Button
	if first_btn != null:
		first_btn.grab_focus()


func _arrow_pos(sprite: Sprite2D) -> Vector2:
	return sprite.position + Vector2(-10, -60)


func _clear_target_markers() -> void:
	for node in _target_markers:
		if is_instance_valid(node):
			node.queue_free()
	_target_markers.clear()


## 攻击目标列表里的"第 n 只存活怪"的 index，供数字键选择用。
func _alive_enemies() -> Array[Dictionary]:
	var alive: Array[Dictionary] = []
	for enemy in enemy_units:
		if int(enemy["hp"]) > 0:
			alive.append(enemy)
	return alive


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
	_menu_step = MenuStep.NONE
	_clear_target_markers()
	_acted[active_index] = true
	_set_menu_enabled(false)
	last_attack[String(unit["member_id"])] = skill_id  # 记住本次进攻方式，供自动战斗用
	await _resolve_action(unit, skill_id, DataLoader.get_skill(skill_id), enemy_index)


## 推演一名角色的行动。heal_target 非空时治疗魔法打给指定队友（自动战斗用）。
func _resolve_action(unit: Dictionary, skill_id: String, skill: Dictionary, enemy_index: int, heal_target: Dictionary = {}) -> void:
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
		# A10：逃跑是整队一次性指令——用全队最快速度和最高幸运判定，
		# 成功全队一起撤，失败本回合全体都留在场上，不再每人各浪费一个回合。
		var best_speed := 0
		var best_luck := 0
		for ally in ally_units:
			if int(ally["hp"]) <= 0:
				continue
			best_speed = maxi(best_speed, int(ally["speed"]))
			best_luck = maxi(best_luck, int(ally.get("luck", 0)))
		var chance := escape_chance(best_speed, _fastest_enemy_speed(), best_luck)
		if randf() <= chance:
			_log("全队成功逃走了！")
			_show_result(false, {"escaped": true}, ["全队成功逃走了！", "这次不算数，下次再来。"])
			return
		_log("逃跑失败！全队被挡住了。")
		for i in range(ally_units.size()):
			_acted[i] = true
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
		var target: Dictionary = unit if heal_target.is_empty() else heal_target
		# B4：精神属性直接加到治疗量上，法师升级后治疗越来越好用。
		var heal := int(skill.get("power", 0)) + int(unit.get("spirit", 0))
		var before := int(target["hp"])
		target["hp"] = mini(before + heal, int(target["max_hp"]))
		var restored := int(target["hp"]) - before
		if target == unit:
			_log("%s 回复了 %d 点 HP。" % [unit["name"], restored])
		else:
			_log("%s 为 %s 施放治疗魔法，回复了 %d 点 HP。" % [unit["name"], target["name"], restored])
		AudioManager.play("menu_confirm")
		await _animate_buff(target["sprite"], Color(0.45, 1.0, 0.45, 1.0), "+%d" % restored)
	else:
		await _attack_enemy(unit, skill, enemy_index, sprite)
	_sync_units_to_state()
	_refresh_bars()
	_update_info()
	_advance_turn()


## 准备值满 50 就消耗掉换 25% 伤害，鼓励玩家攒准备而不是一直平砍。
func _attack_enemy(unit: Dictionary, skill: Dictionary, enemy_index: int, sprite: Sprite2D) -> void:
	if enemy_index < 0 or enemy_index >= enemy_units.size():
		return
	var enemy: Dictionary = enemy_units[enemy_index]
	var element := String(skill.get("element", ""))
	var weakness: Dictionary = enemy.get("weakness", {})
	if weakness.has(element) and float(weakness.get(element, 1.0)) > 1.0:
		_log("%s 克制 %s！" % [element, enemy["base_name"]])
	var roll := _attack_damage(unit, enemy, skill)
	var dmg := int(roll["damage"])
	var charged := false
	if int(unit["readiness"]) >= 50:
		unit["readiness"] = int(unit["readiness"]) - 50
		dmg = maxi(roundi(float(dmg) * 1.25), 1)
		charged = true
	enemy["hp"] = maxi(int(enemy["hp"]) - dmg, 0)
	var tags: Array[String] = []
	if charged:
		tags.append("蓄势一击")
	if bool(roll["crit"]):
		tags.append("会心一击")
	_log("%s 对 %s 造成 %d 点伤害！%s" % [
		unit["name"], enemy["name"], dmg,
		"（%s）" % "·".join(tags) if not tags.is_empty() else "",
	])
	if int(enemy["hp"]) <= 0:
		_dismiss_enemy(enemy)
	if element == "fire":
		await _animate_fireball(enemy["sprite"], dmg, sprite)
	else:
		await _animate_melee(sprite, enemy["sprite"], dmg, "hit_soft")


## 击倒的怪物当场消失：立绘渐隐，敌人列表里那一行一并隐藏。
func _dismiss_enemy(enemy: Dictionary) -> void:
	_log("%s 被击倒了！" % enemy["name"])
	var sprite: Sprite2D = enemy["sprite"]
	var tween := _make_tween()
	tween.tween_property(sprite, "modulate:a", 0.0, 0.28)
	tween.tween_callback(func(): sprite.visible = false)
	var ui: Dictionary = enemy["ui"]
	if not ui.is_empty():
		(ui["label"] as Label).hide()


## B4：幸运每点给逃跑率 +0.5%，仍守在 20%~90% 之间，Boss 另有无条件拦截。
static func escape_chance(player_speed: int, enemy_speed: int, luck: int = 0) -> float:
	var chance := 0.5 + float(player_speed - enemy_speed) * 0.02 + float(luck) * 0.005
	return clampf(chance, 0.2, 0.9)


## 队列走完：敌方行动已在 _advance_turn 里逐个插队执行，这里只开下一回合。
func _after_ally_sequence() -> void:
	_enemy_acted = true
	_start_turn()


## 基础伤害：确定性部分（属性 + 技能威力 − 防御 + 数据驱动的弱点倍率）。
## 保持纯函数便于断言；随机浮动和暴击放在 _attack_damage 里另算。
func calculate_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> int:
	var power := float(skill.get("power", 1.0))
	# B4：法术吃魔力，物理吃攻击；怪物没有 magic 字段时退回 atk。
	var attack := float(attacker.get("atk", 1))
	if String(skill.get("type", "physical")) == "magic":
		attack = float(attacker.get("magic", attack))
	# A3：虚弱状态让攻击力打折
	if (attacker.get("statuses", {}) as Dictionary).has("weak"):
		attack *= 0.7
	var dmg := attack * power - float(defender.get("def", 0))
	# A5：弱点从怪物数据读，不再硬编码「名字里有没有骷髅」
	var element := String(skill.get("element", "none"))
	var weakness: Dictionary = defender.get("weakness", {})
	if weakness.has(element):
		dmg *= float(weakness.get(element, 1.0))
	return maxi(int(floor(dmg)), 1)


## A4 纯数学辅助：variance 落在 0.92~1.08，幸运每点给 0.3% 暴击（2%~15%）。
## 拆成纯函数是为了 headless 里能稳定断言上下界和幸运的作用。
static func damage_roll(luck: int, variance_roll: float, crit_roll: float) -> Dictionary:
	var variance := 0.92 + clampf(variance_roll, 0.0, 1.0) * 0.16
	var chance := clampf(0.02 + float(luck) * 0.003, 0.02, 0.15)
	return {"variance": variance, "crit": crit_roll < chance, "chance": chance}


## 实际伤害：基础值 × 浮动 × 暴击（1.5 倍）。返回伤害和是否暴击供日志用。
func _attack_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> Dictionary:
	var base := calculate_damage(attacker, defender, skill)
	var roll := damage_roll(int(attacker.get("luck", 0)), randf(), randf())
	var factor := float(roll["variance"]) * (1.5 if bool(roll["crit"]) else 1.0)
	return {"damage": maxi(roundi(float(base) * factor), 1), "crit": bool(roll["crit"])}


## A8 选目标权重：血越少权重越高（1~4），策划可在测试里断言单调性。
static func target_weight(hp: int, max_hp: int) -> float:
	var ratio := clampf(float(hp) / maxf(float(max_hp), 1.0), 0.0, 1.0)
	return 1.0 + 3.0 * (1.0 - ratio)


func _pick_enemy_target(targets: Array[Dictionary]) -> Dictionary:
	var weights: Array[float] = []
	var total := 0.0
	for unit in targets:
		var w := target_weight(int(unit["hp"]), int(unit["max_hp"]))
		weights.append(w)
		total += w
	var pick := randf() * total
	for i in range(targets.size()):
		pick -= weights[i]
		if pick <= 0.0:
			return targets[i]
	return targets[targets.size() - 1]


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


## A3 状态结算：中毒每回合扣 tick 点血，然后所有状态剩余回合 -1，到 0 自动解除。
func _tick_status(unit: Dictionary) -> void:
	var statuses: Dictionary = unit["statuses"]
	if statuses.is_empty():
		return
	for status_id in statuses.keys():
		var def := DataLoader.get_status(String(status_id))
		if def.is_empty():
			statuses.erase(status_id)
			continue
		if String(def.get("tick_kind", "")) == "damage" and int(unit["hp"]) > 0:
			# #8 中毒伤害按最大生命比例成长，固定点数后期会变成挠痒痒。
			var tick := int(def.get("tick", 0))
			var ratio := float(def.get("tick_ratio", 0.0))
			if ratio > 0.0:
				tick = maxi(tick, maxi(1, roundi(float(unit["max_hp"]) * ratio)))
			unit["hp"] = maxi(int(unit["hp"]) - tick, 0)
			_log("%s 受到%s影响，损失 %d 点 HP。" % [
				unit["name"], String(def.get("name", status_id)), tick,
			])
		var left := int(statuses[status_id]) - 1
		if left <= 0:
			statuses.erase(status_id)
		else:
			statuses[status_id] = left


## 单只怪物的一次行动：#6 统一队列里每只怪各占一个位置，轮到谁就调这里。
## 血少的目标更容易被盯上（A8），怪物按技能表放特技（A2/#7），命中可挂异常（A3）。
func _enemy_act_one(enemy: Dictionary) -> void:
	phase = Phase.ENEMY_TURN
	await _wait(0.25)
	if phase == Phase.FINISHED or int(enemy["hp"]) <= 0:
		return
	var targets: Array[Dictionary] = []
	for unit in ally_units:
		if int(unit["hp"]) > 0:
			targets.append(unit)
	if targets.is_empty():
		return
	if (enemy["statuses"] as Dictionary).has("paralyze"):
		_log("%s 处于麻痹，无法行动！" % enemy["name"])
		_tick_status(enemy)
		_update_info()
		return
	var target: Dictionary = _pick_enemy_target(targets)
	var skill := _pick_enemy_skill(enemy)
	var roll := _attack_damage(enemy, target, skill)
	var dmg := int(roll["damage"])
	var reduction := 0.30 if bool(target["defending"]) else 1.0
	reduction = maxf(0.20, reduction - float(target["readiness"]) * 0.003)
	dmg = maxi(roundi(float(dmg) * reduction), 1)
	if bool(target["defending"]):
		target["defending"] = false
	target["hp"] = maxi(int(target["hp"]) - dmg, 0)
	var crit := "（会心一击！）" if bool(roll["crit"]) else ""
	_log("%s 对 %s 使用%s，造成 %d 点伤害！%s" % [
		enemy["name"], target["name"], String(skill.get("name", "攻击")), dmg, crit,
	])
	_flash_hit()
	await _animate_melee(enemy["sprite"], target["sprite"], dmg, "hit_punch")
	_try_inflict(target, skill)
	_tick_status(enemy)
	_sync_units_to_state()
	_refresh_bars()
	_update_info()


## 兼容旧调用：让所有存活怪按速度各行动一次（新流程已不用，验证脚本可能调用）。
func _enemy_turn() -> void:
	_enemy_acted = true
	var ordered: Array[Dictionary] = []
	for enemy in enemy_units:
		if int(enemy["hp"]) > 0:
			ordered.append(enemy)
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["speed"]) > int(b["speed"])
	)
	for enemy in ordered:
		if int(enemy["hp"]) <= 0 or phase == Phase.FINISHED:
			continue
		await _enemy_act_one(enemy)
		if _check_end():
			return


## 怪物技能选择：按数据里的 chance 逐个掷骰，都没中就普攻。
## #7 max_uses 限定每场战斗的使用次数（0/缺省=无限），用完就退回普攻，
## 避免 Boss 每回合都放暗影波动把队伍磨死。
func _pick_enemy_skill(enemy: Dictionary) -> Dictionary:
	var uses: Dictionary = enemy.get("skill_uses", {})
	for entry in (enemy.get("skill_defs", []) as Array):
		if not entry is Dictionary:
			continue
		var def: Dictionary = entry
		var sid := String(def.get("id", ""))
		var cap := int(def.get("max_uses", 0))
		if cap > 0 and int(uses.get(sid, 0)) >= cap:
			continue
		if randf() > float(def.get("chance", 0.0)):
			continue
		var skill := DataLoader.get_skill(sid)
		if not skill.is_empty():
			uses[sid] = int(uses.get(sid, 0)) + 1
			return skill
	return DataLoader.get_skill("attack")


## 给目标挂异常：技能声明 inflict 且掷骰命中时，写入剩余回合数。
func _try_inflict(target: Dictionary, skill: Dictionary) -> void:
	var status_id := String(skill.get("inflict", ""))
	if status_id == "" or int(target["hp"]) <= 0:
		return
	if randf() > float(skill.get("inflict_chance", 0.0)):
		return
	var def := DataLoader.get_status(status_id)
	if def.is_empty():
		return
	var statuses: Dictionary = target["statuses"]
	statuses[status_id] = int(def.get("duration", 3))
	_log("%s 陷入了%s状态！" % [target["name"], String(def.get("name", status_id))])


func _check_end() -> bool:
	if phase == Phase.FINISHED:
		return true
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
	# #2 升级提示：按人记下战前等级，谁升级报谁，不再写死「小勇者」。
	var old_levels: Dictionary = {}
	for unit in ally_units:
		old_levels[String(unit["member_id"])] = int(GameState.member_state(String(unit["member_id"])).get("level", 1))
	var leveled_names: Array[String] = []
	var downed_names: Array[String] = []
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
	# 经验按人头发，每名角色用自己的职业表升级。倒下（HP≤0）的队员这一战拿不到经验。
	for unit in ally_units:
		var mid := String(unit["member_id"])
		if int(unit["hp"]) <= 0:
			downed_names.append(String(unit["name"]))
			continue
		var before := int(old_levels.get(mid, 1))
		GameState.add_member_exp(mid, total_exp)
		var after := int(GameState.member_state(mid).get("level", before))
		if after > before:
			leveled_names.append("%s Lv.%d→%d" % [unit["name"], before, after])
	if not leveled_names.is_empty():
		AudioManager.play("levelup")
	for drop in drops:
		GameState.add_item(drop)
	var lines: Array[String] = []
	lines.append("战斗胜利！")
	lines.append("获得 %d 经验、%d 金币" % [total_exp, total_gold])
	for drop in drops:
		lines.append("获得 %s ×1" % DataLoader.item_name(drop))
	for name in downed_names:
		lines.append("%s 倒下了，没拿到经验。" % name)
	for entry in leveled_names:
		lines.append("%s 升级！" % entry)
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
		if kind != "heal" and kind != "heal_mp" and kind != "revive":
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
		var effect := DataLoader.item_effect_text(this_id)
		btn.text = "%s ×%d%s" % [
			DataLoader.item_name(this_id), int(GameState.inventory[this_id]),
			"　" + effect if effect != "" else "",
		]
		btn.tooltip_text = String(DataLoader.get_item(this_id).get("description", ""))
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		# 窄指令窗里别让长文本把 PanelContainer 撑宽
		btn.custom_minimum_size = Vector2(1, 0)
		btn.pressed.connect(func(): _on_item_picked(this_id))
		item_menu.add_child(btn)
	_add_back_button(true)
	_menu_step = MenuStep.ITEM_LIST
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


func _show_item_target_menu() -> void:
	_clear_menu_buttons()
	# 复活道具只列倒下的队友，其余道具只列还活着的
	var is_revive := String(DataLoader.get_item(_pending_item_id).get("type", "")) == "revive"
	for unit in ally_units:
		var hp := int(unit["hp"])
		if is_revive:
			if hp > 0:
				continue
		else:
			if hp <= 0:
				continue
		var member_id := String(unit["member_id"])
		var btn := Button.new()
		btn.text = "%s（HP %d/%d）" % [unit["name"], hp, int(unit["max_hp"])]
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(func(): on_item_used(_pending_item_id, member_id))
		item_menu.add_child(btn)
	if is_revive:
		var fallen: Array[String] = []
		for unit in ally_units:
			if int(unit["hp"]) <= 0:
				fallen.append(String(unit["name"]))
		if fallen.is_empty():
			_log("没有倒下的队友需要复活。")
	_add_back_button(false)
	_menu_step = MenuStep.ITEM_TARGET
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


## A1：治疗术选人窗口——和道具目标共用一套按钮列表，但确认后走 _resolve_action 的治疗分支。
func _show_heal_target_menu() -> void:
	_clear_menu_buttons()
	for unit in ally_units:
		if int(unit["hp"]) <= 0:
			continue
		var member_id := String(unit["member_id"])
		var btn := Button.new()
		btn.name = "HealTarget_%s" % member_id
		btn.text = "%s（HP %d/%d）" % [unit["name"], int(unit["hp"]), int(unit["max_hp"])]
		btn.flat = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(1, 0)
		btn.pressed.connect(func(): on_heal_target_picked(member_id))
		item_menu.add_child(btn)
	var back := Button.new()
	back.text = "取消（ESC）"
	back.flat = true
	back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	back.pressed.connect(_cancel_heal_target)
	item_menu.add_child(back)
	_menu_step = MenuStep.ALLY_TARGET
	item_menu.visible = true
	command_menu.visible = false
	_focus_first_menu_button()


func on_heal_target_picked(member_id: String) -> void:
	if phase != Phase.PLAYER_TURN or _busy or _menu_step != MenuStep.ALLY_TARGET:
		return
	var unit := _active_unit()
	var target := _unit_by_id(member_id)
	if unit.is_empty() or target.is_empty():
		return
	var skill_id := _pending_skill_id
	if skill_id == "":
		return
	_pending_skill_id = ""
	_menu_step = MenuStep.NONE
	_close_item_menu()
	_acted[active_index] = true
	_set_menu_enabled(false)
	await _resolve_action(unit, skill_id, DataLoader.get_skill(skill_id), -1, target)


func _cancel_heal_target() -> void:
	_pending_skill_id = ""
	_close_item_menu()
	var unit := _active_unit()
	if not unit.is_empty():
		_open_player_menu(unit)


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
	var target := _unit_by_id(target_id)
	var user := _active_unit()
	if item.is_empty() or target.is_empty() or user.is_empty():
		return
	if not GameState.consume_item(item_id, 1):
		return
	_close_item_menu()
	_set_menu_enabled(false)
	_acted[active_index] = true
	await _apply_item(item_id, item, target, user)


## 道具结算共用：手动选人和自动战斗都走这里，含效果、日志、动画与回合推进。
## 调用方负责先 consume_item、设 _acted 与 _set_menu_enabled。
func _apply_item(item_id: String, item: Dictionary, target: Dictionary, user: Dictionary) -> void:
	var value := int(item.get("value", 0))
	var restored := 0
	var unit := "HP"
	var kind := String(item.get("type", ""))
	var revive_msg := ""
	if kind == "revive":
		# 复活：HP 归零的队友重新站起，回复 value%（默认一半）最大生命
		var gained := maxi(1, roundi(float(int(target["max_hp"])) * float(value) / 100.0))
		target["hp"] = mini(gained, int(target["max_hp"]))
		restored = int(target["hp"])
		revive_msg = "%s 对 %s 使用%s，%s 复活了！回复 %d 点 HP。" % [
			user["name"], target["name"], DataLoader.item_name(item_id), target["name"], restored,
		]
	elif kind == "heal_mp":
		var before_mp := int(target["mp"])
		target["mp"] = mini(before_mp + value, int(target["max_mp"]))
		restored = int(target["mp"]) - before_mp
		unit = "MP"
	else:
		var before_hp := int(target["hp"])
		target["hp"] = mini(before_hp + value, int(target["max_hp"]))
		restored = int(target["hp"]) - before_hp
	if revive_msg != "":
		_log(revive_msg)
	else:
		_log("%s 对 %s 使用%s，回复 %d 点 %s。" % [
			user["name"], target["name"], DataLoader.item_name(item_id), restored, unit,
		])
	AudioManager.play("menu_confirm")
	await _animate_buff(target["sprite"], Color(0.45, 1.0, 0.45, 1.0), "+%d" % restored)
	_sync_units_to_state()
	_refresh_bars()
	_update_info()
	_advance_turn()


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
	var tween := _make_tween()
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


func _update_info() -> void:
	for i in range(ally_units.size()):
		var unit: Dictionary = ally_units[i]
		var ui: Dictionary = unit["ui"]
		if ui.is_empty():
			continue
		var label: Button = ui["label"]
		var marker := "▶ " if i == active_index and phase == Phase.PLAYER_TURN else ""
		label.text = "%s%s [%s] Lv.%d%s" % [
			marker, unit["name"], unit["role_name"], int(unit["level"]), _status_badge(unit),
		]
		var hp_num: Label = ui["hp_num"]
		var mp_num: Label = ui["mp_num"]
		hp_num.text = "%d/%d" % [int(unit["hp"]), int(unit["max_hp"])]
		mp_num.text = "%d/%d" % [int(unit["mp"]), int(unit["max_mp"])]
	_refresh_detail()
	for enemy in enemy_units:
		var ui: Dictionary = enemy["ui"]
		if ui.is_empty():
			continue
		var label: Label = ui["label"]
		if int(enemy["hp"]) <= 0:
			label.hide()
			continue
		var badge := "[BOSS] " if bool(enemy["is_boss"]) else ("[精英] " if String(enemy["rank"]) == "elite" else "")
		label.text = "%s%s %d/%d%s" % [badge, enemy["name"], int(enemy["hp"]), int(enemy["max_hp"]), _status_badge(enemy)]


## #4 状态标记：把角色身上的异常状态压成紧凑文字贴在名字后面，
## 例「[毒2 麻1]」，让玩家一眼看出谁中了状态、还能持续几回合。
func _status_badge(unit: Dictionary) -> String:
	var statuses: Dictionary = unit.get("statuses", {})
	if statuses.is_empty():
		return ""
	var short_names := {"poison": "毒", "paralyze": "麻", "weak": "弱"}
	var parts: Array[String] = []
	for sid in statuses.keys():
		var label := String(short_names.get(String(sid), String(sid)))
		parts.append("%s%d" % [label, int(statuses[sid])])
	return " [%s]" % " ".join(parts)


## 状态栏下方的详情行：显示当前展开角色的完整数值。
func _refresh_detail() -> void:
	if _detail_index < 0 or _detail_index >= ally_units.size():
		detail_label.visible = false
		return
	var unit: Dictionary = ally_units[_detail_index]
	detail_label.visible = true
	var exp_text := "%d" % int(unit["exp"])
	detail_label.text = "%s [%s]  攻 %d　防 %d　速 %d　准备 %d　经验 %s" % [
		unit["name"], unit["role_name"], int(unit["atk"]), int(unit["def"]),
		int(unit["speed"]), int(unit["readiness"]), exp_text,
	]


func _log(text: String) -> void:
	log_label.add_text(text + "\n")
