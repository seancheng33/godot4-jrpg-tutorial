extends Node
## 一次性开发脚本：生成标准 TileSet 资源与村庄/山洞两张 TileMap 地图。
## 运行方式：Godot4 --headless --path . res://tools/generate_maps.tscn --quit-after 60
## 生成后可删掉 tools/ 目录；地图本身是可手绘的标准 .tscn，不依赖本脚本。

const WIDTH := 30
const HEIGHT := 18
const TILE := 64

## 会挡路的图块（物体层），碰撞多边形向内缩 6 像素，避免贴边卡住
const SOLID := ["tree", "wall", "wall_door", "wall_window", "roof", "roof_alt",
		"cave_wall", "cave_wall_crack", "water", "sign"]
## 图块名 -> 图片路径（顺序即 source_id）
const TILE_FILES := [
	"grass", "grass_flower", "grass_tuft", "path", "path_alt",
	"tree", "wall", "wall_door", "wall_window", "roof", "roof_alt",
	"sign", "water", "bridge", "cave_entrance",
	"cave_floor", "cave_floor_alt", "cave_wall", "cave_wall_crack",
]

var _ids: Dictionary = {}
var _tile_set: TileSet


func _ready() -> void:
	_tile_set = _build_tileset()
	ResourceSaver.save(_tile_set, "res://assets/tilesets/world.tres")
	# 重新加载，让场景引用外部资源而不是把整个 TileSet 嵌进每份场景
	_tile_set = load("res://assets/tilesets/world.tres")
	_build_village()
	_build_cave()
	_build_interiors()
	print("MAPGEN DONE")
	get_tree().quit()


## 建立 TileSet：每张 64x64 图片一个 AtlasSource，物块附加碰撞多边形
func _build_tileset() -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(TILE, TILE)
	ts.add_physics_layer(0)
	ts.set_physics_layer_collision_layer(0, 2)
	ts.set_physics_layer_collision_mask(0, 0)

	for i in range(TILE_FILES.size()):
		var name: String = TILE_FILES[i]
		var path := "res://assets/images/tiles/%s.png" % name
		var tex: Texture2D = load(path)
		if tex == null:
			push_error("MAPGEN: 缺图块 %s" % path)
			continue
		var src := TileSetAtlasSource.new()
		src.texture = tex
		src.texture_region_size = Vector2i(TILE, TILE)
		src.create_tile(Vector2i.ZERO)
		var sid: int = ts.add_source(src, i)
		_ids[name] = sid
		# 必须先 add_source，TileData 才能看到 TileSet 上的物理层
		if SOLID.has(name):
			var data: TileData = src.get_tile_data(Vector2i.ZERO, 0)
			data.set_collision_polygons_count(0, 1)
			var pts := PackedVector2Array([
				Vector2(6, 6), Vector2(TILE - 6, 6),
				Vector2(TILE - 6, TILE - 6), Vector2(6, TILE - 6),
			])
			data.set_collision_polygon_points(0, 0, pts)
	return ts


func _new_tilemap() -> TileMap:
	var tm := TileMap.new()
	tm.tile_set = _tile_set
	# TileMap.new() 自带 0 号层，直接拿来当地面层，再追加一层放物体
	tm.set_layer_name(0, "Ground")
	tm.add_layer(-1)  # 1 物体（带碰撞）
	tm.set_layer_name(1, "Objects")
	return tm


func _ground(tm: TileMap, x: int, y: int, name: String) -> void:
	tm.set_cell(0, Vector2i(x, y), int(_ids[name]), Vector2i.ZERO)


func _object(tm: TileMap, x: int, y: int, name: String) -> void:
	tm.set_cell(1, Vector2i(x, y), int(_ids[name]), Vector2i.ZERO)


## 固定“伪随机”花纹，保证每次生成地图一致
func _noise(x: int, y: int) -> int:
	return (x * 37 + y * 91 + x * y * 7) % 17


func _fill_ground(tm: TileMap, base: String, alt_a: String, alt_b: String) -> void:
	for y in range(HEIGHT):
		for x in range(WIDTH):
			var n := _noise(x, y)
			var name: String = base
			if n == 0:
				name = alt_a
			elif n == 3:
				name = alt_b
			_ground(tm, x, y, name)


func _house(tm: TileMap, tx: int, ty: int) -> void:
	_object(tm, tx, ty, "roof")
	_object(tm, tx + 1, ty, "roof_alt")
	_object(tm, tx + 2, ty, "roof")
	_object(tm, tx + 3, ty, "roof_alt")
	_object(tm, tx, ty + 1, "wall")
	_object(tm, tx + 1, ty + 1, "wall_window")
	_object(tm, tx + 2, ty + 1, "wall")
	_object(tm, tx + 3, ty + 1, "wall")
	_object(tm, tx, ty + 2, "wall")
	_object(tm, tx + 1, ty + 2, "wall")
	_object(tm, tx + 2, ty + 2, "wall_door")
	_object(tm, tx + 3, ty + 2, "wall")


func _instance(path: String, pos: Vector2) -> Node2D:
	var packed: PackedScene = load(path)
	var node: Node2D = packed.instantiate()
	node.position = pos
	return node


func _npc(pos: Vector2, role: String, sprite_path: String, patrol: Array[Vector2i] = []) -> Node2D:
	var npc: Node2D = _instance("res://scenes/entities/npc.tscn", pos)
	npc.set("role", role)
	if not patrol.is_empty():
		npc.set("patrol_points", patrol)
	var sprite: Sprite2D = npc.get_node("Sprite2D")
	sprite.texture = load(sprite_path)
	return npc


func _monster(pos: Vector2, monster_id: String, key: String) -> Node2D:
	var m: Node2D = _instance("res://scenes/entities/monster.tscn", pos)
	m.set("monster_id", monster_id)
	m.set("instance_key", key)
	var data: Dictionary = DataLoader.get_monster(monster_id)
	var sprite: Sprite2D = m.get_node("Sprite2D")
	sprite.texture = load(String(data.get("overworld_sprite", "")))
	return m


func _transition(pos: Vector2, target: String, spawn: Vector2, size: Vector2i = Vector2i(1, 1), hint: String = "前往下一张地图") -> Node2D:
	var packed: PackedScene = load("res://scenes/entities/transition_point.tscn")
	var t: Node2D = packed.instantiate()
	t.position = pos
	t.set("target_scene", target)
	t.set("spawn_position", spawn)
	t.set("hint", hint)
	# 洞口画了几格，触发区就覆盖几格，避免只认其中一格
	t.set("trigger_size", size)
	return t


## 屋内场景：18×11 格，正好比一屏略高一点，相机限制由 TileMap 实际范围决定。
## 左下角门两格（wall_door 带碰撞），门前一行是回村传送点；
## 主角出生在传送点上方一格，避免落地立刻又被传回去。
func _build_interiors() -> void:
	var iw := 18
	var ih := 11
	var configs := [
		{
			"file": "house_chief", "role": "chief",
			"sprite": "res://assets/images/characters/npc_chief.png",
			"return_spawn": Vector2(7 * TILE + 32, 8 * TILE + 32),
		},
		{
			"file": "house_shop", "role": "shop",
			"sprite": "res://assets/images/characters/npc_shop.png",
			"return_spawn": Vector2(23 * TILE + 32, 8 * TILE + 32),
		},
	]
	for cfg in configs:
		var root := Node2D.new()
		root.name = String(cfg["file"])
		var tm := _new_tilemap()
		tm.name = "TileMap"
		root.add_child(tm)
		_fill_ground(tm, "path", "path_alt", "path")  # 木地板感
		for x in range(iw):
			var deco := "wall_window" if x == 4 or x == 13 else "wall"
			_object(tm, x, 0, deco)
		for y in range(1, ih - 1):
			_object(tm, 0, y, "wall")
			_object(tm, iw - 1, y, "wall")
		for x in range(iw):
			_object(tm, x, ih - 1, "wall_door" if x == 8 or x == 9 else "wall")
		root.add_child(_npc(Vector2(8 * TILE + 32, 3 * TILE + 32), String(cfg["role"]), String(cfg["sprite"])))
		root.add_child(_instance("res://scenes/entities/player.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32)))
		# 门前一行（两格宽）踩上去就回村
		root.add_child(_transition(Vector2(8 * TILE + 32, (ih - 2) * TILE + 32),
				"res://scenes/world/village.tscn", cfg["return_spawn"], Vector2i(2, 1), "回到村里"))
		_save_scene(root, "res://scenes/world/%s.tscn" % cfg["file"])


func _save_scene(root: Node2D, path: String) -> void:
	# pack 只保存 owner 指向根节点的节点，新建的节点默认 owner 为空
	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	var err := ResourceSaver.save(packed, path)
	if err != OK:
		push_error("MAPGEN: 保存 %s 失败，错误码 %d" % [path, err])


func _set_owner_recursive(node: Node, owner: Node) -> void:
	for child in node.get_children():
		if child.owner == null:
			child.owner = owner
		_set_owner_recursive(child, owner)


func _build_village() -> void:
	var root := Node2D.new()
	root.name = "Village"
	var tm := _new_tilemap()
	tm.name = "TileMap"
	root.add_child(tm)

	_fill_ground(tm, "grass", "grass_flower", "grass_tuft")
	# 纵向主路 + 横向村道
	for y in range(HEIGHT):
		_ground(tm, 14, y, "path" if y % 2 == 0 else "path_alt")
		_ground(tm, 15, y, "path_alt" if y % 2 == 0 else "path")
	for x in range(3, 27):
		_ground(tm, x, 12, "path")
		_ground(tm, x, 13, "path_alt")
	# 两栋房子
	_house(tm, 5, 4)
	_house(tm, 21, 4)
	# 水池与桥：水放物体层（带碰撞、挡人），桥格只铺地面层，保持可通行
	for y in range(15, 17):
		for x in range(3, 6):
			_ground(tm, x, y, "grass")
			if not (x == 4):
				_object(tm, x, y, "water")
	_ground(tm, 4, 15, "bridge")
	_ground(tm, 4, 16, "bridge")
	# 树木边界（顶部中间留通往山洞的口子）
	for x in range(WIDTH):
		if x != 14 and x != 15:
			_object(tm, x, 0, "tree")
	for y in range(1, HEIGHT):
		_object(tm, 0, y, "tree")
		_object(tm, 29, y, "tree")
	# 散树
	for p in [[9, 9], [10, 9], [18, 9], [19, 9], [8, 16], [24, 16], [26, 10]]:
		_object(tm, p[0], p[1], "tree")
	# 山洞入口 + 路牌
	_ground(tm, 14, 0, "cave_entrance")
	_ground(tm, 15, 0, "cave_entrance")
	_object(tm, 13, 1, "sign")

	root.add_child(_instance("res://scenes/entities/player.tscn", Vector2(14 * TILE + 32, 15 * TILE + 32)))
	# 村长和商店老板都待在屋里：门口一格就是传送点，走进门前的格子就进屋
	root.add_child(_transition(Vector2(7 * TILE + 32, 7 * TILE + 32),
			"res://scenes/world/house_chief.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32),
			Vector2i(1, 1), "进入村长家"))
	root.add_child(_transition(Vector2(23 * TILE + 32, 7 * TILE + 32),
			"res://scenes/world/house_shop.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32),
			Vector2i(1, 1), "进入商店"))
	# 村民沿横路来回溜达：路线每条都逐格相邻且无障碍，玩家靠近会自动停下
	var villager_route: Array[Vector2i] = [
		Vector2i(18, 14), Vector2i(19, 14), Vector2i(20, 14), Vector2i(21, 14),
		Vector2i(21, 13), Vector2i(20, 13), Vector2i(19, 13), Vector2i(18, 13),
	]
	root.add_child(_npc(Vector2(18 * TILE + 32, 14 * TILE + 32), "villager",
			"res://assets/images/characters/npc_villager.png", villager_route))
	# 顶部两格洞口都能进洞；触发区只覆盖洞口那一行(y=0)，别往下扩到路牌所在行
	root.add_child(_transition(Vector2(14 * TILE + 32, 0 * TILE + 32),
			"res://scenes/world/cave.tscn", Vector2(14 * TILE + 32, 15 * TILE + 32), Vector2i(2, 1)))

	_save_scene(root, "res://scenes/world/village.tscn")


func _build_cave() -> void:
	var root := Node2D.new()
	root.name = "Cave"
	var tm := _new_tilemap()
	tm.name = "TileMap"
	root.add_child(tm)

	_fill_ground(tm, "cave_floor", "cave_floor_alt", "cave_floor")
	# 洞壁边界，底部中间留出口
	for x in range(WIDTH):
		if x != 14 and x != 15:
			_object(tm, x, 0, "cave_wall")
	for y in range(1, HEIGHT):
		_object(tm, 0, y, "cave_wall")
		_object(tm, 29, y, "cave_wall")
	# 内部隔断，形成一条弯弯绕绕的通道
	for x in range(4, 12):
		_object(tm, x, 5, "cave_wall_crack")
	for x in range(17, 26):
		_object(tm, x, 5, "cave_wall")
	for y in range(8, 14):
		_object(tm, 20, y, "cave_wall")
	for x in range(7, 14):
		_object(tm, x, 10, "cave_wall_crack")

	root.add_child(_instance("res://scenes/entities/player.tscn", Vector2(14 * TILE + 32, 15 * TILE + 32)))
	root.add_child(_monster(Vector2(9 * TILE + 32, 3 * TILE + 32), "slime", "cave_slime_1"))
	root.add_child(_monster(Vector2(23 * TILE + 32, 3 * TILE + 32), "bat", "cave_bat_1"))
	root.add_child(_monster(Vector2(8 * TILE + 32, 8 * TILE + 32), "slime", "cave_slime_2"))
	root.add_child(_monster(Vector2(16 * TILE + 32, 7 * TILE + 32), "bat", "cave_bat_2"))
	root.add_child(_monster(Vector2(11 * TILE + 32, 13 * TILE + 32), "skeleton", "cave_skeleton_1"))
	root.add_child(_monster(Vector2(24 * TILE + 32, 13 * TILE + 32), "stone_guardian", "cave_boss"))
	# 洞底出口同样覆盖两格，走到 (14,16) 或 (15,16) 都能回村
	root.add_child(_transition(Vector2(14 * TILE + 32, 16 * TILE + 32),
			"res://scenes/world/village.tscn", Vector2(14 * TILE + 32, 2 * TILE + 32), Vector2i(2, 1)))

	_save_scene(root, "res://scenes/world/cave.tscn")
