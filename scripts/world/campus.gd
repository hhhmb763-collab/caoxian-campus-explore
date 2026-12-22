class_name Campus
extends RefCounted
## 数据驱动的校园生成器：布局数据全部在 data/campus.json（引擎无关，真实米制），
## 本脚本只负责把数据重建为 Godot 场景。后续移植 UE4 时读同一份 JSON 即可。
## 坐标约定：原点=校园中心，x 向东，z 向南（北=-z），y 向上，1 单位=1 米。
## M2 范围：建筑外壳（墙面/窗带/屋顶/楼名牌）、道路、广场、操场、篮球场、停车场、围墙、校门基座。
## M3 再加：门洞/楼梯/室内；M4 再加：校门塔楼/看台/楼顶字/树木路灯等细节。

static var _data: Dictionary = {}
static var _parent: Node3D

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

static func _slab_clipped(x: float, z: float, w: float, d: float, top: float, color: Color, thickness: float = 0.2) -> void:
	for r_v in _clip_rects(x, z, w, d):
		var r: Array = r_v
		var rw: float = r[2] - r[0]
		var rd: float = r[3] - r[1]
		if rw < 0.05 or rd < 0.05:
			continue
		slab((r[0] + r[2]) * 0.5, (r[1] + r[3]) * 0.5, rw, rd, top, color, false, thickness)

static func col(name: String) -> Color:
	var colors: Dictionary = data().get("colors", {})
	return Color.html(str(colors.get(name, "#ffffff")))

static func _f(v: Variant) -> float:
	return float(v)

## 地面薄板（中心 x/z，尺寸 w/d，顶面高度 top）
static func slab(x: float, z: float, w: float, d: float, top: float, color: Color, collide: bool = false, thickness: float = 0.2) -> void:
	# v0.1.2 性能:地面薄板入 "flat" 批次不投阴影(贴地薄板阴影不可见),视觉/碰撞不变
	WB.box(Vector3(x, top - thickness * 0.5, z), Vector3(w, thickness, d), color, collide, 0.0, "flat")

static func build(parent: Node3D) -> void:
	_parent = parent
	WB.begin(parent)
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
		_building(b)
	Landmarks.build()
	_perimeter()
	_gate_base()
	_outside()
	WB.finalize()

static func _campus_size() -> Vector2:
	var sz: Array = data().get("meta", {}).get("campus_size", [427, 326])
	return Vector2(_f(sz[0]), _f(sz[1]))

static func _ground() -> void:
	# 校园基底：草地 + 整体铺装（427x326m 量算尺寸）
	var sz := _campus_size()
	slab(0, 0, sz.x, sz.y, 0.0, col("grass_dark"), true, 0.4)
	slab(0, 0, sz.x - 6, sz.y - 6, 0.06, Color.html("#b3aea0"), false, 0.12)

static func _road(r: Dictionary) -> void:
	var x := _f(r["x"])
	var z := _f(r["z"])
	var w := _f(r["w"])
	var d := _f(r["d"])
	_slab_clipped(x, z, w, d, 0.14, col("road"))
	# 中心虚线
	if w > d: # 东西向
		var n := int(w / 8.0)
		for i in n:
			var lx := x - w * 0.5 + 4.0 + i * 8.0
			if not _point_in_building(lx, z):
				WB.box(Vector3(lx, 0.16, z), Vector3(3.0, 0.04, 0.25), col("white"))
	else: # 南北向
		var n := int(d / 8.0)
		for i in n:
			var lz := z - d * 0.5 + 4.0 + i * 8.0
			if not _point_in_building(x, lz):
				WB.box(Vector3(x, 0.16, lz), Vector3(0.25, 0.04, 3.0), col("white"))

static func _sidewalks() -> void:
	# 主干道人行道 + 路缘石（浅色铺装带）
	for x in [-88.0, -76.0, 73.0, 85.0]:
		_slab_clipped(x, 0, 2.6, 320, 0.17, col("sidewalk"))
	for z in [-111.0, -99.0]:
		_slab_clipped(0, z, 420, 2.6, 0.17, col("sidewalk"))
	# 主路口斑马线（广场南北口 + 北干道）
	for cz2 in [-105.0, -30.0]:
		for i in range(6):
			WB.box(Vector3(-86.0 + i * 1.7, 0.2, cz2), Vector3(0.9, 0.04, 8.0), col("white"))
			WB.box(Vector3(74.5 + i * 1.7, 0.2, cz2), Vector3(0.9, 0.04, 8.0), col("white"))
	# 非机动车道（主干道两侧绿带）+ 减速带（校门内）
	for bx in [-85.2, -78.8, 75.8, 82.2]:
		_slab_clipped(bx, 0, 1.1, 300, 0.16, Color.html("#4e7d5a"), 0.06)
	for i in range(3):
		WB.box(Vector3(-50, 0.22, 118.0 + i * 6.0), Vector3(9.0, 0.12, 0.7), col("yellow"))
	# 教学/实训楼间绿化带（楼间硬化+草坪+灌木，参考 §1.4）
	for gx in [33.0, -133.0]:
		for gz in [80.0, 30.0]:
			slab(gx, gz, 64, 15, 0.17, col("grass"), false, 0.1)
			slab(gx, gz, 64, 3.2, 0.2, Color.html("#c9c2ae"), false, 0.08)
			for i in range(9):
				WB.sphere(Vector3(gx - 28.0 + i * 7.0, 0.55, gz - 5.2), Vector3(1.7, 1.15, 1.7),
					Color.html("#2e6b34") if i % 2 == 0 else Color.html("#3d8446"))
				WB.sphere(Vector3(gx - 28.0 + i * 7.0, 0.55, gz + 5.2), Vector3(1.7, 1.15, 1.7),
					Color.html("#3d8446") if i % 2 == 0 else Color.html("#2e6b34"))
	# 北排宿舍前草坪带
	_slab_clipped(18, -118, 380, 7, 0.17, col("grass"), 0.1)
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
		slab(gap_cx, -136, gap_w - 1.0, 34, 0.17, col("grass"), false, 0.1)
		slab(gap_cx, -128, 3.0, 42, 0.2, Color.html("#c9c2ae"), false, 0.08) # 步道通向北干道
		for j in range(3):
			WB.sphere(Vector3(gap_cx + (3.2 if j % 2 == 0 else -3.2), 0.55, -146.0 + j * 9.0),
				Vector3(1.7, 1.15, 1.7), Color.html("#2e6b34") if j % 2 == 0 else Color.html("#3d8446"))
	# 校门前斑马线
	for i in range(7):
		WB.box(Vector3(-62 + i * 4.0, 0.20, 146), Vector3(2.2, 0.04, 7.0), col("white"))
	# 宣传栏（广场两侧）+ 长椅/垃圾桶（程序化道具）
	for i in range(4):
		var bx := -78.0 if i % 2 == 0 else -14.0
		var bz := 30.0 + i * 22.0
		WB.box(Vector3(bx, 1.25, bz), Vector3(0.18, 1.7, 4.6), col("frame"), true)
		WB.box(Vector3(bx, 1.35, bz), Vector3(0.10, 1.35, 4.2), Color.html("#e8e4d8"))
		WB.box(Vector3(bx, 2.25, bz), Vector3(0.5, 0.14, 5.0), col("roof"))
	for i in range(10):
		var px := -72.0 + (i % 2) * 52.0
		var pz := 18.0 + i * 9.0
		WB.box(Vector3(px, 0.48, pz), Vector3(1.9, 0.12, 0.55), col("wood"), true)
		WB.box(Vector3(px, 0.78, pz - 0.28), Vector3(1.9, 0.5, 0.10), col("wood"))
		WB.cyl(Vector3(px + 1.5, 0.38, pz), Vector3(0.55, 0.76, 0.55), Color.html("#3f6b4f"), true)

static func _plaza(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"])
	var d := _f(a["d"])
	slab(x, z, w, d, 0.18, col("plaza"))
	# 两侧绿化带
	slab(x - w * 0.5 + 4.5, z, 8, d - 8, 0.24, col("grass"))
	slab(x + w * 0.5 - 4.5, z, 8, d - 8, 0.24, col("grass"))
	# 中央轴线
	slab(x, z, 14, d, 0.21, Color.html("#cfc8b4"))
	# 菱形拼花（简化为斜线网格）
	for i in range(-4, 5):
		WB.box(Vector3(x, 0.23, z + i * 12.0), Vector3(16, 0.04, 0.35), Color.html("#a89e86"), false, PI / 4.0)
		WB.box(Vector3(x, 0.23, z + i * 12.0), Vector3(16, 0.04, 0.35), Color.html("#a89e86"), false, -PI / 4.0)
	WB.label(str(a["name"]), Vector3(x, 6, z), 2.2)

static func _parking(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"])
	var d := _f(a["d"])
	slab(x, z, w, d, 0.16, Color.html("#5a5d5f"))
	# 车位线
	for row in [-0.28, 0.28]:
		var rz: float = z + row * d
		for i in range(14):
			var lx := x - w * 0.5 + 4.0 + i * 6.0
			WB.box(Vector3(lx, 0.19, rz), Vector3(0.2, 0.04, 7.0), col("white"))
	# CR-12：程序化车已删，停车场只保留 main.gd 的 Kenney 轿车，避免同车位重叠。
	# 无障碍车位（蓝）+ 周边绿篱 + 出入口箭头
	WB.box(Vector3(x - w * 0.5 + 7.0, 0.2, z - d * 0.5 + 4.0), Vector3(5.0, 0.04, 6.0), Color.html("#2b5fc7"))
	for i in range(11):
		WB.sphere(Vector3(x - w * 0.5 + 3.0 + i * 6.0, 0.55, z - d * 0.5 - 1.2), Vector3(1.6, 1.1, 1.6), Color.html("#2e6b34"))
	WB.box(Vector3(x, 0.2, z + d * 0.5 - 3.0), Vector3(0.5, 0.04, 4.0), col("white"))
	WB.box(Vector3(x, 0.2, z + d * 0.5 - 0.6), Vector3(1.8, 0.04, 0.5), col("white"))
	WB.label(str(a["name"]), Vector3(x, 5, z), 2.0)

static func _capsule_slab(cx: float, cz: float, w: float, d: float, top: float, color: Color) -> void:
	# 胶囊形场地：中间矩形 + 两端半圆（圆柱）
	var straight := d - w
	slab(cx, cz, w, straight, top, color, false, 0.16)
	WB.cyl(Vector3(cx, top - 0.08, cz - straight * 0.5), Vector3(w, 0.16, w), color, false, 0.0, "flatcyl")
	WB.cyl(Vector3(cx, top - 0.08, cz + straight * 0.5), Vector3(w, 0.16, w), color, false, 0.0, "flatcyl")

static func _track(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"]) # 92
	var d := _f(a["d"]) # 177，400m 标准跑道外廓
	_capsule_slab(x, z, w, d, 0.2, col("track"))
	_capsule_slab(x, z, w - 24, d - 24, 0.26, col("grass"))
	# 足球场 105x68，绿白条纹
	for i in range(10):
		var sz := z - 52.5 + 5.25 + i * 10.5
		var c := col("grass") if i % 2 == 0 else col("grass_dark")
		slab(x, sz, 68, 10.5, 0.3, c, false, 0.08)
	# 足球场边线 + 中线
	WB.box(Vector3(x - 34, 0.34, z), Vector3(0.3, 0.04, 105), col("white"))
	WB.box(Vector3(x + 34, 0.34, z), Vector3(0.3, 0.04, 105), col("white"))
	WB.box(Vector3(x, 0.34, z - 52.5), Vector3(68, 0.04, 0.3), col("white"))
	WB.box(Vector3(x, 0.34, z + 52.5), Vector3(68, 0.04, 0.3), col("white"))
	WB.box(Vector3(x, 0.34, z), Vector3(68, 0.04, 0.3), col("white"))
	# 中圈（小段拼圆）
	for i in range(28):
		var ang := TAU * i / 28.0
		WB.box(Vector3(x + cos(ang) * 9.15, 0.34, z + sin(ang) * 9.15), Vector3(2.1, 0.04, 0.3), col("white"), false, -ang)
	# 跑道直道分道线
	for lane in range(1, 6):
		var off := w * 0.5 - lane * 2.2
		WB.box(Vector3(x - off, 0.24, z), Vector3(0.18, 0.04, d - w), col("white"))
		WB.box(Vector3(x + off, 0.24, z), Vector3(0.18, 0.04, d - w), col("white"))
	# 弯道分道线（三道折线段）+ 罚球区线
	for lane in range(1, 4):
		var r := w * 0.5 - lane * 2.2
		for sd in [-1.0, 1.0]:
			for i in range(15):
				var ang := PI * i / 14.0
				WB.box(Vector3(x + cos(ang) * r, 0.24, z + sd * ((d - w) * 0.5 + sin(ang) * r)),
					Vector3(2.6, 0.04, 0.18), col("white"), false, -ang if sd > 0 else ang)
	for sd in [-1.0, 1.0]:
		WB.box(Vector3(x - 20.0, 0.34, z + sd * 44.0), Vector3(0.3, 0.04, 17), col("white"))
		WB.box(Vector3(x + 20.0, 0.34, z + sd * 44.0), Vector3(0.3, 0.04, 17), col("white"))
		WB.box(Vector3(x, 0.34, z + sd * 35.5), Vector3(40, 0.04, 0.3), col("white"))
	# 跳远沙坑（东直道内侧）+ 助跑道
	slab(x + 38.0, z + 30.0, 3.0, 9.0, 0.3, Color.html("#d9c49a"), false, 0.08)
	slab(x + 38.0, z + 14.0, 1.3, 22.0, 0.27, col("track"), false, 0.06)
	# 四角高杆灯 + 看台前旗杆（v0.1.2 看台在东侧，旗杆随之东移）
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var lx: float = x + sx * (w * 0.5 + 4.0)
			var lz: float = z + sz * (d * 0.5 - 6.0)
			WB.cyl(Vector3(lx, 7.0, lz), Vector3(0.32, 14.0, 0.32), col("frame"), true)
			WB.box(Vector3(lx - sx * 0.8, 14.2, lz), Vector3(1.9, 0.7, 0.35), Color.html("#e8e4d8"), false, 0, "glow")
	# v0.1.2 看台移至东侧:主席台前旗杆同步移至东侧看台前(x=168.8,红毯入口西侧)
	WB.cyl(Vector3(168.8, 6.0, z), Vector3(0.16, 12.0, 0.16), Color.html("#c9ced4"))
	WB.box(Vector3(168.0, 11.2, z), Vector3(1.7, 1.1, 0.07), col("red"))
	# 球门
	for s in [-1.0, 1.0]:
		var gz: float = z + s * 52.5
		WB.box(Vector3(x - 3.66, 1.22, gz), Vector3(0.15, 2.44, 0.15), col("white"))
		WB.box(Vector3(x + 3.66, 1.22, gz), Vector3(0.15, 2.44, 0.15), col("white"))
		WB.box(Vector3(x, 2.44, gz), Vector3(7.5, 0.15, 0.15), col("white"))
	WB.label(str(a["name"]), Vector3(x, 8, z), 2.4)

static func _basketball(a: Dictionary) -> void:
	var x := _f(a["x"])
	var z := _f(a["z"])
	var w := _f(a["w"]) # 109
	var d := _f(a["d"]) # 63
	slab(x, z, w, d, 0.18, Color.html("#8f8b7e"))
	# v0.1.2 用户实景修正:球场改竖向——长边南北向(15 宽 x 28 长),篮架在南北两端。
	# 6 列 x 2 行共 12 块:列距 18m(场间 3m)、行距 32m(场间 4m),
	# 总占地 x 84.5..189.5 / z -99..-39,不超出原范围(82.5..191.5 / -100.5..-37.5)。
	# 地图 map_panel 篮球场格子绘制需同步为 6x2 竖格(中心公式见下,本文件外)。
	for ix in range(6):
		for iz in range(2):
			var cx := x - 45.0 + ix * 18.0
			var cz := z - 16.0 + iz * 32.0
			slab(cx, cz, 15, 28, 0.24, Color.html("#4a7d5c"), false, 0.1)
			# 磨损褪色斑块（确定性）
			WB.box(Vector3(cx + 3.0 - float((ix + iz) % 3) * 3.0, 0.26, cz - 6.0 + float((ix * 2 + iz) % 5) * 3.0),
				Vector3(3.2, 0.03, 5.0), Color.html("#6d9a78"))
			# 边线 + 中线（横贯东西向）
			for sx in [-1.0, 1.0]:
				WB.box(Vector3(cx + sx * 7.3, 0.28, cz), Vector3(0.22, 0.04, 27.6), col("white"))
			for sz in [-1.0, 1.0]:
				WB.box(Vector3(cx, 0.28, cz + sz * 13.8), Vector3(14.6, 0.04, 0.22), col("white"))
			WB.box(Vector3(cx, 0.28, cz), Vector3(14.6, 0.04, 0.22), col("white"))
			# 中圈（红盘 + 白圈描边段）
			WB.cyl(Vector3(cx, 0.27, cz), Vector3(3.6, 0.05, 3.6), Color.html("#a34a3e"), false, 0.0, "flatcyl")
			for i in range(14):
				var ang := TAU * i / 14.0
				WB.box(Vector3(cx + cos(ang) * 1.8, 0.29, cz + sin(ang) * 1.8), Vector3(0.85, 0.04, 0.2), col("white"), false, -ang)
			for sd in [-1.0, 1.0]: # sd=-1 北端篮架, +1 南端篮架
				# 红色三秒区 + 罚球圈（竖向:宽 4.9 东西向,深 5.8 南北向）
				WB.box(Vector3(cx, 0.27, cz + sd * 11.0), Vector3(4.9, 0.05, 5.8), Color.html("#a34a3e"))
				WB.cyl(Vector3(cx, 0.28, cz + sd * 8.1), Vector3(3.6, 0.05, 3.6), Color.html("#a34a3e"), false, 0.0, "flatcyl")
				# 三分弧（折线段近似,弧口朝向中线）
				for i in range(9):
					var t := -1.15 + i * 0.29
					WB.box(Vector3(cx + sin(t) * 6.4, 0.29, cz + sd * (12.4 - cos(t) * 6.4)),
						Vector3(1.9, 0.04, 0.2), col("white"), false, -sd * t)
				# 绿色篮球架:立柱+斜撑+篮板（红方框）+篮筐,朝向场内
				var hz: float = cz + sd * 13.1
				WB.cyl(Vector3(cx, 1.95, hz), Vector3(0.26, 3.9, 0.26), Color.html("#2e6b4f"), true)
				WB.box_rot(Vector3(cx, 3.55, hz - sd * 0.55), Vector3(0.16, 0.16, 1.5), Color.html("#2e6b4f"), Vector3(sd * 0.5, 0, 0))
				WB.box(Vector3(cx, 3.45, hz - sd * 1.05), Vector3(1.8, 1.05, 0.1), col("white"))
				WB.box(Vector3(cx, 3.3, hz - sd * 1.12), Vector3(0.75, 0.55, 0.06), Color.html("#c0392b"))
				WB.box(Vector3(cx, 3.3, hz - sd * 1.14), Vector3(0.58, 0.4, 0.06), col("white"))
				WB.cyl(Vector3(cx, 3.05, hz - sd * 1.45), Vector3(0.46, 0.07, 0.46), Color.html("#d96c2c"))
	WB.label(str(a["name"]), Vector3(x, 7, z), 2.2)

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
	var wall := col("wall_grey") if type == "main" else col("wall")
	var height := floors * fh
	# 基座
	slab(cx, cz, w + 3, d + 3, 0.35, Color.html("#b5b2a8"), true, 0.35)
	# 逐层外壳（M4 推广，对照航拍）：整墙 + 深色洞口窗 + 窗间墙节奏，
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
		for side in [-1.0, 1.0]:
			var wz: float = cz + side * (d * 0.5 - 0.15)
			var is_front: bool = side == s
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
							Vector3(op_x0 - cursor, fh, 0.3), wall, true)
					# 门洞上方门楣（3.0m 以上封墙，净高 3.0m）
					WB.box(Vector3(cx + op[0], y0 + (3.0 + fh) * 0.5, wz),
						Vector3(op[1], fh - 3.0, 0.3), wall, true)
					cursor = op_x1
				if cursor < w * 0.5 - 0.01:
					WB.box(Vector3(cx + (cursor + w * 0.5) * 0.5, y0 + fh * 0.5, wz),
						Vector3(w * 0.5 - cursor, fh, 0.3), wall, true)
			else:
				# v0.1.2 性能:整墙视觉逐层保留,碰撞在楼层循环后按立面合并为整高盒(并集不变)
				WB.box(Vector3(cx, y0 + fh * 0.5, wz), Vector3(w, fh, 0.3), wall)
			# 洞口窗阵列（门洞上方首层中央跳过）
			for i in nbay:
				var wx := cx - w * 0.5 + bay_w * (i + 0.5)
				if f == 0 and is_front and absf(wx - cx) < 3.4:
					continue
				if f == 0 and is_front and type in ["canteen", "hall"] and absf(absf(wx - cx) - w * 0.32) < 2.3:
					continue
				WB.box(Vector3(wx, win_cy, wz + side * 0.17), Vector3(win_w, win_h, 0.1), col("glass_dark"), false, 0, "glass")
				# 推拉窗中横档 + 窗台
				WB.box(Vector3(wx, win_cy, wz + side * 0.23), Vector3(win_w, 0.09, 0.06), col("frame"))
				WB.box(Vector3(wx, win_cy - win_h * 0.5 - 0.07, wz + side * 0.2), Vector3(win_w + 0.25, 0.13, 0.34), col("sidewalk"))
				# 宿舍南阳台：挑板 + 栏板（上层，航拍小而密的阳台节奏）
				if type == "dorm" and is_front and f > 0:
					# v0.1.2 性能:阳台视觉逐间保留,碰撞按层合并长盒(见楼层循环后),形状约 -630
					WB.box(Vector3(wx, y0 + 0.06, wz + side * 0.85), Vector3(2.7, 0.14, 1.5), col("sidewalk"))
					WB.box(Vector3(wx, y0 + 0.62, wz + side * 1.55), Vector3(2.7, 1.0, 0.12), Color.html("#c4c8c2"))
					WB.box(Vector3(wx, y0 + 1.16, wz + side * 1.55), Vector3(2.7, 0.09, 0.16), col("frame"))
			# 深蓝腰线（层间檐口条，航拍蓝边）+ 首层勒脚
			WB.box(Vector3(cx, y0 + fh - 0.2, wz + side * 0.1), Vector3(w + 0.35, 0.4, 0.46), col("roof"))
			if f == 0 and not is_front:
				WB.box(Vector3(cx, y0 + 0.32, wz + side * 0.06), Vector3(w + 0.15, 0.65, 0.4), Color.html("#8f8c82"))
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
							Vector3(sop_x0 - scursor, 0.65, 0.4), Color.html("#8f8c82"))
					scursor = sop[0] + sop[1] * 0.5
				if scursor < w * 0.5 - 0.01:
					WB.box(Vector3(cx + (scursor + w * 0.5) * 0.5, y0 + 0.32, wz + side * 0.06),
						Vector3(w * 0.5 - scursor, 0.65, 0.4), Color.html("#8f8c82"))
		# 山墙（东西端）：小窗阵列，艺体/党校为竖条窗
		for side in [-1.0, 1.0]:
			var wx2: float = cx + side * (w * 0.5 - 0.15)
			WB.box(Vector3(wx2, y0 + fh * 0.5, cz), Vector3(0.3, fh, d), wall) # 碰撞合并见下
			var nend := maxi(2, int(d / 5.0))
			for i in nend:
				var wz2 := cz - d * 0.5 + (d / float(nend)) * (i + 0.5)
				WB.box(Vector3(wx2 + side * 0.17, win_cy, wz2), Vector3(0.1, win_h, win_w * 0.8), col("glass_dark"), false, 0, "glass")
			WB.box(Vector3(wx2 + side * 0.1, y0 + fh - 0.2, cz), Vector3(0.46, 0.4, d + 0.35), col("roof"))
	# v0.1.2 合并碰撞:背面整高 + 正面二层以上整高(首层门洞段保留逐段碰撞) + 两侧山墙整高。
	# 与原逐层墙盒的并集完全一致,不改变可达/阻挡范围。
	WB.collide_box(Vector3(cx, 0.35 + height * 0.5, cz - s * (d * 0.5 - 0.15)), Vector3(w, height, 0.3))
	if floors > 1:
		WB.collide_box(Vector3(cx, 0.35 + fh + (height - fh) * 0.5, cz + s * (d * 0.5 - 0.15)),
			Vector3(w, height - fh, 0.3))
	for side2 in [-1.0, 1.0]:
		WB.collide_box(Vector3(cx + side2 * (w * 0.5 - 0.15), 0.35 + height * 0.5, cz), Vector3(0.3, height, d))
	# 宿舍阳台合并碰撞:每层一条通长挑板 + 一条通长栏板(间隙连通,可沿阳台走通)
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
	# 屋顶（航拍核对）：教学/实训/宿舍=深蓝坡屋顶（四坡感）；主楼/食堂=平顶+光伏；艺体楼/党校=大平顶+天窗
	var ry := 0.35 + height
	if type in ["teaching", "training", "dorm"]:
		var rh := 2.4 # 屋脊高
		var slope_len := sqrt(pow(d * 0.5 + 0.7, 2.0) + rh * rh)
		var ang := atan2(rh, d * 0.5 + 0.7)
		for side in [-1.0, 1.0]:
			# 南北两大坡面
			WB.box_rot(Vector3(cx, ry + rh * 0.5, cz + side * d * 0.25), Vector3(w + 1.4, 0.28, slope_len), col("roof"), Vector3(side * ang, 0, 0), true, "roof")
			# 东西两小坡面（四坡收头）
			var slope_len_x := sqrt(pow(minf(w, d) * 0.5 + 0.7, 2.0) + rh * rh)
			var ang_x := atan2(rh, minf(w, d) * 0.5 + 0.7)
			WB.box_rot(Vector3(cx + side * (w * 0.5 - minf(w, d) * 0.25), ry + rh * 0.5, cz), Vector3(slope_len_x, 0.28, d + 1.4), col("roof"), Vector3(0, 0, -side * ang_x), true, "roof")
		# 屋脊 + 檐口封檐板（深蓝檐口出挑，航拍最醒目的蓝边）+ 屋面通风帽
		WB.box(Vector3(cx, ry + rh + 0.12, cz), Vector3(w - d + 2.0, 0.35, 1.1), Color.html("#243d63"), true, 0, "roof")
		for side in [-1.0, 1.0]:
			WB.box(Vector3(cx, ry - 0.12, cz + side * (d * 0.5 + 0.62)), Vector3(w + 1.5, 0.5, 0.22), Color.html("#243d63"), false, 0, "roof")
			WB.box(Vector3(cx + side * (w * 0.5 + 0.62), ry - 0.12, cz), Vector3(0.22, 0.5, d + 1.5), Color.html("#243d63"), false, 0, "roof")
		var vent_n := int(w / 14.0)
		for i in vent_n:
			WB.cyl(Vector3(cx - w * 0.5 + 8.0 + i * 14.0, ry + rh + 0.45, cz), Vector3(0.7, 0.9, 0.7), Color.html("#9aa0a3"))
	else:
		# 平顶区分（卫星图）：食堂浅色平顶、艺体/党校浅灰大平顶、主楼灰面+光伏
		var roof_c := col("roof_surface")
		if type == "canteen":
			roof_c = Color.html("#a8a9a4")
		elif type == "hall":
			roof_c = Color.html("#b4b8b4")
		slab(cx, cz, w, d, ry + 0.15, roof_c, true, 0.3)
		for side in [-1.0, 1.0]:
			WB.box(Vector3(cx, ry + 0.65, cz + side * (d * 0.5 - 0.2)), Vector3(w, 1.0, 0.4), wall, true)
			WB.box(Vector3(cx + side * (w * 0.5 - 0.2), ry + 0.65, cz), Vector3(0.4, 1.0, d), wall, true)
			WB.box(Vector3(cx, ry + 1.2, cz + side * (d * 0.5 - 0.2)), Vector3(w + 0.3, 0.16, 0.62), col("roof"), false, 0, "roof")
			WB.box(Vector3(cx + side * (w * 0.5 - 0.2), ry + 1.2, cz), Vector3(0.62, 0.16, d + 0.3), col("roof"), false, 0, "roof")
		if type == "hall":
			# 大平顶双条采光天窗（卫星图中央采光带）+ 分格横档
			for lz in [-8.0, 8.0]:
				WB.box(Vector3(cx, ry + 0.8, cz + lz), Vector3(w * 0.6, 1.0, 5.5), col("glass"), true, 0, "glass")
				WB.box_rot(Vector3(cx, ry + 1.42, cz + lz - 1.4), Vector3(w * 0.6 + 0.8, 0.18, 3.4), col("roof"), Vector3(deg_to_rad(16), 0, 0), false, "roof")
				WB.box_rot(Vector3(cx, ry + 1.42, cz + lz + 1.4), Vector3(w * 0.6 + 0.8, 0.18, 3.4), col("roof"), Vector3(deg_to_rad(-16), 0, 0), false, "roof")
				for i in range(9):
					WB.box(Vector3(cx - w * 0.3 + i * (w * 0.6 / 8.0), ry + 1.34, cz + lz), Vector3(0.16, 0.14, 5.6), col("frame"))
		elif type == "canteen":
			# 食堂屋面排烟风机 + 小采光带
			for i in range(4):
				WB.cyl(Vector3(cx - w * 0.32 + i * (w * 0.21), ry + 0.85, cz - 5.0), Vector3(1.6, 1.1, 1.6), Color.html("#8b9094"))
				WB.cyl(Vector3(cx - w * 0.32 + i * (w * 0.21), ry + 1.5, cz - 5.0), Vector3(1.9, 0.22, 1.9), col("roof"))
			WB.box(Vector3(cx, ry + 0.55, cz + 6.0), Vector3(w * 0.5, 0.7, 4.0), col("glass"), true, 0, "glass")
		else:
			var panel_rows := 2 if d >= 24 else 1
			for r in panel_rows:
				var pz: float = cz + (r - (panel_rows - 1) * 0.5) * d * 0.42
				var n := int(w / 7.0)
				for i in n:
					var px := cx - w * 0.5 + 5.0 + i * 7.0
					WB.box_rot(Vector3(px, ry + 0.55, pz), Vector3(5.6, 0.12, 3.4), Color.html("#1d3557"), Vector3(deg_to_rad(-14), 0, 0))
		WB.box(Vector3(cx - w * 0.32, ry + 1.3, cz), Vector3(7, 2.6, 6), wall, true)
		WB.box(Vector3(cx - w * 0.32, ry + 2.75, cz), Vector3(7.6, 0.3, 6.6), col("roof"))
	# 接触阴影裙边（烘焙式 AO 感）+ 四角立柱收边（倒角感）
	slab(cx, cz, w + 5.5, d + 5.5, 0.10, Color(0.16, 0.17, 0.15, 1), false, 0.06)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			WB.box(Vector3(cx + sx * (w * 0.5 - 0.1), 0.35 + height * 0.5, cz + sz * (d * 0.5 - 0.1)),
				Vector3(0.55, height, 0.55), col("sidewalk"))
	# 空调外机（南立面确定性分布，控制数量）
	if type in ["teaching", "training", "dorm", "main"]:
		var ac_n := int(w / 9.0)
		for i in ac_n:
			for f in range(1, floors):
				if (i * 7 + f * 3) % 3 == 0:
					WB.box(Vector3(cx - w * 0.5 + 5.0 + i * 9.0, 0.35 + f * fh + 0.55, cz + s * (d * 0.5 + 0.35)),
						Vector3(0.95, 0.7, 0.55), Color.html("#c8cbc9")) # v0.1.2 空调外机纯视觉不带碰撞
	# 入口门厅（M4 推广）：台阶 + 雨棚 + 门廊立柱/招牌带 + 玻璃门 + 入口步道绿篱
	var fz := cz + s * (d * 0.5)
	var entry_w := 14.0 if type in ["canteen", "hall"] else 10.0
	for i in range(3):
		# 台阶视觉不带碰撞（首级 0.24m 会挡住 CharacterBody，CR-01 步行实测发现），
		# 改用斜坡碰撞：从门前地面平滑升到门洞地面高度
		WB.box(Vector3(cx, 0.12 + i * 0.12, fz + s * (2.2 - i * 0.7)), Vector3(entry_w, 0.24, 1.4), Color.html("#c4c1b6"), false)
	WB.collide_box(Vector3(cx, 0.26, fz + s * 1.45), Vector3(entry_w, 0.24, 3.4), Vector3(s * deg_to_rad(9.0), 0, 0))
	WB.box(Vector3(cx, 3.9, fz + s * 1.6), Vector3(entry_w + 1.0, 0.3, 3.6), col("roof"), true, 0, "roof")
	# 招牌带（深蓝底，楼名牌贴于其上）+ 两侧门廊柱
	WB.box(Vector3(cx, 4.62, fz + s * 0.28), Vector3(entry_w, 1.05, 0.3), col("roof"), true, 0, "roof")
	for lr in [-1.0, 1.0]:
		WB.box(Vector3(cx + lr * (entry_w * 0.5 - 0.3), 2.3, fz + s * 0.3), Vector3(0.55, 4.6, 0.55), col("sidewalk"), true)
		WB.cyl(Vector3(cx + lr * (entry_w * 0.5 - 0.6), 1.95, fz + s * 3.0), Vector3(0.35, 3.9, 0.35), col("frame"), true)
	# 入口玻璃门（CR-01）：推拉门开启状态，4 扇叠到门洞两侧（带碰撞），中央留 2.75m 通道
	for dx in [-2.35, -1.85, 1.85, 2.35]:
		WB.box(Vector3(cx + dx, 1.55, fz - s * 0.1), Vector3(0.95, 2.9, 0.12), col("glass_dark"), true, 0, "glass")
		WB.box(Vector3(cx + dx, 1.55, fz + s * 0.02), Vector3(0.08, 2.9, 0.08), col("frame"))
	# 食堂/艺体侧门（大流量入口，视觉门扇）
	if type in ["canteen", "hall"]:
		for lr in [-1.0, 1.0]:
			WB.box(Vector3(cx + lr * w * 0.32, 1.5, fz + s * 0.12), Vector3(3.2, 3.0, 0.14), col("glass_dark"), false, 0, "glass")
			WB.box(Vector3(cx + lr * w * 0.32, 0.09, fz + s * 2.0), Vector3(4.4, 0.18, 1.6), Color.html("#c4c1b6"), false) # 侧门台阶（视觉）
			WB.collide_box(Vector3(cx + lr * w * 0.32, 0.26, fz + s * 1.45), Vector3(4.4, 0.24, 3.4), Vector3(s * deg_to_rad(9.0), 0, 0)) # 侧门斜坡
			WB.box(Vector3(cx + lr * w * 0.32, 3.25, fz + s * 0.9), Vector3(4.4, 0.22, 2.0), col("roof"), true, 0, "roof")
	# 入口步道 + 两侧绿篱球（楼前硬化与绿化过渡）
	slab(cx, fz + s * 8.5, 7.0, 12.0, 0.15, Color.html("#c9c2ae"), false, 0.1)
	for lr in [-1.0, 1.0]:
		for i in range(4):
			WB.sphere(Vector3(cx + lr * 4.6, 0.5, fz + s * (4.5 + i * 3.2)), Vector3(1.25, 1.0, 1.25),
				Color.html("#2e6b34") if i % 2 == 0 else Color.html("#3d8446"))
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
	for i in range(7):
		WB.box(Vector3(gx - 18 + i * 6.0, 0.2, gz + 9), Vector3(0.35, 0.04, 12), col("yellow"))
	for i in range(3):
		WB.box(Vector3(gx, 0.2, gz + 4.5 + i * 4.5), Vector3(36, 0.04, 0.35), col("yellow"))

static func _outside() -> void:
	# 校外环境（卫星图）：北/东农田、西北村庄、南侧绿地与水面
	# CR-25：校外大地面带碰撞且内缘伸到校园基底之下（顶面 -0.05 低于基底 0），出校门不坠落无缝隙
	slab(0, -255, 700, 200, -0.05, Color.html("#6fae5e"), true, 0.2)
	slab(315, 0, 220, 520, -0.05, Color.html("#7ab568"), true, 0.2)
	slab(-315, 60, 220, 420, -0.05, Color.html("#6fae5e"), true, 0.2)
	slab(0, 245, 700, 190, -0.05, Color.html("#55854f"), true, 0.2)
	# 田块分隔
	for i in range(6):
		slab(-260 + i * 95, -260, 3, 180, 0.02, Color.html("#8a9a5b"), false, 0.08)
	# 西北村庄（进士庄方向）民房群
	var roof_colors := [Color.html("#4a6fa5"), Color.html("#a55a4a"), Color.html("#7a7f85"), Color.html("#b5763c")]
	for ix in range(7):
		for iz in range(4):
			var hx: float = -300 + ix * 26 + ((ix * 7 + iz * 13) % 7)
			var hz := -300 + iz * 24 + ((ix * 11 + iz * 5) % 6)
			WB.box(Vector3(hx, 2.2, hz), Vector3(13, 4.4, 10), Color.html("#ddd6c8"), true)
			WB.box_rot(Vector3(hx, 5.4, hz), Vector3(14.5, 0.35, 11.5), roof_colors[(ix + iz) % 4], Vector3(deg_to_rad(9), 0, 0), true)
	# 南侧水面
	WB.cyl(Vector3(-140, 0.0, 300), Vector3(260, 0.15, 90), Color.html("#5b84a8"), true)
