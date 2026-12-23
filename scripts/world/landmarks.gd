class_name Landmarks
extends RefCounted
## M4 地标精细化：主楼顶红字+校徽、校门塔楼/红石碑/伸缩门/门卫室、
## 操场看台+奥运五环墙、中央广场旗杆/拼花/绿化、教学楼竖字与红色展板。
## 由协调者在 Campus.build 的 WB 批次内调用（WB.begin 与 WB.finalize 之间）。
## 坐标：原点=校园中心，x 向东，z 向南，1 单位=1 米。
## 碰撞：仅塔楼、石碑、看台主体、旗杆基座带碰撞，其余纯装饰不带。
## 实例量级：约 500 个 MultiMesh 实例 + 约 18 个 Label3D，控制在批处理内。

# 配色（与 campus.json 灰白墙+深蓝屋顶体系一致，局部常量避免依赖数据表）
static var C_RED := Color.html("#c81e1e") # 楼顶字/横幅红
static var C_RED_DARK := Color.html("#8e1f1f") # 石碑/展板深红
static var C_GOLD := Color.html("#e8c15a") # 金字
static var C_FRAME := Color.html("#2e3338") # 深色支架/窗框
static var C_STONE := Color.html("#b5b2a8") # 石材
static var C_STONE_LIGHT := Color.html("#cfccc0")
static var C_WALL_GREY := Color.html("#9aa0a3") # 塔楼灰
static var C_ROOF := Color.html("#2c4a7c") # 深蓝屋顶
static var C_SILVER := Color.html("#c9ced4") # 旗杆/伸缩门银
static var C_GREEN_DARK := Color.html("#2e6b34") # 灌木深绿
static var C_GREEN := Color.html("#3d8446")
static var C_SOIL := Color.html("#5d4630")


static var _use_blender: bool = false


## use_blender=true（v0.3.1 精细版）：各部件按对应 GLB 是否可用逐项
## 经 WB.suppress_visual 抑制程序化外观视觉、保留碰撞与植被队列
## （主楼→main、校门→gate、看台→stand、教学/实训/北排招牌逐栋对 slug）；
## GLB 缺失的部件整段回退程序化（含招牌字），不出现空地标。
## 中央广场拼花/绿化恒程序化；广场旗杆精细版换 flagpole GLB
## （BlenderProps 静态队列，Campus.build 末尾建批），缺失回退程序化。
static func build(use_blender: bool = false) -> void:
	_use_blender = use_blender
	_suppress_for("main")
	_main_building()
	_suppress_for("gate")
	_gate()
	_suppress_for("stand")
	_stand()
	WB.suppress_visual = false
	_plaza()
	_teaching_buildings()
	_training_and_north()
	WB.suppress_visual = false
	_use_blender = false


static func _suppress_for(slug: String) -> void:
	WB.suppress_visual = _use_blender and BlenderBuildings.available(slug)


# ---------------------------------------------------------------- 主楼
## 主楼中心 (-46,-2)，59×41，8 层层高 3.9，屋面 y≈31.55，南立面 z=18.5。
static func _main_building() -> void:
	var cx := -46.0
	var roof_y := 0.35 + 8.0 * 3.9 # 31.55
	var sign_z := 16.0 # 楼顶南侧，女儿墙（z≈18.3）之后
	var sign_y := roof_y + 2.65 # 字中心高，字高 2.2m
	# 深色支架：立柱 + 上下横梁 + 斜撑
	for i in range(7):
		var px := cx - 15.0 + i * 5.0
		WB.box(Vector3(px, roof_y + 1.85, sign_z - 0.6), Vector3(0.18, 3.7, 0.18), C_FRAME)
		WB.box_rot(Vector3(px, roof_y + 1.5, sign_z - 1.6), Vector3(0.12, 3.4, 0.12), C_FRAME, Vector3(0.62, 0, 0))
	for ry: float in [roof_y + 1.35, roof_y + 3.55]:
		WB.box(Vector3(cx, ry, sign_z - 0.6), Vector3(31.0, 0.18, 0.18), C_FRAME)
	# 红色立体字牌：左右两段，中间留校徽位（每字约 2.2m 宽）
	WB.sign_label("自立自强", Vector3(cx - 7.6, sign_y, sign_z), 2.2, C_RED, 0.0)
	WB.sign_label("拼搏奉献", Vector3(cx + 7.6, sign_y, sign_z), 2.2, C_RED, 0.0)
	# 校徽圆牌：金边圆盘（压扁球）+ 白底 + 绿色叶形（小盒拼叶 + 茎）
	WB.sphere(Vector3(cx, sign_y, sign_z - 0.15), Vector3(4.4, 4.4, 0.4), C_GOLD)
	WB.sphere(Vector3(cx, sign_y, sign_z), Vector3(3.8, 3.8, 0.42), Color.html("#f4f1e6"))
	for s: float in [-1.0, 1.0]:
		WB.box_rot(Vector3(cx + s * 0.75, sign_y + 0.55, sign_z + 0.22), Vector3(0.55, 1.9, 0.14), C_GREEN, Vector3(0, 0, s * 0.55))
		WB.box_rot(Vector3(cx + s * 0.95, sign_y - 0.35, sign_z + 0.22), Vector3(0.45, 1.5, 0.14), C_GREEN_DARK, Vector3(0, 0, s * 0.95))
	WB.box(Vector3(cx, sign_y - 0.7, sign_z + 0.22), Vector3(0.32, 1.7, 0.14), C_GREEN_DARK)
	WB.sphere(Vector3(cx, sign_y + 1.05, sign_z + 0.22), Vector3(0.85, 0.85, 0.16), C_RED)

	# 入口玻璃幕墙分格：南立面中央 17m 宽、约 3 层高，门洞（5m 宽）留空
	var fz := 18.62
	var curtain_top := 11.2
	var curtain_h := curtain_top - 0.35
	var curtain_cy := 0.35 + curtain_h * 0.5
	for s: float in [-1.0, 1.0]: # 门洞两侧玻璃（G2 半反射 semiglass，夜晚不整面发光）
		WB.box(Vector3(cx + s * 5.5, curtain_cy, fz), Vector3(6.0, curtain_h, 0.15), Color.html("#8fb0c2"), false, 0.0, "semiglass")
	# 门洞上方玻璃
	WB.box(Vector3(cx, (3.9 + curtain_top) * 0.5, fz), Vector3(5.0, curtain_top - 3.9, 0.15), Color.html("#7d99ae"), false, 0.0, "semiglass")
	# 竖梃（门洞内只做上段，不挡入口）
	for mx: float in [-54.0, -52.0, -50.0, -42.0, -40.0, -38.0]:
		WB.box(Vector3(mx, curtain_cy, fz + 0.1), Vector3(0.16, curtain_h, 0.12), C_FRAME)
	WB.box(Vector3(cx, (3.9 + curtain_top) * 0.5, fz + 0.1), Vector3(0.16, curtain_top - 3.9, 0.12), C_FRAME)
	for s: float in [-1.0, 1.0]: # 幕墙边框立柱
		WB.box(Vector3(cx + s * 8.6, curtain_cy, fz + 0.05), Vector3(0.35, curtain_h, 0.3), C_FRAME)
	# 横档（按层高分格）+ 顶部收边
	for ty: float in [3.9, 7.8, curtain_top]:
		WB.box(Vector3(cx, ty, fz + 0.1), Vector3(17.4, 0.2, 0.14), C_FRAME)
	# G2 幕墙分格加密：层间中横档（trim 不投阴影）
	for ty2: float in [1.95, 5.85, 9.5]:
		WB.box(Vector3(cx, ty2, fz + 0.1), Vector3(17.4, 0.09, 0.10), C_FRAME, false, 0.0, "trim")
	# CR-01：底部石材带避开中央 5m 门洞，只做两侧段，不挡腿
	for s2: float in [-1.0, 1.0]:
		WB.box(Vector3(cx + s2 * 5.6, 0.55, fz + 0.08), Vector3(6.2, 0.4, 0.2), C_STONE)

	# 宽台阶加强：22m 宽四级（原有 10m 宽台阶在其内侧带碰撞）
	for i in range(4):
		var top := 0.12 + i * 0.12
		WB.box(Vector3(cx, top * 0.5, 23.6 - i * 0.9), Vector3(22.0, top, 1.0), C_STONE_LIGHT)
	for s: float in [-1.0, 1.0]: # 台阶侧挡墙（斜面近似）
		WB.box_rot(Vector3(cx + s * 11.2, 0.45, 22.2), Vector3(0.4, 0.35, 4.6), C_STONE, Vector3(-0.1, 0, 0))
	# 雨棚加宽 + 边柱（原雨棚 11m 宽在其下方）
	WB.box(Vector3(cx, 4.18, 20.1), Vector3(18.0, 0.16, 4.4), C_ROOF, true)
	for s: float in [-1.0, 1.0]:
		WB.cyl(Vector3(cx + s * 8.2, 2.05, 21.9), Vector3(0.32, 4.1, 0.32), C_FRAME, true)


# ---------------------------------------------------------------- 校门
## 校门开口 x∈[-63,-37]（中心 -50），南围墙 z=163，门楼基座在 z=136。
## 塔楼在入口东侧、石碑在入口内西侧、门卫室在开口西侧。
static func _gate() -> void:
	# --- 塔楼：高约 18m，灰色塔身 + 竖排金字朝南（北面同字供校内看）---
	var tx := -30.0
	var tz := 156.0
	WB.box(Vector3(tx, 0.4, tz), Vector3(8.4, 0.8, 8.4), C_STONE, true) # 基座（碰撞）
	WB.box(Vector3(tx, 9.4, tz), Vector3(6.6, 17.2, 6.6), C_WALL_GREY, true) # 塔身（碰撞）
	for by: float in [5.0, 9.5, 14.0]: # 横向分格带
		WB.box(Vector3(tx, by, tz), Vector3(6.85, 0.35, 6.85), Color.html("#7e858a"))
	WB.box(Vector3(tx, 18.35, tz), Vector3(7.8, 0.7, 7.8), C_STONE) # 塔顶挑檐
	WB.box(Vector3(tx, 19.05, tz), Vector3(5.6, 0.7, 5.6), C_ROOF) # 塔顶收分
	WB.sphere(Vector3(tx, 19.75, tz), Vector3(0.7, 0.7, 0.7), C_GOLD)
	for s: float in [-1.0, 1.0]: # 东西侧竖向窗带
		WB.box(Vector3(tx + s * 3.36, 9.5, tz), Vector3(0.12, 12.0, 1.1), Color.html("#5f7f96"), false, 0.0, "semiglass")
		for wy in [6.5, 9.5, 12.5]: # G2 竖窗带横档分格
			WB.box(Vector3(tx + s * 3.40, wy, tz), Vector3(0.08, 0.10, 1.18), C_FRAME, false, 0.0, "trim")
	WB.box(Vector3(tx, 1.55, tz + 3.36), Vector3(1.7, 2.7, 0.14), C_FRAME) # 南门
	WB.sign_label("曹\n县\n技\n工\n学\n校", Vector3(tx, 10.4, tz + 3.55), 1.85, C_GOLD, 0.0)
	WB.sign_label("曹\n县\n技\n工\n学\n校", Vector3(tx, 10.4, tz - 3.55), 1.85, C_GOLD, PI)

	# --- 红色石碑：长 12m、高 2.2m，深红碑体 + 金字朝南（北面同字）---
	var sx := -72.0
	var sz := 128.0
	WB.box(Vector3(sx, 0.25, sz), Vector3(13.0, 0.5, 1.7), C_STONE, true) # 碑座
	WB.box(Vector3(sx, 1.35, sz), Vector3(12.0, 2.2, 0.9), C_RED_DARK, true) # 碑体（碰撞）
	WB.box(Vector3(sx, 2.62, sz), Vector3(12.6, 0.32, 1.35), Color.html("#6e1717")) # 碑顶压石
	for s: float in [-1.0, 1.0]:
		WB.box(Vector3(sx + s * 6.25, 1.45, sz), Vector3(0.75, 2.9, 1.25), C_STONE)
	WB.sign_label("山东省曹县职业教育中等专业学校", Vector3(sx, 1.4, sz + 0.58), 0.72, C_GOLD, 0.0)
	WB.sign_label("山东省曹县职业教育中等专业学校", Vector3(sx, 1.4, sz - 0.58), 0.72, C_GOLD, PI)
	# G4 植被：碑后灌木成簇替几何球 + 土带收边
	CampusVegetation.queue_box(Vector3(sx, 0.09, sz - 1.8), Vector3(12.4, 0.18, 1.6),
		CampusVegetation.SOIL)
	for i in range(5):
		CampusVegetation.queue_shrub(Vector3(sx - 5.0 + i * 2.5, 0.14, sz - 1.8), 1.9)

	# --- 伸缩门：半收状态（西段展开，东侧留通行口），横杆+竖杆+斜撑 ---
	var gz := 162.0
	WB.box(Vector3(-50.0, 0.06, gz), Vector3(26.0, 0.05, 0.35), C_FRAME) # 地面轨道
	for ry: float in [0.3, 0.8, 1.32]:
		WB.box(Vector3(-53.5, ry, gz), Vector3(17.0, 0.11, 0.11), C_SILVER)
	for i in range(11):
		var vx := -61.8 + i * 1.66
		WB.box(Vector3(vx, 0.78, gz), Vector3(0.1, 1.35, 0.1), C_SILVER)
		if i % 2 == 0:
			WB.sphere(Vector3(vx, 0.14, gz), Vector3(0.28, 0.28, 0.28), C_FRAME) # 行走轮
	for i in range(5): # 剪叉斜撑
		var bx := -60.1 + i * 3.32
		WB.box_rot(Vector3(bx, 0.8, gz), Vector3(2.1, 0.07, 0.07), C_SILVER, Vector3(0, 0, 0.55))
		WB.box_rot(Vector3(bx, 0.8, gz), Vector3(2.1, 0.07, 0.07), C_SILVER, Vector3(0, 0, -0.55))
	WB.box(Vector3(-44.7, 0.85, gz), Vector3(0.55, 1.7, 0.65), C_RED_DARK, true) # 门头机箱
	WB.box(Vector3(-62.6, 0.6, gz), Vector3(1.3, 1.2, 0.95), C_WALL_GREY, true) # 驱动箱
	# CR-24：伸缩门展开段加纯碰撞盒（栏杆视觉稀疏），东侧 -45~-37 通行口保持开放
	WB.collide_box(Vector3(-53.5, 0.7, gz), Vector3(17.0, 1.4, 0.35))

	# --- 门卫室：开口西侧小房，平顶出挑，南窗+东窗朝向入口 ---
	var gx := -69.0
	var gzz := 154.0
	WB.box(Vector3(gx, 1.55, gzz), Vector3(7.0, 3.1, 5.0), Color.html("#e3ded0"), true)
	WB.box(Vector3(gx, 3.32, gzz), Vector3(7.9, 0.32, 5.9), C_ROOF, true)
	WB.box(Vector3(gx + 0.9, 1.95, gzz + 2.56), Vector3(4.4, 1.35, 0.12), Color.html("#a7b4ae"), false, 0.0, "glass") # 门卫室夜晚亮窗
	WB.box(Vector3(gx + 3.56, 1.95, gzz), Vector3(0.12, 1.35, 3.2), Color.html("#a7b4ae"), false, 0.0, "glass")
	for mx2 in [-0.2, 0.9, 2.0]: # G2 窗框竖梃
		WB.box(Vector3(gx + mx2, 1.95, gzz + 2.63), Vector3(0.08, 1.35, 0.06), C_FRAME, false, 0.0, "trim")
	WB.box(Vector3(gx - 2.4, 1.15, gzz + 2.56), Vector3(1.05, 2.3, 0.12), C_FRAME) # 门
	WB.sign_label("门卫室", Vector3(gx + 0.9, 2.92, gzz + 2.62), 0.55, C_ROOF, 0.0)
	WB.box(Vector3(gx - 3.75, 2.3, gzz - 1.2), Vector3(0.5, 0.8, 1.1), C_SILVER, true) # 空调外机


# ---------------------------------------------------------------- 操场看台
## v0.1.2 用户实景修正：看台整体由操场西侧移至东侧（对面），座位朝西正对操场。
## 操场中心 (129,47)，92×171，东缘 x=175。看台在东侧中部：前排 x≈172.8 向东逐级升高，
## 背景墙 x=183（东围墙 x=213.5 以西），顶棚东缘 x≈184。坐标为原西侧布局关于 x=129 镜像，
## 碰撞随视觉同步镜像；数据表 data/campus.json "stand" 条目同步（中心 177,47）。
## 打卡点在 main.gd CHECKIN_POINTS（本文件无打卡定义），建议 main 侧改为 (168,47) 半径 9。
static func _stand() -> void:
	var cz := 47.0
	var tiers := 8
	var tier_top: Array[float] = []
	# 阶梯看台主体（碰撞，可逐级走上；前排西、后排东）
	for i in range(tiers):
		var top := 0.9 + i * 0.55
		tier_top.append(top)
		var tx := 172.8 + i * 1.18
		var c := C_STONE_LIGHT if i % 2 == 0 else C_STONE
		WB.box(Vector3(tx, top * 0.5, cz), Vector3(1.25, top, 50.0), c, true)
	# 前挡墙在中央红毯与两条走道处留 3m 入口（其余段保留），入口外加两级台阶上首排
	var gap_centers: Array[float] = [cz - 10.5, cz, cz + 10.5]
	var wall_cursor := cz - 25.0
	for gap_c in gap_centers:
		var seg_len: float = (gap_c - 1.5) - wall_cursor
		if seg_len > 0.05:
			WB.box(Vector3(171.85, 0.45, wall_cursor + seg_len * 0.5), Vector3(0.6, 0.9, seg_len), C_STONE, true)
		wall_cursor = gap_c + 1.5
		WB.box(Vector3(170.65, 0.15, gap_c), Vector3(1.1, 0.3, 3.0), C_STONE_LIGHT, true)
		WB.box(Vector3(171.25, 0.3, gap_c), Vector3(0.9, 0.6, 3.0), C_STONE_LIGHT, true)
	var tail_len: float = (cz + 25.0) - wall_cursor
	if tail_len > 0.05:
		WB.box(Vector3(171.85, 0.45, wall_cursor + tail_len * 0.5), Vector3(0.6, 0.9, tail_len), C_STONE, true)
	for s: float in [-1.0, 1.0]: # 两侧翼墙
		WB.box(Vector3(177.5, 2.5, cz + s * 25.2), Vector3(10.5, 5.0, 0.6), C_STONE_LIGHT, true)
	# 座椅：长椅段阵列，黄/蓝/红三色分区（沿 z 南→北：红/蓝/黄），留两条走道。
	# v0.1.2 性能：座椅视觉逐段保留，碰撞按排合并为 3 段长盒（避开走道），
	# 碰撞形状 112 -> 24，座面高度/可站立范围不变。
	var zone_colors: Array[Color] = [Color.html("#d93a2b"), Color.html("#2b5fc7"), Color.html("#f2c230")]
	for i in range(tiers):
		var tx := 172.8 + i * 1.18
		for j in range(16):
			if j == 4 or j == 11:
				continue # 走道
			var seat_z := cz - 22.5 + j * 3.0
			var zone := 0 if j < 5 else (1 if j < 11 else 2)
			WB.box(Vector3(tx + 0.12, tier_top[i] + 0.26, seat_z), Vector3(0.62, 0.52, 2.55), zone_colors[zone])
		# 合并碰撞段：j 0-3 / 5-10 / 12-15 三段（中心/长度与座椅段外廓一致）
		for seg in [[cz - 18.0, 11.55], [cz, 17.55], [cz + 18.0, 11.55]]:
			WB.collide_box(Vector3(tx + 0.12, tier_top[i] + 0.26, seg[0]), Vector3(0.62, 0.52, seg[1]))
	# 走道斜坡面 + 中央红毯坡道（西低东高，带碰撞逐级可走上顶排）
	for az: float in [cz - 10.5, cz + 10.5]:
		WB.box_rot(Vector3(177.3, 2.95, az), Vector3(9.6, 0.14, 2.4), Color.html("#8f8b7e"), Vector3(0, 0, 0.43), true)
	WB.box_rot(Vector3(177.3, 2.98, cz), Vector3(9.6, 0.1, 3.0), C_RED, Vector3(0, 0, 0.43), true)
	# 主席台桌（前排中央）
	for i in range(3):
		WB.box(Vector3(172.7, 1.35, cz - 4.4 + i * 4.4), Vector3(0.9, 0.85, 3.8), Color.html("#7a4a2b"), true)

	# 舞台背景墙（碰撞）+ 奥运五环（彩色圆盘+墙色内盘描边，朝西正对操场）
	WB.box(Vector3(183.0, 4.75, cz), Vector3(0.6, 9.5, 38.0), Color.html("#e8e4d8"), true)
	WB.box(Vector3(183.0, 9.72, cz), Vector3(0.9, 0.45, 38.6), C_ROOF) # 墙顶压边
	var ring_colors: Array[Color] = [
		Color.html("#2b5fc7"), Color.html("#222222"), Color.html("#d93a2b"), # 上排 蓝黑红
		Color.html("#f2c230"), Color.html("#2e9e4f"), # 下排 黄绿
	]
	# 朝西观看时五环左右顺序与原朝东一致（镜像后 z 顺序反转，保持蓝在观众左侧=南侧）
	var ring_z: Array[float] = [cz + 4.4, cz, cz - 4.4, cz + 2.2, cz - 2.2]
	var ring_y: Array[float] = [8.25, 8.25, 8.25, 7.05, 7.05]
	for i in range(5):
		WB.sphere(Vector3(182.58, ring_y[i], ring_z[i]), Vector3(0.22, 2.1, 2.1), ring_colors[i])
		WB.sphere(Vector3(182.48, ring_y[i], ring_z[i]), Vector3(0.22, 1.48, 1.48), Color.html("#e8e4d8"))

	# 背景墙山水壁画（五环下方：青绿山形折面 + 红日，运动会帧，朝西）
	for i in range(5):
		var mz := cz - 13.0 + i * 6.5
		WB.box_rot(Vector3(182.62, 3.1, mz), Vector3(0.14, 3.4, 4.6), Color.html("#4e7d5a"), Vector3(0.6 if i % 2 == 0 else -0.6, 0, 0))
	WB.sphere(Vector3(182.6, 5.6, cz + 11.0), Vector3(0.18, 1.5, 1.5), C_RED)
	# 走道扶手
	for az2: float in [cz - 12.0, cz - 9.0, cz + 9.0, cz + 12.0]:
		WB.box_rot(Vector3(177.3, 3.75, az2), Vector3(9.6, 0.09, 0.09), C_SILVER, Vector3(0, 0, 0.43))
	# 顶棚：后立柱（东侧）+ 斜顶（西缘抬高）+ 斜撑 + 前沿横梁挂红横幅（朝西）
	for i in range(5):
		var pz := cz - 20.0 + i * 10.0
		WB.cyl(Vector3(182.1, 5.5, pz), Vector3(0.36, 11.0, 0.36), C_FRAME, true)
		WB.box_rot(Vector3(176.8, 10.55, pz), Vector3(11.0, 0.18, 0.18), C_FRAME, Vector3(0, 0, -0.13))
	WB.box_rot(Vector3(177.2, 11.3, cz), Vector3(13.5, 0.28, 54.0), C_ROOF, Vector3(0, 0, -0.175), true)
	WB.box_rot(Vector3(177.2, 11.06, cz), Vector3(13.5, 0.1, 54.0), C_STONE_LIGHT, Vector3(0, 0, -0.175))
	WB.box(Vector3(171.1, 10.15, cz), Vector3(0.3, 1.35, 30.0), C_FRAME) # 前沿横梁
	WB.box(Vector3(170.88, 10.15, cz), Vector3(0.14, 1.2, 24.0), C_RED) # 红横幅
	WB.sign_label("曹县高级技工学校运动会", Vector3(170.72, 10.15, cz), 0.85, Color.WHITE, -PI / 2.0)
	WB.sign_label("看台", Vector3(177.5, 3.6, cz + 25.62), 1.1, C_ROOF, 0.0)


# ---------------------------------------------------------------- 中央广场
## 广场中心 (-46,58)，57×89；绿化带在东西两侧（x≈-70 / -22），
## 旗杆在广场北端近主楼台阶（z=28）。
static func _plaza() -> void:
	var cx := -46.0
	# --- 旗杆：三级石基座（碰撞）+ 18m 银杆 + 红旗面 ---
	var fz := 28.0
	# 精细版 flagpole GLB（三级石基+17m 杆+金球 18.85+红旗朝 +x，
	# 与程序化逐项对齐）；抑制程序化视觉、基座碰撞保留。
	var fp := _use_blender and BlenderProps.available("flagpole")
	if fp:
		BlenderProps.queue_static("flagpole",
			Transform3D(Basis.IDENTITY, Vector3(cx, 0, fz)))
		WB.suppress_visual = true
	WB.box(Vector3(cx, 0.28, fz), Vector3(4.6, 0.56, 4.6), C_STONE, true)
	WB.box(Vector3(cx, 0.8, fz), Vector3(3.3, 0.5, 3.3), C_STONE_LIGHT, true)
	WB.cyl(Vector3(cx, 1.35, fz), Vector3(1.0, 0.65, 1.0), C_STONE)
	WB.cyl(Vector3(cx, 10.1, fz), Vector3(0.17, 17.0, 0.17), C_SILVER)
	WB.sphere(Vector3(cx, 18.85, fz), Vector3(0.38, 0.38, 0.38), C_GOLD)
	# 旗面三段微折，朝东展开
	var flag_yaw: Array[float] = [0.1, -0.08, 0.14]
	for i in range(3):
		WB.box(Vector3(cx + 0.72 + i * 1.22, 17.55, fz), Vector3(1.28, 1.95, 0.07), C_RED, false, flag_yaw[i])
	WB.sphere(Vector3(cx + 0.72, 17.95, fz + 0.08), Vector3(0.5, 0.5, 0.08), C_GOLD) # 五星简化
	if fp:
		WB.suppress_visual = false

	# --- 菱形拼花加密：中央轴线斜线网格（在原有拼花之上加密一倍）---
	for i in range(13):
		var lz := 20.0 + i * 6.0
		WB.box(Vector3(cx, 0.21, lz), Vector3(15.5, 0.012, 0.3), Color.html("#8f8672"), false, PI / 4.0, "plaza")
		WB.box(Vector3(cx, 0.21, lz), Vector3(15.5, 0.012, 0.3), Color.html("#8f8672"), false, -PI / 4.0, "plaza")
	# 菱形描边（暗红石材点缀，沿轴线每 18m 一个）
	for i in range(4):
		var dz := 31.0 + i * 18.0
		for s: float in [-1.0, 1.0]:
			WB.box(Vector3(cx + s * 2.6, 0.212, dz - 2.6), Vector3(7.4, 0.012, 0.4), Color.html("#94544a"), false, s * PI / 4.0, "plaza")
			WB.box(Vector3(cx + s * 2.6, 0.212, dz + 2.6), Vector3(7.4, 0.012, 0.4), Color.html("#94544a"), false, -s * PI / 4.0, "plaza")

	# --- G4 植被：绿化带灌木成簇（双列错位，原点位保留）+ 外侧路缘收边 ---
	for side: float in [-1.0, 1.0]:
		var belt_x := cx + side * 24.0 # -70 / -22
		CampusVegetation.queue_curb_run(
			Vector3(belt_x + side * 4.1, 0, 16.0),
			Vector3(belt_x + side * 4.1, 0, 100.0), 0.36)
		for i in range(11):
			for col_i in range(2):
				var bx := belt_x + (-2.2 if col_i == 0 else 2.2)
				var bz := 20.0 + i * 7.6 + (3.8 if col_i == 1 else 0.0)
				var size := 1.7 + float((i * 7 + col_i * 3) % 5) * 0.14
				CampusVegetation.queue_shrub(Vector3(bx, 0.24, bz), size * 1.25)

	# --- G4 植被：花坛内侧边石 + 土带 + 花簇（叶基座+小花点替彩色花球）---
	var flower_colors: Array[Color] = [
		Color.html("#c94f43"), Color.html("#e8c85a"), Color.html("#e2a0b8"),
		Color.html("#e8b4c8"), Color.html("#d98a5a"),
	]
	for side: float in [-1.0, 1.0]:
		var soil_x := cx + side * 19.6 # -65.6 / -26.4
		var edge_x := cx + side * 18.8 # -64.8 / -27.2
		WB.box(Vector3(soil_x, 0.27, 58.0), Vector3(1.25, 0.18, 84.0), C_SOIL)
		for i in range(20):
			var ez := 18.0 + i * 4.2
			WB.box(Vector3(edge_x, 0.32, ez), Vector3(0.38, 0.38, 3.7), C_STONE_LIGHT)
			CampusVegetation.queue_flower_cluster(
				Vector3(soil_x, 0.36, ez + 2.1), flower_colors[i % 5], 1.0)


# ---------------------------------------------------------------- 教学楼
## 教学楼 1/2/3 中心 (33,106/54/6)，76 宽，东山墙 x=71，5 层高约 18m。
## 东山墙竖排金字 + 红色专业展板，南立面红色竖幅标语。
static func _teaching_buildings() -> void:
	var nums: Array[int] = [1, 2, 3]
	var czs: Array[float] = [106.0, 54.0, 6.0]
	var ds: Array[float] = [20.0, 22.0, 22.0]
	for k in range(3):
		_suppress_for("teaching%d" % (k + 1))
		var cz := czs[k]
		var east_x := 71.0
		# 东山墙竖字（朝东）
		WB.sphere(Vector3(east_x + 0.3, 15.6, cz - 6.0), Vector3(0.22, 1.9, 1.9), C_GOLD)
		WB.sign_label(str(nums[k]), Vector3(east_x + 0.48, 15.6, cz - 6.0), 1.25, C_RED_DARK, PI / 2.0)
		WB.sign_label("教\n学\n楼", Vector3(east_x + 0.35, 10.6, cz - 6.0), 1.7, C_GOLD, PI / 2.0)
		# 红色展板（朝东）：板体 + 金边 + 标题 + 白字行简化条纹
		var board_z := cz + 5.5
		WB.box(Vector3(east_x + 0.18, 8.2, board_z), Vector3(0.28, 7.5, 4.6), C_RED_DARK, true)
		for s: float in [-1.0, 1.0]:
			WB.box(Vector3(east_x + 0.2, 8.2 + s * 3.85, board_z), Vector3(0.32, 0.28, 4.85), C_GOLD)
		WB.sign_label("专业设置", Vector3(east_x + 0.42, 10.9, board_z), 0.62, Color.WHITE, PI / 2.0)
		for i in range(5):
			WB.box(Vector3(east_x + 0.36, 9.7 - i * 0.88, board_z), Vector3(0.06, 0.17, 3.6), Color.html("#f0e6da"))
		# 南立面红色竖幅（朝南）
		var south_z := cz + ds[k] * 0.5
		WB.box(Vector3(60.0, 11.0, south_z + 0.28), Vector3(1.7, 10.0, 0.22), C_RED, true)
		WB.sign_label("技\n能\n成\n才", Vector3(60.0, 11.0, south_z + 0.5), 1.15, Color.WHITE, 0.0)


# ---------------------------------------------------------------- 实训楼与北排
## 实训楼 1/2/3 中心 (-133,102/54/6)，西山墙 x=-169；与教学楼同风格镜像：
## 西山墙竖排金字+编号圆牌、南立面红竖幅。宿舍/食堂/艺体/党校南立面顶部招牌字。
static func _training_and_north() -> void:
	var nums: Array[int] = [1, 2, 3]
	var czs: Array[float] = [102.0, 54.0, 6.0]
	var ds: Array[float] = [20.0, 22.0, 22.0]
	for k in range(3):
		_suppress_for("training%d" % (k + 1))
		var cz := czs[k]
		var west_x := -169.0
		WB.sphere(Vector3(west_x - 0.3, 15.6, cz - 6.0), Vector3(0.22, 1.9, 1.9), C_GOLD)
		WB.sign_label(str(nums[k]), Vector3(west_x - 0.48, 15.6, cz - 6.0), 1.25, C_RED_DARK, -PI / 2.0)
		WB.sign_label("实\n训\n楼", Vector3(west_x - 0.35, 10.6, cz - 6.0), 1.7, C_GOLD, -PI / 2.0)
		var south_z := cz + ds[k] * 0.5
		WB.box(Vector3(-155.0, 11.0, south_z + 0.28), Vector3(1.7, 10.0, 0.22), C_RED, true)
		WB.sign_label("实\n训\n育\n人", Vector3(-155.0, 11.0, south_z + 0.5), 1.15, Color.WHITE, 0.0)
	# 北排宿舍 + 食堂：南立面顶部蓝底白字招牌（与入口招牌带呼应）
	# v0.1.2 北排拉开间距后坐标与 data/campus.json 同步
	var north: Array = [
		["党校宿舍", -162.5, -124.0, 20.4, "dorm_dangxiao"],
		["食堂", -76.5, -118.0, 12.0, "canteen"],
		["女生宿舍", 6.5, -125.0, 20.4, "dorm_girls"],
		["男生宿舍", 83.5, -125.0, 20.4, "dorm_boys"],
		["职高宿舍", 161.5, -125.0, 20.4, "dorm_zhigao"],
	]
	for row in north:
		_suppress_for(str(row[4]))
		var nm: String = row[0]
		var bx: float = row[1]
		var fz: float = row[2]
		var top_y: float = row[3]
		WB.box(Vector3(bx, top_y - 0.9, fz + 0.3), Vector3(13.0, 1.7, 0.3), C_ROOF, true, 0, "roof")
		for sy in [top_y - 1.79, top_y - 0.01]: # G2 招牌金属边框
			WB.box(Vector3(bx, sy, fz + 0.32), Vector3(13.15, 0.09, 0.34), Color.html("#8b939a"), false, 0, "metal")
		WB.sign_label(nm, Vector3(bx, top_y - 0.9, fz + 0.52), 1.3, Color.WHITE, 0.0)
	# 艺体楼 / 党校：南立面顶部招牌（大平顶女儿墙下）
	for row2 in [["艺体楼", 33.0, "hall_yiti"], ["党校", -133.0, "hall_dangxiao"]]:
		_suppress_for(str(row2[2]))
		WB.box(Vector3(row2[1], 12.6, -31.7), Vector3(13.0, 1.9, 0.3), C_ROOF, true, 0, "roof")
		for sy2 in [11.61, 13.59]:
			WB.box(Vector3(row2[1], sy2, -31.68), Vector3(13.15, 0.09, 0.34), Color.html("#8b939a"), false, 0, "metal")
		WB.sign_label(row2[0], Vector3(row2[1], 12.6, -31.48), 1.45, Color.WHITE, 0.0)
