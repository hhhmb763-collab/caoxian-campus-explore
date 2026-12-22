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

static func col(name: String) -> Color:
	var colors: Dictionary = data().get("colors", {})
	return Color.html(str(colors.get(name, "#ffffff")))

static func _f(v: Variant) -> float:
	return float(v)

## 地面薄板（中心 x/z，尺寸 w/d，顶面高度 top）
static func slab(x: float, z: float, w: float, d: float, top: float, color: Color, collide: bool = false, thickness: float = 0.2) -> void:
	WB.box(Vector3(x, top - thickness * 0.5, z), Vector3(w, thickness, d), color, collide)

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
	slab(x, z, w, d, 0.14, col("road"))
	# 中心虚线
	if w > d: # 东西向
		var n := int(w / 8.0)
		for i in n:
			var lx := x - w * 0.5 + 4.0 + i * 8.0
			WB.box(Vector3(lx, 0.16, z), Vector3(3.0, 0.04, 0.25), col("white"))
	else: # 南北向
		var n := int(d / 8.0)
		for i in n:
			var lz := z - d * 0.5 + 4.0 + i * 8.0
			WB.box(Vector3(x, 0.16, lz), Vector3(0.25, 0.04, 3.0), col("white"))

static func _sidewalks() -> void:
	# 主干道人行道 + 路缘石（浅色铺装带）
	for x in [-88.0, -76.0, 73.0, 85.0]:
		slab(x, 0, 2.6, 320, 0.17, col("sidewalk"))
	for z in [-111.0, -99.0]:
		slab(0, z, 420, 2.6, 0.17, col("sidewalk"))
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
	# 几辆车（车身+车厢）
	var car_colors := [Color.html("#e8e8e8"), Color.html("#2b2e33"), Color.html("#8a8f96"), Color.html("#7a2020"), Color.html("#274b73")]
	for i in range(16):
		var row: float = -0.28 if i < 8 else 0.28
		var cx := x - w * 0.5 + 7.0 + (i % 8) * 10.5
		var cz := z + row * d
		var c: Color = car_colors[i % car_colors.size()]
		WB.box(Vector3(cx, 0.75, cz), Vector3(4.4, 0.9, 1.8), c, true)
		WB.box(Vector3(cx - 0.2, 1.45, cz), Vector3(2.3, 0.7, 1.65), col("glass_dark"))
	WB.label(str(a["name"]), Vector3(x, 5, z), 2.0)

static func _capsule_slab(cx: float, cz: float, w: float, d: float, top: float, color: Color) -> void:
	# 胶囊形场地：中间矩形 + 两端半圆（圆柱）
	var straight := d - w
	slab(cx, cz, w, straight, top, color, false, 0.16)
	WB.cyl(Vector3(cx, top - 0.08, cz - straight * 0.5), Vector3(w, 0.16, w), color)
	WB.cyl(Vector3(cx, top - 0.08, cz + straight * 0.5), Vector3(w, 0.16, w), color)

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
	var w := _f(a["w"])
	var d := _f(a["d"])
	slab(x, z, w, d, 0.18, Color.html("#9a958a"))
	# 3x3 块球场，红绿配色
	for ix in range(3):
		for iz in range(3):
			var cx := x - w * 0.5 + 14.0 + ix * ((w - 28.0) * 0.5)
			var cz := z - d * 0.5 + 7.5 + iz * ((d - 15.0) * 0.5)
			var c := col("court_red") if (ix + iz) % 2 == 0 else col("court_green")
			slab(cx, cz, 28, 15, 0.24, c, false, 0.1)
			WB.box(Vector3(cx, 0.28, cz), Vector3(0.25, 0.04, 15), col("white"))
			# 篮架
			for s in [-1.0, 1.0]:
				var hx: float = cx + s * 12.5
				WB.cyl(Vector3(hx, 1.95, cz), Vector3(0.22, 3.9, 0.22), col("frame"), true)
				WB.box(Vector3(hx - s * 0.7, 3.45, cz), Vector3(0.1, 1.05, 1.8), col("white"))
				WB.cyl(Vector3(hx - s * 1.15, 3.05, cz), Vector3(0.45, 0.06, 0.45), Color.html("#d96c2c"))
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
	# 逐层外壳：窗下墙 + 玻璃窗带 + 窗上墙 + 蓝色檐口条
	for f in floors:
		var y0 := 0.35 + f * fh
		for side in [-1.0, 1.0]:
			var wz: float = cz + side * (d * 0.5 - 0.15)
			var is_front: bool = side == s
			if f == 0 and is_front:
				# 首层正面预留门洞（M3 做可进入，先留洞口不封）
				var seg := (w - 5.0) * 0.5
				for lr in [-1.0, 1.0]:
					var sx: float = cx + lr * (2.5 + seg * 0.5)
					WB.box(Vector3(sx, y0 + 0.5, wz), Vector3(seg, 1.0, 0.3), wall, true)
					WB.box(Vector3(sx, y0 + 1.85, wz), Vector3(seg, 1.7, 0.18), col("glass"), true, 0, "glass")
			else:
				WB.box(Vector3(cx, y0 + 0.5, wz), Vector3(w, 1.0, 0.3), wall, true)
				WB.box(Vector3(cx, y0 + 1.85, wz), Vector3(w, 1.7, 0.18), col("glass"), true, 0, "glass")
			WB.box(Vector3(cx, y0 + (2.7 + fh) * 0.5, wz), Vector3(w, fh - 2.7, 0.3), wall, true)
			# 窗框竖梃
			var n := int(w / 5.0)
			for i in range(n + 1):
				var mx := cx - w * 0.5 + i * (w / float(n))
				WB.box(Vector3(mx, y0 + 1.85, wz + side * 0.08), Vector3(0.18, 1.7, 0.1), col("frame"))
			# 窗带横档 + 窗台（立面分格细化）
			WB.box(Vector3(cx, y0 + 1.85, wz + side * 0.10), Vector3(w, 0.12, 0.12), col("frame"))
			WB.box(Vector3(cx, y0 + 0.95, wz + side * 0.14), Vector3(w + 0.2, 0.14, 0.42), col("sidewalk"))
			# 深蓝檐口条（楼层腰线）
			WB.box(Vector3(cx, y0 + fh - 0.22, wz + side * 0.12), Vector3(w + 0.4, 0.45, 0.5), col("roof"))
		# 侧墙（实墙 + 小窗带）
		for side in [-1.0, 1.0]:
			var wx: float = cx + side * (w * 0.5 - 0.15)
			WB.box(Vector3(wx, y0 + fh * 0.5, cz), Vector3(0.3, fh, d), wall, true)
			WB.box(Vector3(wx + side * 0.1, y0 + 1.85, cz), Vector3(0.12, 1.5, d * 0.55), col("glass_dark"), false, 0, "glass")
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
			WB.box_rot(Vector3(cx, ry + rh * 0.5, cz + side * d * 0.25), Vector3(w + 1.4, 0.28, slope_len), col("roof"), Vector3(side * ang, 0, 0), true)
			# 东西两小坡面（四坡收头）
			var slope_len_x := sqrt(pow(minf(w, d) * 0.5 + 0.7, 2.0) + rh * rh)
			var ang_x := atan2(rh, minf(w, d) * 0.5 + 0.7)
			WB.box_rot(Vector3(cx + side * (w * 0.5 - minf(w, d) * 0.25), ry + rh * 0.5, cz), Vector3(slope_len_x, 0.28, d + 1.4), col("roof"), Vector3(0, 0, -side * ang_x), true)
		# 屋脊
		WB.box(Vector3(cx, ry + rh + 0.12, cz), Vector3(w - d + 2.0, 0.35, 1.1), Color.html("#243d63"), true)
	else:
		slab(cx, cz, w, d, ry + 0.15, col("roof_surface"), true, 0.3)
		for side in [-1.0, 1.0]:
			WB.box(Vector3(cx, ry + 0.65, cz + side * (d * 0.5 - 0.2)), Vector3(w, 1.0, 0.4), wall, true)
			WB.box(Vector3(cx + side * (w * 0.5 - 0.2), ry + 0.65, cz), Vector3(0.4, 1.0, d), wall, true)
		if type == "hall":
			# 大跨度天窗（玻璃脊）
			WB.box(Vector3(cx, ry + 0.85, cz), Vector3(w * 0.55, 1.1, 7.0), col("glass"), true, 0, "glass")
			WB.box(Vector3(cx, ry + 1.5, cz), Vector3(w * 0.55 + 1.0, 0.25, 8.0), col("roof"))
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
						Vector3(0.95, 0.7, 0.55), Color.html("#c8cbc9"))
	# 入口台阶 + 雨棚
	var fz := cz + s * (d * 0.5)
	for i in range(3):
		WB.box(Vector3(cx, 0.12 + i * 0.12, fz + s * (2.2 - i * 0.7)), Vector3(10, 0.24, 1.4), Color.html("#c4c1b6"), true)
	WB.box(Vector3(cx, 3.9, fz + s * 1.6), Vector3(11, 0.3, 3.6), col("roof"), true)
	# 入口玻璃门（分格门扇）
	for i in range(-2, 3):
		WB.box(Vector3(cx + i * 1.05, 1.55, fz - s * 0.1), Vector3(0.95, 2.9, 0.12), col("glass_dark"), true, 0, "glass")
		WB.box(Vector3(cx + i * 1.05, 1.55, fz + s * 0.02), Vector3(0.08, 2.9, 0.08), col("frame"))
	for lr in [-1.0, 1.0]:
		WB.cyl(Vector3(cx + lr * 4.8, 1.95, fz + s * 3.0), Vector3(0.35, 3.9, 0.35), col("frame"), true)
	if type == "hall":
		var n := int(w / 3.2)
		for i in range(n + 1):
			var vx := cx - w * 0.5 + 1.6 + i * 3.2
			WB.box(Vector3(vx, height * 0.5, fz + s * 0.22), Vector3(1.3, height - 1.2, 0.14), col("glass_dark"), false, 0, "glass")
	# 楼名牌
	WB.label(str(b["name"]), Vector3(cx, ry + 3.4, cz), 2.6)
	WB.sign_label(str(b["name"]), Vector3(cx, 5.2, fz + s * 0.45), 1.5, col("roof"), 0.0 if door_south else PI)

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
		WB.box(Vector3(-hx + i, 1.35, -hz), Vector3(0.8, 2.7, 0.8), wall_c)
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
	slab(0, -260, 700, 190, -0.05, Color.html("#6fae5e"), false, 0.2)
	slab(320, 0, 210, 520, -0.05, Color.html("#7ab568"), false, 0.2)
	slab(-320, 60, 210, 420, -0.05, Color.html("#6fae5e"), false, 0.2)
	slab(0, 265, 700, 150, -0.05, Color.html("#55854f"), false, 0.2)
	# 田块分隔
	for i in range(6):
		slab(-260 + i * 95, -260, 3, 180, 0.02, Color.html("#8a9a5b"), false, 0.08)
	# 西北村庄（进士庄方向）民房群
	var roof_colors := [Color.html("#4a6fa5"), Color.html("#a55a4a"), Color.html("#7a7f85"), Color.html("#b5763c")]
	for ix in range(7):
		for iz in range(4):
			var hx: float = -300 + ix * 26 + ((ix * 7 + iz * 13) % 7)
			var hz := -300 + iz * 24 + ((ix * 11 + iz * 5) % 6)
			WB.box(Vector3(hx, 2.2, hz), Vector3(13, 4.4, 10), Color.html("#ddd6c8"))
			WB.box_rot(Vector3(hx, 5.4, hz), Vector3(14.5, 0.35, 11.5), roof_colors[(ix + iz) % 4], Vector3(deg_to_rad(9), 0, 0))
	# 南侧水面
	WB.cyl(Vector3(-140, 0.0, 300), Vector3(260, 0.15, 90), Color.html("#5b84a8"))
