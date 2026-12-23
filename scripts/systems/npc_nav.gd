class_name NPCNav
extends RefCounted
## NPC 路径规划模块（v0.2.1 NPC 智能组）：数据驱动路网节点图 + A*。
##
## 路网来源（全部由 data/campus.json 道路/建筑/场地数据生成，不硬编码楼位）：
## - 主干道（长≥300m：西/东/北干道及南门路、东西干道）走两侧人行道
##   （偏移 = 路半宽+1.0m，与 campus.gd 人行道铺装带同位：x=-88/-76、
##   73.5/84.5、z=-111/-99 等）；校内支路（x=-11、z=80）走路边单脊线，
##   NPC 跟随路径时再按右行规则横向偏移到路边，不走路中央、不抄草坪。
## - 每栋建筑南立面一条门前廊道线（南墙外 3.2m，雨天算有遮蔽边），
##   门点经南向/东西向轴线连接器接入路网；广场轴线+横道、操场跑道环、
##   篮球场环、楼间绿化步道（z=30）、校门大道为场地脊线，入口点连接。
## - 所有边生成时做线段-建筑 AABB 相交检验（外扩 0.35m），穿楼边一律
##   丢弃，脊线在楼体处自然断开并经横向人行道绕行；近距节点（≤9m）
##   互连处理路口，重复节点（<0.7m）合并防拐角断图。
## 室内路径按 interior.gd 布局约定复算（只读其文档参数，不改该文件）：
## 南门洞→门厅→中央走廊→东端楼梯间（下层西门进、上行向东、上层东门出）
## →上层走廊；下楼为同一路径逆序。首层地面 y=0.35，层高取数据表。
##
## 性能：图约 600 节点/900 边，懒构建一次；A* 仅在 NPC 选新目的地时跑
## （单次亚毫秒级），调用方再做每帧限额分帧。雨天无伞者传 shelter_pref
## 使 A* 偏好立面廊道等遮蔽边（走廊下避雨绕行），晴天等权最短路。

const SIDEWALK_OFFSET := 1.0 # 人行道中心距路缘（与 campus 铺装带对齐）
const FACADE_OFFSET := 3.2 # 门前廊道线距南墙
const NODE_SPACING := 11.0 # 脊线离散间距
const LINK_DIST := 9.0 # 路口近距互连半径
const MERGE_DIST := 0.7 # 重复节点合并半径
const BUILDING_MARGIN := 0.35 # 边与楼体最小净距
const BASE_Y := 0.35 # 首层地面（interior.gd 约定）
const STAIR_W := 3.6 # 楼梯宽（interior.gd 约定）

static var _built: bool = false
static var _nodes: PackedVector2Array = PackedVector2Array()
static var _adj_to: Array = [] # Array[PackedInt32Array] 邻接（类型化平行数组，A* 热路径）
static var _adj_w: Array = [] # Array[PackedFloat32Array] 边长
static var _adj_sh: Array = [] # Array[PackedByteArray] 是否遮蔽边
static var _grid: Dictionary = {} # Vector2i -> Array[int]，节点合并/近邻查询
static var _door_node: Dictionary = {} # 建筑名 -> 门前节点 id
static var _buildings: Array = []

# ---------------------------------------------------------------- 构建

static func ensure_built() -> void:
	if _built:
		return
	_built = true
	_buildings = Campus.buildings()
	var spines: Array = [] # [Vector2 a, Vector2 b, bool shelter]
	_add_road_spines(spines)
	_add_area_spines(spines)
	for b_v in _buildings:
		var b: Dictionary = b_v
		var z: float = _f(b["z"]) + _f(b["d"]) * 0.5 + FACADE_OFFSET
		spines.append([Vector2(_f(b["x"]) - _f(b["w"]) * 0.5 - 2.0, z),
			Vector2(_f(b["x"]) + _f(b["w"]) * 0.5 + 2.0, z), true])
	for s_v in spines:
		var s: Array = s_v
		_add_spine(s[0], s[1], bool(s[2]))
	_link_nearby()
	_add_door_connectors(spines)
	_add_entrance_connectors()

static func _add_road_spines(spines: Array) -> void:
	var size: Array = Campus.data().get("meta", {}).get("campus_size", [427, 326])
	var half := Vector2(_f(size[0]) * 0.5, _f(size[1]) * 0.5)
	for r_v in Campus.data().get("roads", []):
		var r: Dictionary = r_v
		var x := _f(r["x"])
		var z := _f(r["z"])
		var w := _f(r["w"])
		var d := _f(r["d"])
		if absf(x) > half.x or absf(z) > half.y:
			continue # 校外道路不进路网（NPC 不出校门）
		if d > w: # 南北向
			var z0 := maxf(z - d * 0.5, -half.y + 11.0)
			var z1 := minf(z + d * 0.5, half.y - 11.0)
			if d >= 300.0: # 主干道：两侧人行道
				for sd in [-1.0, 1.0]:
					var lx: float = x + sd * (w * 0.5 + SIDEWALK_OFFSET)
					spines.append([Vector2(lx, z0), Vector2(lx, z1), false])
			else: # 校内支路：单脊线，跟随偏移到路边
				spines.append([Vector2(x, z0), Vector2(x, z1), false])
		else: # 东西向
			var x0 := maxf(x - w * 0.5, -half.x + 8.0)
			var x1 := minf(x + w * 0.5, half.x - 8.0)
			if w >= 300.0:
				for sd in [-1.0, 1.0]:
					var lz: float = z + sd * (d * 0.5 + SIDEWALK_OFFSET)
					spines.append([Vector2(x0, lz), Vector2(x1, lz), false])
			else:
				spines.append([Vector2(x0, z), Vector2(x1, z), false])

static func _add_area_spines(spines: Array) -> void:
	for a_v in Campus.areas():
		var a: Dictionary = a_v
		var x := _f(a["x"])
		var z := _f(a["z"])
		var w := _f(a["w"])
		var d := _f(a["d"])
		match str(a.get("kind", "")):
			"plaza": # 中央轴线 + 两侧纵道 + 三条横道 + 校门大道
				spines.append([Vector2(x, z - d * 0.5 + 3.0), Vector2(x, z + d * 0.5 + 38.0), false])
				for sd in [-1.0, 1.0]:
					var lx: float = x + sd * (w * 0.5 - 10.5)
					spines.append([Vector2(lx, z - d * 0.5 + 3.0), Vector2(lx, z + d * 0.5 - 3.0), false])
				for t in [-0.36, 0.0, 0.36]:
					var lz: float = z + t * d
					spines.append([Vector2(x - w * 0.5 + 10.5, lz), Vector2(x + w * 0.5 - 10.5, lz), false])
			"track": # 跑道内圈八边形（与既有巡逻线同位）
				var pts: Array[Vector2] = [Vector2(x - 34, z + 33), Vector2(x - 17, z + 65),
					Vector2(x + 17, z + 65), Vector2(x + 34, z + 33), Vector2(x + 34, z - 33),
					Vector2(x + 17, z - 65), Vector2(x - 17, z - 65), Vector2(x - 34, z - 33)]
				for i in pts.size():
					spines.append([pts[i], pts[(i + 1) % pts.size()], false])
			"basketball": # 场边环线
				var pts: Array[Vector2] = [Vector2(x - 37, z + 24), Vector2(x + 37, z + 24),
					Vector2(x + 37, z - 24), Vector2(x - 37, z - 24)]
				for i in pts.size():
					spines.append([pts[i], pts[(i + 1) % pts.size()], false])
	# 楼间绿化步道（campus.gd z=30 中央步道，教学/实训楼间）
	spines.append([Vector2(-165, 30), Vector2(-101, 30), false])
	spines.append([Vector2(1, 30), Vector2(65, 30), false])

static func _add_spine(a: Vector2, b: Vector2, shelter: bool) -> void:
	var length := a.distance_to(b)
	var n := maxi(1, int(ceil(length / NODE_SPACING)))
	var prev := -1
	for i in range(n + 1):
		var p := a.lerp(b, float(i) / float(n))
		if point_in_building(p, BUILDING_MARGIN):
			prev = -1 # 脊线穿楼段断开，靠横向人行道绕行
			continue
		var id := _add_node(p)
		if prev >= 0:
			_add_edge(prev, id, shelter)
		prev = id

static func _add_node(p: Vector2) -> int:
	var key := Vector2i(int(round(p.x / 2.0)), int(round(p.y / 2.0)))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var cell: Array = _grid.get(Vector2i(key.x + dx, key.y + dz), [])
			for id_v in cell:
				var id: int = id_v
				if _nodes[id].distance_to(p) < MERGE_DIST:
					return id
	_nodes.append(p)
	_adj_to.append(PackedInt32Array())
	_adj_w.append(PackedFloat32Array())
	_adj_sh.append(PackedByteArray())
	var new_id := _nodes.size() - 1
	if not _grid.has(key):
		_grid[key] = []
	(_grid[key] as Array).append(new_id)
	return new_id

static func _add_edge(i: int, j: int, shelter: bool) -> void:
	if i < 0 or j < 0 or i == j:
		return
	var a := _nodes[i]
	var b := _nodes[j]
	var dist := a.distance_to(b)
	if dist < 0.05 or not segment_clear(a, b, BUILDING_MARGIN):
		return
	if (_adj_to[i] as PackedInt32Array).has(j):
		return
	# Packed 数组为值类型，append 后必须写回（否则边丢失）
	var tos_i: PackedInt32Array = _adj_to[i]
	var ws_i: PackedFloat32Array = _adj_w[i]
	var sh_i: PackedByteArray = _adj_sh[i]
	tos_i.append(j)
	ws_i.append(dist)
	sh_i.append(1 if shelter else 0)
	_adj_to[i] = tos_i
	_adj_w[i] = ws_i
	_adj_sh[i] = sh_i
	var tos_j: PackedInt32Array = _adj_to[j]
	var ws_j: PackedFloat32Array = _adj_w[j]
	var sh_j: PackedByteArray = _adj_sh[j]
	tos_j.append(i)
	ws_j.append(dist)
	sh_j.append(1 if shelter else 0)
	_adj_to[j] = tos_j
	_adj_w[j] = ws_j
	_adj_sh[j] = sh_j

## 路口互连：近距节点连边（线段仍须不穿楼），使交叉脊线成网。
static func _link_nearby() -> void:
	var cell_size := LINK_DIST
	var cells: Dictionary = {}
	for i in _nodes.size():
		var key := Vector2i(int(floor(_nodes[i].x / cell_size)), int(floor(_nodes[i].y / cell_size)))
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(i)
	for i in _nodes.size():
		var key := Vector2i(int(floor(_nodes[i].x / cell_size)), int(floor(_nodes[i].y / cell_size)))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var cell: Array = cells.get(Vector2i(key.x + dx, key.y + dz), [])
				for j_v in cell:
					var j: int = j_v
					if j > i and _nodes[i].distance_to(_nodes[j]) <= LINK_DIST:
						_add_edge(i, j, false)

## 门点连接器：南向接最近横向脊线、东西向接最近纵向脊线（轴线对齐，
## 不斜穿草坪）；连接点落到脊线上再与近邻节点互连。
static func _add_door_connectors(spines: Array) -> void:
	for b_v in _buildings:
		var b: Dictionary = b_v
		var door := door_point(b)
		var door_id := _nearest_node(Vector2(door.x, door.z), 6.0)
		if door_id < 0:
			door_id = _add_node(Vector2(door.x, door.z))
		_door_node[str(b["name"])] = door_id
		var p := Vector2(door.x, door.z)
		# 南向
		var best_z := INF
		for s_v in spines:
			var s: Array = s_v
			var a: Vector2 = s[0]
			var bb: Vector2 = s[1]
			if absf(a.y - bb.y) < 0.01 and a.y > p.y + 1.0 and a.y < best_z \
					and p.x >= minf(a.x, bb.x) and p.x <= maxf(a.x, bb.x):
				if segment_clear(p, Vector2(p.x, a.y), BUILDING_MARGIN):
					best_z = a.y
		if best_z < INF:
			_connect_point(door_id, Vector2(p.x, best_z))
		# 东西向
		for sgn in [-1.0, 1.0]:
			var best_x := INF
			for s_v in spines:
				var s: Array = s_v
				var a: Vector2 = s[0]
				var bb: Vector2 = s[1]
				if absf(a.x - bb.x) < 0.01 and (a.x - p.x) * sgn > 1.0 \
						and absf(a.x - p.x) < absf(best_x - p.x) \
						and p.y >= minf(a.y, bb.y) and p.y <= maxf(a.y, bb.y):
					if segment_clear(p, Vector2(a.x, p.y), BUILDING_MARGIN):
						best_x = a.x
			if best_x < INF:
				_connect_point(door_id, Vector2(best_x, p.y))

static func _connect_point(from_id: int, q: Vector2) -> void:
	if point_in_building(q, BUILDING_MARGIN):
		return
	var qid := _add_node(q)
	_add_edge(from_id, qid, false)
	for i in _nodes.size():
		if i != qid and _nodes[i].distance_to(q) <= LINK_DIST:
			_add_edge(qid, i, false)

## 场地入口连接：操场西口/篮球场西口/停车场南口接入东侧人行道等近邻。
static func _add_entrance_connectors() -> void:
	var entrances: Array[Vector2] = []
	for a_v in Campus.areas():
		var a: Dictionary = a_v
		match str(a.get("kind", "")):
			"track":
				entrances.append(Vector2(_f(a["x"]) - _f(a["w"]) * 0.5 + 5.0, _f(a["z"])))
			"basketball":
				entrances.append(Vector2(_f(a["x"]) - _f(a["w"]) * 0.5 + 7.5, _f(a["z"])))
			"parking":
				entrances.append(Vector2(_f(a["x"]), _f(a["z"]) + _f(a["d"]) * 0.5 + 2.0))
	for p in entrances:
		if point_in_building(p, BUILDING_MARGIN):
			continue
		var pid := _add_node(p)
		var cand := _sorted_nodes(p)
		var linked := 0
		for id_v in cand:
			if linked >= 4:
				break
			var id: int = id_v
			if id != pid and _nodes[id].distance_to(p) <= 26.0:
				var before := (_adj_to[pid] as PackedInt32Array).size()
				_add_edge(pid, id, false)
				if (_adj_to[pid] as PackedInt32Array).size() > before:
					linked += 1

# ---------------------------------------------------------------- 查询

static func _f(v: Variant) -> float:
	return float(v)

static func point_in_building(p: Vector2, margin: float) -> bool:
	for b_v in _buildings:
		var b: Dictionary = b_v
		if absf(p.x - _f(b["x"])) < _f(b["w"]) * 0.5 + margin \
				and absf(p.y - _f(b["z"])) < _f(b["d"]) * 0.5 + margin:
			return true
	return false

## 线段是否不穿任何建筑 AABB（外扩 margin）；Liang-Barsky 裁剪。
static func segment_clear(a: Vector2, b: Vector2, margin: float) -> bool:
	for b_v in _buildings:
		var r: Dictionary = b_v
		var x0 := _f(r["x"]) - _f(r["w"]) * 0.5 - margin
		var x1 := _f(r["x"]) + _f(r["w"]) * 0.5 + margin
		var z0 := _f(r["z"]) - _f(r["d"]) * 0.5 - margin
		var z1 := _f(r["z"]) + _f(r["d"]) * 0.5 + margin
		var d := b - a
		var t0 := 0.0
		var t1 := 1.0
		var hit := true
		var ps: Array[float] = [-d.x, d.x, -d.y, d.y]
		var qs: Array[float] = [a.x - x0, x1 - a.x, a.y - z0, z1 - a.y]
		for k in 4:
			if absf(ps[k]) < 0.0000001:
				if qs[k] < 0.0:
					hit = false
					break
			else:
				var t := qs[k] / ps[k]
				if ps[k] < 0.0:
					if t > t1:
						hit = false
						break
					t0 = maxf(t0, t)
				else:
					if t < t0:
						hit = false
						break
					t1 = minf(t1, t)
		if hit and t1 - t0 > 0.000001:
			return false
	return true

static func _sorted_nodes(p: Vector2) -> Array:
	var ids: Array = []
	for i in _nodes.size():
		ids.append(i)
	ids.sort_custom(func(a: int, b: int) -> bool:
		return _nodes[a].distance_squared_to(p) < _nodes[b].distance_squared_to(p))
	return ids

static func _nearest_node(p: Vector2, max_dist: float) -> int:
	var best := -1
	var best_d := max_dist
	for i in _nodes.size():
		var dist := _nodes[i].distance_to(p)
		if dist < best_d:
			best_d = dist
			best = i
	return best

## 门前点（南立面廊道线上，y=0）。
static func door_point(b: Dictionary) -> Vector3:
	return Vector3(_f(b["x"]), 0.0, _f(b["z"]) + _f(b["d"]) * 0.5 + FACADE_OFFSET)

## 避雨点（南墙外 1.4m 雨棚下，猫/无伞者躲雨用）。
static func porch_point(b: Dictionary, lateral: float = 0.0) -> Vector3:
	return Vector3(_f(b["x"]) + lateral, 0.0, _f(b["z"]) + _f(b["d"]) * 0.5 + 1.4)

static func building_by_name(name: String) -> Dictionary:
	ensure_built()
	for b_v in _buildings:
		if str((b_v as Dictionary)["name"]) == name:
			return b_v
	return {}

## 目的地清单：kind 取 dorm/canteen/teaching/training/main/hall/plaza/
## track/basketball/gate。建筑类带 building 数据与门前点，场地类带点位。
static func destinations(kind: String) -> Array:
	ensure_built()
	var out: Array = []
	if kind in ["plaza", "track", "basketball", "gate"]:
		for a_v in Campus.areas():
			var a: Dictionary = a_v
			if str(a.get("kind", "")) != kind:
				continue
			var x := _f(a["x"])
			var z := _f(a["z"])
			var spots: Array[Vector3] = []
			match kind:
				"plaza":
					spots = [Vector3(x, 0, z), Vector3(x - 18, 0, z + 32),
						Vector3(x + 18, 0, z - 28), Vector3(x, 0, z + 36)]
				"track":
					spots = [Vector3(x - 34, 0, z), Vector3(x + 34, 0, z),
						Vector3(x, 0, z + 65), Vector3(x, 0, z - 65)]
				"basketball":
					spots = [Vector3(x - 37, 0, z), Vector3(x + 20, 0, z + 24)]
			for i in spots.size():
				out.append({"kind": kind, "name": str(a["name"]), "point": spots[i],
					"building": {}, "indoor": false})
		if kind == "gate":
			var g: Dictionary = Campus.data().get("gate", {})
			out.append({"kind": "gate", "name": "校门",
				"point": Vector3(_f(g.get("x", -50)), 0, _f(g.get("z", 136)) - 4.0),
				"building": {}, "indoor": false})
		return out
	for b_v in _buildings:
		var b: Dictionary = b_v
		if str(b.get("type", "")) == kind:
			out.append({"kind": kind, "name": str(b["name"]), "point": door_point(b),
				"building": b, "indoor": true})
	return out

# ---------------------------------------------------------------- A*

## 室外寻路：from/to 为地面点（y 忽略）。shelter_pref>0 时遮蔽边打折、
## 露天边加价（雨天无伞走廊下绕行）。返回简化后的路点（y=0），
## 无路返回空数组。首点为接入路网的节点，末点为 to 本身。
static func find_path(from: Vector3, to: Vector3, shelter_pref: float = 0.0) -> Array[Vector3]:
	ensure_built()
	var start := _attach_node(Vector2(from.x, from.z))
	var goal := _attach_node(Vector2(to.x, to.z))
	if start < 0 or goal < 0:
		return []
	var goal_p := _nodes[goal]
	# 类型化数组 A*（Dictionary 版实测慢数倍，600 节点全图探索也须亚毫秒级）
	var n_nodes := _nodes.size()
	var came := PackedInt32Array()
	came.resize(n_nodes)
	came.fill(-1)
	var cost := PackedFloat32Array()
	cost.resize(n_nodes)
	cost.fill(INF)
	var closed := PackedByteArray()
	closed.resize(n_nodes)
	cost[start] = 0.0
	var heap_f: Array[float] = [_nodes[start].distance_to(goal_p)]
	var heap_n: Array[int] = [start]
	while not heap_n.is_empty():
		var u := _heap_pop(heap_f, heap_n)
		if closed[u] == 1:
			continue
		closed[u] = 1
		if u == goal:
			break
		var tos: PackedInt32Array = _adj_to[u]
		var ws: PackedFloat32Array = _adj_w[u]
		var shs: PackedByteArray = _adj_sh[u]
		for ei in tos.size():
			var v := tos[ei]
			if closed[v] == 1:
				continue
			var w := ws[ei]
			if shelter_pref > 0.0:
				w *= (1.0 - 0.45 * shelter_pref) if shs[ei] == 1 else (1.0 + 0.30 * shelter_pref)
			var nc := cost[u] + w
			if nc < cost[v]:
				cost[v] = nc
				came[v] = u
				_heap_push(heap_f, heap_n, nc + _nodes[v].distance_to(goal_p), v)
	if came[goal] < 0 and goal != start:
		return []
	var ids: Array[int] = []
	var u := goal
	while u >= 0:
		ids.append(u)
		u = came[u]
	ids.reverse()
	var pts: Array[Vector3] = []
	for id in ids:
		pts.append(Vector3(_nodes[id].x, 0.0, _nodes[id].y))
	pts.append(Vector3(to.x, 0.0, to.z))
	return _simplify(pts)

## 把任意地面点接入路网：取最近且连线不穿楼的节点。线性扫描找最近
## （排序 600 节点的 lambda 比较是寻路主要开销，实测优化掉大半）。
static func _attach_node(p: Vector2) -> int:
	var tried: Dictionary = {}
	for attempt in 24:
		var best := -1
		var best_d := 3600.0
		for i in _nodes.size():
			if tried.has(i):
				continue
			var dist := _nodes[i].distance_squared_to(p)
			if dist < best_d:
				best_d = dist
				best = i
		if best < 0:
			return -1
		if segment_clear(p, _nodes[best], BUILDING_MARGIN):
			return best
		tried[best] = true
	return -1

## 共线合并：中间点可被直达且不穿楼时去掉，路点数减半以上。
static func _simplify(pts: Array[Vector3]) -> Array[Vector3]:
	if pts.size() <= 2:
		return pts
	var out: Array[Vector3] = [pts[0]]
	for i in range(1, pts.size() - 1):
		var a := out[out.size() - 1]
		var b := pts[i]
		var c := pts[i + 1]
		var d1 := Vector2(b.x - a.x, b.z - a.z)
		var d2 := Vector2(c.x - b.x, c.z - b.z)
		var turn := 0.0
		if d1.length() > 0.01 and d2.length() > 0.01:
			turn = absf(d1.normalized().cross(d2.normalized()))
		if turn < 0.20 and segment_clear(Vector2(a.x, a.z), Vector2(c.x, c.z), BUILDING_MARGIN):
			continue
		out.append(b)
	out.append(pts[pts.size() - 1])
	return out

static func _heap_push(heap_f: Array[float], heap_n: Array[int], f: float, n: int) -> void:
	heap_f.append(f)
	heap_n.append(n)
	var i := heap_n.size() - 1
	while i > 0:
		var parent := (i - 1) / 2
		if heap_f[parent] <= heap_f[i]:
			break
		var tf := heap_f[parent]
		heap_f[parent] = heap_f[i]
		heap_f[i] = tf
		var tn := heap_n[parent]
		heap_n[parent] = heap_n[i]
		heap_n[i] = tn
		i = parent

static func _heap_pop(heap_f: Array[float], heap_n: Array[int]) -> int:
	var top := heap_n[0]
	var last := heap_n.size() - 1
	heap_f[0] = heap_f[last]
	heap_n[0] = heap_n[last]
	heap_f.resize(last)
	heap_n.resize(last)
	var i := 0
	while true:
		var left := i * 2 + 1
		var right := left + 1
		var smallest := i
		if left < last and heap_f[left] < heap_f[smallest]:
			smallest = left
		if right < last and heap_f[right] < heap_f[smallest]:
			smallest = right
		if smallest == i:
			break
		var tf := heap_f[smallest]
		heap_f[smallest] = heap_f[i]
		heap_f[i] = tf
		var tn := heap_n[smallest]
		heap_n[smallest] = heap_n[i]
		heap_n[i] = tn
		i = smallest
	return top

# ---------------------------------------------------------------- 室内

## 室内路径：门前点→南门洞→门厅→中央走廊→（楼梯间逐层上行）→目标层
## 走廊停留点。floor 为 0 基；lateral 为停留点横向偏移（避开门厅中线）。
## 下楼/出楼由调用方逆序走同一路径。y 为真实地面高度（首层 0.35）。
static func indoor_path(b: Dictionary, floor_idx: int, lateral: float = 0.0) -> Array[Vector3]:
	var cx := _f(b["x"])
	var cz := _f(b["z"])
	var w := _f(b["w"])
	var d := _f(b["d"])
	var floors := int(b.get("floors", 1))
	var fh := _f(b.get("floor_height", 3.6))
	var target_floor := clampi(floor_idx, 0, maxi(0, floors - 1))
	var z1 := cz + d * 0.5
	var pts: Array[Vector3] = []
	pts.append(Vector3(cx, 0.0, z1 + FACADE_OFFSET))
	pts.append(Vector3(cx, 0.16, z1 + 1.1)) # 门前台阶/坡道
	pts.append(Vector3(cx, BASE_Y, z1 - 0.7)) # 门洞内
	pts.append(Vector3(cx, BASE_Y, cz + d * 0.20)) # 门厅
	pts.append(Vector3(cx, BASE_Y, cz)) # 中央走廊
	if target_floor > 0 and floors > 1:
		# 楼梯间几何复算 interior._layout（背门侧东端直跑梯）
		var corr_half := minf(3.0, d * 0.22) * 0.5
		var steps := maxi(8, int(ceil(fh / 0.175)))
		var run := float(steps) * 0.30
		var bay_x1 := cx + w * 0.5 - 0.3
		var bay_x0 := bay_x1 - (1.4 + run + 2.0)
		var stair_zc := cz - (corr_half + 0.1 + STAIR_W * 0.5)
		var wall_z := cz - corr_half
		for f in target_floor:
			var y0 := BASE_Y + float(f) * fh
			var y1 := y0 + fh
			pts.append(Vector3(bay_x0 + 0.95, y0, cz)) # 走廊东行至梯口
			pts.append(Vector3(bay_x0 + 0.95, y0, wall_z)) # 西门洞
			pts.append(Vector3(bay_x0 + 0.75, y0, stair_zc)) # 进梯平段
			pts.append(Vector3(bay_x0 + 1.4, y0, stair_zc)) # 梯段起点
			pts.append(Vector3(bay_x0 + 1.4 + run, y1, stair_zc)) # 上行至平台
			pts.append(Vector3(bay_x1 - 1.0, y1, stair_zc)) # 出梯平台
			pts.append(Vector3(bay_x1 - 1.0, y1, wall_z)) # 东门洞
			pts.append(Vector3(bay_x1 - 1.0, y1, cz)) # 回到上层走廊
	var dwell_x := cx + clampf(lateral, -w * 0.30, w * 0.30)
	var dwell_y := BASE_Y + float(target_floor) * fh
	pts.append(Vector3(dwell_x, dwell_y, cz))
	return pts

# ---------------------------------------------------------------- 审计

## headless 校验用：节点/边数、穿楼边数、校门到各建筑门可达性。
static func audit() -> Dictionary:
	ensure_built()
	var edges := 0
	var crossing := 0
	for i in _nodes.size():
		var tos: PackedInt32Array = _adj_to[i]
		for ei in tos.size():
			edges += 1
			if not segment_clear(_nodes[i], _nodes[tos[ei]], 0.0):
				crossing += 1
	var gate := Vector3(-46, 0, 140)
	var unreachable: Array = []
	var door_lengths: Dictionary = {}
	for b_v in _buildings:
		var b: Dictionary = b_v
		var path := find_path(gate, door_point(b))
		if path.is_empty():
			unreachable.append(str(b["name"]))
		else:
			var total := gate.distance_to(path[0])
			for i in range(1, path.size()):
				total += path[i - 1].distance_to(path[i])
			door_lengths[str(b["name"])] = snappedf(total, 0.1)
	return {"nodes": _nodes.size(), "edges": edges / 2, "crossing_edges": crossing / 2,
		"unreachable_doors": unreachable, "door_path_lengths": door_lengths}
