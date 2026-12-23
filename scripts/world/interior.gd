class_name Interior
extends RefCounted
## 建筑室内生成：楼板（带东端楼梯洞口）/ 直跑楼梯 / 走廊隔墙（带门洞）/ 各类家具 / 吊灯。
## 全部走 WB 批处理；调用方须在 WB.begin() 与 WB.finalize() 之间调用 build_interior()。
## 外壳（外墙/窗/屋顶/基座）由协调者生成，本脚本只做室内。
##
## 布局约定（与外壳衔接的假设，集成时请核对）：
## - 建筑中心 (cx,cz)，w=东西长，d=南北深；外墙厚 0.3、墙中心内缩 0.15，
##   即室内净空 x∈[cx-w/2+0.3, cx+w/2-0.3]，z 同理。
## - 首层地面 y=0.35（基座顶面），第 f 层地面 y=0.35+f*floor_height。
##   本脚本生成 f=1..floors-1 的楼板（顶面=该层地面，厚 0.25 向下），
##   协调者不要再生成整层楼板，否则会封死楼梯洞口。
## - 首层正面（door_south ? 南 : 北）中央留 5m 宽门洞；门内是宽 6.4m 的入口门厅，
##   直通中央走廊（宽 3m，沿东西向，位于建筑中线）。
## - 楼梯间在东端、背门一侧：宽 3.6m 直跑梯自西向东上行，
##   西端门洞在下层进梯、东端门洞在上层出梯（顶层无西门、首层无东门）。
##   楼板洞口西缘与梯段起点对齐（v0.3.1 重做：原洞口开在梯段 13% 处，
##   上层入口留一块口袋地板盖住梯段头，斜坡碰撞从地板下穿出形成唇边+
##   脚浮空/穿模；对齐后入口平段楼板东缘即梯段起点，净高 fh-0.25≥3.15m，
##   洞口下加边梁收口）；洞口两侧分别是走廊隔墙与楼梯间围墙。
## - 楼梯踏步为实心盒（顶面=下层地面+(i+1)*踢面，末级与上层楼板齐平，
##   盒体落地无悬空/级间透光缝），碰撞是与梯段同坡的斜坡盒（坡度约 30°，
##   顶面上抬 0.055m 使脚底贴踏面中心、西端埋入入口地板下无凸唇、
##   东端小斜楔接平台）；扶手栏板碰撞斜板西端收至梯段内 0.55m 处，
##   不再伸进西门洞通行线挡路（v0.3.1 真机「楼梯上不去」根因）。
##   墙/楼板/楼梯/舞台带碰撞。课桌椅/上下铺/食堂餐桌椅用 Kenney Furniture Kit
##   CC0 单个 GLB（见 LICENSES.md），按建筑分批 MultiMesh 批处理（视锥剔除以栋为单位，
##   不投影）并带盒碰撞；模型加载失败时自动回退原程序化家具（无碰撞）。
##   MultiMesh 节点挂在 WB.begin() 的 parent 下（WB._parent，与 WB.label 同一挂载点），
##   每栋 build_interior 结束时刷一批，不需要调用方改接口。
## - kind: teaching/training=教室/实训室，dorm=宿舍，canteen=食堂（开敞），
##   main=办公（中央走廊+办公室），hall=场馆（首层舞台+红座椅，上层会议长桌）。

const BASE_Y := 0.35
const WALL_T := 0.3 # 外墙厚（与外壳一致）
const CORR_W := 3.0 # 中央走廊宽
const LOBBY_HALF := 3.2 # 入口门厅半宽（门洞 5m，门厅 6.4m）
const STAIR_W := 3.6 # 楼梯宽
const DOOR_H := 2.2

const C_WALL := Color(0.941, 0.929, 0.894) # #f0ede4
const C_FLOOR := Color(0.796, 0.749, 0.659) # #cbbfa8
const C_CORRIDOR := Color(0.604, 0.655, 0.706) # #9aa7b4
const C_FRAME := Color(0.290, 0.333, 0.376) # #4a5560
const C_WOOD := Color(0.690, 0.537, 0.329) # #b08954
const C_WOOD_LIGHT := Color(0.788, 0.659, 0.463) # #c9a876
const C_DESK_TOP := Color(0.851, 0.765, 0.604) # #d9c39a
const C_BOARD := Color(0.180, 0.310, 0.263) # #2e4f43
const C_RED := Color(0.776, 0.184, 0.184) # #c62f2f
const C_STEEL := Color(0.722, 0.745, 0.769) # #b8bec4
const C_DARK := Color(0.169, 0.180, 0.200) # #2b2e33
const C_STAIR := Color(0.682, 0.714, 0.741) # #aeb6bd
const C_GLOW := Color(1.0, 0.949, 0.847) # #fff2d8
const C_CURTAIN := Color(0.557, 0.141, 0.196) # #8e2432
const C_WHITE := Color(0.961, 0.961, 0.949)

static func build_interior(kind: String, cx: float, cz: float, w: float, d: float, floors: int, floor_height: float, door_south: bool) -> void:
	if floors < 1 or w < 8.0 or d < 8.0 or floor_height < 2.6:
		push_warning("Interior.build_interior: 参数异常 kind=%s w=%s d=%s floors=%s fh=%s" % [kind, w, d, floors, floor_height])
		return
	var L := _layout(kind, cx, cz, w, d, floors, floor_height, door_south)
	# 现成家具按栋分批：记录当前建筑标识与包围盒（MultiMesh 视锥剔除用）
	_cur_building = "%s_%d_%d" % [kind, int(round(cx)), int(round(cz))]
	_cur_bounds = AABB(Vector3(cx - w * 0.5, 0.0, cz - d * 0.5),
		Vector3(w, BASE_Y + float(floors) * floor_height, d))
	# v0.3.1 性能：室内视觉/碰撞按栋×楼层自建批次（不再进 WB 全校全局批次，
	# 全局批次 AABB 横跨校园永不剔除，室内时全校室内实例全量顶点处理）。
	# 剔除控制器按相机所在建筑/楼层开关远栋与非当前层（见文件末 CullController）。
	_begin_building(L)
	_slabs(L)
	_stairs(L)
	match kind:
		"canteen":
			_open_floors(L, true)
		"hall":
			_open_floors(L, false)
		_:
			_corridor_floors(L)
	_flush_boxes()
	_flush_furniture()
	_end_building()

# ---------------------------------------------------------------- 布局参数

static func _layout(kind: String, cx: float, cz: float, w: float, d: float, floors: int, fh: float, door_south: bool) -> Dictionary:
	var s: int = 1 if door_south else -1 # 正面方向：+1 朝南，-1 朝北
	var corr_half: float = minf(CORR_W, d * 0.22) * 0.5
	# 直跑梯：踏步高约 0.17、踏面 0.30
	var steps: int = maxi(8, int(ceil(fh / 0.175)))
	var riser: float = fh / float(steps)
	var tread: float = 0.30
	var run: float = float(steps) * tread
	var entry_len: float = 1.4 # 梯段西端进梯平段
	var landing_len: float = 2.0 # 梯段东端出梯平台
	var bay_len: float = entry_len + run + landing_len
	var has_stair: bool = floors > 1
	var ix1: float = cx + w * 0.5 - WALL_T
	var bay_x1: float = ix1
	var bay_x0: float = bay_x1 - bay_len if has_stair else ix1
	# 楼梯在背门一侧，紧贴中央走廊（或开敞大厅中线）
	var stair_zc: float = cz - float(s) * (corr_half + 0.1 + STAIR_W * 0.5)
	return {
		"kind": kind, "cx": cx, "cz": cz, "w": w, "d": d,
		"floors": floors, "fh": fh, "s": s,
		"x0": cx - w * 0.5, "x1": cx + w * 0.5,
		"z0": cz - d * 0.5, "z1": cz + d * 0.5,
		"ix0": cx - w * 0.5 + WALL_T, "ix1": ix1,
		"corr_half": corr_half,
		"has_stair": has_stair,
		"steps": steps, "riser": riser, "tread": tread, "run": run,
		"entry_len": entry_len, "landing_len": landing_len,
		"bay_x0": bay_x0, "bay_x1": bay_x1,
		"stair_zc": stair_zc,
		"stair_za": stair_zc - STAIR_W * 0.5,
		"stair_zb": stair_zc + STAIR_W * 0.5,
		# 楼梯间两道纵墙的中心线 z：靠走廊侧 = 走廊边线，远侧 = 围墙
		"stair_wall_z": cz - float(s) * corr_half,
		"stair_far_z": cz - float(s) * (corr_half + 0.1 + STAIR_W + 0.1),
		# 楼板洞口 x 范围：梯段起点至平台内 0.6m（v0.3.1，见文件头；入口平段
		# 净高 fh-0.25。东缘越过梯段顶 0.6m：原洞口东缘正压梯段顶，胶囊上行
		# 时躯干撞上层楼板东段西立面被挡（宿舍/场馆实测卡在梯顶前 0.37m），
		# 平台西 0.6m 由斜楔碰撞承托、视觉平台盒覆盖，不留缺口）
		"hole_x0": bay_x0 + entry_len,
		"hole_x1": bay_x0 + entry_len + run + 0.6,
	}

static func _floor_y(L: Dictionary, f: int) -> float:
	var fh: float = L["fh"]
	return BASE_Y + float(f) * fh

# ---------------------------------------------------------------- 楼板与楼梯

static func _slabs(L: Dictionary) -> void:
	var floors: int = L["floors"]
	var x0: float = L["x0"]
	var x1: float = L["x1"]
	var z0: float = L["z0"]
	var z1: float = L["z1"]
	var has_stair: bool = L["has_stair"]
	var hole_x0: float = L["hole_x0"]
	var hole_x1: float = L["hole_x1"]
	var hole_za: float = L["stair_za"]
	var hole_zb: float = L["stair_zb"]
	for f in range(1, floors):
		_cur_floor = f
		var top: float = _floor_y(L, f)
		var cy: float = top - 0.125
		if not has_stair:
			_box((x0 + x1) * 0.5, cy, (z0 + z1) * 0.5, x1 - x0, 0.25, z1 - z0, C_FLOOR, true)
			continue
		# 洞口四周拼板：西整幅 / 东整幅 / 中段南北两条
		_box((x0 + hole_x0) * 0.5, cy, (z0 + z1) * 0.5, hole_x0 - x0, 0.25, z1 - z0, C_FLOOR, true)
		_box((hole_x1 + x1) * 0.5, cy, (z0 + z1) * 0.5, x1 - hole_x1, 0.25, z1 - z0, C_FLOOR, true)
		_box((hole_x0 + hole_x1) * 0.5, cy, (z0 + hole_za) * 0.5, hole_x1 - hole_x0, 0.25, hole_za - z0, C_FLOOR, true)
		_box((hole_x0 + hole_x1) * 0.5, cy, (hole_zb + z1) * 0.5, hole_x1 - hole_x0, 0.25, z1 - hole_zb, C_FLOOR, true)

static func _stairs(L: Dictionary) -> void:
	if not bool(L["has_stair"]):
		return
	var floors: int = L["floors"]
	var fh: float = L["fh"]
	var steps: int = L["steps"]
	var riser: float = L["riser"]
	var tread: float = L["tread"]
	var run: float = L["run"]
	var bay_x1: float = L["bay_x1"]
	var zc: float = L["stair_zc"]
	var x_start: float = float(L["bay_x0"]) + float(L["entry_len"])
	var ramp_top: float = x_start + run # 梯段顶 x（洞口东缘再东 0.6m，见 _layout）
	for f in range(floors - 1):
		_cur_floor = f
		var y0: float = _floor_y(L, f)
		var y1: float = y0 + fh
		# 实心踏步：顶面= y0+(i+1)*riser（末级与上层楼板齐平），盒体落到下层地面，
		# 无悬空、无级间透光缝（v0.3.1 重做，原薄踏步下移半踢面悬空感强）。
		for i in range(steps):
			var fi: float = float(i)
			var sx: float = x_start + (fi + 0.5) * tread
			var top: float = y0 + (fi + 1.0) * riser
			_box(sx, (top + y0 - 0.05) * 0.5, zc, tread + 0.02, top - y0 + 0.05, STAIR_W, C_STAIR)
			# 踏步前缘防滑条（贴踏面，深色细条读作台阶收边）
			_box(sx - tread * 0.5 + 0.055, top + 0.006, zc, 0.07, 0.012, STAIR_W - 0.2, C_FRAME)
		# 斜坡碰撞：顶面为坡线整体上抬 0.055m（脚底贴踏面中心，陷脚≤约3cm），
		# 西端沿坡延长 1.1m 埋入口地板下（穿出点在梯段起点西 0.1m，无凸唇卡脚），
		# 东端止于平台西缘、顶高 y1+0.055，下接小斜楔落到平台（下楼不撞唇）。
		var ang: float = atan2(fh, run)
		var mid_x: float = x_start + run * 0.5
		var mid_y: float = y0 + fh * 0.5 + 0.055
		_collide_rot(Vector3(mid_x - cos(ang) * 0.55 + sin(ang) * 0.15,
			mid_y - sin(ang) * 0.55 - cos(ang) * 0.15, zc),
			Vector3(sqrt(run * run + fh * fh) + 1.1, 0.30, STAIR_W - 0.1), ang)
		# 平台承托板：顶面自梯顶下 0.10m 缓升至平台视觉顶 y1-0.02，西端
		# 在梯顶东 0.02m 且顶面低于梯顶胶囊底，梯顶接缝无立面挡脚
		# （斜楔/平板西立面均曾实测卡住上行胶囊下缘）
		_collide_slope(ramp_top + 0.02, y1 - 0.10, ramp_top + 0.65, y1 - 0.02, zc, STAIR_W - 0.1)
		# 两侧：踢脚斜板（收踏步端头）+ 扶手/中栏 + 立柱（落踏面/平台/入口地板）。
		# v0.3.1 根因修复：栏板碰撞与扶手西端收至梯段内（x_start+0.55/+0.35），
		# 原斜板尖角伸进西门洞通行线（门中心 x=bay+0.95、栏板尖 x≈bay+1.13、
		# z 在门洞内侧 0.26m），胶囊进门必被挡（真机「楼梯上不去」）。
		for side_v in [-1.0, 1.0]:
			var side: float = side_v
			var ez: float = zc + side * (STAIR_W * 0.5 - 0.05)
			var hz: float = zc + side * (STAIR_W * 0.5 - 0.16)
			# 踢脚斜板：梯段内收 0.1m 起，不进门洞
			_box_rot_at(x_start + 0.1, y0 + fh * (0.1 / run) - 0.10,
				ramp_top, y1 - 0.10, ez, 0.24, 0.05, C_STEEL)
			# 扶手（木）+ 中栏（钢）：西端端柱起、东端越平台 0.3m 落平台端柱
			_box_rot_at(x_start + 0.35, y0 + fh * (0.35 / run) + 0.95,
				ramp_top + 0.3, y1 + fh * (0.3 / run) + 0.95, hz, 0.07, 0.09, C_WOOD)
			_box_rot_at(x_start + 0.35, y0 + fh * (0.35 / run) + 0.52,
				ramp_top + 0.3, y1 + fh * (0.3 / run) + 0.52, hz, 0.045, 0.045, C_FRAME)
			# 扶手栏板纯碰撞（防身体穿扶手）：西端收至 x_start+0.55、东端 ramp_top-0.05
			_collide_slope_plate(x_start + 0.55, y0 + fh * (0.55 / run),
				ramp_top - 0.05, y1 - fh * (0.05 / run), hz)
			# 立柱：底端埋入踏面下 0.03、顶端接扶手下缘，不悬空
			var post_xs: Array[float] = [x_start + 0.35, ramp_top + 0.3]
			var pi: int = 2
			while pi < steps:
				post_xs.append(x_start + (float(pi) + 0.5) * tread)
				pi += 3
			for px in post_xs:
				var base_y: float
				if px < x_start + tread:
					base_y = y0 + riser # 首级踏面
				elif px > ramp_top:
					base_y = y1 # 平台
				else:
					var step_i: int = clampi(int((px - x_start) / tread), 0, steps - 1)
					base_y = y0 + float(step_i + 1) * riser
				var rail_y: float = y0 + fh * ((px - x_start) / run) + 0.95
				_box(px, (base_y - 0.03 + rail_y) * 0.5, hz,
					0.055, rail_y - base_y + 0.03, 0.055, C_FRAME)
				_box(px, base_y + 0.012, hz, 0.13, 0.024, 0.13, C_FRAME) # 柱脚法兰盘贴踏面
		# 洞口西缘边梁+收口钢条（楼板断口造型，不再裸露薄板边；梁底净高 fh-0.4）
		_box(x_start - 0.02, y1 - 0.325, zc, 0.28, 0.15, STAIR_W + 0.5, C_FRAME)
		_box(x_start + 0.012, y1 - 0.125, zc, 0.045, 0.25, STAIR_W, C_STEEL)
		# 出梯平台视觉（无碰撞，东侧楼板已覆盖该区带碰撞，免双层碰撞面）：
		# 顶面比上层楼板低 0.02 错高，避免共面 z-fighting（CR-35）
		_box((ramp_top + bay_x1) * 0.5, y1 - 0.145, zc,
			bay_x1 - ramp_top, 0.25, STAIR_W, C_FLOOR)
		# 平台西缘防滑收边 + 入口平段门槛收边（与末级/首级踏面衔接读数）
		_box(ramp_top + 0.05, y1 + 0.006, zc, 0.08, 0.012, STAIR_W - 0.2, C_FRAME)
		_box(x_start - 0.07, y0 + 0.006, zc, 0.10, 0.012, STAIR_W - 0.2, C_FRAME)

## 斜置视觉盒：两端点 (xa,ya)-(xb,yb) 为盒中心线，h=法向高，thick=z 向厚。
static func _box_rot_at(xa: float, ya: float, xb: float, yb: float, z: float,
		h: float, thick: float, color: Color) -> void:
	var dx: float = xb - xa
	var dy: float = yb - ya
	var len: float = sqrt(dx * dx + dy * dy)
	_emit("box", Vector3((xa + xb) * 0.5, (ya + yb) * 0.5, z),
		Vector3(len, h, thick), color, Vector3(0, 0, atan2(dy, dx)), false)

## 斜坡碰撞面：顶面过两端点，盒体在顶面下 0.12m。
static func _collide_slope(xa: float, ya: float, xb: float, yb: float,
		z: float, width: float) -> void:
	var dx: float = xb - xa
	var dy: float = yb - ya
	var len: float = sqrt(dx * dx + dy * dy)
	var ang: float = atan2(dy, dx)
	_collide_rot(Vector3((xa + xb) * 0.5 + sin(ang) * 0.06,
		(ya + yb) * 0.5 - cos(ang) * 0.06, z), Vector3(len, 0.12, width), ang)

## 扶手栏板碰撞：底边贴坡线两端点、向上 0.85m 的斜置薄板。
static func _collide_slope_plate(xa: float, ya: float, xb: float, yb: float, z: float) -> void:
	var dx: float = xb - xa
	var dy: float = yb - ya
	var len: float = sqrt(dx * dx + dy * dy)
	var ang: float = atan2(dy, dx)
	_collide_rot(Vector3((xa + xb) * 0.5 - sin(ang) * 0.48,
		(ya + yb) * 0.5 + cos(ang) * 0.48, z), Vector3(len, 0.85, 0.05), ang)

## 楼梯间围墙（远侧纵墙）。靠走廊侧纵墙由隔墙逻辑生成（走廊式）或在此补（开敞式）。
static func _stairwell_walls(L: Dictionary, y: float, f: int, open_plan: bool) -> void:
	if not bool(L["has_stair"]):
		return
	var fh: float = L["fh"]
	var bay_x0: float = L["bay_x0"]
	var ix1: float = L["ix1"]
	var far_z: float = L["stair_far_z"]
	_wall_x(far_z, bay_x0, ix1, y, fh, 0.2, C_WALL, [])
	if open_plan:
		# 开敞式没有走廊隔墙，单独围楼梯间：靠大厅侧纵墙（带进出门洞）+ 西端横墙
		var wall_z: float = L["stair_wall_z"]
		var doors: Array = _stair_doors(L, f)
		_wall_x(wall_z, bay_x0, ix1, y, fh, 0.2, C_WALL, doors)
		_wall_z(bay_x0, minf(wall_z, far_z), maxf(wall_z, far_z), y, fh, 0.2, C_WALL)
	_stair_sign(L, y)

## 楼梯进出门洞：下层西门进梯、上层东门出梯。
## 返回按 x 升序的 Vector3(门中心x, 门宽, 门高) 数组。
static func _stair_doors(L: Dictionary, f: int) -> Array:
	var doors: Array = []
	var floors: int = L["floors"]
	var bay_x0: float = L["bay_x0"]
	var bay_x1: float = L["bay_x1"]
	if f < floors - 1:
		doors.append(Vector3(bay_x0 + 0.95, 1.3, DOOR_H))
	if f > 0:
		doors.append(Vector3(bay_x1 - 1.0, 1.3, DOOR_H))
	return doors

## 楼梯口发光指示牌（贴在靠走廊侧墙面上）
static func _stair_sign(L: Dictionary, y: float) -> void:
	var s: int = L["s"]
	var bay_x0: float = L["bay_x0"]
	var wall_z: float = L["stair_wall_z"]
	_box(bay_x0 + 0.95, y + DOOR_H + 0.32, wall_z + float(s) * 0.14,
		0.85, 0.26, 0.06, Color(0.15, 0.55, 0.30), false, "glow")

# ---------------------------------------------------------------- 走廊式建筑（教学/实训/宿舍/主楼）

## 计算房间划分：Array[Dictionary{x0,x1,side}]，side=+1 南侧房间，-1 北侧房间。
static func _compute_rooms(L: Dictionary) -> Array:
	var kind: String = L["kind"]
	var target: float = 12.0
	match kind:
		"dorm":
			target = 6.2
		"main":
			target = 8.5
	var cx: float = L["cx"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	var bay_x0: float = L["bay_x0"]
	var s: int = L["s"]
	var rooms: Array = []
	# 正面侧：被中央门厅分成东西两翼；背面侧：东端让给楼梯间
	var segments: Array = [
		[ix0, cx - LOBBY_HALF, s],
		[cx + LOBBY_HALF, ix1, s],
		[ix0, bay_x0, -s],
	]
	for seg_v in segments:
		var seg: Array = seg_v
		var xa: float = seg[0]
		var xb: float = seg[1]
		var side: int = seg[2]
		var len: float = xb - xa
		if len < 3.0:
			continue
		var n: int = maxi(1, int(round(len / target)))
		n = mini(n, maxi(1, int(len / 3.4)))
		var rw: float = len / float(n)
		for i in range(n):
			var rx0: float = xa + float(i) * rw
			rooms.append({"x0": rx0, "x1": rx0 + rw, "side": side})
	return rooms

static func _room_z(L: Dictionary, side: int) -> Dictionary:
	# 返回该侧房间的隔墙 z、外墙内面 z、中心 z、进深
	var cz: float = L["cz"]
	var d: float = L["d"]
	var corr_half: float = L["corr_half"]
	var z_part: float = cz + float(side) * corr_half
	var z_outer: float = cz + float(side) * (d * 0.5 - WALL_T)
	return {
		"z_part": z_part, "z_outer": z_outer,
		"zc": (z_part + z_outer) * 0.5,
		"depth": absf(z_outer - z_part),
	}

static func _corridor_floors(L: Dictionary) -> void:
	var floors: int = L["floors"]
	var fh: float = L["fh"]
	var cx: float = L["cx"]
	var cz: float = L["cz"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	var corr_half: float = L["corr_half"]
	var s: int = L["s"]
	var rooms: Array = _compute_rooms(L)
	for f in range(floors):
		_cur_floor = f
		var y: float = _floor_y(L, f)
		_floor_finish(L, y, f, true)
		# ---- 走廊隔墙（带门洞） ----
		# 正面侧：门厅两侧两段
		var front_doors_w: Array = []
		var front_doors_e: Array = []
		var back_doors: Array = []
		for room_v in rooms:
			var room: Dictionary = room_v
			var rx0: float = room["x0"]
			var side: int = room["side"]
			var door := Vector3(rx0 + 0.95, 1.05, DOOR_H)
			if side == s:
				if rx0 < cx:
					front_doors_w.append(door)
				else:
					front_doors_e.append(door)
			else:
				back_doors.append(door)
		var z_front: float = cz + float(s) * corr_half
		var z_back: float = cz - float(s) * corr_half
		_wall_x(z_front, ix0, cx - LOBBY_HALF, y, fh, 0.2, C_WALL, front_doors_w)
		_wall_x(z_front, cx + LOBBY_HALF, ix1, y, fh, 0.2, C_WALL, front_doors_e)
		# 背面侧：整段，房门在西、楼梯门在东（天然升序）
		for door_v in _stair_doors(L, f):
			var door: Vector3 = door_v
			back_doors.append(door)
		_wall_x(z_back, ix0, ix1, y, fh, 0.2, C_WALL, back_doors)
		# 房门门扇：敞开贴在房间内侧墙面（无碰撞，不挡路）
		for room_v in rooms:
			var room: Dictionary = room_v
			var rx0: float = room["x0"]
			var side: int = room["side"]
			var zp: float = cz + float(side) * corr_half
			_box(rx0 + 0.95 + 1.08, y + 1.05, zp + float(side) * 0.16,
				1.0, 2.1, 0.05, C_WOOD_LIGHT)
		# ---- 房间分隔墙 ----
		for room_v in rooms:
			var room: Dictionary = room_v
			var rx0: float = room["x0"]
			var side: int = room["side"]
			if rx0 > ix0 + 0.01:
				var rz := _room_z(L, side)
				var za: float = rz["z_part"]
				var zb: float = rz["z_outer"]
				_wall_z(rx0, minf(za, zb), maxf(za, zb), y, fh, 0.15, C_WALL)
		# 门厅西侧墙（东侧已由东翼首间房的分隔墙覆盖）
		var frz := _room_z(L, s)
		var fza: float = frz["z_part"]
		var fzb: float = frz["z_outer"]
		_wall_z(cx - LOBBY_HALF, minf(fza, fzb), maxf(fza, fzb), y, fh, 0.15, C_WALL)
		# 背面东端墙：东侧最后一间房与楼梯间/空腔的分界（兼楼梯间西墙）。
		# CR-35：楼梯间远墙之外的东北空腔在此墙开门（靠远墙侧，避开宿舍上下铺），
		# 空腔作储物间（货架+纸箱，带碰撞），每层可从背面东端房间进入，不再封闭。
		if bool(L["has_stair"]):
			var bay_x0: float = L["bay_x0"]
			var brz := _room_z(L, -s)
			var bza: float = brz["z_part"]
			var bzb: float = brz["z_outer"]
			var far_z: float = L["stair_far_z"]
			var cavity_depth: float = absf(bzb - far_z)
			var cavity_doors: Array = []
			if cavity_depth > 1.6:
				cavity_doors.append(Vector3(far_z - float(s) * 1.0, 1.05, DOOR_H))
			_wall_z(bay_x0, minf(bza, bzb), maxf(bza, bzb), y, fh, 0.15, C_WALL, cavity_doors)
			if cavity_depth > 1.6:
				var ix1_c: float = L["ix1"]
				var shelf_z: float = bzb + float(s) * 0.42
				var sx: float = bay_x0 + 1.4
				while sx < ix1_c - 0.8:
					_box(sx, y + 0.95, shelf_z, 1.9, 1.9, 0.55, Color(0.45, 0.52, 0.58), true)
					_box(sx, y + 0.28, shelf_z + float(s) * 0.75, 0.7, 0.56, 0.6, Color(0.72, 0.62, 0.48), true)
					sx += 2.3
		_stairwell_walls(L, y, f, false)
		# ---- 灯光与家具 ----
		_corridor_lights(L, y)
		var room_idx: int = 0
		for room_v in rooms:
			var room: Dictionary = room_v
			_furnish_room(L, room, y, f * 1000 + room_idx * 37)
			room_idx += 1
		if f == 0:
			_lobby_extras(L, y)

static func _floor_finish(L: Dictionary, y: float, f: int, corridor: bool) -> void:
	var cx: float = L["cx"]
	var cz: float = L["cz"]
	var w: float = L["w"]
	var d: float = L["d"]
	var s: int = L["s"]
	var corr_half: float = L["corr_half"]
	if f == 0:
		# 首层地面饰面（基座顶 0.35 之上薄贴 2cm）
		_box(cx, y + 0.01, cz, w - 0.6, 0.02, d - 0.6, C_FLOOR)
	if corridor:
		# 走廊地毯带 + 门厅地毯
		var lift: float = 0.035 if f == 0 else 0.012
		_box(cx, y + lift, cz, w - 0.6, 0.024, corr_half * 2.0 - 0.1, C_CORRIDOR)
		var rz := _room_z(L, s)
		var zc: float = rz["zc"]
		var depth: float = rz["depth"]
		_box(cx, y + lift, zc, LOBBY_HALF * 2.0 - 0.1, 0.024, depth - 0.1, C_CORRIDOR)

static func _corridor_lights(L: Dictionary, y: float) -> void:
	var fh: float = L["fh"]
	var cz: float = L["cz"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	var x: float = ix0 + 3.0
	while x < ix1 - 2.0:
		_box(x, y + fh - 0.30, cz, 1.9, 0.07, 0.42, C_GLOW, false, "glow")
		x += 7.5

static func _room_light(x: float, y: float, fh: float, z: float) -> void:
	_box(x, y + fh - 0.30, z, 2.3, 0.07, 0.42, C_GLOW, false, "glow")

static func _lobby_extras(L: Dictionary, y: float) -> void:
	var kind: String = L["kind"]
	var cx: float = L["cx"]
	var s: int = L["s"]
	var rz := _room_z(L, s)
	var zc: float = rz["zc"]
	match kind:
		"main":
			# 接待台 + 两侧沙发 + 背景发光墙面（贴走廊侧门厅口上方不可见，改贴侧墙）
			_box(cx, y + 0.55, zc, 3.6, 1.1, 0.9, C_WOOD, true)
			_box(cx, y + 1.13, zc, 3.8, 0.06, 1.05, C_DARK)
			for side_v in [-1.0, 1.0]:
				var side: float = side_v
				_box(cx + side * 2.45, y + 0.32, zc, 0.85, 0.64, 2.0, Color(0.20, 0.32, 0.48), true)
				_box(cx + side * 2.85, y + 0.62, zc, 0.22, 0.85, 2.0, Color(0.16, 0.26, 0.40))
			_plant(cx - 2.7, y, zc + float(s) * 2.6)
			_plant(cx + 2.7, y, zc + float(s) * 2.6)
		"dorm":
			# 宿管台 + 闸机
			_box(cx - 2.2, y + 0.55, zc, 1.8, 1.1, 0.8, C_WOOD, true)
			for i in range(3):
				_box(cx + 0.6 + float(i) * 0.95, y + 0.5, zc, 0.55, 1.0, 1.1, C_STEEL, true)
		_:
			# 教学/实训：门厅两侧宣传栏
			for side_v in [-1.0, 1.0]:
				var side: float = side_v
				_box(cx + side * (LOBBY_HALF - 0.12), y + 1.65, zc, 0.07, 1.5, 3.4, Color(0.16, 0.32, 0.55))
				_box(cx + side * (LOBBY_HALF - 0.17), y + 1.65, zc, 0.04, 1.3, 3.15, C_WHITE)

# ---------------------------------------------------------------- 房间家具

static func _furnish_room(L: Dictionary, room: Dictionary, y: float, seed: int) -> void:
	var kind: String = L["kind"]
	var fh: float = L["fh"]
	var x0: float = room["x0"]
	var x1: float = room["x1"]
	var side: int = room["side"]
	var rz := _room_z(L, side)
	var zc: float = rz["zc"]
	var depth: float = rz["depth"]
	var z_part: float = rz["z_part"]
	var z_outer: float = rz["z_outer"]
	match kind:
		"dorm":
			_room_light((x0 + x1) * 0.5, y, fh, zc)
			_furnish_dorm(x0, x1, side, z_part, z_outer, zc, y, seed)
		"main":
			_room_light((x0 + x1) * 0.5, y, fh, zc)
			_furnish_office(x0, x1, side, z_part, z_outer, zc, depth, y, seed)
		"training":
			_room_light((x0 + x1) * 0.5, y, fh, zc)
			_furnish_training(x0, x1, side, z_outer, zc, depth, y, seed)
		_:
			_room_light((x0 + x1) * 0.5, y, fh, zc)
			_furnish_classroom(x0, x1, zc, depth, y, seed)

## 西墙黑板。精细版 blackboard GLB（板长 4.7/中心高 1.78/板面朝 +z/
## 讲台在板前 z=1.35）转 PI/2 使板面朝东、长轴沿 z，讲台落 x0+1.47
## 近原讲台桌位；返回 true 时调用方跳过讲台桌防重叠。缺失回退程序化
## 黑板+横幅+粉笔槽，返回 false。
static func _blackboard(x0: float, zc: float, y: float) -> bool:
	if _place_blender("blackboard", Vector3(x0 + 0.12, y, zc), PI / 2.0,
			Vector3(4.7, 2.2, 1.75), Vector3(0.72, 0, 0)):
		return true
	_box(x0 + 0.10, y + 1.78, zc, 0.07, 1.5, 4.7, C_FRAME)
	_box(x0 + 0.15, y + 1.78, zc, 0.05, 1.34, 4.5, C_BOARD)
	_box(x0 + 0.22, y + 1.06, zc, 0.16, 0.05, 4.5, C_STEEL)
	_box(x0 + 0.12, y + 2.78, zc, 0.06, 0.36, 3.4, C_RED)
	return false

static func _furnish_classroom(x0: float, x1: float, zc: float, depth: float, y: float, seed: int) -> void:
	var has_podium := _blackboard(x0, zc, y)
	# 讲台桌（朝东）+ 东墙公告栏；精细版黑板 GLB 自带讲台则跳过，
	# 否则优先 Kenney 模型，失败回退程序化
	if not has_podium and not _model_desk_set(x0 + 1.55, zc, y, Vector3(1, 0, 0), true):
		_desk_set(x0 + 1.55, zc, y, Vector3(1, 0, 0), true, seed)
	_box(x1 - 0.10, y + 1.7, zc, 0.07, 1.25, 3.0, Color(0.72, 0.60, 0.42))
	_box(x1 - 0.15, y + 1.7, zc, 0.04, 1.05, 2.8, Color(0.85, 0.88, 0.90))
	# 学生课桌椅：4 列（x）x 4 排（z），面向西墙黑板
	var cols: int = 4
	var rows: int = 3
	var gx0: float = x0 + 3.1
	var gx1: float = x1 - 1.0
	var chair_colors: Array[Color] = [Color(0.169, 0.369, 0.655), Color(0.20, 0.45, 0.42), Color(0.45, 0.48, 0.52)]
	var chair_c: Color = chair_colors[seed % chair_colors.size()]
	for c in range(cols):
		var dx: float = gx0 + (gx1 - gx0) * float(c) / float(maxi(cols - 1, 1))
		for r in range(rows):
			var dz: float = zc + (float(r) - float(rows - 1) * 0.5) * 2.3
			if _model_desk_set(dx, dz, y, Vector3(-1, 0, 0), false):
				# 桌面书本（随机，贴模型桌面高 0.75）
				if _hash01(seed + c * 10 + r) > 0.65:
					var book_colors: Array[Color] = [Color(0.78, 0.30, 0.25), Color(0.25, 0.45, 0.75), Color(0.35, 0.62, 0.40), Color(0.90, 0.75, 0.30)]
					_box(dx + (_hash01(seed + c * 10 + r + 7) - 0.5) * 0.3, y + 0.78,
						dz + (_hash01(seed + c * 10 + r + 13) - 0.5) * 0.7,
						0.22, 0.045, 0.30, book_colors[(seed + c * 10 + r) % book_colors.size()])
			else:
				_desk_set(dx, dz, y, Vector3(-1, 0, 0), false, seed + c * 10 + r, chair_c)

static func _furnish_training(x0: float, x1: float, side: int, z_outer: float, zc: float, depth: float, y: float, seed: int) -> void:
	if not _blackboard(x0, zc, y): # 精细版 GLB 自带讲台则跳过讲台桌
		_desk_set(x0 + 1.55, zc, y, Vector3(1, 0, 0), true, seed)
	# 实训台：3 张长台（长轴 z）+ 圆凳 + 台面设备箱
	var bench_len: float = minf(depth - 1.6, 6.2)
	for c in range(3):
		var bx: float = x0 + 3.4 + float(c) * 2.6
		if bx > x1 - 1.2:
			break
		_box(bx, y + 0.88, zc, 0.95, 0.08, bench_len, C_WOOD_LIGHT)
		_box(bx, y + 0.43, zc, 0.82, 0.82, bench_len - 0.3, Color(0.35, 0.40, 0.45), true)
		for i in range(3):
			var sz: float = zc + (float(i) - 1.0) * (bench_len / 3.2)
			_box(bx + 0.85, y + 0.27, sz, 0.40, 0.54, 0.40, C_DARK) # 圆凳小件不加碰撞
			if i != 1:
				_box(bx - 0.1, y + 1.08, sz, 0.5, 0.32, 0.62, C_DARK)
				_box(bx - 0.1, y + 1.26, sz, 0.34, 0.04, 0.44, Color(0.55, 0.75, 0.90), false, "glow")
	# 靠外墙器材柜
	_box((x0 + x1) * 0.5, y + 0.95, z_outer - float(side) * 0.35,
		minf(x1 - x0 - 2.0, 6.0), 1.9, 0.55, Color(0.45, 0.52, 0.58), true)

static func _furnish_dorm(x0: float, x1: float, side: int, z_part: float, z_outer: float, zc: float, y: float, seed: int) -> void:
	var bedding: Array[Color] = [
		Color(0.25, 0.42, 0.68), Color(0.30, 0.55, 0.48),
		Color(0.62, 0.36, 0.36), Color(0.42, 0.46, 0.62),
	]
	# 两张上下铺靠东西墙，床头朝外墙（窗侧）；优先 Kenney bedBunk 模型，失败回退程序化
	var bunk_z: float = z_outer - float(side) * 1.28
	if not _model_bunk(x0 + 0.62, bunk_z, y, side):
		_bunk(x0 + 0.62, bunk_z, y, side, 1.0, bedding[seed % bedding.size()])
	if not _model_bunk(x1 - 0.62, bunk_z, y, side):
		_bunk(x1 - 0.62, bunk_z, y, side, -1.0, bedding[(seed + 2) % bedding.size()])
	# 窗下长书桌 + 两把椅子（面向窗）
	var desk_w: float = maxf(x1 - x0 - 2.3, 1.2)
	_box((x0 + x1) * 0.5, y + 0.74, z_outer - float(side) * 0.48, desk_w, 0.06, 0.68, C_DESK_TOP)
	_box((x0 + x1) * 0.5, y + 0.36, z_outer - float(side) * 0.48, desk_w - 0.15, 0.70, 0.55, C_WOOD_LIGHT, true)
	for i in range(2):
		var chx: float = (x0 + x1) * 0.5 + (float(i) - 0.5) * desk_w * 0.52
		_chair(chx, z_outer - float(side) * 1.12, y, Vector3(0, 0, float(side)), Color(0.30, 0.34, 0.40))
	# 衣柜（靠走廊东角）+ 地毯 + 墙贴
	_box(x1 - 0.58, y + 1.0, z_part + float(side) * 0.42, 1.0, 2.0, 0.6, C_WOOD, true)
	_box((x0 + x1) * 0.5, y + 0.02, zc, 1.7, 0.025, 2.8, Color(0.55, 0.50, 0.44))
	var poster_colors: Array[Color] = [Color(0.85, 0.55, 0.30), Color(0.35, 0.60, 0.80), Color(0.55, 0.75, 0.45)]
	_box(x0 + 0.09, y + 1.75, zc, 0.05, 1.05, 0.78, poster_colors[seed % poster_colors.size()])

static func _bunk(x: float, z: float, y: float, side: int, guard_dir: float, bedding: Color) -> void:
	# 上下铺：长轴 z（2.05m），宽 0.95m，床头在外墙侧
	for end_v in [-1.0, 1.0]:
		var e: float = end_v
		_box(x, y + 0.83, z + e * 1.0, 0.95, 1.66, 0.07, C_FRAME, true)
	for level in range(2):
		var my: float = y + 0.45 + float(level) * 0.92
		_box(x, my, z, 0.88, 0.17, 1.95, bedding)
		_box(x, my + 0.13, z + float(side) * 0.72, 0.58, 0.11, 0.38, C_WHITE)
	# 上铺护栏（只朝房间中心一侧）
	_box(x + guard_dir * 0.45, y + 1.62, z - float(side) * 0.25, 0.05, 0.28, 1.3, C_FRAME)

static func _furnish_office(x0: float, x1: float, side: int, z_part: float, z_outer: float, zc: float, depth: float, y: float, seed: int) -> void:
	# 西墙白板
	_box(x0 + 0.10, y + 1.75, zc, 0.07, 1.35, 3.2, C_FRAME)
	_box(x0 + 0.15, y + 1.75, zc, 0.05, 1.2, 3.05, C_WHITE)
	# 办公桌 2 列 x 2~3 排（带显示器），两列相对而坐
	var rows: int = clampi(int(depth / 3.2), 2, 5) # 主楼进深大时多排，不再只占中央（CR-35）
	for c in range(2):
		var dx: float = x0 + 2.6 + float(c) * 2.9
		if dx > x1 - 1.1:
			break
		var facing := Vector3(1, 0, 0) if c == 0 else Vector3(-1, 0, 0)
		for r in range(rows):
			var dz: float = zc + (float(r) - float(rows - 1) * 0.5) * 2.5
			_office_desk(dx, dz, y, facing, seed + c * 10 + r)
	# 文件柜（靠走廊墙）+ 绿植（窗角）
	_box(x1 - 0.85, y + 0.9, z_part + float(side) * 0.38, 1.5, 1.8, 0.55, Color(0.55, 0.58, 0.62), true)
	_plant(x0 + 0.65, y, z_outer - float(side) * 0.65)

# ---------------------------------------------------------------- 开敞式建筑（食堂/场馆）

static func _open_floors(L: Dictionary, is_canteen: bool) -> void:
	var floors: int = L["floors"]
	for f in range(floors):
		_cur_floor = f
		var y: float = _floor_y(L, f)
		_floor_finish(L, y, f, false)
		_stairwell_walls(L, y, f, true)
		_open_lights(L, y)
		if is_canteen:
			_furnish_canteen(L, y, f)
		elif f == 0:
			_furnish_hall_ground(L, y)
		else:
			_furnish_meeting(L, y, f)

static func _open_lights(L: Dictionary, y: float) -> void:
	var fh: float = L["fh"]
	var cz: float = L["cz"]
	var d: float = L["d"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	var x: float = ix0 + 4.0
	while x < ix1 - 3.0:
		for row_v in [-0.28, 0.0, 0.28]:
			var row: float = row_v
			_box(x, y + fh - 0.30, cz + row * d, 2.2, 0.07, 0.45, C_GLOW, false, "glow")
		x += 7.5

static func _in_stair_bay(L: Dictionary, x: float, z: float, margin: float) -> bool:
	var bay_x0: float = L["bay_x0"]
	var wall_z: float = L["stair_wall_z"]
	var s: int = L["s"]
	if x < bay_x0 - margin:
		return false
	# 背门一侧、越过楼梯间墙线即在楼梯间/空腔范围内
	return (z - wall_z) * float(-s) > -margin

static func _furnish_canteen(L: Dictionary, y: float, f: int) -> void:
	var cx: float = L["cx"]
	var cz: float = L["cz"]
	var d: float = L["d"]
	var s: int = L["s"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	var bay_x0: float = L["bay_x0"]
	var back: int = -s
	var z_back_outer: float = cz + float(back) * (d * 0.5 - WALL_T)
	if f == 0:
		# 打饭窗口：沿背墙长柜台（东端让给楼梯间）+ 玻璃挡板 + 菜单灯箱 + 后厨台
		var counter_x0: float = ix0 + 1.5
		var counter_x1: float = bay_x0 - 1.0
		var counter_cx: float = (counter_x0 + counter_x1) * 0.5
		var counter_len: float = counter_x1 - counter_x0
		var counter_z: float = z_back_outer - float(back) * 1.55
		_box(counter_cx, y + 0.53, counter_z, counter_len, 1.06, 0.95, C_STEEL, true)
		_box(counter_cx, y + 1.09, counter_z, counter_len + 0.15, 0.06, 1.1, C_DARK)
		_box(counter_cx, y + 0.78, counter_z - float(back) * 0.50, counter_len, 0.5, 0.05, C_RED)
		_box(counter_cx, y + 1.48, counter_z - float(back) * 0.38, counter_len, 0.62, 0.05,
			Color(0.75, 0.86, 0.94), false, "glass")
		_box(counter_cx, y + 0.45, z_back_outer - float(back) * 0.45, counter_len, 0.9, 0.7, C_STEEL, true)
		var mx: float = counter_x0 + 2.2
		while mx < counter_x1 - 1.5:
			_box(mx, y + 2.55, z_back_outer - float(back) * 0.12, 3.6, 0.85, 0.08,
				Color(0.98, 0.90, 0.75), false, "glow")
			_box(mx, y + 1.16, counter_z, 1.5, 0.09, 0.62, Color(0.62, 0.66, 0.70))
			mx += 4.6
	# 餐桌椅网格：避开楼梯间、打饭区与首层中央入口通道
	var tx: float = ix0 + 3.4
	var col_i: int = 0
	while tx < ix1 - 2.6:
		var tz: float = cz - d * 0.5 + 3.6
		while tz < cz + d * 0.5 - 2.6:
			var skip: bool = _in_stair_bay(L, tx, tz, 1.6)
			if f == 0 and absf(tx - cx) < 3.0:
				skip = true
			# CR-01 侧门通道：首层靠正面一排桌避开 ±0.32w 侧门洞
			var w_c: float = L["w"]
			if f == 0 and absf(absf(tx - cx) - w_c * 0.32) < 2.6 and (tz - cz) * float(s) > d * 0.5 - 5.2:
				skip = true
			if f == 0 and (tz - z_back_outer) * float(back) > -3.6:
				skip = true
			if not skip:
				_canteen_table(tx, tz, y, f * 100 + col_i)
			tz += 4.4
		tx += 5.2
		col_i += 1

static func _canteen_table(x: float, z: float, y: float, seed: int) -> void:
	# 精细版 canteen_table GLB（桌+四椅+餐盘一体，桌面 1.90x1.01 同口径）
	if _place_blender("canteen_table", Vector3(x, y, z), 0.0,
			Vector3(1.90, 0.75, 1.90), Vector3.ZERO):
		return
	# 优先 Kenney table + 四把 chair（长边两侧各两把，面向餐桌），失败回退程序化连排座
	if _place_model("table", Vector3(x, y, z), 0.0, 2.26,
			Vector3(1.90, 0.75, 1.90), Vector3.ZERO):
		for side_v in [-1.0, 1.0]:
			var side: float = side_v
			for off_v in [-0.45, 0.45]:
				var off: float = off_v
				_place_model("chair", Vector3(x + off, y, z + side * 0.78),
					atan2(0.0, -side), 1.90, Vector3.ZERO, Vector3.ZERO)
		return
	var top_colors: Array[Color] = [Color(0.88, 0.86, 0.82), Color(0.80, 0.84, 0.86)]
	_box(x, y + 0.74, z, 1.9, 0.07, 1.0, top_colors[seed % top_colors.size()])
	_box(x, y + 0.36, z, 1.6, 0.70, 0.14, C_FRAME, true)
	for side_v in [-1.0, 1.0]:
		var side: float = side_v
		_box(x, y + 0.24, z + side * 0.82, 1.9, 0.48, 0.34, Color(0.25, 0.42, 0.65), true)

static func _furnish_hall_ground(L: Dictionary, y: float) -> void:
	var cz: float = L["cz"]
	var d: float = L["d"]
	var fh: float = L["fh"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	# 舞台（西端，带碰撞可站立）+ 台口台阶 + 幕布 + 横幅 + 讲台
	var stage_w: float = minf(d - 9.0, 21.0)
	var stage_x1: float = ix0 + 7.5
	_box((ix0 + stage_x1) * 0.5, y + 0.45, cz, stage_x1 - ix0, 0.9, stage_w, Color(0.42, 0.30, 0.20), true)
	_box((ix0 + stage_x1) * 0.5, y + 0.93, cz, stage_x1 - ix0 + 0.1, 0.06, stage_w + 0.1, C_WOOD)
	for i in range(3):
		var fi: float = float(i)
		var step_top: float = 0.72 - fi * 0.24
		_box(stage_x1 + 0.35 + fi * 0.42, y + step_top * 0.5, cz,
			0.75, step_top, 3.2, C_WOOD, true)
	var curtain_h: float = fh - 1.2 # 舞台高0.9，幕布顶不穿楼板
	var seg_n: int = 9
	for i in range(seg_n):
		var sz: float = cz - stage_w * 0.5 + stage_w * (float(i) + 0.5) / float(seg_n)
		var shade: Color = C_CURTAIN if i % 2 == 0 else Color(0.46, 0.11, 0.16)
		_box(ix0 + 0.28, y + curtain_h * 0.5 + 0.9, sz, 0.22, curtain_h, stage_w / float(seg_n) - 0.05, shade)
	_box(ix0 + 0.35, y + fh - 0.52, cz, 0.18, 0.5, stage_w * 0.72, C_RED)
	_box(ix0 + 4.6, y + 1.45, cz, 0.65, 1.05, 0.55, C_WOOD, true) # 讲台
	_box(ix0 + 2.2, y + 1.28, cz - stage_w * 0.28, 2.6, 0.08, 0.8, C_WOOD, true) # 主席台长桌
	_box(ix0 + 2.2, y + 1.28, cz + stage_w * 0.28, 2.6, 0.08, 0.8, C_WOOD, true)
	# 红座椅：排式长椅分段（中央+两侧过道），控制实例数
	var seat_total: float = d - 8.0
	var aisle: float = 1.9
	var seg_len: float = (seat_total - aisle * 2.0) / 3.0
	var row_x: float = stage_x1 + 2.6
	var row_end: float = minf(ix1 - 3.0, stage_x1 + 34.0)
	var cx_h: float = L["cx"]
	while row_x < row_end:
		# CR-35：正对南门（建筑中心 x）留南北向通道，座椅排不再横贯入口
		if absf(row_x - cx_h) < 1.7:
			row_x += 1.35
			continue
		for seg_i in range(3):
			var seg_cz: float = cz - seat_total * 0.5 + seg_len * (float(seg_i) + 0.5) + aisle * float(seg_i)
			if _in_stair_bay(L, row_x, seg_cz, 0.8):
				continue
			_seat_bench(row_x, seg_cz, seg_len, y)
		row_x += 1.35
	# 东端门厅：展板贴南北侧墙（不挡通道）+ 绿植
	var fx: float = minf(ix1 - 6.0, row_end + 5.0)
	var cx_b: float = L["cx"]
	var w_b: float = L["w"]
	var s_b: int = L["s"]
	for side_v in [-1.0, 1.0]:
		var side: float = side_v
		for i in range(2):
			var px: float = fx + float(i) * 5.2
			if px > ix1 - 2.2:
				continue
			# CR-01：正面展板避开侧门洞（东侧展板原正挡东侧门）
			if int(side) == s_b and absf(absf(px - cx_b) - w_b * 0.32) < 3.2:
				continue
			var pz: float = cz + side * (d * 0.5 - 1.1)
			_box(px, y + 1.15, pz, 3.8, 2.3, 0.14, Color(0.16, 0.32, 0.55), true)
			_box(px, y + 1.15, pz - side * 0.10, 3.5, 2.0, 0.05, C_WHITE)
	_plant(ix1 - 1.2, y, cz - d * 0.5 + 1.6)
	_plant(ix1 - 1.2, y, cz + d * 0.5 - 1.6)

static func _seat_bench(x: float, zc: float, seg_len: float, y: float) -> void:
	# 一排座椅段：底座 + 分格坐垫 + 靠背（面向西/舞台）
	_box(x, y + 0.22, zc, 0.48, 0.44, seg_len, C_DARK, true)
	var cushions: int = maxi(2, int(seg_len / 1.9))
	var cw: float = seg_len / float(cushions)
	for i in range(cushions):
		var cz_i: float = zc - seg_len * 0.5 + cw * (float(i) + 0.5)
		_box(x - 0.03, y + 0.50, cz_i, 0.54, 0.13, cw - 0.07, C_RED)
	_box(x + 0.27, y + 0.82, zc, 0.13, 0.62, seg_len, Color(0.66, 0.15, 0.15))

static func _furnish_meeting(L: Dictionary, y: float, f: int) -> void:
	var cz: float = L["cz"]
	var d: float = L["d"]
	var ix0: float = L["ix0"]
	var ix1: float = L["ix1"]
	# 西墙大屏 + 主席长桌
	_box(ix0 + 0.18, y + 1.95, cz, 0.14, 2.1, 7.5, C_DARK)
	_box(ix0 + 0.27, y + 1.95, cz, 0.05, 1.9, 7.2, Color(0.62, 0.78, 0.92), false, "glow")
	_long_table(ix0 + 3.4, cz, y, 7.0, true)
	# 会议长桌阵列（长轴 x，两侧座椅）
	var tx: float = ix0 + 11.0
	while tx < ix1 - 4.5:
		var tz: float = cz - d * 0.5 + 6.5
		while tz < cz + d * 0.5 - 5.0:
			if not _in_stair_bay(L, tx, tz, 2.2):
				_long_table(tx, tz, y, 6.4, false)
			tz += 8.6
		tx += 12.0
	_plant(ix1 - 1.2, y, cz + d * 0.5 - 1.6)

static func _long_table(x: float, z: float, y: float, len: float, head: bool) -> void:
	# 长轴沿 z（主席桌）或 x（会议桌）由 head 区分朝向
	if head:
		_box(x, y + 0.76, z, 1.1, 0.08, len, C_WOOD)
		_box(x, y + 0.37, z, 0.85, 0.72, len - 0.4, Color(0.38, 0.27, 0.18), true)
		for i in range(5):
			var cz_i: float = z + (float(i) - 2.0) * (len / 5.5)
			_chair(x - 1.05, cz_i, y, Vector3(1, 0, 0), C_DARK)
	else:
		_box(x, y + 0.76, z, len, 0.08, 1.5, C_WOOD_LIGHT)
		_box(x, y + 0.37, z, len - 0.4, 0.72, 1.15, Color(0.48, 0.38, 0.26), true)
		for side_v in [-1.0, 1.0]:
			var side: float = side_v
			for i in range(3):
				var cx_i: float = x + (float(i) - 1.0) * (len / 3.2)
				_chair(cx_i, z + side * 1.25, y, Vector3(0, 0, -side), Color(0.22, 0.26, 0.34))

# ---------------------------------------------------------------- 家具小件

## 课桌椅一套。facing=学生朝向（单位向量，轴向）。teacher=true 时为讲台大桌。
static func _desk_set(x: float, z: float, y: float, facing: Vector3, teacher: bool, seed: int, chair_c: Color = Color(0.169, 0.369, 0.655)) -> void:
	var desk_w: float = 1.25 if teacher else 0.68
	var desk_d: float = 0.65 if teacher else 0.48
	_obox(x, y + 0.745, z, desk_w, 0.06, desk_d, facing, C_DESK_TOP)
	_obox(x, y + 0.37, z, desk_w - 0.08, 0.70, desk_d - 0.10, facing, C_WOOD_LIGHT, "box", true)
	var chair_pos: Vector2 = _off(x, z, facing, 0.0, -(desk_d * 0.5 + 0.34))
	_chair(chair_pos.x, chair_pos.y, y, facing, chair_c)
	if not teacher and _hash01(seed) > 0.65:
		# 桌面书本（随机偏移/颜色）
		var book_colors: Array[Color] = [Color(0.78, 0.30, 0.25), Color(0.25, 0.45, 0.75), Color(0.35, 0.62, 0.40), Color(0.90, 0.75, 0.30)]
		var bp: Vector2 = _off(x, z, facing, (_hash01(seed + 7) - 0.5) * 0.3, 0.02)
		_obox(bp.x, y + 0.80, bp.y, 0.30, 0.045, 0.22, facing, book_colors[seed % book_colors.size()])

static func _office_desk(x: float, z: float, y: float, facing: Vector3, seed: int) -> void:
	_obox(x, y + 0.745, z, 1.5, 0.06, 0.75, facing, Color(0.82, 0.78, 0.72))
	_obox(x, y + 0.37, z, 1.38, 0.70, 0.62, facing, Color(0.55, 0.52, 0.48), "box", true)
	# 显示器（一块发光屏，朝座椅）
	var mp: Vector2 = _off(x, z, facing, -0.25, 0.24)
	_obox(mp.x, y + 1.04, mp.y, 0.56, 0.38, 0.045, facing, Color(0.62, 0.76, 0.90), "glow")
	var chair_pos: Vector2 = _off(x, z, facing, 0.0, -0.72)
	_chair(chair_pos.x, chair_pos.y, y, facing, C_DARK)
	if _hash01(seed) > 0.5:
		var bp: Vector2 = _off(x, z, facing, 0.42, 0.05)
		_obox(bp.x, y + 0.80, bp.y, 0.32, 0.05, 0.24, facing, Color(0.85, 0.85, 0.88))

static func _chair(x: float, z: float, y: float, facing: Vector3, color: Color) -> void:
	_obox(x, y + 0.24, z, 0.44, 0.48, 0.42, facing, color.darkened(0.18)) # 椅子小件不加碰撞，控形状数
	var bp: Vector2 = _off(x, z, facing, 0.0, -0.24)
	_obox(bp.x, y + 0.80, bp.y, 0.46, 0.58, 0.07, facing, color)

static func _plant(x: float, y: float, z: float) -> void:
	_emit("cyl", Vector3(x, y + 0.28, z), Vector3(0.52, 0.56, 0.52), Color(0.62, 0.38, 0.28), Vector3.ZERO, true)
	_emit("sphere", Vector3(x, y + 1.05, z), Vector3(0.95, 1.05, 0.95), Color(0.24, 0.48, 0.26), Vector3.ZERO, false)

# ---------------------------------------------------------------- 基础构件

static func _box(x: float, y: float, z: float, sx: float, sy: float, sz: float, color: Color, collide: bool = false, kind: String = "box") -> void:
	_emit(kind, Vector3(x, y, z), Vector3(sx, sy, sz), color, Vector3.ZERO, collide)

## 按朝向摆放的盒子：right_len=左右宽，fwd_len=前后深，facing 为轴向单位向量。
static func _obox(x: float, y: float, z: float, right_len: float, h: float, fwd_len: float, facing: Vector3, color: Color, kind: String = "box", collide: bool = false) -> void:
	var size: Vector3
	if absf(facing.x) > 0.5:
		size = Vector3(fwd_len, h, right_len)
	else:
		size = Vector3(right_len, h, fwd_len)
	_emit(kind, Vector3(x, y, z), size, color, Vector3.ZERO, collide)

## 在朝向坐标系里偏移：dr=向右，df=向前。返回世界 (x,z)。
static func _off(x: float, z: float, facing: Vector3, dr: float, df: float) -> Vector2:
	var rx: float = -facing.z
	var rz: float = facing.x
	return Vector2(x + rx * dr + facing.x * df, z + rz * dr + facing.z * df)

## 沿 x 向的墙（固定 z），doors 为按 x 升序的 Vector3(中心x, 宽, 高)，自动分段+门楣+门框。
static func _wall_x(z: float, xa: float, xb: float, y0: float, h: float, thick: float, color: Color, doors: Array) -> void:
	var cursor: float = xa
	for door_v in doors:
		var door: Vector3 = door_v
		var dx0: float = door.x - door.y * 0.5
		var dx1: float = door.x + door.y * 0.5
		if dx0 > cursor + 0.01:
			_box((cursor + dx0) * 0.5, y0 + h * 0.5, z, dx0 - cursor, h, thick, color, true)
		# 门楣
		_box(door.x, y0 + (door.z + h) * 0.5, z, door.y, h - door.z, thick, color, true)
		# 门框：两侧框埋入地面饰面下 + 上槛 + 门槛收边（框体完整落地不悬空）
		_box(dx0 + 0.035, y0 + door.z * 0.5 - 0.01, z, 0.07, door.z + 0.02, thick + 0.07, C_FRAME)
		_box(dx1 - 0.035, y0 + door.z * 0.5 - 0.01, z, 0.07, door.z + 0.02, thick + 0.07, C_FRAME)
		_box(door.x, y0 + door.z - 0.035, z, door.y, 0.07, thick + 0.07, C_FRAME)
		_box(door.x, y0 + 0.008, z, door.y, 0.016, thick + 0.12, C_STEEL)
		cursor = maxf(cursor, dx1)
	if xb > cursor + 0.01:
		_box((cursor + xb) * 0.5, y0 + h * 0.5, z, xb - cursor, h, thick, color, true)

## 沿 z 向的墙（固定 x）。za<zb。doors 为按 z 升序的 Vector3(门中心z, 门宽, 门高)，可空。
static func _wall_z(x: float, za: float, zb: float, y0: float, h: float, thick: float, color: Color, doors: Array = []) -> void:
	if zb - za < 0.05:
		return
	var cursor: float = za
	for door_v in doors:
		var door: Vector3 = door_v
		var dz0: float = door.x - door.y * 0.5
		var dz1: float = door.x + door.y * 0.5
		if dz0 > cursor + 0.01:
			_box(x, y0 + h * 0.5, (cursor + dz0) * 0.5, thick, h, dz0 - cursor, color, true)
		_box(x, y0 + (door.z + h) * 0.5, door.x, thick, h - door.z, door.y, color, true) # 门楣
		_box(x, y0 + door.z * 0.5 - 0.01, dz0 + 0.035, thick + 0.07, door.z + 0.02, 0.07, C_FRAME)
		_box(x, y0 + door.z * 0.5 - 0.01, dz1 - 0.035, thick + 0.07, door.z + 0.02, 0.07, C_FRAME)
		_box(x, y0 + door.z - 0.035, door.x, thick + 0.07, 0.07, door.y, C_FRAME)
		_box(x, y0 + 0.008, door.x, thick + 0.12, 0.016, door.y, C_STEEL)
		cursor = maxf(cursor, dz1)
	if zb > cursor + 0.01:
		_box(x, y0 + h * 0.5, (cursor + zb) * 0.5, thick, h, zb - cursor, color, true)

static func _hash01(n: int) -> float:
	var v: float = sin(float(n) * 12.9898) * 43758.5453
	return v - floor(v)

# ---------------------------------------------------------------- 现成家具模型（Kenney Furniture Kit, CC0）
## 单个 GLB 逐件适配（来源/许可见 LICENSES.md）。模型原点在角上：
## x∈[0,w]、z∈[-d,0]、y∈[0,h]（Godot 实测 AABB），摆放时按中心对齐。
## 尺寸校准（均匀缩放，保模型比例）：
## - desk  0.734×0.384×0.392m ×1.95 → 双人课桌 1.43×0.75×0.77m（讲台桌 ×2.05）
## - chair 0.200×0.470×0.200m ×1.90 → 0.38×0.89×0.38m，靠背在 -z、坐者朝 +z
## - bunk  0.571×0.850×1.095m ×1.87 → 上下铺 1.07×1.59×2.05m，枕头在 -z 端
## - table 0.841×0.327×0.447m ×2.26 → 食堂餐桌 1.90×0.74×1.01m
## 子网格（desk 抽屉、bunk 枕头/被子等）按材质烘焙合并为单网格，
## 每栋楼每层每种模型一个 MultiMeshInstance3D（v0.3.1 按层拆批供剔除，
## custom_aabb=整栋包围盒做视锥剔除），不投影；碰撞为每套家具一个盒子，
## 挂该层 StaticBody3D（远栋/非当前层由剔除控制器禁用形状）。

static var _cur_building: String = ""
static var _cur_bounds: AABB
static var _furn_parent: Node3D
static var _furn_meshes: Dictionary = {} # model key -> ArrayMesh（失败为 null）
static var _furn_xforms: Dictionary = {} # "building|floor|model" -> Array[Transform3D]
static var _furn_mmis: Dictionary = {} # "building|floor|model" -> MultiMeshInstance3D
static var _furn_shapes: Dictionary = {} # "x|y|z" -> BoxShape3D
static var _furn_failed: bool = false
static var _blender_furn_meshes: Dictionary = {} # slug -> ArrayMesh/null（精细版家具，逐项回退不牵连 Kenney）

static func _model_spec(key: String) -> Dictionary:
	match key:
		"desk":
			return {"path": "res://assets/models/kenney-desk.glb",
				"size": Vector3(0.734, 0.384, 0.392), "tint": Color(0.72, 0.56, 0.36)}
		"chair":
			return {"path": "res://assets/models/kenney-chair.glb",
				"size": Vector3(0.200, 0.470, 0.200), "tint": Color(0.62, 0.46, 0.30)}
		"bunk":
			return {"path": "res://assets/models/kenney-bed-bunk.glb",
				"size": Vector3(0.571, 0.850, 1.095), "tint": Color(0.58, 0.50, 0.42)}
		"table":
			return {"path": "res://assets/models/kenney-table.glb",
				"size": Vector3(0.841, 0.327, 0.447), "tint": Color(0.78, 0.66, 0.48)}
	return {}

## 确保挂载点与模型就绪。任一模型加载失败则整体回退程序化（返回 false），
## 保证不会出现一半模型一半程序化的混排。
static func _furn_parent_check() -> bool:
	var parent: Node3D = WB._parent
	if parent == null:
		return false
	if _furn_parent != parent:
		_furn_parent = parent
		_furn_xforms.clear()
		_furn_mmis.clear()
		_furn_shapes.clear()
	return true


static func _ensure_furniture() -> bool:
	if _furn_failed:
		return false
	if not _furn_parent_check():
		return false
	if _furn_meshes.is_empty():
		for key in ["desk", "chair", "bunk", "table"]:
			var mesh := _merged_model_mesh(key)
			if mesh == null:
				push_warning("Interior: 家具模型加载失败，回退程序化家具: " + key)
				_furn_failed = true
				_furn_meshes.clear()
				return false
			_furn_meshes[key] = mesh
	return true

## 把 GLB 内所有 MeshInstance3D 子网格按材质烘焙合并为一个 ArrayMesh（多 surface）。
static func _merged_model_mesh(key: String) -> ArrayMesh:
	var spec := _model_spec(key)
	var scene: PackedScene = load(str(spec["path"]))
	if scene == null:
		return null
	var inst: Node = scene.instantiate()
	var by_mat: Dictionary = {} # Material -> Array[[Mesh, surface, Transform3D]]
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var rel := _rel_transform(mi, inst)
			for si in mi.mesh.get_surface_count():
				var mat: Material = mi.mesh.surface_get_material(si)
				if not by_mat.has(mat):
					by_mat[mat] = []
				by_mat[mat].append([mi.mesh, si, rel])
		for c in n.get_children():
			stack.append(c)
	inst.free()
	if by_mat.is_empty():
		return null
	var am := ArrayMesh.new()
	for mat in by_mat.keys():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry_v in by_mat[mat]:
			var entry: Array = entry_v
			st.append_from(entry[0], int(entry[1]), entry[2])
		st.commit(am)
		am.surface_set_material(am.get_surface_count() - 1,
			_remap_furniture_material(mat, spec["tint"]))
	return am

static func _rel_transform(n: Node, root_node: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root_node:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

## 镜像版 GLB 的材质色为 sRGB 值按 linear 存放，直接用会发白；
## 按原色类别重映射到室内配色（木色/被褥蓝/枕头白/金属灰），并恢复受光材质。
static func _remap_furniture_material(mat: Material, wood_tint: Color) -> Material:
	var m := StandardMaterial3D.new()
	m.roughness = 0.92
	m.metallic = 0.0
	m.shading_mode = StandardMaterial3D.SHADING_MODE_PER_PIXEL
	var c := Color(0.8, 0.8, 0.8)
	if mat is StandardMaterial3D:
		c = (mat as StandardMaterial3D).albedo_color
	if c.r > 0.95 and c.g > 0.95 and c.b > 0.95:
		m.albedo_color = Color(0.93, 0.93, 0.90) # 枕头/床单白
	elif c.r > 0.90 and c.g < 0.75 and c.b < 0.75:
		m.albedo_color = Color(0.30, 0.45, 0.68) # 被褥（原粉色 → 宿舍蓝）
	elif c.b > c.r and c.r > 0.80:
		m.albedo_color = Color(0.55, 0.58, 0.62) # 金属抽屉面
	else:
		m.albedo_color = wood_tint # 木色（原发白木色 → 按模型给暖木色）
	return m

## 摆放一件模型家具。pos=地面中心点，yaw=模型 +z 朝向的偏航角，
## collide_size 为模型本地轴向的碰撞盒尺寸（零向量=无碰撞），
## collide_offset 为碰撞盒中心相对 pos 的世界偏移（y 自动抬半高）。
## 返回 false 表示模型不可用，调用方应回退程序化。
static func _place_model(key: String, pos: Vector3, yaw: float, scale_uniform: float,
		collide_size: Vector3, collide_offset: Vector3) -> bool:
	if not _ensure_furniture():
		return false
	var spec := _model_spec(key)
	var size: Vector3 = spec["size"]
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_uniform)
	# 模型本地中心（原点在角上：x∈[0,w]、z∈[-d,0]）
	var local_center := Vector3(size.x * 0.5, 0.0, -size.z * 0.5)
	var origin: Vector3 = pos - basis * local_center
	var batch_key := "%s|%d|%s" % [_cur_building, _cur_floor, key]
	if not _furn_xforms.has(batch_key):
		_furn_xforms[batch_key] = []
	_furn_xforms[batch_key].append(Transform3D(basis, origin))
	if collide_size != Vector3.ZERO:
		var shape_key := "%s|%s|%s" % [snappedf(collide_size.x, 0.01),
			snappedf(collide_size.y, 0.01), snappedf(collide_size.z, 0.01)]
		var shape: BoxShape3D
		if _furn_shapes.has(shape_key):
			shape = _furn_shapes[shape_key]
		else:
			shape = BoxShape3D.new()
			shape.size = collide_size
			_furn_shapes[shape_key] = shape
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.transform = Transform3D(Basis(Vector3.UP, yaw),
			pos + collide_offset + Vector3(0, collide_size.y * 0.5, 0))
		_add_shape(cs)
	return true

## 精细版 Blender 家具摆放（desk_chair/bunk_bed/canteen_table/
## blackboard）：GLB 原点地面中心、真实米制缩放 1，合并网格进同一
## 按栋×层 MultiMesh 批次与剔除结构（不逐件建节点）；材质保留 GLB
## 自带（不套 Kenney 重映射）。逐项判定：标准版/单件缺失返回 false，
## 调用方回退 Kenney/程序化，不牵连其他家具。碰撞口径同 _place_model。
static func _place_blender(slug: String, pos: Vector3, yaw: float,
		collide_size: Vector3, collide_offset: Vector3) -> bool:
	if not BlenderProps.usable(slug):
		return false
	if not _furn_parent_check():
		return false
	if not _blender_furn_meshes.has(slug):
		_blender_furn_meshes[slug] = BlenderProps.merged_mesh(slug)
	if _blender_furn_meshes[slug] == null:
		return false
	var key := "blender_" + slug
	var batch_key := "%s|%d|%s" % [_cur_building, _cur_floor, key]
	if not _furn_xforms.has(batch_key):
		_furn_xforms[batch_key] = []
	_furn_xforms[batch_key].append(Transform3D(Basis(Vector3.UP, yaw), pos))
	if collide_size != Vector3.ZERO:
		var shape_key := "%s|%s|%s" % [snappedf(collide_size.x, 0.01),
			snappedf(collide_size.y, 0.01), snappedf(collide_size.z, 0.01)]
		var shape: BoxShape3D
		if _furn_shapes.has(shape_key):
			shape = _furn_shapes[shape_key]
		else:
			shape = BoxShape3D.new()
			shape.size = collide_size
			_furn_shapes[shape_key] = shape
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.transform = Transform3D(Basis(Vector3.UP, yaw),
			pos + collide_offset + Vector3(0, collide_size.y * 0.5, 0))
		_add_shape(cs)
	return true


## 每栋 build_interior 结束时把本栋家具变换刷进 MultiMesh（按栋×层分批，
## MMI 挂该层根节点，剔除控制器整层开关；原点=栋中心，变换相对化）。
static func _flush_furniture() -> void:
	if _cur_root == null:
		return
	var totals: Dictionary = {}
	for batch_key in _furn_xforms.keys():
		if not str(batch_key).begins_with(_cur_building + "|"):
			continue
		var parts: PackedStringArray = str(batch_key).split("|")
		var floor_i: int = int(parts[1])
		var model_key: String = parts[2]
		var transforms: Array = _furn_xforms[batch_key]
		var mesh: Mesh = _blender_furn_meshes.get(
			model_key.trim_prefix("blender_")) \
			if model_key.begins_with("blender_") else _furn_meshes.get(model_key)
		if mesh == null:
			continue
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Furniture_%s_f%d" % [model_key, floor_i]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(_cur_bounds.position - _cur_center, _cur_bounds.size)
		# 兜底距离剔除（控制器失效时也不全量画）：原点栋中心计距
		mmi.visibility_range_end = 150.0
		mmi.visibility_range_end_margin = 20.0
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = transforms.size()
		for i in transforms.size():
			var rel: Transform3D = transforms[i]
			rel.origin -= _cur_center
			mm.set_instance_transform(i, rel)
		mmi.multimesh = mm
		_floor_root(floor_i).add_child(mmi)
		_furn_mmis[batch_key] = mmi
		totals[model_key] = int(totals.get(model_key, 0)) + transforms.size()
	if not totals.is_empty():
		var counts: Array = []
		for k in totals.keys():
			counts.append("%s=%d" % [k, int(totals[k])])
		print("[Interior] furniture ", _cur_building, " ", " ".join(counts))

## 模型课桌椅一套。facing=学生朝向。desk 模型抽屉面朝 +z（学生侧），
## 故 desk 的 +z 对准 -facing；chair 坐者朝 +z，对准 facing。
## 碰撞为桌+椅合并盒（挂在 desk 摆放上），椅子本身不再单独加。
static func _model_desk_set(x: float, z: float, y: float, facing: Vector3, teacher: bool) -> bool:
	# 精细版学生课桌椅 desk_chair GLB 一体（双人桌+椅，学生朝 -z、
	# 椅在 +z 侧；yaw 使 -z 对准 facing），讲台桌仍 Kenney/程序化。
	if not teacher and _place_blender("desk_chair", Vector3(x, y, z),
			atan2(-facing.x, -facing.z), Vector3(1.43, 0.80, 1.60),
			-facing * 0.30):
		return true
	var desk_scale: float = 2.05 if teacher else 1.95
	var desk_yaw: float = atan2(-facing.x, -facing.z)
	var chair_yaw: float = atan2(facing.x, facing.z)
	# 碰撞盒：本地 x=桌宽方向、z=桌深+椅深方向，中心向椅子侧（-facing）偏 0.15
	var collide_size := Vector3(1.50 if teacher else 1.43, 0.80 if teacher else 0.75, 1.35)
	if not _place_model("desk", Vector3(x, y, z), desk_yaw, desk_scale,
			collide_size, -facing * 0.15):
		return false
	var chair_pos: Vector2 = _off(x, z, facing, 0.0, -0.68)
	_place_model("chair", Vector3(chair_pos.x, y, chair_pos.y), chair_yaw, 1.90,
		Vector3.ZERO, Vector3.ZERO)
	return true

## 模型上下铺：长轴沿 z，枕头端（模型 -z）朝外墙（side 方向）。
static func _model_bunk(x: float, z: float, y: float, side: int) -> bool:
	var yaw: float = PI if side > 0 else 0.0
	# 精细版 bunk_bed GLB（长轴 z/枕头 -z 端，同 Kenney 朝向口径）
	if _place_blender("bunk_bed", Vector3(x, y, z), yaw,
			Vector3(1.07, 1.59, 2.05), Vector3.ZERO):
		return true
	return _place_model("bunk", Vector3(x, y, z), yaw, 1.87,
		Vector3(1.07, 1.59, 2.05), Vector3.ZERO)

# ---------------------------------------------------------------- 按栋×层批次与剔除（v0.3.1 性能）
## 此前室内全部进 WB 全校全局批次（inbox/glow/glass 一批横跨校园），
## AABB 永不被视锥/距离剔除：在教学楼1室内，全校 14 栋室内实例仍全量
## 顶点处理（真机 FPS30 主因之一）。现按栋×楼层自建 MultiMesh 批次+
## 每层 StaticBody，CullController 按相机位置开关：
## - 相机在某栋内：只显示该栋当前层±1，其余栋整栋隐藏+碰撞形状禁用；
## - 相机在栋外 28m 内：该栋全层显示（隔窗/门口可见室内，不穿帮）；
## - 34m 外整栋隐藏（迟滞防边界闪烁；玻璃近不透明，远处室内本不可见）。
## 碰撞形状禁用只影响远栋/非当前层：玩家/NPC 所在层±1 恒启用；
## 传送跳变（相机单帧移动>18m）立即重算，不等轮询间隔。
## 代价：可见 draw call 由全局 3 批变为当前栋约 3 层×(2~4 批)=6~12 个，
## 但绘制实例数由全校室内总量降至单栋三层量级（见 docs/perf-stairs-v031.md）。

static var _cur_floor: int = 0
static var _cur_center: Vector3
static var _cur_root: Node3D
static var _cur_floors_n: int = 1
static var _cur_fh: float = 3.6
static var _emit_batches: Dictionary = {} # "floor|kind" -> {"t": Array, "c": Array}
static var _floor_roots: Array = [] # Array[Node3D]
static var _floor_bodies: Array = [] # Array[StaticBody3D]
static var _floor_shapes: Array = [] # Array[Array[CollisionShape3D]]
static var _cur_instances: int = 0
static var _cur_shapes: int = 0
static var _shape_cache: Dictionary = {}
static var _mats: Dictionary = {}
static var _meshes: Dictionary = {}
static var _registry: Array = [] # Array[Dictionary] 供 CullController
static var _reg_parent: Node3D
static var _controller: CullController

class CullController:
	extends Node3D
	var registry: Array = []
	var _t: float = 1.0
	var _last_cam: Vector3 = Vector3.INF

	func _process(delta: float) -> void:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		var pos := cam.global_position
		_t += delta
		# 传送/切机位跳变立即重算，避免落入碰撞未启用的楼层
		if _t < 0.12 and pos.distance_squared_to(_last_cam) < 324.0:
			return
		_t = 0.0
		_last_cam = pos
		for entry_v in registry:
			_update_entry(entry_v, pos)

	func _update_entry(entry: Dictionary, cam: Vector3) -> void:
		var bounds: AABB = entry["bounds"]
		var inside: bool = cam.x >= bounds.position.x - 2.0 and cam.x <= bounds.end.x + 2.0 \
			and cam.z >= bounds.position.z - 2.0 and cam.z <= bounds.end.z + 2.0 \
			and cam.y >= -2.0 and cam.y <= bounds.end.y + 3.0
		var dx: float = maxf(maxf(bounds.position.x - cam.x, cam.x - bounds.end.x), 0.0)
		var dz: float = maxf(maxf(bounds.position.z - cam.z, cam.z - bounds.end.z), 0.0)
		var dist: float = sqrt(dx * dx + dz * dz)
		var mode: int = int(entry["mode"])
		if inside:
			mode = 2
		elif dist < 28.0:
			mode = 1
		elif dist > 34.0:
			mode = 0
		elif mode < 0:
			mode = 1
		var floors: int = int(entry["floors"])
		var cur: int = clampi(int(floor((cam.y - 0.35) / float(entry["fh"]))), 0, floors - 1)
		if mode == int(entry["mode"]) and (mode != 2 or cur == int(entry["cur"])):
			return
		entry["mode"] = mode
		entry["cur"] = cur
		(entry["root"] as Node3D).visible = mode > 0
		var roots: Array = entry["floor_roots"]
		var shapes: Array = entry["floor_shapes"]
		for f in range(floors):
			var show: bool = mode == 1 or (mode == 2 and absi(f - cur) <= 1)
			(roots[f] as Node3D).visible = show
			for cs_v in shapes[f]:
				var cs := cs_v as CollisionShape3D
				if cs.disabled == show:
					cs.set_deferred("disabled", not show)

static func _begin_building(L: Dictionary) -> void:
	var parent: Node3D = WB._parent
	if _reg_parent != parent:
		_reg_parent = parent
		_registry = []
		_shape_cache.clear()
		_controller = CullController.new()
		_controller.name = "InteriorCull"
		_controller.registry = _registry
		parent.add_child(_controller)
	_cur_center = Vector3(float(L["cx"]), 0.0, float(L["cz"]))
	_cur_floors_n = int(L["floors"])
	_cur_fh = float(L["fh"])
	_cur_floor = 0
	_emit_batches.clear()
	_floor_roots.clear()
	_floor_bodies.clear()
	_floor_shapes.clear()
	_cur_instances = 0
	_cur_shapes = 0
	_cur_root = Node3D.new()
	_cur_root.name = "Interior_" + _cur_building
	_cur_root.position = _cur_center
	parent.add_child(_cur_root)
	for f in range(_cur_floors_n):
		var root := Node3D.new()
		root.name = "Floor%d" % f
		_cur_root.add_child(root)
		var body := StaticBody3D.new()
		body.name = "Collision"
		root.add_child(body)
		_floor_roots.append(root)
		_floor_bodies.append(body)
		_floor_shapes.append([])

static func _floor_root(f: int) -> Node3D:
	return _floor_roots[clampi(f, 0, _cur_floors_n - 1)]

## 室内视觉实例发射：按当前层×kind 入批；collide 时同步生成该层碰撞形状。
static func _emit(kind: String, pos: Vector3, size: Vector3, color: Color,
		rot: Vector3, collide: bool) -> void:
	var key := "%d|%s" % [_cur_floor, kind]
	if not _emit_batches.has(key):
		_emit_batches[key] = {"t": [], "c": []}
	var basis := Basis.from_euler(rot).scaled(size)
	_emit_batches[key]["t"].append(Transform3D(basis, pos - _cur_center))
	_emit_batches[key]["c"].append(color)
	_cur_instances += 1
	if collide:
		var cs := CollisionShape3D.new()
		cs.shape = _box_shape(size)
		cs.transform = Transform3D(Basis.from_euler(rot), pos)
		_add_shape(cs)

## 纯碰撞斜置盒（楼梯斜坡/栏板），挂当前层 body。
static func _collide_rot(pos: Vector3, size: Vector3, ang_z: float) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = _box_shape(size)
	cs.transform = Transform3D(Basis.from_euler(Vector3(0, 0, ang_z)), pos)
	_add_shape(cs)

static func _box_shape(size: Vector3) -> BoxShape3D:
	var key := "%s|%s|%s" % [snappedf(size.x, 0.01), snappedf(size.y, 0.01), snappedf(size.z, 0.01)]
	if _shape_cache.has(key):
		return _shape_cache[key]
	var shape := BoxShape3D.new()
	shape.size = size
	_shape_cache[key] = shape
	return shape

## cs.transform 为世界变换；挂入当前层 body 时转栋中心相对坐标并登记供剔除开关。
static func _add_shape(cs: CollisionShape3D) -> void:
	var f: int = clampi(_cur_floor, 0, _cur_floors_n - 1)
	cs.transform.origin -= _cur_center
	(_floor_bodies[f] as StaticBody3D).add_child(cs)
	(_floor_shapes[f] as Array).append(cs)
	_cur_shapes += 1

static func _mat(kind: String) -> Material:
	var mapped: String = "inbox" if kind == "box" else kind
	if not _mats.has(mapped):
		_mats[mapped] = WB._material(mapped)
	return _mats[mapped]

static func _mesh_for(kind: String) -> Mesh:
	if not _meshes.has(kind):
		_meshes[kind] = WB._mesh(kind)
	return _meshes[kind]

static func _flush_boxes() -> void:
	for key in _emit_batches.keys():
		var parts: PackedStringArray = str(key).split("|")
		var floor_i: int = int(parts[0])
		var kind: String = parts[1]
		var transforms: Array = _emit_batches[key]["t"]
		var colors: Array = _emit_batches[key]["c"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _mesh_for(kind)
		mm.instance_count = transforms.size()
		for i in transforms.size():
			mm.set_instance_transform(i, transforms[i])
			mm.set_instance_color(i, colors[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Batch_%s_f%d" % [kind, floor_i]
		mmi.multimesh = mm
		mmi.material_override = _mat(kind)
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(_cur_bounds.position - _cur_center, _cur_bounds.size)
		mmi.visibility_range_end = 170.0
		mmi.visibility_range_end_margin = 20.0
		_floor_root(floor_i).add_child(mmi)
	_emit_batches.clear()

static func _end_building() -> void:
	_registry.append({
		"root": _cur_root, "bounds": _cur_bounds,
		"fh": _cur_fh,
		"floors": _cur_floors_n, "floor_roots": _floor_roots.duplicate(),
		"floor_shapes": _floor_shapes.duplicate(), "mode": -1, "cur": -1,
	})
	print("[Interior] ", _cur_building, " box_instances=", _cur_instances,
		" collision_shapes=", _cur_shapes, " floors=", _cur_floors_n)
