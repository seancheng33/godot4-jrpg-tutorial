extends Node2D
## 主控制器：常驻不销毁，负责在地图和战斗之间切换子场景。
##
## 关键设计：不能用 get_tree().change_scene_to_file() 切场景——
## 那会销毁整个场景树，包括这个 main 节点自己，信号监听就断了。
## 正确做法是保留 main，只替换 SceneHost 下面的子场景。

const VILLAGE_SCENE := "res://scenes/world/village.tscn"
const BATTLE_SCENE := "res://scenes/battle/battle.tscn"
## 死亡复活点：村里旅馆的床边，醒来就能找老板休息
const RESPAWN_SCENE := "res://scenes/world/house_inn.tscn"
const RESPAWN_POSITION := Vector2(3 * 64 + 32, 5 * 64 + 32)

@onready var scene_host: Node2D = $SceneHost

var _current_field: String = VILLAGE_SCENE


func _ready() -> void:
	EventBus.battle_requested.connect(_on_battle_requested)
	EventBus.battle_finished.connect(_on_battle_finished)
	EventBus.scene_change_requested.connect(_on_scene_change_requested)
	EventBus.quest_changed.connect(_on_quest_changed)
	# 标题画面已经把存档恢复进 GameState，这里从存档记录的地图开局；
	# 新游戏时 current_scene 就是村庄，逻辑一致。
	var start_scene := GameState.current_scene
	if start_scene.is_empty() or start_scene == BATTLE_SCENE or not ResourceLoader.exists(start_scene):
		start_scene = VILLAGE_SCENE
	_swap_scene(start_scene, GameState.return_position)


func _on_battle_requested(monster_id: String) -> void:
	GameState.current_monster_id = monster_id
	# 记住战斗前的地图和主角落点，打完原样放回去
	_current_field = GameState.current_scene
	var player := _find_player()
	if player != null:
		GameState.return_position = player.global_position
	_swap_scene(BATTLE_SCENE)


func _on_battle_finished(victory: bool, reward: Dictionary) -> void:
	GameState.current_monster_id = ""
	if victory and GameState.current_monster_key != "":
		GameState.mark_monster_defeated(
			GameState.current_monster_key,
			GameState.current_monster_respawnable,
			GameState.current_monster_cell)
	# 战败由战斗场景的 defeat 旗标判定；hp<=0 只是给旧调用方的兜底。
	# 战斗里 _lose() 会先把 HP 回满，所以不能只看 HP。
	var died := not victory and (bool(reward.get("defeat", false)) or int(GameState.player["hp"]) <= 0)
	GameState.current_monster_key = ""
	GameState.current_monster_cell = Vector2i.ZERO
	GameState.current_monster_respawnable = true
	GameState.set_state(GameState.State.EXPLORE)
	if died:
		# 战败：回村复活。这里再兜底恢复一次 HP/MP，
		# 不依赖战斗场景是否写过结算，金币不扣（新手友好）。
		GameState.restore_party_full()  # 同伴一起在旅馆醒来，不能只回主角的血
		GameState.flags["inn_checkpoint"] = true
		EventBus.transition_fade.emit(true)
		await get_tree().create_timer(0.35).timeout
		_swap_scene(RESPAWN_SCENE, RESPAWN_POSITION)
		EventBus.transition_fade.emit(false)
		EventBus.toast.emit("眼前一黑……醒来时已躺在村里的旅馆。")
		return
	# 不要用 GameState.current_scene：换进战斗时它已被改成战斗场景路径。
	# 用进战斗前记下的 _current_field。
	_swap_scene(_current_field, GameState.return_position)
	if victory:
		SaveSystem.save_auto()


## 传送点请求换地图：目标场景 + 主角落点
func _on_scene_change_requested(path: String, spawn: Vector2) -> void:
	EventBus.transition_fade.emit(true)
	await get_tree().create_timer(0.35).timeout
	_swap_scene(path, spawn)
	SaveSystem.save_auto()
	EventBus.transition_fade.emit(false)


## 任务完成等关键剧情节点也写一次自动存档
func _on_quest_changed(_quest_id: String, new_state: int) -> void:
	if new_state == 2 and GameState.is_explore():
		SaveSystem.save_auto()


## 换掉当前子场景。旧场景先从树上摘下再释放，避免残留一帧。
## spawn 非零时把新场景里的主角放到指定落点。
func _swap_scene(path: String, spawn: Vector2 = Vector2.ZERO) -> void:
	for child in scene_host.get_children():
		scene_host.remove_child(child)
		child.queue_free()
	var packed: PackedScene = load(path)
	if packed == null:
		push_error("Main: 无法加载场景 %s" % path)
		return
	var instance := packed.instantiate()
	scene_host.add_child(instance)
	GameState.current_scene = path
	# BGM 跟着场景走：战斗一首、山洞一首、村庄和房子一首
	if path == BATTLE_SCENE:
		AudioManager.play_bgm("battle")
	elif path.contains("cave"):
		AudioManager.play_bgm("cave")
	else:
		AudioManager.play_bgm("village")
	if spawn != Vector2.ZERO:
		var player := _find_player()
		if player != null:
			# 用 teleport 而不是直接赋值：格子移动下必须吸附到格中心
			if player.has_method("teleport"):
				player.call("teleport", spawn)
			else:
				player.global_position = spawn
			# 相机立刻跟上，避免从旧位置平滑飞过来
			var cam := player.get_node_or_null("Camera2D") as Camera2D
			if cam != null:
				cam.reset_smoothing()


func _find_player() -> Node2D:
	var nodes := get_tree().get_nodes_in_group("player")
	if nodes.is_empty():
		return null
	return nodes[0] as Node2D
