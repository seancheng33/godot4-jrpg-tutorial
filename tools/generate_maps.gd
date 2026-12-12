extends Node
## 一次性开发脚本：生成标准 TileSet 资源与村庄/山洞两张 TileMap 地图。
## 运行方式：Godot4 --headless --path . res://tools/generate_maps.tscn --quit-after 60
## 生成后可删掉 tools/ 目录；地图本身是可手绘的标准 .tscn，不依赖本脚本。

const WIDTH := 30
const HEIGHT := 18
const TILE := 64

## 会挡路的图块（物体层），碰撞多边形向内缩 6 像素，避免贴边卡住。
## wall_door 不挡：门格要走上去触发进屋传送点。
const SOLID := ["tree", "wall", "wall_window", "roof", "roof_alt",
		"cave_wall", "cave_wall_crack", "cave_wall_b2", "cave_wall_b2_crack",
		"water", "sign", "table", "chair", "shelf", "barrel", "pot", "bed"]
## 图块名 -> 图片路径（顺序即 source_id）
const TILE_FILES := [
	"grass", "grass_flower", "grass_tuft", "path", "path_alt",
	"tree", "wall", "wall_door", "wall_window", "roof", "roof_alt",
	"sign", "water", "bridge", "cave_entrance",
	"cave_floor", "cave_floor_alt", "cave_wall", "cave_wall_crack",
	"table", "chair", "shelf", "barrel", "pot",
	"stairs_down", "stairs_up",
	"bed",
	# 追加图块：二层专用橙棕岩壁与深绿石板，放末尾保证已有 source_id 不变
	"cave_wall_b2", "cave_wall_b2_crack", "cave_floor_b2",
	# D4 迷宫机关：可踩的符文石板（非 solid），同样只追加
	"rune_switch",
	# 大地图专用村落缩影：四格拼成一片村庄，不复用室内的房子图块；只追加保 id 稳定
	"village_0", "village_1", "village_2", "village_3",
]

var _ids: Dictionary = {}
var _tile_set: TileSet


func _ready() -> void:
	_tile_set = _build_tileset()
	ResourceSaver.save(_tile_set, "res://assets/tilesets/world.tres")
	# 重新加载，让场景引用外部资源而不是把整个 TileSet 嵌进每份场景
	_tile_set = load("res://assets/tilesets/world.tres")
	_build_world_map()
	_build_village()
	_build_cave()
	_build_cave_b2()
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


## 外墙装饰图标（不占碰撞，叠在墙格上）：给建筑一眼可辨的用途标识。
func _decal(root: Node2D, cell: Vector2i, tex_path: String) -> void:
	var s := Sprite2D.new()
	s.name = "Decal_%d_%d" % [cell.x, cell.y]
	s.texture = load(tex_path)
	s.position = Vector2(cell.x * TILE + 32, cell.y * TILE + 32)
	s.z_index = 2
	root.add_child(s)


## 大地图村庄缩影：四格拼成一片村落，放在地面层（不挡路），传送点在它上方。
## 与 _house 的室内建筑外观区分开——大地图远景该显示村落整体，不是一栋房子的屋顶。
func _village_marker(tm: TileMap, tx: int, ty: int) -> void:
	_ground(tm, tx, ty, "village_0")
	_ground(tm, tx + 1, ty, "village_1")
	_ground(tm, tx, ty + 1, "village_2")
	_ground(tm, tx + 1, ty + 1, "village_3")


## 固定“伪随机”花纹，保证每次生成地图一致
func _noise(x: int, y: int) -> int:
	return (x * 37 + y * 91 + x * y * 7) % 17


func _fill_ground(tm: TileMap, base: String, alt_a: String, alt_b: String, w: int = WIDTH, h: int = HEIGHT) -> void:
	for y in range(h):
		for x in range(w):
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
	npc.set("sprite_texture", load(sprite_path))
	if not patrol.is_empty():
		npc.set("patrol_points", patrol)
	return npc


func _monster(pos: Vector2, monster_id: String, key: String, patrol: Array[Vector2i] = [], respawn: float = -1.0) -> Node2D:
	var m: Node2D = _instance("res://scenes/entities/monster.tscn", pos)
	m.set("monster_id", monster_id)
	m.set("instance_key", key)
	# 贴图走根节点导出属性，pack 才能把覆盖写进生成的 .tscn
	var data: Dictionary = DataLoader.get_monster(monster_id)
	m.set("sprite_texture", load(String(data.get("overworld_sprite", ""))))
	if not patrol.is_empty():
		m.set("patrol_points", patrol)
	if respawn >= 0.0:
		m.set("respawn_sec", respawn)
	return m


func _transition(pos: Vector2, target: String, spawn: Vector2, size: Vector2i = Vector2i(1, 1), hint: String = "前往下一张地图", confirm: bool = false) -> Node2D:
	var packed: PackedScene = load("res://scenes/entities/transition_point.tscn")
	var t: Node2D = packed.instantiate()
	t.position = pos
	t.set("target_scene", target)
	t.set("spawn_position", spawn)
	t.set("hint", hint)
	# 洞口画了几格，触发区就覆盖几格，避免只认其中一格
	t.set("trigger_size", size)
	# 跨图洞口/楼梯要确认；屋门保持踩上即进
	t.set("confirm_required", confirm)
	return t


## 屋内场景：默认 18×11（比一屏略高一点），新商店 12×8（比一屏小，
## 相机会把小地图居中显示，四周留黑边——允许室内小于窗口）。
## 左下角门两格（wall_door 带碰撞），门前一行是回村传送点；
## 主角出生在传送点上方一格，避免落地立刻又被传回去。
func _build_interiors() -> void:
	var configs := [
		{
			"file": "house_chief", "role": "chief",
			"sprite": "res://assets/images/characters/npc_chief.png",
			"return_spawn": Vector2(7 * TILE + 32, 7 * TILE + 32),
			"furniture": [
				["shelf", 3, 1], ["shelf", 4, 1], ["barrel", 14, 1], ["barrel", 15, 1],
				["table", 6, 4], ["chair", 5, 4], ["chair", 7, 4],
				["pot", 2, 8], ["pot", 15, 8],
			],
		},
		{
			"file": "house_shop", "role": "shop", "shop_id": "shop_item",
			"sprite": "res://assets/images/characters/npc_shop.png",
			"return_spawn": Vector2(23 * TILE + 32, 7 * TILE + 32),
			"furniture": [
				["table", 6, 4], ["table", 7, 4], ["table", 8, 4], ["table", 9, 4],
				["chair", 7, 5], ["chair", 9, 5],
				["shelf", 13, 1], ["shelf", 14, 1], ["barrel", 2, 1],
				["pot", 15, 8], ["barrel", 15, 6],
			],
		},
		{
			"file": "house_inn", "role": "inn",
			"sprite": "res://assets/images/characters/npc_innkeeper.png",
			"return_spawn": Vector2(7 * TILE + 32, 12 * TILE + 32),
			"npc_pos": Vector2(12 * TILE + 32, 3 * TILE + 32),
			"furniture": [
				["bed", 3, 2], ["bed", 5, 2], ["bed", 7, 2],
				["shelf", 14, 1], ["barrel", 15, 5], ["pot", 2, 8],
				["table", 14, 7], ["chair", 13, 7], ["chair", 15, 7],
			],
		},
		# 三家新商店：武器/防具/魔法。12×8 的小地图，演示室内可以小于窗口。
		{
			"file": "house_weapon", "role": "shop", "shop_id": "shop_weapon",
			"iw": 12, "ih": 8,
			"spawn": Vector2(5 * TILE + 32, 5 * TILE + 32),
			"npc_pos": Vector2(6 * TILE + 32, 3 * TILE + 32),
			"sprite": "res://assets/images/characters/npc_shop.png",
			"return_spawn": Vector2(22 * TILE + 32, 12 * TILE + 32),
			"furniture": [
				["table", 5, 4], ["table", 6, 4], ["table", 7, 4],
				["chair", 4, 5], ["chair", 8, 5],
				["shelf", 2, 1], ["shelf", 9, 1], ["barrel", 10, 6], ["pot", 1, 6],
			],
		},
		{
			"file": "house_armor", "role": "shop", "shop_id": "shop_armor",
			"iw": 12, "ih": 8,
			"spawn": Vector2(5 * TILE + 32, 5 * TILE + 32),
			"npc_pos": Vector2(6 * TILE + 32, 3 * TILE + 32),
			"sprite": "res://assets/images/characters/npc_shop.png",
			"return_spawn": Vector2(27 * TILE + 32, 12 * TILE + 32),
			"furniture": [
				["table", 5, 4], ["table", 6, 4], ["table", 7, 4],
				["chair", 4, 5], ["chair", 8, 5],
				["shelf", 2, 1], ["shelf", 9, 1], ["barrel", 10, 6], ["pot", 1, 6],
			],
		},
		{
			"file": "house_magic", "role": "shop", "shop_id": "shop_magic",
			"iw": 12, "ih": 8,
			"spawn": Vector2(5 * TILE + 32, 5 * TILE + 32),
			"npc_pos": Vector2(6 * TILE + 32, 3 * TILE + 32),
			"sprite": "res://assets/images/characters/npc_shop.png",
			"return_spawn": Vector2(3 * TILE + 32, 12 * TILE + 32),
			"furniture": [
				["table", 5, 4], ["table", 6, 4], ["table", 7, 4],
				["chair", 4, 5], ["chair", 8, 5],
				["shelf", 2, 1], ["shelf", 9, 1], ["barrel", 10, 6], ["pot", 1, 6],
			],
		},
	]
	for cfg in configs:
		var iw: int = cfg.get("iw", 18)
		var ih: int = cfg.get("ih", 11)
		var root := Node2D.new()
		root.name = String(cfg["file"])
		var tm := _new_tilemap()
		tm.name = "TileMap"
		root.add_child(tm)
		_fill_ground(tm, "path", "path_alt", "path", iw, ih)  # 木地板感，只铺到墙内
		for x in range(iw):
			var deco := "wall_window" if x == 4 or x == iw - 5 else "wall"
			_object(tm, x, 0, deco)
		for y in range(1, ih - 1):
			_object(tm, 0, y, "wall")
			_object(tm, iw - 1, y, "wall")
		for x in range(iw):
			var door_x := int(iw / 2.0) - 1  # 门两格居中
			_object(tm, x, ih - 1, "wall_door" if x == door_x or x == door_x + 1 else "wall")
		for f in cfg["furniture"]:
			_object(tm, int(f[1]), int(f[2]), String(f[0]))
		var npc_pos: Vector2 = cfg.get("npc_pos", Vector2(8 * TILE + 32, 3 * TILE + 32))
		var npc := _npc(npc_pos, String(cfg["role"]), String(cfg["sprite"]))
		if cfg.has("shop_id"):
			npc.set("shop_id", String(cfg["shop_id"]))
		root.add_child(npc)
		var spawn: Vector2 = cfg.get("spawn", Vector2(8 * TILE + 32, 8 * TILE + 32))
		root.add_child(_instance("res://scenes/entities/player.tscn", spawn))
		# 传送点就在门上：踩到门格（两格宽）触发回村
		var door_center_x := (iw / 2.0 - 0.5) * TILE  # 门两格的中缝
		root.add_child(_transition(Vector2(door_center_x, (ih - 1) * TILE + 32),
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


## D2 简化大地图：村庄南口与山洞口两大出入口，北边关隘仍剧情锁住。
## 大地图本身不放复杂迷宫，只承担“连接两张小地图”的传统 JRPG 枢纽作用。
func _build_world_map() -> void:
	var root := Node2D.new()
	root.name = "WorldMap"
	var tm := _new_tilemap()
	tm.name = "TileMap"
	root.add_child(tm)

	_fill_ground(tm, "grass", "grass_flower", "grass_tuft")
	# 四周边界：南边留 (14,17) 一个缺口通村庄
	for x in range(WIDTH):
		_object(tm, x, 0, "tree")
		_object(tm, x, HEIGHT - 1, "tree")
	for y in range(1, HEIGHT - 1):
		_object(tm, 0, y, "tree")
		_object(tm, WIDTH - 1, y, "tree")
	tm.set_cell(1, Vector2i(14, HEIGHT - 1), -1)
	# 北边关隘：一整排树墙只留 (14,2)，守卫站在缺口处，后面章节再开放
	for x in range(WIDTH):
		if x != 14:
			_object(tm, x, 2, "tree")

	# 村庄缩影：2×2 村落图形，右下角那格 (13,14) 正是回村传送点
	_village_marker(tm, 12, 13)
	for x in range(13, 23):
		_ground(tm, x, 15, "path" if x % 2 == 0 else "path_alt")
	for y in range(5, 16):
		_ground(tm, 21, y, "path" if y % 2 == 0 else "path_alt")
		_ground(tm, 22, y, "path_alt" if y % 2 == 0 else "path")
	_ground(tm, 14, 15, "path")
	_ground(tm, 14, 16, "path")
	_ground(tm, 14, 17, "path")
	for x in range(21, 24):
		_ground(tm, x, 5, "path")
	_ground(tm, 22, 5, "cave_entrance")
	_ground(tm, 23, 5, "cave_entrance")
	_object(tm, 15, 15, "sign")
	_object(tm, 20, 6, "sign")

	root.add_child(_instance("res://scenes/entities/player.tscn",
			Vector2(14 * TILE + 32, 16 * TILE + 32)))
	root.add_child(_transition(Vector2(13 * TILE + 32, 14 * TILE + 32),
			"res://scenes/world/village.tscn", Vector2(21 * TILE + 32, 16 * TILE + 32),
			Vector2i(1, 1), "回村庄", true))
	root.add_child(_transition(Vector2(14 * TILE + 32, 17 * TILE + 32),
			"res://scenes/world/village.tscn", Vector2(21 * TILE + 32, 16 * TILE + 32),
			Vector2i(1, 1), "回村庄", true))
	root.add_child(_transition(Vector2(22 * TILE + 32, 5 * TILE + 32),
			"res://scenes/world/cave.tscn", Vector2(14 * TILE + 32, 2 * TILE + 32),
			Vector2i(2, 1), "进入山洞", true))

	var north_guard := _npc(Vector2(14 * TILE + 32, 2 * TILE + 32), "guard",
			"res://assets/images/characters/npc_guard.png")
	north_guard.set("dialogue_id", "north_guard")
	root.add_child(north_guard)
	var guide := _npc_guard(Vector2(17 * TILE + 32, 14 * TILE + 32), "world_guard")
	root.add_child(guide)
	root.add_child(_monster(Vector2(18 * TILE + 32, 10 * TILE + 32), "slime", "world_slime_1", [
		Vector2i(18, 10), Vector2i(19, 10), Vector2i(20, 10), Vector2i(19, 10),
	], 60.0))

	# 野外点缀：左上角的树丛 + 小水塘，缓解大地图空旷感。都不碰主通路。
	for cell in [Vector2i(5, 5), Vector2i(6, 5), Vector2i(7, 5), Vector2i(5, 6),
			Vector2i(8, 6), Vector2i(6, 8), Vector2i(9, 8)]:
		_object(tm, cell.x, cell.y, "tree")
	for cell in [Vector2i(7, 7), Vector2i(8, 7), Vector2i(7, 8), Vector2i(8, 8)]:
		_ground(tm, cell.x, cell.y, "water")
	# 中部空地的两个村民和一块路牌，走动范围各留一格，不挡路
	var villager_a := _npc(Vector2(9 * TILE + 32, 12 * TILE + 32), "villager",
			"res://assets/images/characters/npc_villager.png")
	root.add_child(villager_a)
	var villager_b := _npc(Vector2(6 * TILE + 32, 11 * TILE + 32), "villager",
			"res://assets/images/characters/npc_shop.png")
	root.add_child(villager_b)
	_object(tm, 11, 12, "sign")

	_save_scene(root, "res://scenes/world/world_map.tscn")


## 大地图指路守卫：复用 guard 贴图，但用自定义对话 id
func _npc_guard(pos: Vector2, dialogue_id: String) -> Node2D:
	var npc := _npc(pos, "guard", "res://assets/images/characters/npc_guard.png")
	npc.set("dialogue_id", dialogue_id)
	return npc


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
	# 六栋房子：村长家、道具店、旅馆，武器店/防具店在村道下方一排，魔法店在左下角
	_house(tm, 5, 4)
	_house(tm, 21, 4)
	_house(tm, 5, 9)
	_house(tm, 20, 9)   # 武器店，门 (22,11)
	_house(tm, 25, 9)   # 防具店，门 (27,11)
	_house(tm, 1, 9)    # 魔法店，门 (3,11)
	# 水池与桥：水放物体层（带碰撞、挡人），桥格只铺地面层，保持可通行
	for y in range(15, 17):
		for x in range(3, 6):
			_ground(tm, x, y, "grass")
			if not (x == 4):
				_object(tm, x, y, "water")
	_ground(tm, 4, 15, "bridge")
	_ground(tm, 4, 16, "bridge")
	# 树木边界：顶部整行封死——村里的山洞入口已去掉，去山洞要走大地图
	for x in range(WIDTH):
		_object(tm, x, 0, "tree")
	for y in range(1, HEIGHT):
		_object(tm, 0, y, "tree")
		_object(tm, 29, y, "tree")
	for x in range(1, WIDTH - 1):
		# 底部留 (21,17) 一格当大地图出口（暂由守卫把守，不放传送点）
		if x != 21:
			_object(tm, x, HEIGHT - 1, "tree")
	# 出口小路：从村道往下一路通到树线缺口，让"这是出口"一眼可见
	for y in range(13, HEIGHT):
		_ground(tm, 21, y, "path" if y % 2 == 0 else "path_alt")
	# 散树：避开新商店的位置（防具店占 25-28,9-11）
	for p in [[9, 9], [10, 9], [18, 9], [19, 9], [8, 16], [24, 16], [26, 13]]:
		_object(tm, p[0], p[1], "tree")
	# 村内不再放山洞入口：进山洞统一从大地图东北口走；保留武器店门口路牌
	_object(tm, 24, 7, "sign")
	# 外墙用途图标：旅馆挂 INN 木牌（门右侧），道具店挂道具袋，三家新店各挂自己的招牌
	_decal(root, Vector2i(8, 11), "res://assets/images/ui/sign_inn.png")
	_decal(root, Vector2i(24, 6), "res://assets/images/ui/sign_item.png")
	_decal(root, Vector2i(23, 11), "res://assets/images/ui/sign_weapon.png")
	_decal(root, Vector2i(28, 11), "res://assets/images/ui/sign_armor.png")
	_decal(root, Vector2i(4, 11), "res://assets/images/ui/sign_magic.png")

	root.add_child(_instance("res://scenes/entities/player.tscn", Vector2(14 * TILE + 32, 15 * TILE + 32)))
	# 传送点在门上：村长家门格 (7,6)，商店门格 (23,6)，踩上门格才进屋
	root.add_child(_transition(Vector2(7 * TILE + 32, 6 * TILE + 32),
			"res://scenes/world/house_chief.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32),
			Vector2i(1, 1), "进入村长家"))
	root.add_child(_transition(Vector2(23 * TILE + 32, 6 * TILE + 32),
			"res://scenes/world/house_shop.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32),
			Vector2i(1, 1), "进入商店"))
	root.add_child(_transition(Vector2(7 * TILE + 32, 11 * TILE + 32),
			"res://scenes/world/house_inn.tscn", Vector2(8 * TILE + 32, 8 * TILE + 32),
			Vector2i(1, 1), "进入旅馆"))
	# 三家新商店的门：踩上门格进店，各自的店内是 12×8 小地图
	root.add_child(_transition(Vector2(22 * TILE + 32, 11 * TILE + 32),
			"res://scenes/world/house_weapon.tscn", Vector2(5 * TILE + 32, 5 * TILE + 32),
			Vector2i(1, 1), "进入武器店"))
	root.add_child(_transition(Vector2(27 * TILE + 32, 11 * TILE + 32),
			"res://scenes/world/house_armor.tscn", Vector2(5 * TILE + 32, 5 * TILE + 32),
			Vector2i(1, 1), "进入防具店"))
	root.add_child(_transition(Vector2(3 * TILE + 32, 11 * TILE + 32),
			"res://scenes/world/house_magic.tscn", Vector2(5 * TILE + 32, 5 * TILE + 32),
			Vector2i(1, 1), "进入魔法店"))
	# 村民沿横路来回溜达：路线每条都逐格相邻且无障碍，玩家靠近会自动停下
	var villager_route: Array[Vector2i] = [
		Vector2i(18, 14), Vector2i(19, 14), Vector2i(20, 14), Vector2i(21, 14),
		Vector2i(21, 13), Vector2i(20, 13), Vector2i(19, 13), Vector2i(18, 13),
	]
	root.add_child(_npc(Vector2(18 * TILE + 32, 14 * TILE + 32), "villager",
			"res://assets/images/characters/npc_villager.png", villager_route))
	# 大地图出口守卫改成指路 NPC：挪到出口旁边，不再堵住唯一通道。
	# 出口本体是下方树线缺口 (21,17)，踩上后弹确认框去大地图。
	var gate_guide := _npc(Vector2(20 * TILE + 32, 16 * TILE + 32), "guard",
			"res://assets/images/characters/npc_guard.png")
	gate_guide.set("dialogue_id", "gate_guard")
	root.add_child(gate_guide)
	root.add_child(_transition(Vector2(21 * TILE + 32, 17 * TILE + 32),
			"res://scenes/world/world_map.tscn", Vector2(14 * TILE + 32, 16 * TILE + 32),
			Vector2i(1, 1), "前往大地图", true))
	_object(tm, 22, 15, "sign")
	# 可招募同伴：站在村道下方草地，对话后加入队伍
	var companion := _npc(Vector2(11 * TILE + 32, 14 * TILE + 32), "companion",
			"res://assets/images/characters/companion_ling.png")
	companion.set("dialogue_id", "companion_join")
	root.add_child(companion)
	_save_scene(root, "res://scenes/world/village.tscn")


func _build_cave() -> void:
	var root := Node2D.new()
	root.name = "Cave"
	var tm := _new_tilemap()
	tm.name = "TileMap"
	root.add_child(tm)

	_fill_ground(tm, "cave_floor", "cave_floor_alt", "cave_floor")
	# 洞壁边界，顶部中间留出口；底部整行补全（原来下面能走出地图）
	for x in range(WIDTH):
		if x != 14 and x != 15:
			_object(tm, x, 0, "cave_wall")
		_object(tm, x, HEIGHT - 1, "cave_wall")
	for y in range(1, HEIGHT - 1):
		_object(tm, 0, y, "cave_wall")
		_object(tm, 29, y, "cave_wall")
	# 三种出口用三种图块：黑色洞口=回村，青色下楼梯=下一层（二层再换白色上楼梯）
	_ground(tm, 14, 0, "cave_entrance")
	_ground(tm, 15, 0, "cave_entrance")
	# 一层下方不再放回村传送点：回村只能从顶部洞口走
	_ground(tm, 26, 16, "stairs_down")
	_ground(tm, 27, 16, "stairs_down")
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
	# 巡逻路线都挑过：同一行/列逐格相邻，且不踩隔断墙（y=5、y=10、x=20）
	root.add_child(_monster(Vector2(9 * TILE + 32, 3 * TILE + 32), "slime", "cave_slime_1",
			[Vector2i(9, 3), Vector2i(10, 3), Vector2i(11, 3)], 60.0))
	root.add_child(_monster(Vector2(23 * TILE + 32, 3 * TILE + 32), "bat", "cave_bat_1",
			[Vector2i(23, 3), Vector2i(24, 3), Vector2i(25, 3)], 60.0))
	root.add_child(_monster(Vector2(8 * TILE + 32, 8 * TILE + 32), "slime", "cave_slime_2",
			[Vector2i(8, 8), Vector2i(8, 7), Vector2i(8, 6)], 60.0))
	root.add_child(_monster(Vector2(16 * TILE + 32, 7 * TILE + 32), "bat", "cave_bat_2",
			[Vector2i(16, 7), Vector2i(16, 6), Vector2i(15, 6)], 60.0))
	# 骷髅精英怪：不巡逻守路口，60 秒刷新；Boss 由宝箱封印控制，不刷新
	root.add_child(_monster(Vector2(11 * TILE + 32, 13 * TILE + 32), "skeleton", "cave_skeleton_1",
			[], 60.0))
	# 下行楼梯（右下角）：踩上去去第二层
	root.add_child(_transition(Vector2(26 * TILE + 32, 16 * TILE + 32),
			"res://scenes/world/cave_b2.tscn", Vector2(14 * TILE + 32, 2 * TILE + 32),
			Vector2i(2, 1), "下到山洞二层", true))
	# 出洞先回到大地图山洞口，再由玩家决定去村里还是继续探索；
	# 这样大地图真正成为村庄与山洞之间的枢纽。
	root.add_child(_transition(Vector2(14 * TILE + 32, 0 * TILE + 32),
			"res://scenes/world/world_map.tscn", Vector2(22 * TILE + 32, 6 * TILE + 32),
			Vector2i(2, 1), "回到大地图", true))

	_save_scene(root, "res://scenes/world/cave.tscn")


## 山洞第二层：更暗一层，深处是骷髅王守着的宝箱。
## 楼梯口在顶部中间，宝箱房在右上，房间入口留一格缺口。
func _build_cave_b2() -> void:
	var root := Node2D.new()
	root.name = "CaveB2"
	var tm := _new_tilemap()
	tm.name = "TileMap"
	root.add_child(tm)

	_fill_ground(tm, "cave_floor_b2", "cave_floor_b2", "cave_floor_alt")
	# 四周边界全封闭：二层用橙棕岩壁，和一层紫砖区分开
	for x in range(WIDTH):
		_object(tm, x, 0, "cave_wall_b2")
		_object(tm, x, HEIGHT - 1, "cave_wall_b2")
	for y in range(1, HEIGHT - 1):
		_object(tm, 0, y, "cave_wall_b2")
		_object(tm, 29, y, "cave_wall_b2")
	# 宝箱房：右上角围一圈，底部只留 (24,8) 一格缺口进出。
	# 下沿必须一路铺到 (28,8) 接上地图右边界(x=29)——原来只铺到 x=27，
	# (28,8) 那格空着，玩家能从右边绕进房间，把守关 Boss 彻底绕过去。
	for y in range(1, 8):
		_object(tm, 20, y, "cave_wall_b2")
	for x in range(20, 29):
		if x != 24:
			_object(tm, x, 8, "cave_wall_b2")
	# 零散隔断制造绕路感
	for x in range(4, 12):
		_object(tm, x, 8, "cave_wall_b2_crack")
	for x in range(6, 14):
		_object(tm, x, 13, "cave_wall_b2")
	for y in range(10, 15):
		_object(tm, 16, y, "cave_wall_b2")
	# 二层比一层暗一档
	var shade := CanvasModulate.new()
	shade.name = "Shade"
	shade.color = Color(0.72, 0.72, 0.84)
	root.add_child(shade)

	root.add_child(_instance("res://scenes/entities/player.tscn", Vector2(14 * TILE + 32, 2 * TILE + 32)))
	# 顶部白色上楼梯回第一层（落在 b1 楼梯左边一格，不会落地就传回去）
	_ground(tm, 14, 1, "stairs_up")
	_ground(tm, 15, 1, "stairs_up")
	root.add_child(_transition(Vector2(14 * TILE + 32, 1 * TILE + 32),
			"res://scenes/world/cave.tscn", Vector2(25 * TILE + 32, 16 * TILE + 32),
			Vector2i(2, 1), "回到山洞一层", true))
	# 二层普通怪用专用强化数值（HP/攻防都高一层一档），把守三条主路
	root.add_child(_monster(Vector2(8 * TILE + 32, 5 * TILE + 32), "b2_skeleton", "cave_b2_skeleton_1", [
		Vector2i(8, 5), Vector2i(9, 5), Vector2i(10, 5), Vector2i(9, 5),
	]))
	root.add_child(_monster(Vector2(18 * TILE + 32, 5 * TILE + 32), "b2_bat", "cave_b2_bat_1", [
		Vector2i(18, 5), Vector2i(19, 5), Vector2i(19, 4), Vector2i(18, 4),
	]))
	root.add_child(_monster(Vector2(12 * TILE + 32, 16 * TILE + 32), "b2_slime", "cave_b2_slime_1", [
		Vector2i(12, 16), Vector2i(13, 16), Vector2i(14, 16), Vector2i(13, 16),
	]))
	# 守关 Boss + 宝箱：Boss 站在宝箱房唯一入口 (24,7)。
	# 房间下沿只有 (24,8) 一个缺口，左右都是墙，玩家不打败它就进不去，绕行漏洞封死。
	# Boss 永不刷新：respawn_sec=0，切图重置普通怪时也不会把它放回来。
	root.add_child(_monster(Vector2(24 * TILE + 32, 7 * TILE + 32), "skeleton_king", "cave_b2_boss", [], 0.0))
	var chest: Node2D = _instance("res://scenes/entities/chest.tscn", Vector2(25 * TILE + 32, 3 * TILE + 32))
	chest.set("item_id", "ancient_relic")
	chest.set("boss_key", "cave_b2_boss")
	chest.set("flag_key", "b2_chest_opened")
	chest.set("open_text", "宝箱获得")
	root.add_child(chest)

	# D4 隐藏要素：西侧的符文石板 + 一堵看似普通的裂纹墙，后面藏一间小密室。
	# 石板按空格后擦掉 (5,14) 的墙，状态存旗标，重进地图/读档仍保持开启。
	for x in range(1, 10):
		if x != 5:
			_object(tm, x, 14, "cave_wall_b2_crack")
	_object(tm, 5, 14, "cave_wall_b2_crack")
	_object(tm, 9, 15, "cave_wall_b2")
	_object(tm, 9, 16, "cave_wall_b2")
	_object(tm, 4, 12, "rune_switch")
	root.add_child(_instance("res://scenes/entities/rune_switch.tscn",
			Vector2(4 * TILE + 32, 12 * TILE + 32)))
	var secret_wall: Node2D = _instance("res://scenes/entities/secret_wall.tscn", Vector2.ZERO)
	var secret_cells: Array[Vector2i] = [Vector2i(5, 14)]
	secret_wall.set("flag_key", "b2_secret_open")
	# 必须是显式 Array[Vector2i]；无类型字面量会静默丢掉这个导出属性
	secret_wall.set("wall_cells", secret_cells)
	root.add_child(secret_wall)
	var hidden_chest: Node2D = _instance("res://scenes/entities/chest.tscn",
			Vector2(4 * TILE + 32, 16 * TILE + 32))
	hidden_chest.set("item_id", "ether")
	hidden_chest.set("item_count", 2)
	hidden_chest.set("boss_key", "")
	hidden_chest.set("flag_key", "b2_secret_chest_opened")
	hidden_chest.set("open_text", "隐藏宝箱获得")
	hidden_chest.set("sealed_after_quest", false)
	root.add_child(hidden_chest)

	_save_scene(root, "res://scenes/world/cave_b2.tscn")
