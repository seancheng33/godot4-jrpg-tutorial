extends Control
## 战斗场景：回合制核心循环。
##
## 一个回合的流程：
##   1. 比较双方 speed，快的先动；
##   2. 先动方行动（敌方先手时玩家来不及防御）；
##   3. 后动方行动；
##   4. 判断是否有人倒下，没有就进入下一回合。
##
## 玩家指令走「选技能 → 结算 → 敌方回合 → 下一回合」的链条，
## 敌方可先手是这里唯一的分支：那一回合敌人已经在回合开头打过了，
## 玩家行动后不要再打一次，靠 _enemy_acted 标记挡住。

enum Phase { PLAYER_TURN, RESOLVE, ENEMY_TURN, FINISHED }

## 数字键 1–6 依次对应六个指令，顺序和按钮从左到右一致。
## 鼠标点按钮是主操作，键盘是给「鼠标事件送不到窗口」的环境兜底。
const COMMAND_SLOTS: Array[String] = ["attack", "fireball", "heal", "defend", "item", "run"]

var player_unit: Dictionary = {}
var enemy_unit: Dictionary = {}
var enemy_data: Dictionary = {}
var phase: Phase = Phase.PLAYER_TURN
var _monster_id: String = ""
var _defending := false
var _busy := false
var _enemy_acted := false
var _turn := 0
var _result_victory := false
var _result_reward: Dictionary = {}

@onready var enemy_sprite: Sprite2D = $BattleLayer/EnemySprite
@onready var hero_sprite: Sprite2D = $BattleLayer/HeroSprite
@onready var hp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/HpBar
@onready var mp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/MpBar
@onready var enemy_hp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/EnemyHpBar
@onready var info_label: Label = $Panel/Margin/Rows/InfoLabel
@onready var log_label: RichTextLabel = $Panel/Margin/Rows/LogLabel
@onready var command_menu: HBoxContainer = $Panel/Margin/Rows/CommandMenu
@onready var item_menu: HBoxContainer = $Panel/Margin/Rows/ItemMenu
@onready var result_panel: PanelContainer = $ResultPanel
@onready var result_label: Label = $ResultPanel/Margin/ResultRows/ResultLabel
@onready var btn_continue: Button = $ResultPanel/Margin/ResultRows/BtnContinue
@onready var hit_flash: ColorRect = $HitFlash


func _ready() -> void:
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


func _setup_units() -> void:
	var p: Dictionary = GameState.player
	player_unit = {
		"name": p.get("name", "小勇者"),
		"hp": int(p.get("hp", 1)), "max_hp": int(p.get("max_hp", 1)),
		"mp": int(p.get("mp", 0)), "max_mp": int(p.get("max_mp", 0)),
		"atk": int(p.get("atk", 1)), "def": int(p.get("def", 0)),
		"speed": int(p.get("speed", 1)), "is_player": true,
	}
	enemy_unit = {
		"name": enemy_data.get("name", "怪物"),
		"hp": int(enemy_data.get("hp", 1)), "max_hp": int(enemy_data.get("hp", 1)),
		"mp": 0, "max_mp": 0,
		"atk": int(enemy_data.get("atk", 1)), "def": int(enemy_data.get("def", 0)),
		"speed": int(enemy_data.get("speed", 1)), "is_player": false,
	}


## 指令按钮的文字里带技能 id，从节点名反推，省去在场景文件里手写 signal 连线
func _connect_commands() -> void:
	var mapping := {
		"BtnAttack": "attack",
		"BtnMagic": "fireball",
		"BtnHeal": "heal",
		"BtnDefend": "defend",
		"BtnRun": "run",
	}
	for btn_name in mapping.keys():
		var btn: Button = command_menu.get_node_or_null(btn_name)
		if btn == null:
			continue
		var skill_id: String = mapping[btn_name]
		btn.pressed.connect(func(): on_command(skill_id))
		# 按钮文字前的数字就是键盘快捷键，玩家不用记对照表
		var slot := COMMAND_SLOTS.find(skill_id)
		if slot >= 0:
			btn.text = "%d %s" % [slot + 1, btn.text]
	var item_btn: Button = command_menu.get_node_or_null("BtnItem")
	if item_btn != null:
		item_btn.pressed.connect(_toggle_item_menu)
	btn_continue.pressed.connect(on_result_continue)


func _setup_ui() -> void:
	var sprite_path := String(enemy_data.get("battle_sprite", ""))
	if sprite_path != "":
		enemy_sprite.texture = load(sprite_path)
	hero_sprite.texture = load("res://assets/images/characters/hero.png")
	# 主角行走图是 3×4，这里只显示朝下的第 0 帧
	var atlas := AtlasTexture.new()
	atlas.atlas = hero_sprite.texture
	atlas.region = Rect2(0, 0, 64, 64)
	hero_sprite.texture = atlas
	result_panel.visible = false
	item_menu.visible = false
	_refresh_bars()
	_update_info()


## 回合开始：按速度决定谁先动
func _start_turn() -> void:
	if _check_end():
		return
	_defending = false
	_enemy_acted = false
	_turn += 1
	phase = Phase.RESOLVE
	_set_menu_enabled(false)
	_log("—— 第 %d 回合 ——" % _turn)
	_update_info()
	if int(enemy_unit["speed"]) > int(player_unit["speed"]):
		_log("%s 速度更快，抢先出手！" % enemy_unit["name"])
		await _enemy_turn()
		if _check_end():
			return
	_open_player_menu()


func _open_player_menu() -> void:
	phase = Phase.PLAYER_TURN
	_set_menu_enabled(true)
	_update_info()
	# 抓焦点给攻击键，纯键盘玩家 Tab/方向键也能操作
	var btn: Button = command_menu.get_node_or_null("BtnAttack") as Button
	if btn != null:
		btn.grab_focus()


func _set_menu_enabled(enabled: bool) -> void:
	command_menu.visible = enabled
	_busy = not enabled
	if not enabled:
		_close_item_menu()


## 键盘快捷操作：1–6 选指令，道具菜单里 1–9 选道具、0 返回。
## 结算面板留给按钮的 Enter/Space 焦点，不在这里抢。
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var keycode: int = (event as InputEventKey).keycode
	var digit := _key_digit(keycode)
	if digit < 0:
		return
	get_viewport().set_input_as_handled()
	if item_menu.visible:
		if digit == 0:
			_close_item_menu()
			var attack_btn: Button = command_menu.get_node_or_null("BtnAttack") as Button
			if attack_btn != null:
				attack_btn.grab_focus()
			return
		var btn := item_menu.get_child(digit - 1) as Button
		if btn != null:
			btn.pressed.emit()
		return
	if digit >= 1 and digit <= COMMAND_SLOTS.size():
		var slot: String = COMMAND_SLOTS[digit - 1]
		if slot == "item":
			_toggle_item_menu()
		else:
			on_command(slot)


## 把主键盘和小键盘的数字键都归一成 0–9，其它键返回 -1
func _key_digit(keycode: int) -> int:
	if keycode >= KEY_1 and keycode <= KEY_9:
		return keycode - KEY_1 + 1
	if keycode == KEY_0 or keycode == KEY_KP_0:
		return 0
	if keycode >= KEY_KP_1 and keycode <= KEY_KP_9:
		return keycode - KEY_KP_1 + 1
	return -1


## 玩家点了某个指令
func on_command(skill_id: String) -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var skill := DataLoader.get_skill(skill_id)
	if skill.is_empty():
		return
	if int(player_unit["mp"]) < int(skill.get("mp_cost", 0)):
		_log("MP 不够！")
		AudioManager.play("menu_error")
		return
	_set_menu_enabled(false)
	_resolve_player_action(skill_id, skill)


func _resolve_player_action(skill_id: String, skill: Dictionary) -> void:
	var cost := int(skill.get("mp_cost", 0))
	if cost > 0:
		player_unit["mp"] = int(player_unit["mp"]) - cost
	var kind := String(skill.get("type", "physical"))

	if kind == "run":
		if bool(enemy_data.get("is_boss", false)):
			_log("Boss 战不能逃跑！")
			AudioManager.play("menu_error")
			_open_player_menu()  # 不消耗回合，让玩家重新选
			return
		var chance := escape_chance(int(player_unit["speed"]), int(enemy_unit["speed"]))
		if randf() <= chance:
			_log("成功逃走了！（成功率 %d%%）" % roundi(chance * 100.0))
			_show_result(false, {"escaped": true}, ["成功逃走了！", "这次不算数，下次再来。"])
			return
		_log("逃跑失败！被挡住了。（成功率 %d%%）" % roundi(chance * 100.0))
		_after_player_action()
		return
	if kind == "defend":
		_defending = true
		_log("%s 摆出防御姿态。" % player_unit["name"])
	elif kind == "heal":
		var heal := int(skill.get("power", 0))
		var before := int(player_unit["hp"])
		player_unit["hp"] = mini(before + heal, int(player_unit["max_hp"]))
		_log("%s 回复了 %d 点 HP。" % [player_unit["name"], int(player_unit["hp"]) - before])
		AudioManager.play("menu_confirm")
	else:
		if String(skill.get("element", "")) == "fire" and String(enemy_unit["name"]).contains("骷髅"):
			_log("火属性克制骷髅兵！")
		var dmg := calculate_damage(player_unit, enemy_unit, skill)
		enemy_unit["hp"] = maxi(int(enemy_unit["hp"]) - dmg, 0)
		_log("%s 对 %s 造成 %d 点伤害！" % [player_unit["name"], enemy_unit["name"], dmg])
		AudioManager.play("hit_soft")
	_after_player_action()


## 逃跑成功率：基础 50%，速度每高 1 点加 2%，限制在 20%–90%
static func escape_chance(player_speed: int, enemy_speed: int) -> float:
	return clampf(0.5 + float(player_speed - enemy_speed) * 0.02, 0.2, 0.9)


## 玩家行动完（或逃跑失败）后的公共收尾：敌人若本回合还没动就让它动
func _after_player_action() -> void:
	GameState.player["hp"] = player_unit["hp"]
	GameState.player["mp"] = player_unit["mp"]
	_refresh_bars()
	_update_info()
	if _check_end():
		return
	if not _enemy_acted:
		await _enemy_turn()
	if _check_end():
		return
	_start_turn()


## 纯函数：伤害公式 = 攻击力 × 技能倍率 × 属性克制 - 防御力，最低 1
## 属性克制：火克骷髅（element=fire 且敌人名字含"骷髅"）伤害翻倍
func calculate_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> int:
	var power := float(skill.get("power", 1.0))
	var dmg := float(attacker.get("atk", 1)) * power - float(defender.get("def", 0))
	var element := String(skill.get("element", "none"))
	if element == "fire" and String(defender.get("name", "")).contains("骷髅"):
		dmg *= 2.0
	return maxi(int(floor(dmg)), 1)


func _enemy_turn() -> void:
	phase = Phase.ENEMY_TURN
	_enemy_acted = true
	await get_tree().create_timer(0.5).timeout
	if phase == Phase.FINISHED:
		return
	var skill := DataLoader.get_skill("attack")
	var dmg := calculate_damage(enemy_unit, player_unit, skill)
	if _defending:
		dmg = maxi(roundi(dmg * 0.5), 1)
		_defending = false
	player_unit["hp"] = maxi(int(player_unit["hp"]) - dmg, 0)
	_log("%s 反击，造成 %d 点伤害！" % [enemy_unit["name"], dmg])
	AudioManager.play("hit_punch")
	_flash_hit()
	GameState.player["hp"] = player_unit["hp"]
	GameState.player["mp"] = player_unit["mp"]
	_refresh_bars()
	_update_info()


func _check_end() -> bool:
	if int(enemy_unit["hp"]) <= 0:
		_win()
		return true
	if int(player_unit["hp"]) <= 0:
		_lose()
		return true
	return false


func _win() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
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
	GameState.player["hp"] = player_unit["hp"]
	GameState.player["mp"] = player_unit["mp"]
	GameState.add_gold(int(reward["gold"]))
	var levels := GameState.add_exp(int(reward["exp"]))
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
	_log("小勇者倒下了……")
	GameState.player["hp"] = int(GameState.player["max_hp"])
	GameState.player["mp"] = int(GameState.player["max_mp"])
	_show_result(false, {}, ["小勇者倒下了……", "醒来时已在村口，体力恢复如初。"])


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


## 道具子菜单：只列出背包里数量大于 0 的治疗道具，按钮运行时生成
func _toggle_item_menu() -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	if item_menu.visible:
		_close_item_menu()
		return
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
	for child in item_menu.get_children():
		item_menu.remove_child(child)
		child.queue_free()
	for item_id in usable:
		# 循环变量被多个 lambda 共享，必须复制到每次迭代独立的局部变量
		var this_id: String = item_id
		var btn := Button.new()
		btn.text = "%s ×%d" % [DataLoader.item_name(this_id), int(GameState.inventory[this_id])]
		btn.pressed.connect(func(): on_item_used(this_id))
		item_menu.add_child(btn)
	var back := Button.new()
	back.text = "返回"
	back.pressed.connect(_close_item_menu)
	item_menu.add_child(back)
	item_menu.visible = true
	var first: Button = item_menu.get_child(0) as Button
	if first != null:
		first.grab_focus()


func _close_item_menu() -> void:
	item_menu.visible = false
	for child in item_menu.get_children():
		item_menu.remove_child(child)
		child.queue_free()


func on_item_used(item_id: String) -> void:
	if phase != Phase.PLAYER_TURN or _busy:
		return
	var item := DataLoader.get_item(item_id)
	if item.is_empty() or not GameState.consume_item(item_id, 1):
		return
	_close_item_menu()
	_set_menu_enabled(false)
	var value := int(item.get("value", 0))
	var restored := 0
	var unit := "HP"
	if String(item.get("type", "")) == "heal_mp":
		var before_mp := int(player_unit["mp"])
		player_unit["mp"] = mini(before_mp + value, int(player_unit["max_mp"]))
		restored = int(player_unit["mp"]) - before_mp
		unit = "MP"
	else:
		var before_hp := int(player_unit["hp"])
		player_unit["hp"] = mini(before_hp + value, int(player_unit["max_hp"]))
		restored = int(player_unit["hp"]) - before_hp
	_log("使用%s，回复 %d 点 %s。" % [DataLoader.item_name(item_id), restored, unit])
	AudioManager.play("menu_confirm")
	_after_player_action()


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
	hp_bar.max_value = int(player_unit.get("max_hp", 1))
	hp_bar.value = int(player_unit.get("hp", 0))
	mp_bar.max_value = int(player_unit.get("max_mp", 1))
	mp_bar.value = int(player_unit.get("mp", 0))
	enemy_hp_bar.max_value = int(enemy_unit.get("max_hp", 1))
	enemy_hp_bar.value = int(enemy_unit.get("hp", 0))


func _update_info() -> void:
	info_label.text = "%s  HP %d/%d  MP %d/%d\n%s  HP %d/%d" % [
		player_unit["name"], int(player_unit["hp"]), int(player_unit["max_hp"]),
		int(player_unit["mp"]), int(player_unit["max_mp"]),
		enemy_unit["name"], int(enemy_unit["hp"]), int(enemy_unit["max_hp"]),
	]


func _log(text: String) -> void:
	log_label.add_text(text + "\n")
