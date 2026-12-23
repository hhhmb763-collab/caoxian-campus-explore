class_name CampusVegetation
extends RefCounted
## G4 半写实植被（全校推广，用户已确认广场/主干道样板方向）：
## 程序化不规则树冠三树种（圆冠阔叶/锥形针叶/垂枝，每种 2 个形态变体）
## + 灌木成簇 + 草地多色面片/草丛 + 花坛花簇与路缘收边，全部顶点色
## 平面着色 ArrayMesh、MultiMesh 批处理、实例色个体变化（同树多色绿靠
## 逐叶簇配色 + 逐面明暗抖动，个体差异靠实例 tint/缩放/转角）。
##
## 性能分级（G4/G7 接口）：
## - 空间分 8 区（x 四分 × z 二分，v0.3.1 由四象限细化：单区 AABB 减半，
##   室内/背向时视锥剔除更有效）建批，MultiMeshInstance3D 原点置于
##   区中心，visibility_range 按区计距才有意义（单批全校原点在校园中心
##   会整批同进同出）；custom_aabb 按区内实例包围盒设置供视锥裁剪。
## - 树木近/远两级网格：近景细节网格 visibility_end=150m，远景简化网格
##   （叶簇更少/段数更低）visibility_begin=135m 接棒，远景不投阴影。
## - 灌木 230m 距离裁剪；草地面片/花簇/草丛按 4×4 网格（格约 107×82m）
##   分批，分别 150m/110m/65m 裁剪（格中心计距，近处小植被不被误杀）；
##   草丛/面片/花簇/路缘不投阴影，灌木仅阴影高档投射（set_shadow_level）。
## - 树木密度（设置页 tree_density）：实例按确定性 rank 排序入批，
##   visible_instance_count 前缀即全校均匀抽稀（修审计指出的按生成
##   序号截断、后生成区域先消失问题）；广场 14 树位 rank 靠前，
##   密度 ≥50% 时保留；隐藏树的树干碰撞同步禁用。
##
## 调用顺序：Campus.build 期间 campus.gd/landmarks.gd 的植被段用
## queue_* 登记灌木/花簇/草地/路缘（位置仍由原生成代码决定），
## main.gd _setup_trees 收集全校树位（含广场 14 树位原样保留）后调
## build() 一次性建批。坐标：原点=校园中心，1 单位=1 米。

# ---------------------------------------------------------------- 配色
# 沿用样板已确认的绿系（docs/semi_sample_trees.png）：阔叶黄绿、针叶深绿、
# 垂枝亮绿；灌木混用阔叶/针叶绿并压暗，与树冠拉开层次。
const BARK := Color(0.365, 0.259, 0.188)
const BARK_DARK := Color(0.255, 0.176, 0.114)
const BARK_LIGHT := Color(0.451, 0.341, 0.243)
const BROAD_GREENS: Array[Color] = [
	Color(0.243, 0.420, 0.204), Color(0.290, 0.486, 0.227), Color(0.341, 0.549, 0.259),
	Color(0.404, 0.620, 0.298), Color(0.486, 0.682, 0.333), Color(0.275, 0.435, 0.243),
]
const CONIFER_GREENS: Array[Color] = [
	Color(0.173, 0.322, 0.220), Color(0.208, 0.388, 0.267), Color(0.247, 0.451, 0.314),
	Color(0.184, 0.361, 0.251),
]
const WEEP_GREENS: Array[Color] = [
	Color(0.365, 0.573, 0.278), Color(0.435, 0.651, 0.325), Color(0.510, 0.706, 0.369),
	Color(0.322, 0.498, 0.259),
]
const GRASS_GREENS: Array[Color] = [
	Color(0.310, 0.475, 0.298), Color(0.361, 0.533, 0.322), Color(0.255, 0.396, 0.271),
	Color(0.412, 0.580, 0.341), Color(0.455, 0.573, 0.310), Color(0.337, 0.502, 0.251),
]
const PATCH_GREENS: Array[Color] = [ # 面片专用：贴近草坪基色、只做明度层次
	Color(0.455, 0.612, 0.396), Color(0.494, 0.651, 0.416), Color(0.416, 0.573, 0.376),
	Color(0.533, 0.671, 0.412), Color(0.475, 0.627, 0.353),
]
const SOIL := Color(0.290, 0.220, 0.149)
const CURB := Color(0.788, 0.761, 0.682)

# LOD/裁剪距离（米，区中心计距，margin 为迟滞防边界闪烁）
const TREE_NEAR_END := 150.0
const TREE_FAR_BEGIN := 135.0
const SHRUB_END := 160.0 # v0.3.1：230m 时室内仍画对角象限灌木；160m+区中心计距足够远景
const PATCH_END := 150.0
const FLOWER_END := 110.0
const TUFT_END := 65.0

static var _mat: StandardMaterial3D
static var _q_shrubs: Array = [] # {t:Transform3D, c:Color, v:int 变体}
static var _q_patches: Array = []
static var _q_tufts: Array = []
static var _q_flowers: Array = []
static var _q_boxes: Array = []
static var _q_curb_rects: Array = [] # 路缘顶面脚底偏移登记 [x0,z0,x1,z1,top]，Campus.build 末尾并入地面注册表
static var _queue_seq: int = 0
# 密度/阴影分级注册表（build 后供 main.gd 设置应用调用）
static var _tree_batches: Array = [] # {near:MMI, far:MMI, ranks:Array[float] 已排序}
static var _shrub_batches: Array = [] # Array[MultiMeshInstance3D]
static var _collision: Array = [] # {cs:CollisionShape3D, rank:float}
static var _density: float = 1.0
static var _shadow_level: int = 2
static var stats: Dictionary = {} # build 后统计，供汇报/性能窗读取

static func material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.vertex_color_use_as_albedo = true
		_mat.roughness = 0.97
		_mat.metallic = 0.0
		_mat.metallic_specular = 0.22 # 低镜面去塑料光泽
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED # 草叶/叶簇内面可见
	return _mat

static func reset() -> void:
	_q_shrubs.clear()
	_q_patches.clear()
	_q_tufts.clear()
	_q_flowers.clear()
	_q_boxes.clear()
	_q_curb_rects.clear()
	_queue_seq = 0

# ---------------------------------------------------------------- 确定性随机
## 位置哈希 -> [0,1)：同点位每次运行同结果（树种/变体/rank 稳定）
static func _hash01(x: float, z: float, salt: int) -> float:
	var h: int = (int(round(x * 8.0)) * 374761393 + int(round(z * 8.0)) * 668265263 \
		+ salt * 2246822519) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF # 32 位内运算防 int64 溢出
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / float(0x1000000)

static func _rng_for(pos: Vector3, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(_hash01(pos.x, pos.z, salt) * 2147483647.0) + salt * 7919 + 1
	return rng

static func _tint(rng: RandomNumberGenerator) -> Color:
	# 个体色调：明度 ±10%、冷暖微偏，与顶点多色绿相乘
	var warm: float = rng.randf_range(-0.05, 0.07)
	return Color(rng.randf_range(0.86, 1.05) + warm,
		rng.randf_range(0.88, 1.06), rng.randf_range(0.84, 1.0) - warm)

# ---------------------------------------------------------------- 登记接口
## 灌木簇：pos 为地面点，width 为目标冠幅（米）；替代原 WB.sphere 几何球。
static func queue_shrub(pos: Vector3, width: float, tint: Color = Color.WHITE) -> void:
	_queue_seq += 1
	var rng := _rng_for(pos, 41 + _queue_seq)
	var sc: float = width / 2.6 * rng.randf_range(0.9, 1.12)
	var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
		.scaled(Vector3(sc, sc * rng.randf_range(0.85, 1.18), sc))
	_q_shrubs.append({"t": Transform3D(basis, pos),
		"c": tint * _tint(rng), "v": int(_hash01(pos.x, pos.z, 7) * 2.0) % 2})

## 花簇：绿叶基座 + 一圈小花点，替代原单颗彩色花球（糖果感）。
## 精细版 flower_cluster GLB 可用时整簇一件登记（冠幅 0.95 同 width
## 口径，花瓣色 build 时按 color 分批换材质），不再登记叶基座/花点；
## 缺失走原程序化登记，逐簇回退不混排。
static func queue_flower_cluster(pos: Vector3, color: Color, width: float = 0.95) -> void:
	_queue_seq += 1
	var rng := _rng_for(pos, 53 + _queue_seq)
	if BlenderProps.usable("flower_cluster"):
		var fsc: float = width / 0.95 * rng.randf_range(0.9, 1.1)
		_q_flowers.append({"t": Transform3D(
			Basis(Vector3.UP, rng.randf_range(0.0, TAU))
				.scaled(Vector3(fsc, fsc, fsc)), pos),
			"c": color, "glb": true})
		return
	# 叶基座压低压扁，花点浮在其上
	var sc: float = width / 2.6
	_q_shrubs.append({"t": Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU))
		.scaled(Vector3(sc * 0.88, sc * 0.55, sc * 0.88)), pos + Vector3(0, -0.08, 0)),
		"c": Color(1.12, 1.12, 1.06) * _tint(rng),
		"v": int(_hash01(pos.x, pos.z, 9) * 2.0) % 2})
	for i in 7:
		var th: float = TAU * float(i) / 7.0 + rng.randf_range(-0.4, 0.4)
		var dist: float = rng.randf_range(0.05, width * 0.42)
		var fp := pos + Vector3(cos(th) * dist, rng.randf_range(0.22, 0.44), sin(th) * dist)
		var fs: float = rng.randf_range(0.6, 0.95)
		_q_flowers.append({"t": Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU))
			.scaled(Vector3.ONE * fs), fp),
			"c": color.lerp(Color.WHITE, rng.randf_range(0.0, 0.25))})

## 草地区域：多色不规则面片（色彩层次）+ 草丛（近景质感），矩形内确定性散布。
## top 为草坪薄板顶面高度；面片抬 2.5cm 防 z-fighting。
static func queue_grass_area(cx: float, cz: float, w: float, d: float, top: float,
		patch_count: int, tuft_count: int, seed_val: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	for i in patch_count:
		var p := Vector3(cx + rng.randf_range(-0.5, 0.5) * w, top + 0.025,
			cz + rng.randf_range(-0.5, 0.5) * d)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
			.scaled(Vector3(rng.randf_range(0.9, 1.9), 1.0, rng.randf_range(1.2, 2.5)))
		_q_patches.append({"t": Transform3D(basis, p),
			"c": _tint(rng).lerp(Color.WHITE, 0.32)})
	for i in tuft_count:
		var p2 := Vector3(cx + rng.randf_range(-0.5, 0.5) * w, top,
			cz + rng.randf_range(-0.5, 0.5) * d)
		var sc: float = rng.randf_range(0.55, 1.05)
		var basis2 := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
			.scaled(Vector3(sc, sc * rng.randf_range(0.8, 1.3), sc))
		_q_tufts.append({"t": Transform3D(basis2, p2), "c": _tint(rng)})

## 花坛/绿化带收边盒（土带、路缘石段等）：全局一批、不投阴影、远景保留。
static func queue_box(pos: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> void:
	_q_boxes.append({"t": Transform3D(Basis(Vector3.UP, yaw).scaled(size), pos), "c": color})

## 路缘石段列：沿 from->to 每约 3.7m 一段浅色边石（微色差），绿化带收边。
static func queue_curb_run(from: Vector3, to: Vector3, height: float = 0.34) -> void:
	var delta := to - from
	var length: float = Vector2(delta.x, delta.z).length()
	var n: int = maxi(1, int(round(length / 3.7)))
	var yaw: float = atan2(delta.x, delta.z)
	for i in n:
		var t: float = (float(i) + 0.5) / float(n)
		var p := from.lerp(to, t)
		var shade: float = 0.92 + _hash01(p.x, p.z, 31) * 0.14
		queue_box(Vector3(p.x, height * 0.5, p.z),
			Vector3(0.36, height, length / float(n) - 0.08),
			Color(CURB.r * shade, CURB.g * shade, CURB.b * shade), yaw)
	# v0.3.0 遗留修复：G4 路缘顶面 0.28~0.36 高于周边草坪/广场薄板且无碰撞，
	# 此前未登记脚底偏移，踩上鞋底陷进路缘 10cm+。登记整段矩形（宽 0.36 与
	# 视觉一致，调用点均为轴对齐段），Campus 并入 ground_visual_offset 注册表，
	# 取最大值故只在路缘上抬脚、离开即回落周边薄板高度。
	_q_curb_rects.append([minf(from.x, to.x) - 0.18, minf(from.z, to.z) - 0.18,
		maxf(from.x, to.x) + 0.18, maxf(from.z, to.z) + 0.18, height])

## 取走路缘脚底偏移登记（Campus.build 在全部 queue 后调用一次）。
static func drain_curb_rects() -> Array:
	var out := _q_curb_rects.duplicate()
	_q_curb_rects.clear()
	return out

# ---------------------------------------------------------------- 几何拼装
static func _arrays() -> Array:
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = []
	a[Mesh.ARRAY_NORMAL] = []
	a[Mesh.ARRAY_COLOR] = []
	return a

static func _tri(a: Array, p0: Vector3, p1: Vector3, p2: Vector3, col: Color,
		rng: RandomNumberGenerator) -> void:
	var n := (p1 - p0).cross(p2 - p0)
	if n.length_squared() < 1e-9:
		return
	n = n.normalized()
	# 朝上面提亮（受光叶面）+ 逐面微抖，同树多色绿层次
	var shade: float = (0.90 + 0.16 * maxf(n.y, 0.0)) * rng.randf_range(0.93, 1.07)
	var c := Color(col.r * shade, col.g * shade, col.b * shade)
	for p in [p0, p1, p2]:
		(a[Mesh.ARRAY_VERTEX] as Array).append(p)
		(a[Mesh.ARRAY_NORMAL] as Array).append(n)
		(a[Mesh.ARRAY_COLOR] as Array).append(c)

## 不规则叶簇：低段 UV 球逐顶点径向抖动，轮廓不圆整（替几何球关键）
static func _blob(a: Array, center: Vector3, radii: Vector3, col: Color,
		rng: RandomNumberGenerator, seg: int = 7, rings: int = 4,
		jitter_lo: float = 0.76) -> void:
	var pts: Array = []
	for r in rings + 1:
		var phi: float = PI * float(r) / float(rings)
		var row: Array[Vector3] = []
		for s in seg:
			var th: float = TAU * float(s) / float(seg) + rng.randf_range(-0.07, 0.07)
			var jitter: float = rng.randf_range(jitter_lo, 2.0 - jitter_lo)
			if r == 0 or r == rings:
				jitter = rng.randf_range(0.82, 1.08)
			var dir := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
			row.append(center + Vector3(dir.x * radii.x, dir.y * radii.y,
				dir.z * radii.z) * jitter)
		pts.append(row)
	for r in rings:
		for s in seg:
			var s2: int = (s + 1) % seg
			# 簇顶偏黄绿受光、簇底偏深绿背光
			var c: Color = col.lerp(Color(0.561, 0.737, 0.384),
				clampf(0.38 - float(r) / float(rings) * 0.5, 0.0, 0.38))
			if r >= rings - 1:
				c = c.darkened(0.18)
			_tri(a, pts[r][s], pts[r + 1][s], pts[r + 1][s2], c, rng)
			_tri(a, pts[r][s], pts[r + 1][s2], pts[r][s2], c, rng)

## 树干/树枝：分段锥台，逐面交替深浅 + 径向抖动模拟树皮纵纹与瘤节
static func _limb(a: Array, from: Vector3, to: Vector3, r0: float, r1: float,
		rng: RandomNumberGenerator, sides: int = 6,
		col_a: Color = BARK, col_b: Color = BARK_DARK) -> void:
	var axis := (to - from).normalized()
	var side := axis.cross(Vector3.UP)
	if side.length() < 0.1:
		side = axis.cross(Vector3.RIGHT)
	side = side.normalized()
	var up2 := side.cross(axis).normalized()
	var phase: float = rng.randf_range(0.0, TAU)
	for s in sides:
		var s2: int = (s + 1) % sides
		var a0: float = phase + TAU * float(s) / float(sides)
		var a1: float = phase + TAU * float(s2) / float(sides)
		var d0 := side * cos(a0) + up2 * sin(a0)
		var d1 := side * cos(a1) + up2 * sin(a1)
		var wob0: float = rng.randf_range(0.82, 1.14)
		var wob1: float = rng.randf_range(0.82, 1.14)
		var col: Color = col_a if s % 2 == 0 else col_b
		if s == sides - 1:
			col = BARK_LIGHT # 一道受光树皮棱
		_tri(a, from + d0 * r0 * wob0, to + d0 * r1 * wob0, to + d1 * r1 * wob1, col, rng)
		_tri(a, from + d0 * r0 * wob0, to + d1 * r1 * wob1, from + d1 * r0 * wob1, col, rng)

## 针叶层：抖动锥体（环带下垂收分）
static func _cone_tier(a: Array, base: Vector3, radius: float, height: float,
		col: Color, rng: RandomNumberGenerator, seg: int = 8) -> void:
	var rings := 3
	var pts: Array = []
	for r in rings + 1:
		var t: float = float(r) / float(rings)
		var row: Array[Vector3] = []
		for s in seg:
			var th: float = TAU * float(s) / float(seg)
			var rr: float = radius * (1.0 - t * 0.92) * rng.randf_range(0.8, 1.16)
			var droop: float = -0.24 * (1.0 - t) * rng.randf_range(0.4, 1.0)
			row.append(base + Vector3(cos(th) * rr, height * t + droop, sin(th) * rr))
		pts.append(row)
	for r in rings:
		for s in seg:
			var s2: int = (s + 1) % seg
			_tri(a, pts[r][s], pts[r + 1][s], pts[r + 1][s2], col, rng)
			_tri(a, pts[r][s], pts[r + 1][s2], pts[r][s2], col, rng)

static func _finish(a: Array) -> ArrayMesh:
	var packed: Array = []
	packed.resize(Mesh.ARRAY_MAX)
	packed[Mesh.ARRAY_VERTEX] = PackedVector3Array(a[Mesh.ARRAY_VERTEX])
	packed[Mesh.ARRAY_NORMAL] = PackedVector3Array(a[Mesh.ARRAY_NORMAL])
	packed[Mesh.ARRAY_COLOR] = PackedColorArray(a[Mesh.ARRAY_COLOR])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, packed)
	mesh.surface_set_material(0, material())
	return mesh

static func _pick(palette: Array[Color], rng: RandomNumberGenerator) -> Color:
	return palette[rng.randi_range(0, palette.size() - 1)]

static func _tris(mesh: Mesh) -> int:
	var total := 0
	for si in mesh.get_surface_count():
		total += (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			as PackedVector3Array).size() / 3
	return total

# ---------------------------------------------------------------- 三树种
## 圆冠阔叶：根部外张 + 粗干分叉主枝/次枝 + 9 簇错落叶团，冠幅约 5m、高约 6.6m。
## detail=false 为远景简化（5 簇、低段、无次枝）。
static func broadleaf_mesh(seed_val: int, detail: bool = true) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	var lean := Vector3(rng.randf_range(-0.28, 0.28), 0, rng.randf_range(-0.28, 0.28))
	var seg: int = 7 if detail else 5
	var rings: int = 4 if detail else 3
	_limb(a, Vector3(0, -0.18, 0), Vector3(0, 0.4, 0), 0.5, 0.32, rng, 7) # 根颈外张
	_limb(a, Vector3(0, 0.3, 0), lean * 0.4 + Vector3(0, 1.4, 0), 0.32, 0.23, rng, 7)
	_limb(a, lean * 0.4 + Vector3(0, 1.4, 0), lean + Vector3(0, 2.75, 0), 0.23, 0.12, rng, 7)
	var crown := lean + Vector3(0, 4.55, 0)
	var branch_n: int = 4 if detail else 3
	for i in branch_n: # 主枝伸向冠内
		var th: float = TAU * float(i) / float(branch_n) + rng.randf_range(-0.4, 0.4)
		var tip := crown + Vector3(cos(th) * rng.randf_range(1.0, 1.6),
			rng.randf_range(-0.75, 0.5), sin(th) * rng.randf_range(1.0, 1.6))
		var mid := (lean + Vector3(0, 2.6, 0)).lerp(tip, 0.55) \
			+ Vector3(rng.randf_range(-0.15, 0.15), 0.12, rng.randf_range(-0.15, 0.15))
		_limb(a, lean + Vector3(0, 2.6, 0), mid, 0.11, 0.07, rng, 5)
		_limb(a, mid, tip, 0.07, 0.035, rng, 5)
		if detail: # 次枝
			var tip2 := tip + Vector3(rng.randf_range(-0.7, 0.7),
				rng.randf_range(0.2, 0.8), rng.randf_range(-0.7, 0.7))
			_limb(a, mid, tip2, 0.05, 0.025, rng, 4)
	_blob(a, crown, Vector3(1.85, 1.45, 1.85), _pick(BROAD_GREENS, rng), rng, seg, rings)
	var ring_n: int = 6 if detail else 4
	for i in ring_n: # 环绕错落簇：高低/大小不一，轮廓不圆整
		var th: float = TAU * float(i) / float(ring_n) + rng.randf_range(-0.35, 0.35)
		var dist: float = rng.randf_range(1.25, 1.9)
		var c := crown + Vector3(cos(th) * dist, rng.randf_range(-0.95, 0.55),
			sin(th) * dist)
		var r: float = rng.randf_range(0.85, 1.32)
		_blob(a, c, Vector3(r, r * rng.randf_range(0.72, 0.95), r),
			_pick(BROAD_GREENS, rng), rng, seg, rings)
	_blob(a, crown + Vector3(rng.randf_range(-0.4, 0.4), 1.15, rng.randf_range(-0.4, 0.4)),
		Vector3(1.15, 0.9, 1.15), Color(0.486, 0.682, 0.333), rng, seg, rings) # 顶部受光簇
	if detail:
		_blob(a, crown + Vector3(rng.randf_range(-1.2, 1.2), -1.35,
			rng.randf_range(-1.2, 1.2)), Vector3(1.0, 0.7, 1.0),
			Color(0.243, 0.420, 0.204), rng, seg, rings) # 冠下暗簇
	return _finish(a)

## 锥形针叶：直干 + 5 层下垂锥冠，高约 7.4m；远景 3 层。
static func conifer_mesh(seed_val: int, detail: bool = true) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	_limb(a, Vector3(0, -0.18, 0), Vector3(0, 0.35, 0), 0.42, 0.28, rng, 7)
	_limb(a, Vector3(0, 0.25, 0), Vector3(0, 1.6, 0), 0.28, 0.18, rng, 7)
	_limb(a, Vector3(0, 1.6, 0), Vector3(0, 6.9, 0), 0.18, 0.05, rng, 6)
	var tiers: Array = [[1.05, 1.78], [2.15, 1.52], [3.25, 1.24], [4.35, 0.94], [5.4, 0.62]] \
		if detail else [[1.15, 1.72], [3.0, 1.3], [4.8, 0.82]]
	for t in tiers:
		_cone_tier(a, Vector3(rng.randf_range(-0.08, 0.08), float(t[0]),
			rng.randf_range(-0.08, 0.08)), float(t[1]), 1.6 if detail else 2.1,
			_pick(CONIFER_GREENS, rng), rng, 8 if detail else 6)
	_blob(a, Vector3(0, 7.15, 0), Vector3(0.34, 0.55, 0.34),
		Color(0.247, 0.451, 0.314), rng, 6, 3)
	return _finish(a)

## 垂枝：高干分叉 + 穹顶簇 + 周圈下垂长簇/细枝，高约 6.2m；远景下垂簇减半。
static func weeping_mesh(seed_val: int, detail: bool = true) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	var seg: int = 7 if detail else 5
	var rings: int = 4 if detail else 3
	_limb(a, Vector3(0, -0.18, 0), Vector3(0.05, 0.4, 0), 0.46, 0.3, rng, 7)
	_limb(a, Vector3(0.05, 0.3, 0), Vector3(0.14, 1.9, 0), 0.3, 0.2, rng, 7)
	_limb(a, Vector3(0.14, 1.9, 0), Vector3(-0.1, 3.35, 0.08), 0.2, 0.1, rng, 6)
	for i in 3:
		var th: float = TAU * float(i) / 3.0 + 0.5
		_limb(a, Vector3(-0.1, 3.25, 0.08),
			Vector3(cos(th) * 1.35, 4.55, sin(th) * 1.35), 0.09, 0.04, rng, 5)
	var top := Vector3(0, 5.15, 0)
	_blob(a, top, Vector3(1.72, 1.05, 1.72), _pick(WEEP_GREENS, rng), rng, seg, rings)
	_blob(a, top + Vector3(0.5, 0.55, -0.3), Vector3(1.05, 0.75, 1.05),
		Color(0.510, 0.706, 0.369), rng, seg, rings)
	var droop_n: int = 8 if detail else 5
	for i in droop_n: # 下垂枝簇：细长椭球垂到约 2.6m + 细枝线
		var th: float = TAU * float(i) / float(droop_n) + rng.randf_range(-0.25, 0.25)
		var dist: float = rng.randf_range(1.45, 1.98)
		var c := Vector3(cos(th) * dist, rng.randf_range(3.5, 4.1), sin(th) * dist)
		_blob(a, c, Vector3(0.52, rng.randf_range(1.0, 1.45), 0.52),
			_pick(WEEP_GREENS, rng), rng, 6 if detail else 5, rings)
		if detail:
			_limb(a, Vector3(cos(th) * 1.2, 4.9, sin(th) * 1.2),
				c + Vector3(0, -0.9, 0), 0.022, 0.012, rng, 4,
				Color(0.30, 0.42, 0.20), Color(0.22, 0.34, 0.16))
	return _finish(a)

## 灌木簇：6 簇错落多色绿、无干，高约 1.05m、冠幅约 2.6m（实例缩放定大小）
static func shrub_mesh(seed_val: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	_blob(a, Vector3(0, 0.52, 0), Vector3(0.74, 0.52, 0.74),
		_pick(BROAD_GREENS, rng).darkened(0.13), rng, 7, 4, 0.58)
	for i in 5:
		var th: float = TAU * float(i) / 5.0 + rng.randf_range(-0.5, 0.5)
		var dist: float = rng.randf_range(0.45, 0.78)
		var r: float = rng.randf_range(0.34, 0.54)
		var col: Color = _pick(BROAD_GREENS, rng) if i % 2 == 0 \
			else _pick(CONIFER_GREENS, rng)
		_blob(a, Vector3(cos(th) * dist, rng.randf_range(0.3, 0.64), sin(th) * dist),
			Vector3(r, r * 0.8, r), col.darkened(rng.randf_range(0.03, 0.18)),
			rng, 7, 4, 0.58)
	return _finish(a)

## 草地色块：不规则多边形面片，逐楔形多色绿（实例缩放拉长）
static func grass_patch_mesh(seed_val: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	var seg := 9
	var rim: Array[Vector3] = []
	for s in seg:
		var th: float = TAU * float(s) / float(seg)
		var rr: float = rng.randf_range(0.72, 1.15)
		rim.append(Vector3(cos(th) * rr, 0, sin(th) * rr))
	for s in seg:
		_tri(a, Vector3.ZERO, rim[(s + 1) % seg], rim[s], _pick(PATCH_GREENS, rng), rng)
	return _finish(a)

## 草丛：9 片外倾草叶（双段渐变色），高约 0.4m，近景质感、65m 裁剪
static func grass_tuft_mesh(seed_val: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var a := _arrays()
	for i in 9:
		var th: float = TAU * float(i) / 9.0 + rng.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(th), 0, sin(th))
		var side := Vector3(-sin(th), 0, cos(th))
		var base := dir * rng.randf_range(0.02, 0.14)
		var h: float = rng.randf_range(0.26, 0.44)
		var lean: float = rng.randf_range(0.1, 0.3)
		var w0: float = 0.045
		var mid := base + dir * lean * 0.45 + Vector3(0, h * 0.55, 0)
		var tip := base + dir * lean + Vector3(0, h, 0)
		var dark := _pick(GRASS_GREENS, rng).darkened(0.25)
		var light := _pick(GRASS_GREENS, rng).lightened(0.12)
		_tri(a, base - side * w0, base + side * w0, mid + side * w0 * 0.55, dark, rng)
		_tri(a, base - side * w0, mid + side * w0 * 0.55, mid - side * w0 * 0.55, dark, rng)
		_tri(a, mid - side * w0 * 0.55, mid + side * w0 * 0.55, tip, light, rng)
	return _finish(a)

## 花点：小叶簇，白色顶点色靠实例色染色
static func flower_mesh() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var a := _arrays()
	_blob(a, Vector3(0, 0.1, 0), Vector3(0.14, 0.12, 0.14), Color.WHITE, rng, 6, 3, 0.7)
	return _finish(a)

## 通用盒（花坛土/路缘）：白色顶点色靠实例色染色
static func box_mesh() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var a := _arrays()
	var h := Vector3(0.5, 0.5, 0.5)
	var c := [
		Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z),
		Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z),
		Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z),
		Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z),
	]
	var faces := [[4, 5, 6, 7], [1, 0, 3, 2], [0, 4, 7, 3],
		[5, 1, 2, 6], [7, 6, 2, 3], [0, 1, 5, 4]]
	for f in faces:
		_tri(a, c[f[0]], c[f[1]], c[f[2]], Color.WHITE, rng)
		_tri(a, c[f[0]], c[f[2]], c[f[3]], Color.WHITE, rng)
	return _finish(a)

# ---------------------------------------------------------------- 建批
static func _zone_of(pos: Vector3) -> int:
	var gx: int = 0
	if pos.x >= 106.0:
		gx = 3
	elif pos.x >= 0.0:
		gx = 2
	elif pos.x >= -106.0:
		gx = 1
	return gx + (4 if pos.z >= 0.0 else 0)

static func _zone_center(zone: int) -> Vector3:
	var xs: Array[float] = [-160.0, -53.0, 53.0, 160.0]
	return Vector3(xs[zone & 3], 0, 81.0 if zone & 4 else -81.0)

## 一批实例一个 MultiMeshInstance3D；items 须已按 rank 排序（树木密度前缀）。
## origin 为节点原点（区中心），实例变换自动相对化；radius 为单实例包围半径。
static func _batch(parent: Node, node_name: String, mesh: Mesh, items: Array,
		origin: Vector3, radius: float, cast_shadow: bool,
		vis_begin: float, vis_end: float, vis_margin: float) -> MultiMeshInstance3D:
	if items.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in items.size():
		var t: Transform3D = items[i]["t"]
		var rel := Transform3D(t.basis, t.origin - origin)
		mm.set_instance_transform(i, rel)
		mm.set_instance_color(i, items[i]["c"])
		lo = lo.min(rel.origin)
		hi = hi.max(rel.origin)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.position = origin
	mmi.custom_aabb = AABB(lo - Vector3(radius, 0.5, radius),
		(hi - lo) + Vector3(radius * 2.0, 10.0, radius * 2.0))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if vis_begin > 0.0:
		mmi.visibility_range_begin = vis_begin
		mmi.visibility_range_begin_margin = vis_margin
	if vis_end > 0.0:
		mmi.visibility_range_end = vis_end
		mmi.visibility_range_end_margin = vis_margin
	parent.add_child(mmi)
	return mmi

## 小植被 4×4 网格分批（校园 427×326m）：返回 [格中心, items] 列表（空剔除）
static func _by_grid(items: Array) -> Array:
	var cells: Dictionary = {}
	for it in items:
		var pos: Vector3 = (it["t"] as Transform3D).origin
		var gx: int = clampi(int((pos.x + 214.0) / 107.0), 0, 3)
		var gz: int = clampi(int((pos.z + 163.0) / 82.0), 0, 3)
		var key := gz * 4 + gx
		if not cells.has(key):
			cells[key] = {"center": Vector3(-214.0 + gx * 107.0 + 53.5, 0,
				-163.0 + gz * 82.0 + 41.0), "items": []}
		(cells[key]["items"] as Array).append(it)
	return cells.values()

## 树种判定：0 阔叶 / 1 针叶 / 2 垂枝。广场 14 树位沿用样板序号轮换
## （样板 all_spots 前 6 棵为主干道树位，广场自序号 6 起，树种不变）；
## 其余按位置哈希，北侧针叶偏多、操场侧垂枝偏多。
static func _species_of(pos: Vector3, plaza_index: int) -> int:
	if plaza_index >= 0:
		var k: int = (6 + plaza_index) % 7
		if k == 3:
			return 1
		if k == 5:
			return 2
		return 0
	var h: float = _hash01(pos.x, pos.z, 101)
	var conifer_p: float = 0.20 + (0.08 if pos.z < -90.0 else 0.0)
	var weep_p: float = 0.18 + (0.07 if pos.x > 70.0 else 0.0)
	if h < conifer_p:
		return 1
	if h < conifer_p + weep_p:
		return 2
	return 0

## 全校建批：spots 为既有树位（main 布点+剔除后），plaza_spots 为广场
## 14 树位（样板新增、用户确认保留，坐标/树种不变）。
static func build(parent: Node3D, spots: Array[Vector3],
		plaza_spots: Array[Vector3]) -> void:
	_tree_batches.clear()
	_shrub_batches.clear()
	_collision.clear()
	var root := Node3D.new()
	root.name = "Vegetation"
	parent.add_child(root)
	var near_meshes: Array = [
		[broadleaf_mesh(11), broadleaf_mesh(101)],
		[conifer_mesh(23), conifer_mesh(103)],
		[weeping_mesh(37), weeping_mesh(107)],
	]
	# 精细版三树种近景换 GLB 合并网格（tree_round/pine/willow 高度
	# 与程序化同口径、原点树干基座，实例缩放/转角/tint 不变；两变体
	# 共用一件 GLB 靠转角缩放区分）。远景仍程序化简化网格接棒
	# （135m+ 不画 6000 面级 GLB），密度/分区/阴影分级全不变；
	# 单树种 GLB 缺失只回退该树种。
	var tree_slugs := ["tree_round", "tree_pine", "tree_willow"]
	for species_i in 3:
		if BlenderProps.usable(tree_slugs[species_i]):
			var gm := BlenderProps.merged_mesh(tree_slugs[species_i])
			if gm != null:
				near_meshes[species_i] = [gm, gm]
	var far_meshes: Array = [broadleaf_mesh(11, false), conifer_mesh(23, false),
		weeping_mesh(37, false)]
	var species_names := ["Broadleaf", "Conifer", "Weeping"]
	var species_count := [0, 0, 0]
	# 树实例按 区×树种×变体 分组；rank 决定密度抽稀顺序
	var groups: Dictionary = {}
	var body := StaticBody3D.new()
	body.name = "TreeCollision"
	root.add_child(body)
	var shape := CylinderShape3D.new()
	shape.radius = 0.33
	shape.height = 3.0
	var all: Array = [] # [pos, plaza_index]
	for p in spots:
		all.append([p, -1])
	for j in plaza_spots.size():
		all.append([plaza_spots[j], j])
	for entry in all:
		var pos: Vector3 = entry[0]
		var plaza_index: int = entry[1]
		var species: int = _species_of(pos, plaza_index)
		species_count[species] += 1
		var rng := _rng_for(pos, 201)
		var sc: float = rng.randf_range(0.92, 1.26)
		if species == 1:
			sc = rng.randf_range(0.9, 1.22)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
			.scaled(Vector3(sc, sc * rng.randf_range(0.92, 1.14), sc))
		# 广场树位 rank 靠前（密度≥50% 保留），其余均匀分布
		var rank: float = 0.02 + _hash01(pos.x, pos.z, 301) * 0.4 \
			if plaza_index >= 0 else _hash01(pos.x, pos.z, 301)
		var variant: int = int(_hash01(pos.x, pos.z, 401) * 2.0) % 2
		var key := "%d_%d_%d" % [_zone_of(pos), species, variant]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append({"t": Transform3D(basis, pos),
			"c": _tint(rng), "rank": rank})
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = pos + Vector3(0, 1.5, 0)
		body.add_child(cs)
		_collision.append({"cs": cs, "rank": rank})
	var batch_nodes := 0
	for key in groups.keys():
		var parts: PackedStringArray = str(key).split("_")
		var zone: int = int(parts[0])
		var species: int = int(parts[1])
		var variant: int = int(parts[2])
		var items: Array = groups[key]
		items.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
			return float(x["rank"]) < float(y["rank"]))
		var ranks: Array[float] = []
		for it in items:
			ranks.append(float(it["rank"]))
		var origin := _zone_center(zone)
		var near := _batch(root, "Trees%s%d_z%d" % [species_names[species], variant, zone],
			near_meshes[species][variant], items, origin, 3.6, true,
			0.0, TREE_NEAR_END, 15.0)
		var far := _batch(root, "TreesFar%s%d_z%d" % [species_names[species], variant, zone],
			far_meshes[species], items, origin, 3.6, false,
			TREE_FAR_BEGIN, 0.0, 15.0)
		batch_nodes += 2
		_tree_batches.append({"near": near, "far": far, "ranks": ranks})
	# 灌木（2 变体 × 8 区）；精细版 shrub GLB 合并网格替两变体
	# （冠幅 2.6/高 1.05 同程序化口径，队列变换不变），缺失回退。
	var shrub_meshes: Array = [shrub_mesh(41), shrub_mesh(131)]
	if BlenderProps.usable("shrub"):
		var sm := BlenderProps.merged_mesh("shrub")
		if sm != null:
			shrub_meshes = [sm, sm]
	for zone in 8:
		for variant in 2:
			var items2: Array = []
			for it in _q_shrubs:
				if int(it["v"]) == variant \
						and _zone_of((it["t"] as Transform3D).origin) == zone:
					items2.append(it)
			var mmi := _batch(root, "Shrubs%d_z%d" % [variant, zone],
				shrub_meshes[variant], items2, _zone_center(zone), 1.8, true,
				0.0, SHRUB_END, 20.0)
			if mmi != null:
				_shrub_batches.append(mmi)
				batch_nodes += 1
	# 草地面片 / 草丛 / 花簇（分区、距离裁剪、不投阴影）
	var patch_mesh := grass_patch_mesh(53)
	var tuft_mesh := grass_tuft_mesh(61)
	var flower_m := flower_mesh()
	var cell_i := 0
	for cell in _by_grid(_q_patches):
		if _batch(root, "GrassPatches_c%d" % cell_i, patch_mesh, cell["items"],
				cell["center"], 3.0, false, 0.0, PATCH_END, 20.0) != null:
			batch_nodes += 1
		cell_i += 1
	cell_i = 0
	for cell in _by_grid(_q_tufts):
		if _batch(root, "GrassTufts_c%d" % cell_i, tuft_mesh, cell["items"],
				cell["center"], 0.6, false, 0.0, TUFT_END, 12.0) != null:
			batch_nodes += 1
		cell_i += 1
	cell_i = 0
	for cell in _by_grid(_q_flowers):
		var cell_items: Array = cell["items"]
		if not cell_items.is_empty() and bool(cell_items[0].get("glb", false)):
			# 精细版整簇 GLB：按花瓣色分组建批（petal 材质换色变体，
			# 实例色置白防双重染色），格/裁剪口径同程序化花点。
			var by_color: Dictionary = {}
			for it in cell_items:
				var ck: String = (it["c"] as Color).to_html()
				if not by_color.has(ck):
					by_color[ck] = {"color": it["c"], "items": []}
				var dup: Dictionary = (it as Dictionary).duplicate()
				dup["c"] = Color.WHITE
				(by_color[ck]["items"] as Array).append(dup)
			for ck in by_color.keys():
				var fm := BlenderProps.merged_mesh("flower_cluster",
					"petal", by_color[ck]["color"])
				if fm != null and _batch(root,
						"FlowersGLB_c%d_%s" % [cell_i, str(ck).substr(0, 6)],
						fm, by_color[ck]["items"], cell["center"], 0.7,
						false, 0.0, FLOWER_END, 15.0) != null:
					batch_nodes += 1
		elif _batch(root, "Flowers_c%d" % cell_i, flower_m, cell_items,
				cell["center"], 0.4, false, 0.0, FLOWER_END, 15.0) != null:
			batch_nodes += 1
		cell_i += 1
	# 路缘/土带收边全局一批（远景保留轮廓）
	if _batch(root, "BedEdges", box_mesh(), _q_boxes, Vector3.ZERO, 2.0,
			false, 0.0, 0.0, 0.0) != null:
		batch_nodes += 1
	stats = {
		"trees": all.size(), "plaza_trees": plaza_spots.size(),
		"broadleaf": species_count[0], "conifer": species_count[1],
		"weeping": species_count[2], "shrubs": _q_shrubs.size(),
		"patches": _q_patches.size(), "tufts": _q_tufts.size(),
		"flowers": _q_flowers.size(), "bed_boxes": _q_boxes.size(),
		"batch_nodes": batch_nodes,
		"tris_near": [_tris(near_meshes[0][0]), _tris(near_meshes[1][0]),
			_tris(near_meshes[2][0])],
		"tris_far": [_tris(far_meshes[0]), _tris(far_meshes[1]), _tris(far_meshes[2])],
		"tris_shrub": _tris(shrub_meshes[0]), "tris_tuft": _tris(tuft_mesh),
	}
	print("[G4] vegetation trees=", all.size(), " (plaza=", plaza_spots.size(),
		" broad=", species_count[0], " conifer=", species_count[1],
		" weeping=", species_count[2], ") shrubs=", _q_shrubs.size(),
		" patches=", _q_patches.size(), " tufts=", _q_tufts.size(),
		" flowers=", _q_flowers.size(), " bed_boxes=", _q_boxes.size(),
		" batch_nodes=", batch_nodes, " tris_near=", stats["tris_near"],
		" tris_far=", stats["tris_far"])
	reset()
	set_density(_density)
	set_shadow_level(_shadow_level)

# ---------------------------------------------------------------- 设置分级
## 树木密度 0~1：均匀抽稀（rank 前缀），隐藏树碰撞同步禁用。
static func set_density(d: float) -> void:
	_density = clampf(d, 0.0, 1.0)
	for b in _tree_batches:
		var ranks: Array = b["ranks"]
		var count := 0
		for r in ranks:
			if float(r) < _density or _density >= 1.0:
				count += 1
		(b["near"] as MultiMeshInstance3D).multimesh.visible_instance_count = count
		(b["far"] as MultiMeshInstance3D).multimesh.visible_instance_count = count
	for entry in _collision:
		var hidden: bool = float(entry["rank"]) >= _density and _density < 1.0
		(entry["cs"] as CollisionShape3D).set_deferred("disabled", hidden)

## 阴影分级：0 全关 / 1 仅近景树 / 2 近景树+灌木（远景树恒不投阴影）。
static func set_shadow_level(level: int) -> void:
	_shadow_level = clampi(level, 0, 2)
	for b in _tree_batches:
		(b["near"] as MultiMeshInstance3D).cast_shadow = \
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _shadow_level > 0 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		(b["far"] as MultiMeshInstance3D).cast_shadow = \
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for mmi in _shrub_batches:
		(mmi as MultiMeshInstance3D).cast_shadow = \
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _shadow_level >= 2 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
