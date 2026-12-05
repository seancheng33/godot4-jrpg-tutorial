extends Control
## 战斗场景：回合制核心循环。
##
## 三段状态机：PLAYER_TURN（等玩家选指令）→ RESOLVE（执行动作与结算）→ ENEMY_TURN（敌方行动）
## 回合结束后回到 PLAYER_TURN，直到一方倒下。
##
## 速度决定先后手：speed 高的先动（教程第 21 篇的重点）。

enum Phase { PLAYER_TURN, RESOLVE, ENEMY_TURN, FINISHED }

## 战斗单位结构：name/hp/max_hp/mp/max_mp/atk/def/speed/is_player/skill
var player_unit: Dictionary = {}
var enemy_unit: Dictionary = {}
var enemy_data: Dictionary = {}
var phase: Phase = Phase.PLAYER_TURN
var _monster_id: String = ""
var _defending := false
var _busy := false

@onready var enemy_sprite: Sprite2D = $BattleLayer/EnemySprite
@onready var hero_sprite: Sprite2D = $BattleLayer/HeroSprite
@onready var hp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/HpBar
@onready var mp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/MpBar
@onready var enemy_hp_bar: ProgressBar = $Panel/Margin/Rows/BarsRow/EnemyHpBar
@onready var info_label: Label = $Panel/Margin/Rows/InfoLabel
@onready var log_label: RichTextLabel = $Panel/Margin/Rows/LogLabel
@onready var command_menu: HBoxContainer = $Panel/Margin/Rows/CommandMenu


func _ready() -> void:
	_monster_id = GameState.current_monster_id
	if _monster_id.is_empty():
		_monster_id = "slime"  # 单独测试战斗场景时的兜底
	enemy_data = DataLoader.get_monster(_monster_id)
	if enemy_data.is_empty():
		push_error("Battle: 未知怪物 id %s" % _monster_id)
		_finish(false, {})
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


func _setup_ui() -> void:
	enemy_sprite.texture = load(String(enemy_data.get("battle_sprite", "")))
	hero_sprite.texture = load("res://assets/images/characters/hero.png")
	# 主角行走图是 3×4，这里只显示朝下的第 0 帧
	var atlas := AtlasTexture.new()
	atlas.atlas = hero_sprite.texture
	atlas.region = Rect2(0, 0, 64, 64)
	hero_sprite.texture = atlas
	_refresh_bars()
	_update_info()


func _start_turn() -> void:
	if _check_end():
		return
	_defending = false
	phase = Phase.PLAYER_TURN
	_set_menu_enabled(true)
	_log("—— 第 %d 回合 ——" % (_turn_count()))
	_update_info()


func _turn_count() -> int:
	var n := int(get_meta("turn_count", 0)) + 1
	set_meta("turn_count", n)
	return n


func _set_menu_enabled(enabled: bool) -> void:
	command_menu.visible = enabled
	_busy = not enabled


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
		else:
			_log("成功逃走了！")
			_finish(false, {"escaped": true})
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
	_refresh_bars()
	_update_info()

	if _check_end():
		return
	_enemy_turn()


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
	await get_tree().create_timer(0.5).timeout
	if phase == Phase.FINISHED:
		return
	# 敌人用最基础的攻击技能
	var skill := DataLoader.get_skill("attack")
	var dmg := calculate_damage(enemy_unit, player_unit, skill)
	if _defending:
		dmg = maxi(roundi(dmg * 0.5), 1)
		_defending = false
	player_unit["hp"] = maxi(int(player_unit["hp"]) - dmg, 0)
	_log("%s 反击，造成 %d 点伤害！" % [enemy_unit["name"], dmg])
	AudioManager.play("hit_punch")
	_refresh_bars()
	_update_info()

	if _check_end():
		return
	# 把玩家数值同步回 GameState（战斗中的消耗要保留）
	GameState.player["hp"] = player_unit["hp"]
	GameState.player["mp"] = player_unit["mp"]
	_start_turn()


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
	var reward := {
		"exp": int(enemy_data.get("exp", 0)),
		"gold": int(enemy_data.get("gold", 0)),
	}
	# 掉落判定
	var drop := String(enemy_data.get("drop", ""))
	var rate := float(enemy_data.get("drop_rate", 0.0))
	if drop != "" and randf() <= rate:
		reward["drop"] = drop
	# 同步玩家数值与奖励
	GameState.player["hp"] = player_unit["hp"]
	GameState.player["mp"] = player_unit["mp"]
	GameState.add_gold(int(reward["gold"]))
	var levels := GameState.add_exp(int(reward["exp"]))
	if levels > 0:
		AudioManager.play("levelup")
	if reward.has("drop"):
		GameState.add_item(drop)
	_log("获得 %d 经验、%d 金币！" % [reward["exp"], reward["gold"]])
	await get_tree().create_timer(1.2).timeout
	EventBus.battle_finished.emit(true, reward)


func _lose() -> void:
	phase = Phase.FINISHED
	_set_menu_enabled(false)
	_log("小勇者倒下了……")
	GameState.player["hp"] = int(GameState.player["max_hp"])
	GameState.player["mp"] = int(GameState.player["max_mp"])
	await get_tree().create_timer(1.2).timeout
	EventBus.battle_finished.emit(false, {})


func _finish(victory: bool, reward: Dictionary) -> void:
	phase = Phase.FINISHED
	EventBus.battle_finished.emit(victory, reward)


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
