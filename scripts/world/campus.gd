class_name Campus
extends RefCounted
## 数据驱动的校园生成器：布局数据全部在 data/campus.json（引擎无关，真实米制），
## 本脚本只负责把数据重建为 Godot 场景。后续移植 UE4 时读同一份 JSON 即可。
## 坐标约定：原点=校园中心，x 向东，z 向南（北=-z），y 向上，1 单位=1 米。
## M2 范围：建筑外壳（墙面/窗带/屋顶/楼名牌）、道路、广场、操场、篮球场、停车场、围墙、校门基座。
## M3 再加：门洞/楼梯/室内；M4 再加：校门塔楼/看台/楼顶字/树木路灯等细节。
## v0.3.1：build(use_blender) 默认 Blender 精细版外观（blender_buildings.gd），
## 程序化生成保留碰撞/室内并作逐栋回退与设置回滚（见 build 注释）。

static var _data: Dictionary = {}
static var _parent: Node3D
static var _use_blender_props: bool = false # 精细版静态道具 GLB 开关（build 入参）
## 地面视觉薄板注册表（v0.2.1 脚陷地修复）：道路/广场/操场等视觉薄板顶面
## 高于碰撞地面（基底草地顶面 0，校外 -0.05）6~30cm 且本身无碰撞，
## 玩家胶囊/NPC 按碰撞面站立时鞋底陷进视觉面（真机截图 (-39,129) 路面
## 顶面 0.14、胶囊底 0，陷约 14cm）。slab() 生成无碰撞地面薄板时登记
## 矩形/圆形范围与「视觉顶面-碰撞面」偏移，player/npc 据
## ground_visual_offset() 平滑抬升模型贴视觉面；物理碰撞完全不动，
## 楼梯 CR-66/门洞/载具行驶高度/打卡判定零影响（抬碰撞会使电车/汽车
## 模型既有对齐偏移悬空，且每条薄板边缘成台阶，故不采用）。
static var _ground_rects: Array = [] # [x0,z0,x1,z1,offset]
static var _ground_circles: Array = [] # [cx,cz,r,offset]

## G3 半写实地面配色（地面段专用，不改 data/campus.json 保护数据）：
## 审计指出正午广场/人行道吹白、绿带薄荷过饱和——地面实例色整体降明度
## 去饱和向自然灰靠，材质颗粒/光泽分区在 wb.gd _KIND_PARAMS。
const G_ASPHALT := Color(0.298, 0.306, 0.314) ## 沥青自然灰（原 road #55575a 偏蓝暗）
const G_SIDEWALK := Color(0.498, 0.486, 0.455) ## 人行道地砖灰
const G_PLAZA := Color(0.541, 0.498, 0.424) ## 广场石砖（原 #bfb49c 降明度去饱和）
const G_PLAZA_AXIS := Color(0.588, 0.545, 0.463) ## 广场中央轴线
const G_PLAZA_LINE := Color(0.467, 0.431, 0.361) ## 广场拼花线
const G_PATH := Color(0.553, 0.518, 0.443) ## 步道/入口硬化
const G_BASE := Color(0.522, 0.494, 0.431) ## 校内基底铺装
const G_GRASS := Color(0.298, 0.431, 0.267) ## 草坪（原 #5d8a58 去饱和）
const G_GRASS_DARK := Color(0.247, 0.373, 0.243) ## 深草/足球场条纹
const G_BIKE := Color(0.278, 0.388, 0.306) ## 非机动车道（原 #4e7d5a 薄荷感压灰）
const G_TRACK := Color(0.561, 0.310, 0.251) ## 跑道塑胶（原 #a85a48 去饱和）
const G_COURT := Color(0.286, 0.431, 0.329) ## 篮球场丙烯酸绿
const G_COURT_RED := Color(0.541, 0.290, 0.243) ## 篮球场红区
const G_MARK := Color(0.847, 0.847, 0.824) ## 标线磨损灰白（原纯白 #f5f5f2）
const G_MARK_YELLOW := Color(0.788, 0.651, 0.227) ## 黄标线磨损
const G_CURB := Color(0.443, 0.431, 0.400) ## 路缘石
const G_IRON := Color(0.294, 0.306, 0.314) ## 井盖/雨水篦铸铁

## 点 (x,z) 处视觉地面相对碰撞地面的抬升量（米）：取所有覆盖该点的
## 无碰撞地面薄板偏移最大值（叠层时最上层即所见面）；无薄板返回 0。
## 仅室外地面层有效：室内/楼顶等碰撞面已与视觉面齐平处调用方须自行
## 屏蔽（player 按 _indoor 与高度淡出，NPC 恒在室外地面）。
static func ground_visual_offset(x: float, z: float) -> float:
	var best := 0.0
	for r_v in _ground_rects:
		var r: Array = r_v
		if float(r[4]) > best and x >= float(r[0]) and x <= float(r[2]) \
				and z >= float(r[1]) and z <= float(r[3]):
			best = float(r[4])
	for c_v in _ground_circles:
		var c: Array = c_v
		if float(c[3]) > best:
			var dx := x - float(c[0])
			var dz := z - float(c[1])
			if dx * dx + dz * dz <= float(c[2]) * float(c[2]):
				best = float(c[3])
	return best

static func data() -> Dictionary:
	if _data.is_empty():
		var text := FileAccess.get_file_as_string("res://data/campus.json")
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			_data = parsed
		else:
			push_error("campus.json 解析失败")
	return _data

static func buildings() -> Array:
	return data().get("buildings", [])

static func areas() -> Array:
	return data().get("areas", [])

## CR-11 供 main.gd 树木/路灯布点剔除：点是否落在建筑/场地 AABB 内（margin 为外扩边距，米），
## 道路按路面实际范围判定（不加 margin，避免误杀路边人行道点位）。
## pos 可传 Vector2(x,z) 或 Vector3（取 x/z）。建议树 margin=1.5、路灯 margin=0.5。
## 用法：if Campus.is_point_blocked(spot, 1.5): continue
static func is_point_blocked(pos: Variant, margin: float = 0.0, include_roads: bool = true) -> bool:
	var px := 0.0
	var pz := 0.0
	if pos is Vector3:
		px = (pos as Vector3).x
		pz = (pos as Vector3).z
	elif pos is Vector2:
		px = (pos as Vector2).x
		pz = (pos as Vector2).y
	else:
		return false
	for b in buildings():
		if _point_in_rect(px, pz, b, margin):
			return true
	for a in areas():
		if _point_in_rect(px, pz, a, margin):
			return true
	if include_roads:
		for r in data().get("roads", []):
			if _point_in_rect(px, pz, r, 0.0):
				return true
	return false

static func _point_in_rect(px: float, pz: float, r: Dictionary, margin: float) -> bool:
	var cx := _f(r.get("x", 0))
	var cz := _f(r.get("z", 0))
	var hw := _f(r.get("w", 0)) * 0.5 + margin
	var hd := _f(r.get("d", 0)) * 0.5 + margin
	return absf(px - cx) <= hw and absf(pz - cz) <= hd

static func _point_in_building(px: float, pz: float, margin: float = 0.0) -> bool:
	for b in buildings():
		if _point_in_rect(px, pz, b, margin):
			return true
	return false

## CR-23 矩形裁剪：把地面薄板按建筑占地切分，穿楼部分不生成（道路/人行道/绿带共用）。
## rects 元素为 [x0,z0,x1,z1]；逐栋做矩形差分（最多切成 4 块）。
static func _clip_rects(x: float, z: float, w: float, d: float) -> Array:
	var rects: Array = [[x - w * 0.5, z - d * 0.5, x + w * 0.5, z + d * 0.5]]
	for b in buildings():
		var bx0 := _f(b["x"]) - _f(b["w"]) * 0.5
		var bx1 := _f(b["x"]) + _f(b["w"]) * 0.5
		var bz0 := _f(b["z"]) - _f(b["d"]) * 0.5
		var bz1 := _f(b["z"]) + _f(b["d"]) * 0.5
		var next: Array = []
		for r_v in rects:
			var r: Array = r_v
			var ix0: float = maxf(r[0], bx0)
			var iz0: float = maxf(r[1], bz0)
			var ix1: float = minf(r[2], bx1)
			var iz1: float = minf(r[3], bz1)
			if ix0 >= ix1 or iz0 >= iz1:
				next.append(r)
				continue
			if r[0] < ix0:
				next.append([r[0], r[1], ix0, r[3]])
			if ix1 < r[2]:
				next.append([ix1, r[1], r[2], r[3]])
			if r[1] < iz0:
				next.append([ix0, r[1], ix1, iz0])
			if iz1 < r[3]:
				next.append([ix0, iz1, ix1, r[3]])
		rects = next
	return rects

static func _slab_clipped(x: float, z: float, w: float, d: float, top: float, color: Color, thickness: float = 0.2, kind: String = "flat", ground_base: float = 0.0) -> void:
	for r_v in _clip_rects(x, z, w, d):
		var r: Array = r_v
		var rw: float = r[2] - r[0]
		var rd: float = r[3] - r[1]
		if rw < 0.05 or rd < 0.05:
			continue
		slab((r[0] + r[2]) * 0.5, (r[1] + r[3]) * 0.5, rw, rd, top, color, false, thickness, ground_base, kind)

static func col(name: String) -> Color:
	var colors: Dictionary = data().get("colors", {})
	return Color.html(str(colors.get(name, "#ffffff")))

static func _f(v: Variant) -> float:
	return float(v)

## 地面薄板（中心 x/z，尺寸 w/d，顶面高度 top）。ground_base 为该处
## 碰撞地面高度（校内 0、校外 -0.05），无碰撞薄板按 top-ground_base
## 登记视觉偏移供脚底贴地（见 _ground_rects 说明）；带碰撞薄板顶面
## 即碰撞面，不登记。屋顶 slab 带碰撞同理不登记。
## G3：kind 为 wb.gd 地面材质（asphalt/paving/plaza/grass/track/court/flat），
## 只换材质批次、不动顶面/厚度/碰撞，脚陷地注册表零影响（审计 §6.3 隔离）。
static func slab(x: float, z: float, w: float, d: float, top: float, color: Color, collide: bool = false, thickness: float = 0.2, ground_base: float = 0.0, kind: String = "flat") -> void:
	# 地面薄板入地面批次不投阴影(贴地薄板阴影不可见),视觉顶面/碰撞不变
	WB.box(Vector3(x, top - thickness * 0.5, z), Vector3(w, thickness, d), color, collide, 0.0, kind)
	if not collide and top - ground_base > 0.001:
		_ground_rects.append([x - w * 0.5, z - d * 0.5, x + w * 0.5, z + d * 0.5, top - ground_base])

## use_blender 由 main 按版本模式传（edition=="fine" 才 true，
## 默认标准版 false；参数默认值 true 仅供独立校验脚本直调）：
## true 时逐栋查 BlenderBuildings
## GLB 是否可用，可用栋经 WB.suppress_visual 抑制程序化外观视觉
## （碰撞/室内/入口斜坡碰撞/植被队列保留），缺失栋整栋回退程序化；
## Landmarks 同理逐部件抑制（广场恒程序化）；校门基座随 gate.glb 抑制。
## WB.finalize() 后放置 GLB 外观壳体。use_blender=false 为程序化回滚，
## 行为与旧版逐实例一致。
static func build(parent: Node3D, use_blender: bool = true) -> void:
	_parent = parent
	_use_blender_props = use_blender
	BlenderProps.reset_static()
	_ground_rects.clear()
	_ground_circles.clear()
	WB.begin(parent)
	CampusVegetation.reset() # G4 植被登记队列（灌木/草地/花坛，main 建批）
	_ground()
	for r in data().get("roads", []):
		_road(r)
	for a in areas():
		match str(a.get("kind", "")):
			"plaza":
				_plaza(a)
			"parking":
				_parking(a)
			"track":
				_track(a)
			"basketball":
				_basketball(a)
	_sidewalks()
	for b in buildings():
		WB.suppress_visual = use_blender \
			and BlenderBuildings.available(BlenderBuildings.slug_for_building(b))
		_building(b)
	WB.suppress_visual = false
	Landmarks.build(use_blender)
	_perimeter()
	WB.suppress_visual = use_blender and BlenderBuildings.available("gate")
	_gate_base()
	WB.suppress_visual = false
	_outside()
	_ground_details() # G3 井盖/排水/路缘/水洼/积雪斑（纯视觉，顶面贴各区域视觉面）
	# G4 路缘（vegetation queue_curb_run）顶面脚底偏移并入注册表（见 vegetation）
	for r_v in CampusVegetation.drain_curb_rects():
		_ground_rects.append(r_v)
	_fine_extras()
	WB.finalize()
	if use_blender:
		BlenderBuildings.build(parent, buildings())
		BlenderProps.flush_static(parent)

## 精细版静态道具替换：GLB 可用时登记 MultiMesh 变换并抑制随后
## 程序化视觉（碰撞保留，WB.suppress_visual 语义），返回是否已替换；
## 调用方在道具程序化段后 _prop_end(active) 复位。GLB 缺失/标准版
## 返回 false，程序化段原样生成。pos=道具地面中心（同 GLB 原点）。
static func _prop_begin(slug: String, pos: Vector3, yaw: float = 0.0,
		scale: float = 1.0) -> bool:
	if not _use_blender_props or not BlenderProps.available(slug):
		return false
	BlenderProps.queue_static(slug, Transform3D(
		Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale), pos))
	WB.suppress_visual = true
	return true


static func _prop_end(active: bool) -> void:
	if active:
		WB.suppress_visual = false


## 精细版新增件（无程序化对应，标准版不生成）：自行车棚×4（教学楼1
## 南侧/宿舍南侧空地，开口朝南）+ 消防栓×4（人行道边）。仅 GLB
## 可用时登记并加碰撞，缺失则整件不出现（不留隐形障碍）。
static func _fine_extras() -> void:
	if not _use_blender_props:
		return
	if BlenderProps.available("bike_rack"):
		for pos in [Vector3(10, 0, 119), Vector3(56, 0, 119),
				Vector3(-20, 0, -121), Vector3(70, 0, -121)]:
			BlenderProps.queue_static("bike_rack", Transform3D(Basis.IDENTITY, pos))
			WB.collide_box(pos + Vector3(0, 1.3, 0), Vector3(6.0, 2.6, 2.2))
	if BlenderProps.available("fire_hydrant"):
		for pos in [Vector3(-84, 0, 142), Vector3(85, 0, -96),
				Vector3(-76, 0, -96), Vector3(73, 0, 124)]:
			BlenderProps.queue_static("fire_hydrant",
				Transform3D(Basis(Vector3.UP, pos.x * 0.37), pos))
			WB.collide_box(pos + Vector3(0, 0.4, 0), Vector3(0.45, 0.8, 0.45))


static func _campus_size() -> Vector2:
	var sz: Array = data().get("meta", {}).get("campus_size", [427, 326])
	return Vector2(_f(sz[0]), _f(sz[1]))

static func _ground() -> void:
	# 校园基底：草地 + 整体铺装（427x326m 量算尺寸）
	var sz := _campus_size()
	slab(0, 0, sz.x, sz.y, 0.0, G_GRASS_DARK, true, 0.4, 0.0, "grass")
	slab(0, 0, sz.x - 6, sz.y - 6, 0.06, G_BASE, false, 0.12, 0.0, "flat")

## G3 标线漆薄片：中心贴视觉顶面（厚 0.012，顶面高出路面 6mm 为漆层，
## 脚底偏移仍按路面顶面登记，6mm 不陷脚）；入 marking 批次（磨损灰白+
## 颗粒粗糙度，雨天湿润分区见 wb.gd），不投阴影、无碰撞。
static func _mark(x: float, z: float, w: float, d: float, top: float, color: Color = G_MARK, yaw: float = 0.0) -> void:
	WB.box(Vector3(x, top, z), Vector3(w, 0.012, d), color, false, yaw, "marking")

static func _road(r: Dictionary) -> void:
	var x := _f(r["x"])
	var z := _f(r["z"])
	var w := _f(r["w"])
	var d := _f(r["d"])
	# G3 脚陷地核对：校外南路（z=178）碰撞基面为校外地面 -0.05，
	# 视觉顶面 0.14 的真实偏移是 0.19 而非按校内基面登记的 0.14，须修正
	var sz := _campus_size()
	var ground_base := -0.05 if (absf(z) > sz.y * 0.5 or absf(x) > sz.x * 0.5) else 0.0
	_slab_clipped(x, z, w, d, 0.14, G_ASPHALT, 0.2, "asphalt", ground_base)
	# 磨损修补斑块（确定性深浅交替，沥青老化/补丁感；贴顶面不改偏移登记）
	var along := maxf(w, d)
	var patch_n := int(along / 26.0)
	for i in patch_n:
		var t := -along * 0.5 + 13.0 + i * 26.0
		var off := (2.2 if i % 2 == 0 else -2.2)
		var px := x + (t if w > d else off)
		var pz := z + (off if w > d else t)
		if _point_in_building(px, pz):
			continue
		WB.box(Vector3(px, 0.1405, pz),
			Vector3(7.0, 0.01, 3.4) if w > d else Vector3(3.4, 0.01, 7.0),
			Color.html("#56585a") if i % 2 == 0 else Color.html("#66686a"),
			false, 0.0, "asphalt")
	# 中心虚线 + 两侧边缘实线（磨损灰白）
	if w > d: # 东西向
		var n := int(w / 8.0)
		for i in n:
			var lx := x - w * 0.5 + 4.0 + i * 8.0
			if not _point_in_building(lx, z):
				_mark(lx, z, 3.0, 0.25, 0.14)
		for sd in [-1.0, 1.0]:
			_mark(x, z + sd * (d * 0.5 - 0.45), w - 1.0, 0.18, 0.14)
	else: # 南北向
		var n := int(d / 8.0)
		for i in n:
			var lz := z - d * 0.5 + 4.0 + i * 8.0
			if not _point_in_building(x, lz):
				_mark(x, lz, 0.25, 3.0, 0.14)
		for sd in [-1.0, 1.0]:
			_mark(x + sd * (w * 0.5 - 0.45), z, 0.18, d - 1.0, 0.14)

static func _sidewalks() -> void:
	# 主干道人行道 + 路缘石（浅色铺装带）
	for x in [-88.0, -76.0, 73.0, 85.0]:
		_slab_clipped(x, 0, 2.6, 320, 0.17, G_SIDEWALK, 0.2, "paving")
	for z in [-111.0, -99.0]:
		_slab_clipped(0, z, 420, 2.6, 0.17, G_SIDEWALK, 0.2, "paving")
	# 主路口斑马线（广场南北口 + 北干道）：条纹在纵向路面内，贴路面顶面
	# 0.14（旧 0.17 悬空 3cm 且脚底偏移按路面登记，鞋底陷进漆面）
	for cz2 in [-105.0, -30.0]:
		for i in range(6):
			_mark(-86.0 + i * 1.7, cz2, 0.9, 8.0, 0.14)
			_mark(74.5 + i * 1.7, cz2, 0.9, 8.0, 0.14)
	# 非机动车道（主干道两侧绿带）+ 减速带（校门内）
	for bx in [-85.2, -78.8, 75.8, 82.2]:
		_slab_clipped(bx, 0, 1.1, 300, 0.16, G_BIKE, 0.06, "asphalt")
	for i in range(3):
		WB.box(Vector3(-50, 0.22, 118.0 + i * 6.0), Vector3(9.0, 0.12, 0.7), G_MARK_YELLOW, false, 0.0, "marking")
	# 教学/实训楼间绿化带（楼间硬化+草坪+灌木，参考 §1.4）
	for gx in [33.0, -133.0]:
		for gz in [80.0, 30.0]:
			slab(gx, gz, 64, 15, 0.17, G_GRASS, false, 0.1, 0.0, "grass")
			slab(gx, gz, 64, 3.2, 0.2, G_PATH, false, 0.08, 0.0, "paving")
			# G4 植被：灌木成簇替几何球 + 草地多色面片/草丛（避中央步道）+ 绿化带路缘收边
			for i in range(9):
				CampusVegetation.queue_shrub(Vector3(gx - 28.0 + i * 7.0, 0.17, gz - 5.2), 2.1)
				CampusVegetation.queue_shrub(Vector3(gx - 28.0 + i * 7.0, 0.17, gz + 5.2), 2.1)
			CampusVegetation.queue_grass_area(gx, gz - 4.6, 62, 5.4, 0.17, 26, 90,
				int(gx * 10.0 + gz))
			CampusVegetation.queue_grass_area(gx, gz + 4.6, 62, 5.4, 0.17, 26, 90,
				int(gx * 10.0 - gz))
			CampusVegetation.queue_curb_run(Vector3(gx - 32.0, 0, gz - 7.6),
				Vector3(gx + 32.0, 0, gz - 7.6), 0.3)
			CampusVegetation.queue_curb_run(Vector3(gx - 32.0, 0, gz + 7.6),
				Vector3(gx + 32.0, 0, gz + 7.6), 0.3)
	# 北排宿舍前草坪带
	_slab_clipped(18, -118, 380, 7, 0.17, G_GRASS, 0.1, "grass")
	# G4 植被：北排草坪带色彩层次/草丛（分段登记，避楼体段由面片压楼基座裙边无碍）
	for seg_i in range(6):
		CampusVegetation.queue_grass_area(-160.0 + seg_i * 64.0, -118, 60, 6.2, 0.17,
			22, 70, 900 + seg_i)
	# v0.1.2 北排五栋拉开间距后,楼间空地做绿化带+南北步道(数据驱动,随 campus.json)
	var north_row: Array = []
	for b in buildings():
		if _f(b["z"]) < -120.0:
			north_row.append(b)
	north_row.sort_custom(func(a: Dictionary, b2: Dictionary) -> bool: return _f(a["x"]) < _f(b2["x"]))
	for i in range(north_row.size() - 1):
		var left_edge := _f(north_row[i]["x"]) + _f(north_row[i]["w"]) * 0.5
		var right_edge := _f(north_row[i + 1]["x"]) - _f(north_row[i + 1]["w"]) * 0.5
		var gap_w := right_edge - left_edge
		if gap_w < 4.0:
			continue
		var gap_cx := (left_edge + right_edge) * 0.5
		slab(gap_cx, -136, gap_w - 1.0, 34, 0.17, G_GRASS, false, 0.1, 0.0, "grass")
		slab(gap_cx, -128, 3.0, 42, 0.2, G_PATH, false, 0.08, 0.0, "paving") # 步道通向北干道
		# G4 植被：楼间灌木成簇 + 草地层次（避中央步道两侧登记）
		for j in range(3):
			CampusVegetation.queue_shrub(
				Vector3(gap_cx + (3.2 if j % 2 == 0 else -3.2), 0.17, -146.0 + j * 9.0), 2.0)
		CampusVegetation.queue_grass_area(gap_cx - 3.4, -136, 4.6, 32, 0.17, 14, 45,
			int(gap_cx * 10.0))
		CampusVegetation.queue_grass_area(gap_cx + 3.4, -136, 4.6, 32, 0.17, 14, 45,
			int(gap_cx * 10.0) + 5)
	# 校门前斑马线
	for i in range(7):
		_mark(-62 + i * 4.0, 146, 2.2, 7.0, 0.06)
	# 宣传栏（广场两侧）+ 长椅/垃圾桶：精细版逐件 GLB 替换
	# （bulletin_board 长轴 z 双面朝 ±x / bench 靠背 -z / trash_bin，
	# 原点地面中心同程序化底面，碰撞保留），缺失逐件回退程序化。
	for i in range(4):
		var bx := -78.0 if i % 2 == 0 else -14.0
		var bz := 30.0 + i * 22.0
		var bb := _prop_begin("bulletin_board", Vector3(bx, 0, bz))
		WB.box(Vector3(bx, 1.25, bz), Vector3(0.18, 1.7, 4.6), col("frame"), true)
		WB.box(Vector3(bx, 1.35, bz), Vector3(0.10, 1.35, 4.2), Color.html("#e8e4d8"))
		WB.box(Vector3(bx, 2.25, bz), Vector3(0.5, 0.14, 5.0), col("roof"))
		_prop_end(bb)
	for i in range(10):
		var px := -72.0 + (i % 2) * 52.0
		var pz := 18.0 + i * 9.0
		var bn := _prop_begin("bench", Vector3(px, 0, pz))
		WB.box(Vector3(px, 0.48, pz), Vector3(1.9, 0.12, 0.55), col("wood"), true)
		WB.box(Vector3(px, 0.78, pz - 0.28), Vector3(1.9, 0.5, 0.10), col("wood"))
		_prop_end(bn)
		var tb := _prop_begin("trash_bin", Vector3(px + 1.5, 0, pz), float(i) * 0.7)
		WB.cyl(Vector3(px + 1.5, 0.38, pz), Vector3(0.55, 0.76, 0.55), Color.html("#3f6b4f"), true)
		_prop_end(tb)

static func _plaza(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"])
	var d := _f(a["d"])
	slab(x, z, w, d, 0.18, G_PLAZA, false, 0.2, 0.0, "plaza")
	# 两侧绿化带
	slab(x - w * 0.5 + 4.5, z, 8, d - 8, 0.24, G_GRASS, false, 0.2, 0.0, "grass")
	slab(x + w * 0.5 - 4.5, z, 8, d - 8, 0.24, G_GRASS, false, 0.2, 0.0, "grass")
	# G4 植被：广场绿化带草地多色面片/草丛（灌木/花坛见 landmarks 广场段）
	CampusVegetation.queue_grass_area(x - w * 0.5 + 4.5, z, 7.0, d - 10.0, 0.24, 40, 150, 7001)
	CampusVegetation.queue_grass_area(x + w * 0.5 - 4.5, z, 7.0, d - 10.0, 0.24, 40, 150, 7002)
	# 中央轴线
	slab(x, z, 14, d, 0.21, G_PLAZA_AXIS, false, 0.2, 0.0, "plaza")
	# 菱形拼花（简化为斜线网格，石材嵌条入 plaza 批次）
	for i in range(-4, 5):
		WB.box(Vector3(x, 0.21, z + i * 12.0), Vector3(16, 0.012, 0.35), G_PLAZA_LINE, false, PI / 4.0, "plaza")
		WB.box(Vector3(x, 0.21, z + i * 12.0), Vector3(16, 0.012, 0.35), G_PLAZA_LINE, false, -PI / 4.0, "plaza")
	WB.label(str(a["name"]), Vector3(x, 6, z), 2.2)

static func _parking(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"])
	var d := _f(a["d"])
	slab(x, z, w, d, 0.16, G_ASPHALT, false, 0.2, 0.0, "asphalt")
	# 车位线
	for row in [-0.28, 0.28]:
		var rz: float = z + row * d
		for i in range(14):
			var lx := x - w * 0.5 + 4.0 + i * 6.0
			_mark(lx, rz, 0.2, 7.0, 0.16)
	# CR-12：程序化车已删，停车场只保留 main.gd 的 Kenney 轿车，避免同车位重叠。
	# 无障碍车位（蓝）+ 周边绿篱 + 出入口箭头
	WB.box(Vector3(x - w * 0.5 + 7.0, 0.16, z - d * 0.5 + 4.0), Vector3(5.0, 0.012, 6.0), Color.html("#3d5f96"), false, 0.0, "marking")
	# G4 植被：停车场绿篱成簇 + 土带/路缘收边
	CampusVegetation.queue_box(Vector3(x, 0.1, z - d * 0.5 - 1.2),
		Vector3(w - 2.0, 0.2, 1.7), CampusVegetation.SOIL)
	CampusVegetation.queue_curb_run(Vector3(x - w * 0.5 + 1.0, 0, z - d * 0.5 - 2.2),
		Vector3(x + w * 0.5 - 1.0, 0, z - d * 0.5 - 2.2), 0.3)
	for i in range(11):
		CampusVegetation.queue_shrub(
			Vector3(x - w * 0.5 + 3.0 + i * 6.0, 0.16, z - d * 0.5 - 1.2), 2.3)
	_mark(x, z + d * 0.5 - 3.0, 0.5, 4.0, 0.16)
	_mark(x, z + d * 0.5 - 0.6, 1.8, 0.5, 0.16)
	WB.label(str(a["name"]), Vector3(x, 5, z), 2.0)

static func _capsule_slab(cx: float, cz: float, w: float, d: float, top: float, color: Color, kind: String = "flat") -> void:
	# 胶囊形场地：中间矩形 + 两端半圆（圆柱）；G3 两端圆盘入同 kind 批次
	# （track/grass 材质与矩形段一致，圆盘网格由 wb._mesh 按 kind 选圆柱）
	var straight := d - w
	slab(cx, cz, w, straight, top, color, false, 0.16, 0.0, kind)
	var disc_kind := kind + "cyl" if kind in ["grass", "track", "court"] else "flatcyl"
	WB.cyl(Vector3(cx, top - 0.08, cz - straight * 0.5), Vector3(w, 0.16, w), color, false, 0.0, disc_kind)
	WB.cyl(Vector3(cx, top - 0.08, cz + straight * 0.5), Vector3(w, 0.16, w), color, false, 0.0, disc_kind)
	_ground_circles.append([cx, cz - straight * 0.5, w * 0.5, top])
	_ground_circles.append([cx, cz + straight * 0.5, w * 0.5, top])

static func _track(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"]) # 92
	var d := _f(a["d"]) # 177，400m 标准跑道外廓
	_capsule_slab(x, z, w, d, 0.2, G_TRACK, "track")
	_capsule_slab(x, z, w - 24, d - 24, 0.26, G_GRASS, "grass")
	# G4 植被：内场草环（球场外）色彩层次/草丛，球场条纹面不登记免显荒。
	# v0.3.0 遗留修复：原侧条 x±38.5 落在跑道分道线上（内场草宽 68 即 x±34，
	# 球场条纹同宽，侧边无草环），草地斑块/草丛压跑道；两端区 56×20 四角
	# 越出内场胶囊弯道同样压跑道。改为仅两端半圆内场区（36×14，z±63，
	# 角点在胶囊内），侧条删除。
	CampusVegetation.queue_grass_area(x, z - 63.0, 36, 14, 0.26, 30, 90, 8001)
	CampusVegetation.queue_grass_area(x, z + 63.0, 36, 14, 0.26, 30, 90, 8002)
	# 足球场 105x68，绿白条纹
	for i in range(10):
		var sz := z - 52.5 + 5.25 + i * 10.5
		var c := G_GRASS if i % 2 == 0 else G_GRASS_DARK
		slab(x, sz, 68, 10.5, 0.3, c, false, 0.08, 0.0, "grass")
	# 足球场边线 + 中线
	_mark(x - 34, z, 0.3, 105, 0.30)
	_mark(x + 34, z, 0.3, 105, 0.30)
	_mark(x, z - 52.5, 68, 0.3, 0.30)
	_mark(x, z + 52.5, 68, 0.3, 0.30)
	_mark(x, z, 68, 0.3, 0.30)
	# 中圈（小段拼圆）
	for i in range(28):
		var ang := TAU * i / 28.0
		_mark(x + cos(ang) * 9.15, z + sin(ang) * 9.15, 2.1, 0.3, 0.30, G_MARK, -ang)
	# 跑道直道分道线
	for lane in range(1, 6):
		var off := w * 0.5 - lane * 2.2
		_mark(x - off, z, 0.18, d - w, 0.20)
		_mark(x + off, z, 0.18, d - w, 0.20)
	# 弯道分道线（三道折线段）+ 罚球区线
	for lane in range(1, 4):
		var r := w * 0.5 - lane * 2.2
		for sd in [-1.0, 1.0]:
			for i in range(15):
				var ang := PI * i / 14.0
				_mark(x + cos(ang) * r, z + sd * ((d - w) * 0.5 + sin(ang) * r),
					2.6, 0.18, 0.20, G_MARK, -ang if sd > 0 else ang)
	for sd in [-1.0, 1.0]:
		_mark(x - 20.0, z + sd * 44.0, 0.3, 17, 0.30)
		_mark(x + 20.0, z + sd * 44.0, 0.3, 17, 0.30)
		_mark(x, z + sd * 35.5, 40, 0.3, 0.30)
	# 跳远沙坑（东直道内侧）+ 助跑道
	slab(x + 38.0, z + 30.0, 3.0, 9.0, 0.3, Color.html("#cbb489"), false, 0.08, 0.0, "grass") # 沙坑借草坪颗粒材质
	slab(x + 38.0, z + 14.0, 1.3, 22.0, 0.27, G_TRACK, false, 0.06, 0.0, "track")
	# 四角高杆灯 + 看台前旗杆（v0.1.2 看台在东侧，旗杆随之东移）
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var lx: float = x + sx * (w * 0.5 + 4.0)
			var lz: float = z + sz * (d * 0.5 - 6.0)
			WB.cyl(Vector3(lx, 7.0, lz), Vector3(0.32, 14.0, 0.32), col("frame"), true)
			WB.box(Vector3(lx - sx * 0.8, 14.2, lz), Vector3(1.9, 0.7, 0.35), Color.html("#e8e4d8"), false, 0, "glow")
	# v0.1.2 看台移至东侧:主席台前旗杆同步移至东侧看台前(x=168.8,红毯入口西侧)
	# 看台前旗杆精细版换 flagpole GLB（原高 12m，GLB 全高 18.85，
	# 等比缩 0.64 对齐原杆高；红旗朝 +x 同程序化西侧展开方向取舍：
	# 程序化旗在杆西，GLB 旗朝东，旋转 PI 使旗回西侧）
	var fp := _prop_begin("flagpole", Vector3(168.8, 0, z), PI, 0.64)
	WB.cyl(Vector3(168.8, 6.0, z), Vector3(0.16, 12.0, 0.16), Color.html("#c9ced4"))
	WB.box(Vector3(168.0, 11.2, z), Vector3(1.7, 1.1, 0.07), col("red"))
	_prop_end(fp)
	# 球门（精细版 soccer_goal GLB：门口朝 -z/球网 +z，北门转 PI
	# 使球网朝北；原无碰撞，替换后仍无碰撞）
	for s in [-1.0, 1.0]:
		var gz: float = z + s * 52.5
		var sg := _prop_begin("soccer_goal", Vector3(x, 0, gz),
			PI if s < 0.0 else 0.0)
		WB.box(Vector3(x - 3.66, 1.22, gz), Vector3(0.15, 2.44, 0.15), col("white"))
		WB.box(Vector3(x + 3.66, 1.22, gz), Vector3(0.15, 2.44, 0.15), col("white"))
		WB.box(Vector3(x, 2.44, gz), Vector3(7.5, 0.15, 0.15), col("white"))
		_prop_end(sg)
	WB.label(str(a["name"]), Vector3(x, 8, z), 2.4)

static func _basketball(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"]) # 109
	var d := _f(a["d"]) # 63
	slab(x, z, w, d, 0.18, Color.html("#8a877c"), false, 0.2, 0.0, "paving")
	# v0.1.2 用户实景修正:球场改竖向——长边南北向(15 宽 x 28 长),篮架在南北两端。
	# 6 列 x 2 行共 12 块:列距 18m(场间 3m)、行距 32m(场间 4m),
	# 总占地 x 84.5..189.5 / z -99..-39,不超出原范围(82.5..191.5 / -100.5..-37.5)。
	# 地图 map_panel 篮球场格子绘制需同步为 6x2 竖格(中心公式见下,本文件外)。
	for ix in range(6):
		for iz in range(2):
			var cx := x - 45.0 + ix * 18.0
			var cz := z - 16.0 + iz * 32.0
			slab(cx, cz, 15, 28, 0.24, G_COURT, false, 0.1, 0.0, "court")
			# 磨损褪色斑块（确定性）
			WB.box(Vector3(cx + 3.0 - float((ix + iz) % 3) * 3.0, 0.24, cz - 6.0 + float((ix * 2 + iz) % 5) * 3.0),
				Vector3(3.2, 0.012, 5.0), Color.html("#64866c"), false, 0.0, "court")
			# 边线 + 中线（横贯东西向）
			for sx in [-1.0, 1.0]:
				_mark(cx + sx * 7.3, cz, 0.22, 27.6, 0.24)
			for sz in [-1.0, 1.0]:
				_mark(cx, cz + sz * 13.8, 14.6, 0.22, 0.24)
			_mark(cx, cz, 14.6, 0.22, 0.24)
			# 中圈（红盘 + 白圈描边段）
			WB.cyl(Vector3(cx, 0.24, cz), Vector3(3.6, 0.012, 3.6), G_COURT_RED, false, 0.0, "courtcyl")
			for i in range(14):
				var ang := TAU * i / 14.0
				_mark(cx + cos(ang) * 1.8, cz + sin(ang) * 1.8, 0.85, 0.2, 0.24, G_MARK, -ang)
			for sd in [-1.0, 1.0]: # sd=-1 北端篮架, +1 南端篮架
				# 红色三秒区 + 罚球圈（竖向:宽 4.9 东西向,深 5.8 南北向）
				WB.box(Vector3(cx, 0.24, cz + sd * 11.0), Vector3(4.9, 0.012, 5.8), G_COURT_RED, false, 0.0, "court")
				WB.cyl(Vector3(cx, 0.24, cz + sd * 8.1), Vector3(3.6, 0.012, 3.6), G_COURT_RED, false, 0.0, "courtcyl")
				# 三分弧（折线段近似,弧口朝向中线）
				for i in range(9):
					var t := -1.15 + i * 0.29
					_mark(cx + sin(t) * 6.4, cz + sd * (12.4 - cos(t) * 6.4),
						1.9, 0.2, 0.24, G_MARK, -sd * t)
				# 绿色篮球架:立柱+斜撑+篮板（红方框）+篮筐,朝向场内
				var hz: float = cz + sd * 13.1
				# 精细版 basketball_hoop GLB（篮板朝 -z/筐在立柱 -z 侧
				# 1.45m 同程序化；北端 sd=-1 筐朝场内 +z 故转 PI），
				# 立柱碰撞保留，缺失回退程序化。
				var hoop := _prop_begin("basketball_hoop", Vector3(cx, 0, hz),
					PI if sd < 0.0 else 0.0)
				WB.cyl(Vector3(cx, 1.95, hz), Vector3(0.26, 3.9, 0.26), Color.html("#2e6b4f"), true)
				WB.box_rot(Vector3(cx, 3.55, hz - sd * 0.55), Vector3(0.16, 0.16, 1.5), Color.html("#2e6b4f"), Vector3(sd * 0.5, 0, 0))
				WB.box(Vector3(cx, 3.45, hz - sd * 1.05), Vector3(1.8, 1.05, 0.1), col("white"))
				WB.box(Vector3(cx, 3.3, hz - sd * 1.12), Vector3(0.75, 0.55, 0.06), Color.html("#c0392b"))
				WB.box(Vector3(cx, 3.3, hz - sd * 1.14), Vector3(0.58, 0.4, 0.06), col("white"))
				WB.cyl(Vector3(cx, 3.05, hz - sd * 1.45), Vector3(0.46, 0.07, 0.46), Color.html("#d96c2c"))
				_prop_end(hoop)
	WB.label(str(a["name"]), Vector3(x, 7, z), 2.2)

## G2 建筑半写实全校推广（14 栋，样板主楼/教学楼1 手法数据驱动推广）：
## 墙面暖灰层次（按类型色差+逐层微差+同类楼逐栋微差）/瓷砖细缝或混凝土
## 颗粒（wb.gd wall_* kind，PBR 按类型）/窗框分格窗台/半反射玻璃/夜晚亮窗
## 拆批（亮窗比例与色温按类型，见 _semi_glass）/屋檐雨棚阳台空调排水管
## 屋顶设备招牌收边。细节全入 MultiMesh 批次，小件入 trim 不投阴影，
## 零新增碰撞、零改坐标尺寸楼层（数据仍在 campus.json）。
## type -> [墙色, 墙 kind, 亮窗比例, 屋面色, 腰线色]
const _SEMI_STYLE: Dictionary = {
	"main": ["#c9bfa9", "wall_main", 0.35, "#3a5578", "#3e5878"],
	"teaching": ["#d2c7b0", "wall_teach", 0.30, "#3a5578", "#3e5878"],
	"training": ["#c9c0aa", "wall_teach", 0.28, "#3a5578", "#3e5878"],
	"dorm": ["#d6cbb6", "wall_dorm", 0.45, "#3a5578", "#3e5878"],
	"canteen": ["#d0c6b4", "wall_canteen", 0.50, "#a8a9a4", "#3e5878"],
	"hall": ["#cbc4b8", "wall_hall", 0.25, "#b4b8b4", "#3e5878"],
}
const _SEMI_FRAME := "#39414a" # 深灰铝合金窗框
const _SEMI_TRIM := "#bfb49c" # 石材收口（窗台/窗下带/压顶/角柱）
const _SEMI_REVEAL := "#2e353c" # 窗洞暗边（进深阴影）
const _GLASS_UNLIT: Array[String] = ["#86a6ba", "#5f7f96", "#9db8c6", "#4e6a80"]
## 亮窗白天色（窗帘/百叶感）：宿舍食堂暖色温，教学办公中性偏冷；
## 夜晚 glass 批次统一暖自发光（main 驱动），叠加底色差形成色温分布。
const _GLASS_LIT_WARM: Array[String] = ["#c2b294", "#b3a888", "#c9b48f", "#a89a7e"]
const _GLASS_LIT_COOL: Array[String] = ["#b9c0b4", "#a7b4ae", "#c3c8bc", "#98a8a4"]

## 确定性散列（逐窗/逐栋分布可复现，不用随机数免每次生成不同）
static func _semi_hash(seed_v: int, i: int, f: int, side_i: int) -> int:
	return absi(seed_v * 31 + i * 17 + f * 7 + side_i * 13 + i * f * 3)

## 逐窗玻璃：返回 [kind, Color]。亮窗（hash 落入类型比例）入 "glass"
## 批次夜晚发光，未亮入 "semiglass"；首层食堂/场馆大厅亮窗比例更高。
static func _semi_glass(type: String, seed_v: int, i: int, f: int, side_i: int) -> Array:
	var style: Array = _SEMI_STYLE.get(type, _SEMI_STYLE["teaching"])
	var ratio := float(style[2])
	if f == 0 and type in ["canteen", "hall"]:
		ratio = minf(ratio + 0.25, 0.75)
	var h := _semi_hash(seed_v, i, f, side_i)
	if float(h % 100) < ratio * 100.0:
		var pal := _GLASS_LIT_WARM if type in ["dorm", "canteen"] else _GLASS_LIT_COOL
		return ["glass", Color.html(pal[h % pal.size()])]
	return ["semiglass", Color.html(_GLASS_UNLIT[h % _GLASS_UNLIT.size()])]

## 空调外机细节（格栅面+横条+顶盖+支架），小件入 trim 不投阴影
static func _semi_ac(x: float, y: float, z_face: float, side: float) -> void:
	WB.box(Vector3(x, y, z_face + side * 0.35), Vector3(0.95, 0.7, 0.55),
		Color.html("#d4d6d2"), false, 0, "trim")
	WB.box(Vector3(x, y, z_face + side * 0.65), Vector3(0.78, 0.52, 0.06),
		Color.html("#7d848a"), false, 0, "trim")
	for gy in [-0.16, 0.0, 0.16]:
		WB.box(Vector3(x, y + gy, z_face + side * 0.69), Vector3(0.70, 0.045, 0.03),
			Color.html("#565e64"), false, 0, "trim")
	WB.box(Vector3(x, y + 0.39, z_face + side * 0.35), Vector3(1.02, 0.08, 0.62),
		Color.html("#aeb3b0"), false, 0, "trim")
	WB.box(Vector3(x, y - 0.42, z_face + side * 0.28), Vector3(0.80, 0.08, 0.50),
		Color.html("#5c646b"), false, 0, "trim")

static func _building(b: Dictionary) -> void:
	var cx := _f(b["x"])
	var cz := _f(b["z"])
	var w := _f(b["w"])
	var d := _f(b["d"])
	var floors := int(b["floors"])
	var fh := _f(b.get("floor_height", 3.6))
	var type := str(b.get("type", "teaching"))
	var door_south := str(b.get("door", "south")) == "south"
	var s := 1.0 if door_south else -1.0
	var style: Array = _SEMI_STYLE.get(type, _SEMI_STYLE["teaching"])
	# 逐栋微差：同类型楼（如教学楼1/2/3）明度 ±2% 不完全克隆
	var seed_v := absi(str(b.get("name", "")).hash()) % 997
	var wall := Color.html(str(style[0]))
	wall = wall.darkened(0.02) if seed_v % 3 == 0 else wall.lightened(0.015) if seed_v % 3 == 1 else wall
	var wall_kind := str(style[1])
	var roof_c2 := Color.html(str(style[3]))
	var waist_c := Color.html(str(style[4]))
	var frame_c := Color.html(_SEMI_FRAME)
	var trim_c := Color.html(_SEMI_TRIM)
	var height := floors * fh
	# 基座（暖灰石材）
	slab(cx, cz, w + 3, d + 3, 0.35, Color.html("#a79d88"), true, 0.35)
	# 逐层外壳：整墙 + 窗洞暗边/半反射玻璃/窗框分格/窗台 + 窗间壁柱，
	# 教学/实训/主楼窗格较宽，宿舍小窗密排+南阳台，食堂大窗，艺体/党校竖条窗。
	var bay := 4.2
	var win_w := 2.3
	var win_h := 1.7
	match type:
		"training":
			bay = 3.6
			win_w = 2.0
		"dorm":
			bay = 4.0
			win_w = 1.9
			win_h = 1.5
		"canteen":
			bay = 4.8
			win_w = 3.4
			win_h = 2.3
		"hall":
			bay = 3.4
			win_w = 1.5
			win_h = fh - 1.1
		"main":
			bay = 3.1
			win_w = 1.9
			win_h = 2.0
	var nbay := maxi(3, int(w / bay))
	var bay_w := w / float(nbay)
	for f in floors:
		var y0 := 0.35 + f * fh
		var win_cy := y0 + fh * 0.55
		# 逐层色差：首层石材基座层压暗，上层隔层微差，避免大面积单色
		var wall_f := wall.darkened(0.13) if f == 0 else wall.darkened(0.03 if f % 2 == 1 else 0.0)
		for side in [-1.0, 1.0]:
			var wz: float = cz + side * (d * 0.5 - 0.15)
			var is_front: bool = side == s
			var side_i := 1 if side > 0.0 else 0
			# 整墙（碰撞）；首层正面留门洞：中央 5m，食堂/场馆另在 ±0.32w 处开 3.2m 侧门洞（CR-01）
			if f == 0 and is_front:
				var openings: Array = [[0.0, 5.0]]
				if type in ["canteen", "hall"]:
					openings = [[-w * 0.32, 3.2], [0.0, 5.0], [w * 0.32, 3.2]]
				var cursor := -w * 0.5
				for op_v in openings:
					var op: Array = op_v
					var op_x0: float = op[0] - op[1] * 0.5
					var op_x1: float = op[0] + op[1] * 0.5
					if op_x0 > cursor + 0.01:
						WB.box(Vector3(cx + (cursor + op_x0) * 0.5, y0 + fh * 0.5, wz),
							Vector3(op_x0 - cursor, fh, 0.3), wall_f, true, 0, wall_kind)
					# 门洞上方门楣（3.0m 以上封墙，净高 3.0m）
					WB.box(Vector3(cx + op[0], y0 + (3.0 + fh) * 0.5, wz),
						Vector3(op[1], fh - 3.0, 0.3), wall_f, true, 0, wall_kind)
					cursor = op_x1
				if cursor < w * 0.5 - 0.01:
					WB.box(Vector3(cx + (cursor + w * 0.5) * 0.5, y0 + fh * 0.5, wz),
						Vector3(w * 0.5 - cursor, fh, 0.3), wall_f, true, 0, wall_kind)
			else:
				# 整墙视觉逐层保留，碰撞在楼层循环后按立面合并为整高盒（并集不变）
				WB.box(Vector3(cx, y0 + fh * 0.5, wz), Vector3(w, fh, 0.3), wall_f, false, 0, wall_kind)
			# 窗阵列（门洞上方首层中央跳过）：暗边=窗框进深，玻璃逐窗深浅+亮窗拆批，
			# 中横档+竖梃分格（宽窗双竖梃、竖条窗双横档），石材窗台
			for i in nbay:
				var wx := cx - w * 0.5 + bay_w * (i + 0.5)
				if f == 0 and is_front and absf(wx - cx) < 3.4:
					continue
				if f == 0 and is_front and type in ["canteen", "hall"] and absf(absf(wx - cx) - w * 0.32) < 2.3:
					continue
				var g := _semi_glass(type, seed_v, i, f, side_i)
				WB.box(Vector3(wx, win_cy, wz + side * 0.135), Vector3(win_w + 0.24, win_h + 0.24, 0.07),
					Color.html(_SEMI_REVEAL), false, 0, "trim")
				WB.box(Vector3(wx, win_cy, wz + side * 0.17), Vector3(win_w, win_h, 0.1),
					g[1], false, 0, str(g[0]))
				WB.box(Vector3(wx, win_cy, wz + side * 0.23), Vector3(win_w, 0.09, 0.06),
					frame_c, false, 0, "trim")
				if win_w > 2.6: # 食堂大窗双竖梃三分格
					for vx in [-win_w / 6.0, win_w / 6.0]:
						WB.box(Vector3(wx + vx, win_cy, wz + side * 0.23), Vector3(0.07, win_h, 0.07),
							frame_c, false, 0, "trim")
				elif type == "hall": # 竖条窗：中竖梃+上下横档
					WB.box(Vector3(wx, win_cy, wz + side * 0.23), Vector3(0.07, win_h, 0.07),
						frame_c, false, 0, "trim")
					for hy in [-win_h * 0.25, win_h * 0.25]:
						WB.box(Vector3(wx, win_cy + hy, wz + side * 0.23), Vector3(win_w, 0.07, 0.06),
							frame_c, false, 0, "trim")
				else:
					WB.box(Vector3(wx, win_cy, wz + side * 0.23), Vector3(0.07, win_h, 0.07),
						frame_c, false, 0, "trim")
				WB.box(Vector3(wx, win_cy - win_h * 0.5 - 0.07, wz + side * 0.2),
					Vector3(win_w + 0.25, 0.13, 0.34), trim_c, false, 0, "trim")
				# 宿舍南阳台：挑板+侧挡板+栏板+栏杆竖条+压顶（上层）
				if type == "dorm" and is_front and f > 0:
					# 阳台视觉逐间保留，碰撞按层合并长盒（见楼层循环后）
					WB.box(Vector3(wx, y0 + 0.06, wz + side * 0.85), Vector3(2.7, 0.14, 1.5),
						trim_c, false, 0, "trim")
					WB.box(Vector3(wx, y0 + 0.62, wz + side * 1.55), Vector3(2.7, 1.0, 0.12),
						Color.html("#c9c2ae"), false, 0, "trim")
					WB.box(Vector3(wx, y0 + 1.16, wz + side * 1.55), Vector3(2.7, 0.09, 0.16),
						frame_c, false, 0, "trim")
					for bx2 in [-1.29, 1.29]: # 侧挡板
						WB.box(Vector3(wx + bx2, y0 + 0.62, wz + side * 0.85), Vector3(0.12, 1.0, 1.5),
							Color.html("#c9c2ae"), false, 0, "trim")
					for bi in range(5): # 栏板外竖条（栏杆节奏）
						WB.box(Vector3(wx - 1.08 + bi * 0.54, y0 + 0.62, wz + side * 1.63),
							Vector3(0.06, 0.92, 0.05), frame_c, false, 0, "trim")
			# 深蓝腰线（层间檐口条）+ 腰线下细石条 + 首层勒脚
			WB.box(Vector3(cx, y0 + fh - 0.2, wz + side * 0.1), Vector3(w + 0.35, 0.4, 0.46), waist_c)
			WB.box(Vector3(cx, y0 + fh - 0.50, wz + side * 0.17), Vector3(w + 0.2, 0.12, 0.16),
				Color.html("#a99e86"), false, 0, "trim")
			if f == 0 and not is_front:
				WB.box(Vector3(cx, y0 + 0.32, wz + side * 0.06), Vector3(w + 0.15, 0.65, 0.4),
					Color.html("#6e675a"), false, 0, "trim")
			elif f == 0 and is_front:
				# 正面勒脚避开门洞：只做门洞两侧段（中央门洞 5m，侧门洞一并避开）
				var skirt_open: Array = [[0.0, 5.0]]
				if type in ["canteen", "hall"]:
					skirt_open = [[-w * 0.32, 3.2], [0.0, 5.0], [w * 0.32, 3.2]]
				var scursor := -w * 0.5
				for sop_v in skirt_open:
					var sop: Array = sop_v
					var sop_x0: float = sop[0] - sop[1] * 0.5
					if sop_x0 > scursor + 0.01:
						WB.box(Vector3(cx + (scursor + sop_x0) * 0.5, y0 + 0.32, wz + side * 0.06),
							Vector3(sop_x0 - scursor, 0.65, 0.4), Color.html("#6e675a"), false, 0, "trim")
					scursor = sop[0] + sop[1] * 0.5
				if scursor < w * 0.5 - 0.01:
					WB.box(Vector3(cx + (scursor + w * 0.5) * 0.5, y0 + 0.32, wz + side * 0.06),
						Vector3(w * 0.5 - scursor, 0.65, 0.4), Color.html("#6e675a"), false, 0, "trim")
			# 窗间壁柱（立面进退层次，首层正面避开门洞；宿舍正面阳台间亦成立）
			for pi in range(nbay + 1):
				var px2 := cx - w * 0.5 + bay_w * pi
				if f == 0 and is_front and absf(px2 - cx) < 3.2:
					continue
				WB.box(Vector3(px2, y0 + fh * 0.5, wz + side * 0.19), Vector3(0.30, fh, 0.14),
					wall_f.darkened(0.08), false, 0, "trim")
			# 窗下通长石材带（宿舍正面 上层被阳台栏板遮挡，跳过省实例）
			if not (type == "dorm" and is_front and f > 0):
				var band_y := win_cy - win_h * 0.5 - 0.26
				if f == 0 and is_front:
					for seg in [-1.0, 1.0]:
						var seg_len := w * 0.5 - 3.0
						WB.box(Vector3(cx + seg * (3.0 + seg_len * 0.5), band_y, wz + side * 0.20),
							Vector3(seg_len, 0.16, 0.20), trim_c, false, 0, "trim")
				else:
					WB.box(Vector3(cx, band_y, wz + side * 0.20), Vector3(w + 0.1, 0.16, 0.20),
						trim_c, false, 0, "trim")
		# 山墙（东西端）：小窗阵列（同窗框/窗台/亮窗拆批），艺体/党校为竖条窗
		for side in [-1.0, 1.0]:
			var wx2: float = cx + side * (w * 0.5 - 0.15)
			WB.box(Vector3(wx2, y0 + fh * 0.5, cz), Vector3(0.3, fh, d), wall_f, false, 0, wall_kind) # 碰撞合并见下
			var nend := maxi(2, int(d / 5.0))
			for i in nend:
				var wz2 := cz - d * 0.5 + (d / float(nend)) * (i + 0.5)
				var g2 := _semi_glass(type, seed_v, i + 40, f, 2 if side > 0.0 else 3)
				WB.box(Vector3(wx2 + side * 0.135, win_cy, wz2),
					Vector3(0.07, win_h + 0.24, win_w * 0.8 + 0.24),
					Color.html(_SEMI_REVEAL), false, 0, "trim")
				WB.box(Vector3(wx2 + side * 0.17, win_cy, wz2), Vector3(0.1, win_h, win_w * 0.8),
					g2[1], false, 0, str(g2[0]))
				WB.box(Vector3(wx2 + side * 0.23, win_cy, wz2), Vector3(0.07, win_h, 0.07),
					frame_c, false, 0, "trim")
				WB.box(Vector3(wx2 + side * 0.23, win_cy, wz2), Vector3(0.06, 0.09, win_w * 0.8),
					frame_c, false, 0, "trim")
				WB.box(Vector3(wx2 + side * 0.2, win_cy - win_h * 0.5 - 0.07, wz2),
					Vector3(0.34, 0.13, win_w * 0.8 + 0.25), trim_c, false, 0, "trim")
			WB.box(Vector3(wx2 + side * 0.1, y0 + fh - 0.2, cz), Vector3(0.46, 0.4, d + 0.35), waist_c)
	# 合并碰撞：背面整高 + 正面二层以上整高（首层门洞段保留逐段碰撞）+ 两侧山墙整高。
	# 与原逐层墙盒的并集完全一致，不改变可达/阻挡范围。
	WB.collide_box(Vector3(cx, 0.35 + height * 0.5, cz - s * (d * 0.5 - 0.15)), Vector3(w, height, 0.3))
	if floors > 1:
		WB.collide_box(Vector3(cx, 0.35 + fh + (height - fh) * 0.5, cz + s * (d * 0.5 - 0.15)),
			Vector3(w, height - fh, 0.3))
	for side2 in [-1.0, 1.0]:
		WB.collide_box(Vector3(cx + side2 * (w * 0.5 - 0.15), 0.35 + height * 0.5, cz), Vector3(0.3, height, d))
	# 宿舍阳台合并碰撞：每层一条通长挑板 + 一条通长栏板（间隙连通，可沿阳台走通）
	if type == "dorm":
		for f2 in range(1, floors):
			var by0 := 0.35 + f2 * fh
			WB.collide_box(Vector3(cx, by0 + 0.06, cz + s * (d * 0.5 + 0.7)), Vector3(w, 0.14, 1.5))
			WB.collide_box(Vector3(cx, by0 + 0.62, cz + s * (d * 0.5 + 1.4)), Vector3(w, 1.0, 0.12))
	# 室内（M3）：楼板带楼梯洞口/楼梯/隔墙/家具由 Interior 生成，不再整层封板；
	# 室内批次不投影（WB.no_shadow），避免大量室内实例进阴影图
	WB.no_shadow = true
	Interior.build_interior(type, cx, cz, w, d, floors, fh, door_south)
	WB.no_shadow = false
	# 屋顶：教学/实训/宿舍=深蓝坡屋顶（四坡感）+檐沟；主楼/食堂/艺体/党校=平顶
	# +女儿墙石材压顶/檐口收口+屋顶设备（光伏/天窗/风机/空调机组/排烟管）
	var ry := 0.35 + height
	if type in ["teaching", "training", "dorm"]:
		var rh := 2.4 # 屋脊高
		var slope_len := sqrt(pow(d * 0.5 + 0.7, 2.0) + rh * rh)
		var ang := atan2(rh, d * 0.5 + 0.7)
		for side in [-1.0, 1.0]:
			# 南北两大坡面
			WB.box_rot(Vector3(cx, ry + rh * 0.5, cz + side * d * 0.25), Vector3(w + 1.4, 0.28, slope_len), roof_c2, Vector3(side * ang, 0, 0), true, "roof")
			# 东西两小坡面（四坡收头）
			var slope_len_x := sqrt(pow(minf(w, d) * 0.5 + 0.7, 2.0) + rh * rh)
			var ang_x := atan2(rh, minf(w, d) * 0.5 + 0.7)
			WB.box_rot(Vector3(cx + side * (w * 0.5 - minf(w, d) * 0.25), ry + rh * 0.5, cz), Vector3(slope_len_x, 0.28, d + 1.4), roof_c2, Vector3(0, 0, -side * ang_x), true, "roof")
		# 屋脊 + 檐口封檐板 + 金属檐沟（承接排水管）+ 屋面通风帽（带帽盖）
		WB.box(Vector3(cx, ry + rh + 0.12, cz), Vector3(w - d + 2.0, 0.35, 1.1), Color.html("#243d63"), true, 0, "roof")
		for side in [-1.0, 1.0]:
			WB.box(Vector3(cx, ry - 0.12, cz + side * (d * 0.5 + 0.62)), Vector3(w + 1.5, 0.5, 0.22), Color.html("#243d63"), false, 0, "roof")
			WB.box(Vector3(cx + side * (w * 0.5 + 0.62), ry - 0.12, cz), Vector3(0.22, 0.5, d + 1.5), Color.html("#243d63"), false, 0, "roof")
			WB.box(Vector3(cx, ry - 0.45, cz + side * (d * 0.5 + 0.74)), Vector3(w + 1.6, 0.18, 0.26),
				Color.html("#4c565e"), false, 0, "metal")
			WB.box(Vector3(cx + side * (w * 0.5 + 0.74), ry - 0.45, cz), Vector3(0.26, 0.18, d + 1.6),
				Color.html("#4c565e"), false, 0, "metal")
		var vent_n := int(w / 14.0)
		for i in vent_n:
			var vx2 := cx - w * 0.5 + 8.0 + i * 14.0
			WB.cyl(Vector3(vx2, ry + rh + 0.45, cz), Vector3(0.7, 0.9, 0.7), Color.html("#9aa0a3"))
			WB.cyl(Vector3(vx2, ry + rh + 0.98, cz), Vector3(1.05, 0.16, 1.05), Color.html("#6b7278"))
	else:
		slab(cx, cz, w, d, ry + 0.15, roof_c2, true, 0.3)
		for side in [-1.0, 1.0]:
			WB.box(Vector3(cx, ry + 0.65, cz + side * (d * 0.5 - 0.2)), Vector3(w, 1.0, 0.4), wall, true, 0, wall_kind)
			WB.box(Vector3(cx + side * (w * 0.5 - 0.2), ry + 0.65, cz), Vector3(0.4, 1.0, d), wall, true, 0, wall_kind)
			# 石材压顶（出挑）+ 女儿墙下檐口收口带（四面）
			WB.box(Vector3(cx, ry + 1.22, cz + side * (d * 0.5 - 0.2)), Vector3(w + 0.55, 0.16, 0.85),
				trim_c, false, 0, "trim")
			WB.box(Vector3(cx + side * (w * 0.5 - 0.2), ry + 1.22, cz), Vector3(0.85, 0.16, d + 0.55),
				trim_c, false, 0, "trim")
			WB.box(Vector3(cx, ry - 0.32, cz + side * (d * 0.5 + 0.03)), Vector3(w + 0.24, 0.24, 0.18),
				trim_c, false, 0, "trim")
			WB.box(Vector3(cx + side * (w * 0.5 + 0.03), ry - 0.32, cz), Vector3(0.18, 0.24, d + 0.24),
				trim_c, false, 0, "trim")
		if type == "hall":
			# 大平顶双条采光天窗（卫星图中央采光带）+ 分格横档 + 屋顶空调机组
			for lz in [-8.0, 8.0]:
				WB.box(Vector3(cx, ry + 0.8, cz + lz), Vector3(w * 0.6, 1.0, 5.5),
					Color.html("#7d99ae"), true, 0, "semiglass")
				WB.box_rot(Vector3(cx, ry + 1.42, cz + lz - 1.4), Vector3(w * 0.6 + 0.8, 0.18, 3.4), waist_c, Vector3(deg_to_rad(16), 0, 0), false, "roof")
				WB.box_rot(Vector3(cx, ry + 1.42, cz + lz + 1.4), Vector3(w * 0.6 + 0.8, 0.18, 3.4), waist_c, Vector3(deg_to_rad(-16), 0, 0), false, "roof")
				for i in range(9):
					WB.box(Vector3(cx - w * 0.3 + i * (w * 0.6 / 8.0), ry + 1.34, cz + lz),
						Vector3(0.16, 0.14, 5.6), frame_c, false, 0, "trim")
			for i in range(3):
				var ux := cx - w * 0.32 + i * (w * 0.32)
				WB.box(Vector3(ux, ry + 0.95, cz + 17.0), Vector3(4.2, 1.6, 2.6),
					Color.html("#b9bcba"), true, 0, "trim")
				WB.cyl(Vector3(ux - 1.0, ry + 1.85, cz + 17.0), Vector3(1.3, 0.25, 1.3), Color.html("#6b7278"))
				WB.cyl(Vector3(ux + 1.0, ry + 1.85, cz + 17.0), Vector3(1.3, 0.25, 1.3), Color.html("#6b7278"))
		elif type == "canteen":
			# 食堂屋面排烟风机 + 排烟管廊 + 小采光带
			for i in range(4):
				WB.cyl(Vector3(cx - w * 0.32 + i * (w * 0.21), ry + 0.85, cz - 5.0), Vector3(1.6, 1.1, 1.6), Color.html("#8b9094"))
				WB.cyl(Vector3(cx - w * 0.32 + i * (w * 0.21), ry + 1.5, cz - 5.0), Vector3(1.9, 0.22, 1.9), waist_c)
			WB.box(Vector3(cx, ry + 0.75, cz - 9.5), Vector3(w * 0.72, 1.1, 1.4),
				Color.html("#9aa0a3"), true, 0, "trim") # 排烟管廊
			WB.box(Vector3(cx, ry + 0.55, cz + 6.0), Vector3(w * 0.5, 0.7, 4.0),
				Color.html("#7d99ae"), true, 0, "semiglass")
			for i in range(7):
				WB.box(Vector3(cx - w * 0.25 + i * (w * 0.5 / 6.0), ry + 0.95, cz + 6.0),
					Vector3(0.14, 0.12, 4.1), frame_c, false, 0, "trim")
		else:
			# 主楼光伏阵列（面板+支架腿+边框）+ 屋顶空调机组
			var panel_rows := 2 if d >= 24 else 1
			for r in panel_rows:
				var pz: float = cz + (r - (panel_rows - 1) * 0.5) * d * 0.42
				var n := int(w / 7.0)
				for i in n:
					var px := cx - w * 0.5 + 5.0 + i * 7.0
					WB.box_rot(Vector3(px, ry + 0.55, pz), Vector3(5.6, 0.12, 3.4), Color.html("#1d3557"), Vector3(deg_to_rad(-14), 0, 0))
					WB.box_rot(Vector3(px, ry + 0.48, pz), Vector3(5.75, 0.06, 3.55),
						Color.html("#8b939a"), Vector3(deg_to_rad(-14), 0, 0), false, "metal")
					for lx in [-2.4, 2.4]:
						WB.box(Vector3(px + lx, ry + 0.28, pz + 1.2), Vector3(0.12, 0.55, 0.12),
							Color.html("#5c646b"), false, 0, "metal")
						WB.box(Vector3(px + lx, ry + 0.14, pz - 1.2), Vector3(0.12, 0.28, 0.12),
							Color.html("#5c646b"), false, 0, "metal")
			for i in range(2):
				var ux2 := cx + w * 0.18 + i * (w * 0.2)
				WB.box(Vector3(ux2, ry + 0.95, cz - d * 0.32), Vector3(4.2, 1.6, 2.6),
					Color.html("#b9bcba"), true, 0, "trim")
				WB.cyl(Vector3(ux2, ry + 1.85, cz - d * 0.32), Vector3(1.6, 0.25, 1.6), Color.html("#6b7278"))
		# 楼梯间屋面小间（墙面同类型 kind + 石材压顶 + 门）
		WB.box(Vector3(cx - w * 0.32, ry + 1.3, cz), Vector3(7, 2.6, 6), wall, true, 0, wall_kind)
		WB.box(Vector3(cx - w * 0.32, ry + 2.75, cz), Vector3(7.6, 0.3, 6.6), trim_c, false, 0, "trim")
		WB.box(Vector3(cx - w * 0.32 + 1.5, ry + 1.15, cz + 3.05), Vector3(1.1, 2.3, 0.12),
			frame_c, false, 0, "trim")
	# 接触阴影裙边（烘焙式 AO 感）+ 四角石材立柱收边
	slab(cx, cz, w + 5.5, d + 5.5, 0.10, Color(0.16, 0.17, 0.15, 1), false, 0.06)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			WB.box(Vector3(cx + sx * (w * 0.5 - 0.1), 0.35 + height * 0.5, cz + sz * (d * 0.5 - 0.1)),
				Vector3(0.55, height, 0.55), Color.html("#b9ae97"), false, 0, "trim")
	# 空调外机（南立面确定性分布 + 北立面稀疏，食堂/场馆大厅机组在屋顶）
	if type in ["teaching", "training", "dorm", "main"]:
		var ac_n := int(w / 9.0)
		for i in ac_n:
			for f in range(1, floors):
				if (i * 7 + f * 3) % 3 == 0:
					_semi_ac(cx - w * 0.5 + 5.0 + i * 9.0, 0.35 + f * fh + 0.55, cz + s * d * 0.5, s)
				if (i * 5 + f * 3) % 4 == 0:
					_semi_ac(cx - w * 0.5 + 5.0 + i * 9.0, 0.35 + f * fh + 0.55, cz - s * d * 0.5, -s)
	# 排水管（前后立面贴壁柱布置避开入口雨棚 + 深楼山墙管）+ 管卡 + 底部弯头
	for pside in [-1.0, 1.0]:
		for pi2 in range(nbay + 1):
			if pi2 % 3 != 0 and pi2 != nbay:
				continue
			var pipe_x := cx - w * 0.5 + bay_w * pi2
			if pside == s and absf(pipe_x - cx) < 4.0:
				continue
			WB.cyl(Vector3(pipe_x, 0.35 + height * 0.5, cz + pside * (d * 0.5 + 0.24)),
				Vector3(0.15, height, 0.15), Color.html("#59626a"))
			WB.box(Vector3(pipe_x, 0.30, cz + pside * (d * 0.5 + 0.38)),
				Vector3(0.16, 0.16, 0.42), Color.html("#59626a"), false, 0, "trim")
			for pf in floors:
				WB.box(Vector3(pipe_x, 0.35 + pf * fh + fh - 0.55, cz + pside * (d * 0.5 + 0.24)),
					Vector3(0.21, 0.09, 0.21), Color.html("#454d54"), false, 0, "trim")
	if d >= 28.0: # 主楼/食堂/场馆进深大，山墙补排水管
		for pside2 in [-1.0, 1.0]:
			for pz2 in [cz - d * 0.32, cz + d * 0.32]:
				WB.cyl(Vector3(cx + pside2 * (w * 0.5 + 0.24), 0.35 + height * 0.5, pz2),
					Vector3(0.15, height, 0.15), Color.html("#59626a"))
				WB.box(Vector3(cx + pside2 * (w * 0.5 + 0.38), 0.30, pz2),
					Vector3(0.42, 0.16, 0.16), Color.html("#59626a"), false, 0, "trim")
	# 入口门厅：石材台阶 + 雨棚（金属收边/棚下灯带/斜拉杆）+ 招牌带（金属边框）
	# + 门廊柱 + 玻璃门（亮窗批，夜晚入口透光）+ 门侧壁灯
	var fz := cz + s * (d * 0.5)
	var entry_w := 14.0 if type in ["canteen", "hall"] else 10.0
	for i in range(3):
		# 台阶视觉不带碰撞（首级 0.24m 会挡住 CharacterBody，CR-01 步行实测发现），
		# 改用斜坡碰撞：从门前地面平滑升到门洞地面高度
		WB.box(Vector3(cx, 0.12 + i * 0.12, fz + s * (2.2 - i * 0.7)), Vector3(entry_w, 0.24, 1.4),
			Color.html("#bfb49c"), false, 0, "trim")
	WB.collide_box(Vector3(cx, 0.26, fz + s * 1.45), Vector3(entry_w, 0.24, 3.4), Vector3(s * deg_to_rad(9.0), 0, 0))
	WB.box(Vector3(cx, 3.9, fz + s * 1.6), Vector3(entry_w + 1.0, 0.3, 3.6), waist_c, true, 0, "roof")
	WB.box(Vector3(cx, 3.84, fz + s * 3.42), Vector3(entry_w + 1.15, 0.24, 0.12),
		Color.html("#8b939a"), false, 0, "metal")
	WB.box(Vector3(cx, 3.72, fz + s * 2.9), Vector3(entry_w * 0.8, 0.06, 0.18),
		Color.html("#ffe9c4"), false, 0, "glow")
	for lr2 in [-1.0, 1.0]:
		WB.box_rot(Vector3(cx + lr2 * (entry_w * 0.5 - 0.8), 4.62, fz + s * 1.75),
			Vector3(0.06, 0.06, 3.7), frame_c, Vector3(s * 0.40, 0, 0), false, "metal")
	# 招牌带（深蓝底，楼名牌贴于其上）+ 金属上下边框 + 两侧门廊柱
	WB.box(Vector3(cx, 4.62, fz + s * 0.28), Vector3(entry_w, 1.05, 0.3), waist_c, true, 0, "roof")
	for sy in [4.06, 5.18]:
		WB.box(Vector3(cx, sy, fz + s * 0.30), Vector3(entry_w + 0.15, 0.09, 0.34),
			Color.html("#8b939a"), false, 0, "metal")
	for lr in [-1.0, 1.0]:
		WB.box(Vector3(cx + lr * (entry_w * 0.5 - 0.3), 2.3, fz + s * 0.3), Vector3(0.55, 4.6, 0.55),
			Color.html("#b9ae97"), true, 0, "trim")
		WB.cyl(Vector3(cx + lr * (entry_w * 0.5 - 0.6), 1.95, fz + s * 3.0), Vector3(0.35, 3.9, 0.35), frame_c, true)
		# 门侧壁灯（glow 小件，夜晚入口标识）
		WB.box(Vector3(cx + lr * 3.1, 2.6, fz + s * 0.22), Vector3(0.22, 0.42, 0.18),
			Color.html("#ffe9c4"), false, 0, "glow")
	# 入口玻璃门（CR-01）：推拉门开启状态，4 扇叠到门洞两侧（带碰撞），中央留 2.75m 通道
	for dx in [-2.35, -1.85, 1.85, 2.35]:
		WB.box(Vector3(cx + dx, 1.55, fz - s * 0.1), Vector3(0.95, 2.9, 0.12),
			Color.html("#a7b4ae"), true, 0, "glass")
		WB.box(Vector3(cx + dx, 1.55, fz + s * 0.02), Vector3(0.08, 2.9, 0.08),
			frame_c, false, 0, "trim")
	# 食堂/艺体侧门（大流量入口视觉门扇 + 雨棚收边灯带）
	if type in ["canteen", "hall"]:
		for lr in [-1.0, 1.0]:
			WB.box(Vector3(cx + lr * w * 0.32, 1.5, fz + s * 0.12), Vector3(3.2, 3.0, 0.14),
				Color.html("#a7b4ae"), false, 0, "glass")
			WB.box(Vector3(cx + lr * w * 0.32, 0.09, fz + s * 2.0), Vector3(4.4, 0.18, 1.6),
				Color.html("#bfb49c"), false, 0, "trim") # 侧门台阶（视觉）
			WB.collide_box(Vector3(cx + lr * w * 0.32, 0.26, fz + s * 1.45), Vector3(4.4, 0.24, 3.4), Vector3(s * deg_to_rad(9.0), 0, 0)) # 侧门斜坡
			WB.box(Vector3(cx + lr * w * 0.32, 3.25, fz + s * 0.9), Vector3(4.4, 0.22, 2.0), waist_c, true, 0, "roof")
			WB.box(Vector3(cx + lr * w * 0.32, 3.20, fz + s * 1.92), Vector3(4.55, 0.18, 0.10),
				Color.html("#8b939a"), false, 0, "metal")
			WB.box(Vector3(cx + lr * w * 0.32, 3.10, fz + s * 1.6), Vector3(3.6, 0.05, 0.14),
				Color.html("#ffe9c4"), false, 0, "glow")
	# 入口步道 + 两侧绿篱（楼前硬化与绿化过渡；G4 灌木成簇替几何球+土带收边）
	# 步道是地面硬化非建筑外观，Blender 抑制时保留视觉（脚底偏移登记同 slab）
	var suppress_prev := WB.suppress_visual
	WB.suppress_visual = false
	slab(cx, fz + s * 8.5, 7.0, 12.0, 0.15, Color.html("#c9c2ae"), false, 0.1)
	WB.suppress_visual = suppress_prev
	for lr in [-1.0, 1.0]:
		CampusVegetation.queue_box(Vector3(cx + lr * 4.6, 0.09, fz + s * 9.3),
			Vector3(1.5, 0.18, 11.6), CampusVegetation.SOIL)
		CampusVegetation.queue_curb_run(
			Vector3(cx + lr * 5.5, 0, fz + s * 3.6),
			Vector3(cx + lr * 5.5, 0, fz + s * 15.0), 0.28)
		for i in range(4):
			CampusVegetation.queue_shrub(
				Vector3(cx + lr * 4.6, 0.15, fz + s * (4.5 + i * 3.2)), 1.65)
	# 楼名牌
	WB.label(str(b["name"]), Vector3(cx, ry + 3.4, cz), 2.6)
	# 宿舍/食堂/艺体/党校招牌在立面顶部（Landmarks），入口带不重复挂字
	if type not in ["dorm", "canteen", "hall"]:
		WB.sign_label(str(b["name"]), Vector3(cx, 4.62, fz + s * 0.5), 0.95, col("white"), 0.0 if door_south else PI)

static func _perimeter() -> void:
	# 围墙 427x326，南侧校门留口
	var sz := _campus_size()
	var hx := sz.x * 0.5
	var hz := sz.y * 0.5
	var wall_c := Color.html("#a9a294")
	WB.box(Vector3(0, 1.1, -hz), Vector3(sz.x, 2.2, 0.5), wall_c, true)
	WB.box(Vector3(-hx, 1.1, 0), Vector3(0.5, 2.2, sz.y), wall_c, true)
	WB.box(Vector3(hx, 1.1, 0), Vector3(0.5, 2.2, sz.y), wall_c, true)
	var gate: Dictionary = data().get("gate", {})
	var gx := _f(gate.get("x", -50))
	var gw := _f(gate.get("width", 26))
	var left_w := (gx - gw * 0.5) - (-hx)
	var right_w := hx - (gx + gw * 0.5)
	WB.box(Vector3(-hx + left_w * 0.5, 1.1, hz), Vector3(left_w, 2.2, 0.5), wall_c, true)
	WB.box(Vector3(hx - right_w * 0.5, 1.1, hz), Vector3(right_w, 2.2, 0.5), wall_c, true)
	for i in range(0, int(sz.x) + 1, 15):
		WB.box(Vector3(-hx + i, 1.35, -hz), Vector3(0.8, 2.7, 0.8), wall_c) # v0.1.2 墙柱纯装饰,围墙本体带碰撞
		# CR-24：南围墙柱避开校门门洞（柱心距门洞边缘 <1m 不生成）
		if absf(-hx + i - gx) > gw * 0.5 + 1.0:
			WB.box(Vector3(-hx + i, 1.35, hz), Vector3(0.8, 2.7, 0.8), wall_c)

static func _gate_base() -> void:
	# M2 先放校门基座与名称牌，门楼塔/石碑细节 M4 做
	var gate: Dictionary = data().get("gate", {})
	var gx := _f(gate.get("x", -55))
	var gz: float = _f(gate.get("z", 165))
	for lr in [-1.0, 1.0]:
		WB.box(Vector3(gx + lr * 15, 3.0, gz), Vector3(2.2, 6.0, 2.2), col("wall_grey"), true)
		WB.box(Vector3(gx + lr * 15, 6.3, gz), Vector3(3.0, 0.6, 3.0), col("roof"))
	WB.box(Vector3(gx, 7.2, gz), Vector3(34, 1.6, 1.2), col("roof"), true)
	WB.sign_label("曹县高级技工学校", Vector3(gx, 7.2, gz + 0.75), 1.35, col("white"), 0.0)
	WB.sign_label("曹县高级技工学校", Vector3(gx, 7.2, gz - 0.75), 1.35, col("white"), PI)
	# 地面标线非建筑外观，gate.glb 抑制门楼时保留
	var suppress_prev := WB.suppress_visual
	WB.suppress_visual = false
	for i in range(7):
		_mark(gx - 18 + i * 6.0, gz + 9, 0.35, 12, 0.06, G_MARK_YELLOW)
	for i in range(3):
		_mark(gx, gz + 4.5 + i * 4.5, 36, 0.35, 0.06, G_MARK_YELLOW)
	WB.suppress_visual = suppress_prev

static func _outside() -> void:
	# 校外环境（卫星图）：北/东农田、西北村庄、南侧绿地与水面
	# CR-25：校外大地面带碰撞且内缘伸到校园基底之下（顶面 -0.05 低于基底 0），出校门不坠落无缝隙
	slab(0, -255, 700, 200, -0.05, Color.html("#63955a"), true, 0.2, 0.0, "grass")
	slab(315, 0, 220, 520, -0.05, Color.html("#6da361"), true, 0.2, 0.0, "grass")
	slab(-315, 60, 220, 420, -0.05, Color.html("#63955a"), true, 0.2, 0.0, "grass")
	slab(0, 245, 700, 190, -0.05, Color.html("#527a4c"), true, 0.2, 0.0, "grass")
	# 田块分隔
	for i in range(6):
		slab(-260 + i * 95, -260, 3, 180, 0.02, Color.html("#7d8c57"), false, 0.08, -0.05, "grass")
	# 西北村庄（进士庄方向）民房群
	var roof_colors := [Color.html("#4a6fa5"), Color.html("#a55a4a"), Color.html("#7a7f85"), Color.html("#b5763c")]
	for ix in range(7):
		for iz in range(4):
			var hx: float = -300 + ix * 26 + ((ix * 7 + iz * 13) % 7)
			var hz := -300 + iz * 24 + ((ix * 11 + iz * 5) % 6)
			WB.box(Vector3(hx, 2.2, hz), Vector3(13, 4.4, 10), Color.html("#ddd6c8"), true)
			WB.box_rot(Vector3(hx, 5.4, hz), Vector3(14.5, 0.35, 11.5), roof_colors[(ix + iz) % 4], Vector3(deg_to_rad(9), 0, 0), true)
	# 南侧水面（flatcyl 地面圆盘批次：不投阴影、雨天湿润分区同地面）
	WB.cyl(Vector3(-140, 0.0, 300), Vector3(260, 0.15, 90), Color.html("#5b84a8"), true, 0.0, "flatcyl")

## G3 地面细节（纯视觉、无碰撞、不投阴影）：路缘石高差、井盖、雨水篦、
## 雨天水洼、雪天积雪斑。所有小件顶面贴所在区域视觉顶面（道路 0.14 /
## 人行道 0.17 / 广场 0.18~0.21 / 停车场 0.16 / 跑道 0.20 / 球场 0.24），
## 不登记脚底偏移（漆层/井盖高出 ≤1.2cm，鞋底不陷）；路缘石顶面 0.20
## 经 slab 登记，踩上路缘脚底随之抬 3cm 与视觉一致。
static func _hash01(n: int) -> float:
	var v := sin(float(n) * 127.1) * 43758.5453
	return v - floor(v)

static func _ground_details() -> void:
	_curbs()
	_manholes_and_drains()
	_puddles_and_snow()

static func _curbs() -> void:
	# 主干道两侧路缘石（分段避开横向路口，段界为横路边缘外 0.5m）
	var z_segs := [[-160.0, -110.5], [-99.5, -35.0], [-25.0, 75.0], [85.0, 123.0], [133.0, 160.0]]
	for cx in [-86.9, -77.1, 74.4, 83.6]:
		for seg_v in z_segs:
			var seg: Array = seg_v
			_slab_clipped(cx, (seg[0] + seg[1]) * 0.5, 0.28, seg[1] - seg[0],
				0.20, G_CURB, 0.12, "paving")
	# 北干道两侧路缘石（分段避开纵向路口）
	var x_segs := [[-210.0, -87.5], [-76.5, -16.0], [-6.0, 74.0], [84.5, 210.0]]
	for cz in [-109.9, -100.1]:
		for seg_v in x_segs:
			var seg: Array = seg_v
			_slab_clipped((seg[0] + seg[1]) * 0.5, cz, seg[1] - seg[0], 0.28,
				0.20, G_CURB, 0.12, "paving")

static func _manhole(x: float, z: float, top: float) -> void:
	# 铸铁井盖：外圈 + 内盘（顶面与路面齐平+6mm 漆层量级）
	WB.cyl(Vector3(x, top, z), Vector3(0.92, 0.012, 0.92), G_IRON, false, 0.0, "metalcyl")
	WB.cyl(Vector3(x, top + 0.002, z), Vector3(0.64, 0.012, 0.64),
		Color.html("#3c3f41"), false, 0.0, "metalcyl")

static func _drain(x: float, z: float, top: float, along_x: bool) -> void:
	# 雨水篦：铸铁框 + 4 道篦缝（贴路缘的路面边缘）
	var frame := Vector3(1.0, 0.012, 0.52) if along_x else Vector3(0.52, 0.012, 1.0)
	WB.box(Vector3(x, top, z), frame, G_IRON, false, 0.0, "metal")
	for i in range(4):
		var off := -0.33 + i * 0.22
		var slot := Vector3(0.09, 0.014, 0.38) if along_x else Vector3(0.38, 0.014, 0.09)
		WB.box(Vector3(x + (off if along_x else 0.0), top + 0.001,
			z + (0.0 if along_x else off)), slot, Color.html("#26282a"), false, 0.0, "metal")

## 点是否在任一道路矩形内（data 驱动）：地面细节散布防越界——各路
## 长度不一（中央路 z -123~163、横路 z=80 长 250、z=128 长 300），
## 按全长等距散布会把井盖/雨水篦/水洼放到路外基底上悬空或埋没。
static func _on_road(x: float, z: float) -> bool:
	for r in data().get("roads", []):
		if _point_in_rect(x, z, r, -0.3):
			return true
	return false

static func _manholes_and_drains() -> void:
	# 纵向道路：井盖车道内交替、雨水篦贴两侧路缘
	for rx in [-82.0, -11.0, 79.0]:
		for i in range(9):
			var mz := -144.0 + i * 36.0 + (6.0 if rx == -11.0 else 0.0)
			var mx2: float = rx + (2.2 if i % 2 == 0 else -2.2)
			if not _point_in_building(rx, mz) and _on_road(mx2, mz):
				_manhole(mx2, mz, 0.14)
		for i in range(7):
			var dz := -132.0 + i * 44.0
			if _on_road(rx - 4.1, dz):
				_drain(rx - 4.1, dz, 0.14, false)
			if _on_road(rx + 4.1, dz + 22.0):
				_drain(rx + 4.1, dz + 22.0, 0.14, false)
	# 横向道路
	for rz in [-105.0, -30.0, 80.0, 128.0]:
		for i in range(11):
			var mx := -180.0 + i * 36.0
			var mz2: float = rz + (2.2 if i % 2 == 0 else -2.2)
			if not _point_in_building(mx, rz) and _on_road(mx, mz2):
				_manhole(mx, mz2, 0.14)
		for i in range(9):
			var dx := -176.0 + i * 44.0
			if _on_road(dx, rz - 4.1):
				_drain(dx, rz - 4.1, 0.14, true)
			if _on_road(dx + 22.0, rz + 4.1):
				_drain(dx + 22.0, rz + 4.1, 0.14, true)
	# 广场/停车场各 4 个井盖（贴各自顶面）
	for px in [-62.0, -30.0]:
		for pz in [30.0, 86.0]:
			_manhole(px, pz, 0.18)
	for px in [-66.0, -26.0]:
		for pz in [-72.0, -44.0]:
			_manhole(px, pz, 0.16)

static func _puddle(x: float, z: float, top: float, seed_n: int) -> void:
	var w := 2.6 + _hash01(seed_n) * 3.4
	var d := w * (0.45 + _hash01(seed_n + 57) * 0.3)
	var shade := 0.88 + _hash01(seed_n + 113) * 0.12
	WB.cyl(Vector3(x, top + 0.012, z), Vector3(w, 0.02, d),
		Color(shade, shade, shade), false, _hash01(seed_n + 171) * PI, "puddle")

static func _snow_patch(x: float, z: float, top: float, seed_n: int) -> void:
	var w := 3.5 + _hash01(seed_n + 31) * 5.5
	var d := w * (0.5 + _hash01(seed_n + 83) * 0.35)
	var shade := 0.92 + _hash01(seed_n + 139) * 0.08
	WB.cyl(Vector3(x, top + 0.014, z), Vector3(w, 0.024, d),
		Color(shade, shade, shade), false, _hash01(seed_n + 197) * PI, "snowpatch")

static func _puddles_and_snow() -> void:
	# 水洼：路面低洼处/广场/停车场/跑道/球场（alpha 随 WB.set_wetness，
	# 干燥不可见）；积雪斑：草坪/广场/路缘/场地（alpha 随 set_snow_cover）。
	# 位置确定性散布并避建筑，顶面逐区域贴视觉面（见函数头表）。
	var n := 0
	for rx in [-82.0, -11.0, 79.0]:
		for i in range(6):
			n += 1
			var pz := -135.0 + i * 54.0 + _hash01(n) * 18.0
			var px2: float = rx + (2.6 if i % 2 == 0 else -2.6)
			if _on_road(px2, pz):
				_puddle(px2, pz, 0.14, n)
			_snow_patch(rx + (5.6 if i % 2 == 0 else -5.6), pz + 14.0, 0.06 if rx == -11.0 else 0.17, n + 500)
	for rz in [-105.0, -30.0, 80.0]:
		for i in range(6):
			n += 1
			var px := -165.0 + i * 62.0 + _hash01(n + 9) * 22.0
			var pz2: float = rz + (2.6 if i % 2 == 0 else -2.6)
			if _point_in_building(px, rz) or not _on_road(px, pz2):
				continue
			_puddle(px, pz2, 0.14, n)
	for i in range(8): # 广场石砖面水洼（轴线 0.21/绿化带 0.24 之外侧区 0.18）+ 绿化带积雪
		n += 1
		var side_x := -60.0 + _hash01(n) * 5.0 if i % 2 == 0 else -33.0 + _hash01(n) * 5.0
		_puddle(side_x, 24.0 + i * 9.5, 0.18, n)
		_snow_patch(-70.0 + (52.0 if i % 2 == 0 else 0.0), 22.0 + i * 10.0, 0.24, n + 500)
		if i % 2 == 0: # 石砖面本身积雪斑（整校覆盖层在广场顶面之下，只靠斑块显雪）
			_snow_patch(side_x, 30.0 + i * 9.5, 0.18, n + 700)
	for i in range(5): # 停车场
		n += 1
		_puddle(-70.0 + i * 12.0, -66.0 + _hash01(n) * 16.0, 0.16, n)
		_snow_patch(-72.0 + i * 13.0, -40.0, 0.16, n + 500)
	for i in range(5): # 跑道直道 + 足球场草坪
		n += 1
		_puddle(88.0 + (82.0 if i % 2 == 0 else 0.0), 2.0 + i * 22.0, 0.20, n)
		_snow_patch(112.0 + _hash01(n) * 34.0, 8.0 + i * 20.0, 0.30, n + 500)
	for i in range(6): # 篮球场丙烯酸面（贴球场顶面 0.24，落点在场内避场间铺装 0.18）
		n += 1
		_puddle(92.0 + i * 18.0, -85.0 + (32.0 if i % 2 == 0 else 0.0) + _hash01(n) * 8.0, 0.24, n)
		_snow_patch(92.0 + i * 18.0, -53.0 + (_hash01(n + 3) - 0.5) * 10.0, 0.24, n + 500)
	for i in range(10): # 楼间草坪/北排草坪带积雪（草坪顶面 0.17，避纵路口与楼体）
		n += 1
		var nx := -170.0 + i * 36.0
		if not _on_road(nx, -118.0) and not _point_in_building(nx, -118.0, 3.0):
			_snow_patch(nx, -118.0, 0.17, n + 500)
		_snow_patch(33.0 + (_hash01(n) - 0.5) * 44.0, 30.0 + (50.0 if i % 2 == 0 else 0.0), 0.17, n + 900)
