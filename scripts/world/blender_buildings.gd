class_name BlenderBuildings
extends RefCounted
## Blender 精细版建筑 GLB 加载与放置（v0.3.1 单安装包：默认标准版
## 程序化，用户在设置手动切精细版重启生效，见 docs/blender-plan.md）。
## GLB 由云端 Blender 脚本生成到 assets/models/blender/<slug>.glb，
## slug：main / teaching1..3 / training1..3 / dorm_dangxiao / dorm_girls /
## dorm_boys / dorm_zhigao / canteen / hall_yiti / hall_dangxiao / stand / gate。
## 约定：原点=建筑中心地面，Blender x 东 / y 北，glTF Y-up 导出，
## Godot 放置于建筑中心 (x, 0, z)（校门 (-50,0,162)、看台 (177,0,47)），
## 不做旋转/缩放修正——朝向与尺寸由导出脚本对齐 campus.json。
## 本模块只放外观壳体：碰撞/室内/入口斜坡/植被仍走程序化生成
## （Campus 经 WB.suppress_visual 只抑制对应栋的外观视觉）。
## 缺失回退：available() 先行检查，GLB 不存在或加载失败的栋不抑制
## 程序化外观（逐栋回退，防 GLB 未生成时游戏空楼），build() 汇总
## push_warning 一次列出缺失 slug。
## 夜晚亮窗：收集材质名含 "glass_lit" 的 BaseMaterial3D，
## set_night_glow(0~1) 驱动 emission（main 昼夜逻辑调用，
## 与程序化 glass 批次同口径）；未亮玻璃请命名 glass/semiglass 等，
## 不要带 glass_lit 子串。

const DIR := "res://assets/models/blender/"
const SLUGS: Array[String] = [
	"main", "teaching1", "teaching2", "teaching3",
	"training1", "training2", "training3",
	"dorm_dangxiao", "dorm_girls", "dorm_boys", "dorm_zhigao",
	"canteen", "hall_yiti", "hall_dangxiao", "stand", "gate",
]
## 固定放置点（非 campus.json buildings 条目）：校门/看台中心地面
const STAND_POS := Vector3(177, 0, 47)
const GATE_POS := Vector3(-50, 0, 162)
const VISIBILITY_RANGE := 700.0 # 覆盖全校对角（约 540m）+ 视距上限 600m

static var _scene_cache: Dictionary = {} # slug -> PackedScene（加载成功才入缓存）
static var _checked: Dictionary = {} # slug -> bool（available 结果缓存，含失败）
static var _night_mats: Array[BaseMaterial3D] = [] # glass_lit 材质（去重）
static var _placed: Array[String] = [] # 本次已放置 slug（诊断/汇报）


static func path_for(slug: String) -> String:
	return DIR + slug + ".glb"


## campus.json 建筑条目 -> slug。按名称映射（数据表名称稳定），
## 未知名称返回 ""（该栋不抑制、纯程序化，不误吞）。
static func slug_for_building(b: Dictionary) -> String:
	match str(b.get("name", "")):
		"主楼":
			return "main"
		"教学楼1":
			return "teaching1"
		"教学楼2":
			return "teaching2"
		"教学楼3":
			return "teaching3"
		"实训楼1":
			return "training1"
		"实训楼2":
			return "training2"
		"实训楼3":
			return "training3"
		"党校宿舍":
			return "dorm_dangxiao"
		"女生宿舍":
			return "dorm_girls"
		"男生宿舍":
			return "dorm_boys"
		"职高宿舍":
			return "dorm_zhigao"
		"食堂":
			return "canteen"
		"艺体楼":
			return "hall_yiti"
		"党校":
			return "hall_dangxiao"
	return ""


## GLB 是否可用（存在且能加载为 PackedScene）。Campus/Landmarks 在
## 程序化生成前逐栋查询决定是否抑制外观；加载结果缓存，
## build() 放置时复用，不重复读盘。失败结果同样缓存，
## 避免生成期逐栋重复触发加载错误日志。
static func available(slug: String) -> bool:
	if slug.is_empty():
		return false
	if _checked.has(slug):
		return bool(_checked[slug])
	var ok := false
	var path := path_for(slug)
	if ResourceLoader.exists(path, "PackedScene"):
		var res := ResourceLoader.load(path, "PackedScene")
		if res is PackedScene:
			_scene_cache[slug] = res
			ok = true
	_checked[slug] = ok
	return ok


## 放置全部可用 GLB：buildings 为 Campus.buildings() 数据表条目
## （逐栋按 slug_for_building 映射、中心 (x,0,z) 放置），
## 另加看台/校门固定点。返回 {"placed": [...], "missing": [...]}；
## 缺失 slug 汇总 push_warning 一次（对应栋已由 Campus 回退程序化）。
## 须在 WB.finalize() 后调用（与 MultiMesh 批次互不干扰）。
static func build(parent: Node3D, buildings: Array) -> Dictionary:
	_night_mats.clear()
	_placed.clear()
	var missing: Array[String] = []
	for b_v in buildings:
		var b: Dictionary = b_v
		var slug := slug_for_building(b)
		if slug.is_empty():
			continue
		if available(slug):
			_place(parent, slug, Vector3(float(b.get("x", 0)), 0, float(b.get("z", 0))))
		else:
			missing.append(slug)
	for slug in ["stand", "gate"]:
		if available(slug):
			_place(parent, slug, STAND_POS if slug == "stand" else GATE_POS)
		else:
			missing.append(slug)
	if not missing.is_empty():
		push_warning("[BlenderBuildings] GLB 缺失 %d/%d 栋，已逐栋回退程序化外观: %s"
			% [missing.size(), SLUGS.size(), ", ".join(missing)])
	print("[BlenderBuildings] placed=", _placed.size(), " (", ", ".join(_placed),
		") missing=", missing.size(), " night_glass_mats=", _night_mats.size())
	return {"placed": _placed.duplicate(), "missing": missing}


static func _place(parent: Node3D, slug: String, pos: Vector3) -> void:
	var scene: PackedScene = _scene_cache[slug]
	var inst := scene.instantiate() as Node3D
	if inst == null:
		push_warning("[BlenderBuildings] %s 实例化失败，跳过（程序化外观已抑制，请查 GLB）" % slug)
		return
	inst.name = "Blender_" + slug
	inst.position = pos
	parent.add_child(inst)
	_placed.append(slug)
	_configure(inst)


## 逐 MeshInstance3D：开阴影投射（建筑主体须落影，与程序化墙体同口径）、
## 可视距离 700m、收集 glass_lit 材质供夜晚亮窗。
## 材质为 GLB 导入共享资源：直接改 emission 即全栋/同模型实例同步，
## 不复制（复制会让每窗一份材质、白增状态切换）。
static func _configure(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = VISIBILITY_RANGE
		_collect_night_mats(mi)
	for child in node.get_children():
		_configure(child)


static func _collect_night_mats(mi: MeshInstance3D) -> void:
	var mats: Array[Material] = []
	if mi.material_override != null:
		mats.append(mi.material_override)
	if mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var m := mi.get_surface_override_material(i)
			if m == null:
				m = mi.mesh.surface_get_material(i)
			if m != null:
				mats.append(m)
	for m in mats:
		if m is BaseMaterial3D and "glass_lit" in m.resource_name.to_lower():
			var bm := m as BaseMaterial3D
			if bm not in _night_mats:
				_night_mats.append(bm)


## 夜晚亮窗接口（main 昼夜逻辑调用）：v=0 白天熄灭、1 深夜全亮，
## 调用方按 (night-0.45)/0.55 归一化（与 WB.set_night_windows 同口径）。
## emission 色保留材质自带色（Blender 侧定色温），自带色为黑时
## 回退程序化亮窗暖色；能量上限 0.8 与程序化 glass 批次量级一致。
## 无 glass_lit 材质时为空操作（程序化模式/GLB 未命名时安全）。
static func set_night_glow(v: float) -> void:
	var t := clampf(v, 0.0, 1.0)
	for m in _night_mats:
		m.emission_enabled = t > 0.001
		if m.emission == Color.BLACK:
			m.emission = Color(1.0, 0.82, 0.5)
		m.emission_energy_multiplier = t * 0.8
