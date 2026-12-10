extends Node
## 网格四方向 A* 寻路器（FC 风格）。
##
## 障碍格来自 TileMap 物体层的图块碰撞信息：有碰撞多边形的格子不可走。
## 另外维护一份“动态障碍”（NPC、怪物所在格），由外部在每次寻路前刷新。
## 只走上下左右，不走斜线；返回的路径是世界坐标的格中心点列表。

const TILE_SIZE := 64.0
const MAX_STEPS := 2000  # 防止极端情况死循环

## 只走上下左右：这是本作移动手感的关键，和 FC 时代日式 RPG 一致
const DIRS := [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
]

var tile_map: TileMap = null
var _blocked: Dictionary = {}       # Vector2i -> true，静态障碍（地图图块）
var _dynamic_blocked: Dictionary = {}  # Vector2i -> true，动态障碍（NPC/怪物）

## 地图尺寸（用于边界判定，越界格视为不可走）
var map_width: int = 30
var map_height: int = 18


func setup(map: TileMap) -> void:
	tile_map = map
	_rebuild_blocked()


## 地图图块被机关擦掉后调用，重建静态障碍缓存
func refresh_blocked() -> void:
	_rebuild_blocked()


func _rebuild_blocked() -> void:
	_blocked.clear()
	if tile_map == null or tile_map.tile_set == null:
		return
	var ts: TileSet = tile_map.tile_set
	var used: Array[Vector2i] = tile_map.get_used_cells(1)
	for cell in used:
		var sid := tile_map.get_cell_source_id(1, cell)
		if sid < 0:
			continue
		var source: Resource = ts.get_source(sid)
		if source == null or not source is TileSetAtlasSource:
			continue
		var atlas: TileSetAtlasSource = source as TileSetAtlasSource
		if not atlas.has_tile(Vector2i.ZERO):
			continue
		var data: TileData = atlas.get_tile_data(Vector2i.ZERO, 0)
		if data != null and data.get_collision_polygons_count(0) > 0:
			_blocked[cell] = true


## 外部（主角）在每次寻路前刷新动态障碍：NPC、怪物所在的格
func set_dynamic_blocked(cells: Array[Vector2i]) -> void:
	_dynamic_blocked.clear()
	for cell in cells:
		_dynamic_blocked[cell] = true


func clear_dynamic_blocked() -> void:
	_dynamic_blocked.clear()


func is_blocked(cell: Vector2i) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x >= map_width or cell.y >= map_height:
		return true
	return bool(_blocked.get(cell, false)) or bool(_dynamic_blocked.get(cell, false))


## 只查静态障碍（地图图块），忽略动态实体——供主角判断能否落脚
func is_tile_blocked(cell: Vector2i) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x >= map_width or cell.y >= map_height:
		return true
	return bool(_blocked.get(cell, false))


func world_to_cell(world: Vector2) -> Vector2i:
	return Vector2i(floor(world.x / TILE_SIZE), floor(world.y / TILE_SIZE))


func cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE_SIZE + TILE_SIZE * 0.5, cell.y * TILE_SIZE + TILE_SIZE * 0.5)


## 主入口：给起点和终点的世界坐标，返回格中心点列表（不含起点）。
## 终点落在障碍里时向外找最近可走格；找不到就返回空路径。
func find_path(from: Vector2, to: Vector2) -> Array[Vector2]:
	var result: Array[Vector2] = []
	if tile_map == null:
		return result
	var start := world_to_cell(from)
	var goal := world_to_cell(to)
	if is_blocked(start):
		return result
	if is_blocked(goal):
		var nearest: Variant = _nearest_open(goal)
		if nearest == null:
			return result
		goal = nearest as Vector2i
	if start == goal:
		result.append(cell_to_world(goal))
		return result

	var came_from: Dictionary = {}
	var frontier: Array[Vector2i] = [start]
	var cost: Dictionary = {start: 0.0}
	var steps := 0

	while not frontier.is_empty() and steps < MAX_STEPS:
		steps += 1
		# 取 f = g + h 最小的节点（网格小，线性扫描足够）
		var best_index := 0
		var best_f := _heuristic(frontier[0], goal) + float(cost.get(frontier[0], 0.0))
		for i in range(1, frontier.size()):
			var f := _heuristic(frontier[i], goal) + float(cost.get(frontier[i], 0.0))
			if f < best_f:
				best_f = f
				best_index = i
		var current: Vector2i = frontier[best_index]
		frontier.remove_at(best_index)
		if current == goal:
			break
		for dir in DIRS:
			var next_cell: Vector2i = current + dir
			if is_blocked(next_cell):
				continue
			var new_cost := float(cost.get(current, 0.0)) + 1.0
			if new_cost < float(cost.get(next_cell, 999999.0)):
				cost[next_cell] = new_cost
				came_from[next_cell] = current
				if not frontier.has(next_cell):
					frontier.append(next_cell)

	if not came_from.has(goal):
		return result

	# 回溯格子路径（不含起点）
	var cells: Array[Vector2i] = []
	var cursor := goal
	while cursor != start:
		cells.append(cursor)
		if not came_from.has(cursor):
			return result
		cursor = came_from[cursor]
	cells.reverse()

	for cell in cells:
		result.append(cell_to_world(cell))
	return result


## 曼哈顿距离：四方向网格的标准启发函数
func _heuristic(a: Vector2i, b: Vector2i) -> float:
	return float(absi(a.x - b.x) + absi(a.y - b.y))


## 障碍格附近找最近可走格，按半径一圈圈扩大搜索
func _nearest_open(origin: Vector2i) -> Variant:
	for radius in range(1, 6):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var c := origin + Vector2i(dx, dy)
				if not is_blocked(c):
					return c
	return null
