extends Node
## 网格 A* 寻路器。
##
## 障碍格来自 TileMap 物体层的图块碰撞信息：有碰撞多边形的格子不可走。
## 这样地图美术改了、树挪了，寻路会自动跟着变，不用维护第二份数据。
##
## 返回的路径是世界坐标点列表，主角沿点走即可。最后做一次视线平滑，
## 把能直线连上的中间点删掉，避免走出台阶状的锯齿路线。

const TILE_SIZE := 64.0
const MAX_STEPS := 2000  # 防止极端情况死循环

var tile_map: TileMap = null
var _blocked: Dictionary = {}  # Vector2i -> true
var _map_origin: Vector2 = Vector2.ZERO

## 四方向 + 斜向；斜向要求两个相邻正交格都可走，防止贴角穿墙
const DIRS := [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1),
]


func setup(map: TileMap) -> void:
	tile_map = map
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


func is_blocked(cell: Vector2i) -> bool:
	return bool(_blocked.get(cell, false))


func world_to_cell(world: Vector2) -> Vector2i:
	return Vector2i(floor(world.x / TILE_SIZE), floor(world.y / TILE_SIZE))


func cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE_SIZE + TILE_SIZE * 0.5, cell.y * TILE_SIZE + TILE_SIZE * 0.5)


## 主入口：给起点和终点的世界坐标，返回平滑后的世界坐标路径点。
## 终点落在障碍里（点到墙上）时向外找最近可走格。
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
		var best_f := _heuristic(frontier[0], goal)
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
			if dir.x != 0 and dir.y != 0:
				# 斜穿墙角：两侧正交格至少一个被挡就跳过
				if is_blocked(current + Vector2i(dir.x, 0)) or is_blocked(current + Vector2i(0, dir.y)):
					continue
			var step_cost := 1.0 if (dir.x == 0 or dir.y == 0) else 1.4142
			var new_cost := float(cost.get(current, 0.0)) + step_cost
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
	# 终点是玩家实际点的位置（同一格内更精确），但必须在可走格中心附近
	if not is_blocked(world_to_cell(to)):
		result[result.size() - 1] = to
	return _smooth(from, result)


func _heuristic(a: Vector2i, b: Vector2i) -> float:
	var dx := absi(a.x - b.x)
	var dy := absi(a.y - b.y)
	return float(maxi(dx, dy)) + 0.4142 * float(mini(dx, dy))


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


## 视线平滑：从当前点往后找最远的、中间没有障碍的点，直接连过去
func _smooth(from: Vector2, points: Array[Vector2]) -> Array[Vector2]:
	if points.is_empty():
		return points
	var result: Array[Vector2] = []
	var anchor := from
	var i := 0
	while i < points.size():
		var farthest := i
		for j in range(points.size() - 1, i, -1):
			if _clear_line(anchor, points[j]):
				farthest = j
				break
		result.append(points[farthest])
		anchor = points[farthest]
		i = farthest + 1
	return result


## 采样直线上的格子，全是可走格才算通视
func _clear_line(a: Vector2, b: Vector2) -> bool:
	var dist := a.distance_to(b)
	var samples := int(dist / (TILE_SIZE * 0.4)) + 1
	for i in range(samples + 1):
		var t := float(i) / float(samples)
		var p := a.lerp(b, t)
		if is_blocked(world_to_cell(p)):
			return false
	return true
