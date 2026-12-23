class_name WB
extends RefCounted
## World Builder: 整个静态校园用 MultiMesh 批处理渲染（几种材质 = 几个 draw call），
## 碰撞形状挂在同一个 StaticBody3D 下。1 单位 = 1 米。
##
## G2 PBR 材质（v0.2.0 起）：按 kind 分粗糙度/金属度/镜面强度，细节贴图为
## 程序化生成的灰度图（assets/textures/*_detail.png，乘实例色不改色相）+ 法线图，
## 三平面映射沿用既有体系。只用 StandardMaterial3D 基础 PBR 属性
## （roughness/metallic/metallic_specular/normal），Compatibility 与 Mobile 双渲染器
## 均支持，不用 clearcoat/refraction 等 Compatibility 缺失特性，标准版自动降级不报错。
## kind 一览：box 墙面/通用、inbox 室内、cyl 立柱、sphere 球体、roof 屋面、
## flat 地面薄板、flatcyl 地面圆盘、glass 玻璃、glow 自发光；
## asphalt 路面 / paving 人行道铺装 / plaza 广场拼花 / metal 金属件
## （G3 半写实全校接线：campus.gd 地面段按区域传 kind，见 slab(kind)）。
## G3 地面独立 kind：grass 草坪 / track 跑道塑胶 / court 球场丙烯酸 /
## marking 标线漆 / puddle 水洼（透明，alpha 随湿润度）/
## snowpatch 积雪斑（透明，alpha 随积雪量）；地面类一律不投阴影。
## 雨天湿地面接口：WB.set_wetness(0.0~1.0)，供 weather 在过渡中逐帧调用；
## 雪天积雪接口：WB.set_snow_cover(0.0~1.0)，供 weather 同步雪量时调用
## （未调用时积雪斑 alpha=0 不可见，旧整校覆盖层行为不变）。
## G2 建筑半写实全校推广：墙面按类型分 kind（wall_main 石材面板/wall_teach
## 瓷砖/wall_dorm 混凝土/wall_hall/wall_canteen，PBR 各异、细节图兼 AO），
## 立面小件（窗框/窗台/壁柱/空调格栅/管卡/阳台栏杆）入 trim 不投阴影；
## 夜晚亮窗拆批：亮窗入 glass（main 既有逻辑驱动 Batch_glass 自发光，
## 比例/色温由 campus 按类型确定性分配）、未亮窗入 semiglass 永不发光；
## 协调者亦可改调 WB.set_night_windows(0~1) 统一驱动（二选一）。

const _TEX_WALL: Texture2D = preload("res://assets/textures/wall_detail.png")
const _TEX_WALL_N: Texture2D = preload("res://assets/textures/wall_normal.png")
const _TEX_TILE: Texture2D = preload("res://assets/textures/wall_tile_detail.png")
const _TEX_TILE_N: Texture2D = preload("res://assets/textures/wall_tile_normal.png")
const _TEX_GROUND: Texture2D = preload("res://assets/textures/ground_detail.png")
const _TEX_GROUND_N: Texture2D = preload("res://assets/textures/ground_normal.png")
const _TEX_ASPHALT: Texture2D = preload("res://assets/textures/asphalt_detail.png")
const _TEX_PAVING: Texture2D = preload("res://assets/textures/paving_detail.png")
const _TEX_PLAZA: Texture2D = preload("res://assets/textures/plaza_detail.png")
const _TEX_ROOF: Texture2D = preload("res://assets/textures/roof_detail.png")
const _TEX_ROOF_N: Texture2D = preload("res://assets/textures/roof_normal.png")

## kind -> PBR 参数。tex/normal 为贴图键（""=无），uv 为三平面缩放（重复周期=1/uv 米），
## wet=true 的地面类受 set_wetness 影响：wet_rough=湿透粗糙度下限（克制反光，
## 不镜面）、wet_dark=湿透压暗乘子。glass/glow/puddle/snowpatch 走特殊分支。
## G3 调参依据半写实 plan：自然灰/降饱和靠 campus 实例色，材质只管颗粒与光泽分区——
## 沥青最糙、球场丙烯酸最滑、草坪湿润只压暗不发亮、标线漆介于其间。
const _KIND_PARAMS: Dictionary = {
	"box": {"rough": 0.92, "metal": 0.0, "spec": 0.38, "tex": "wall", "normal": "wall", "nscale": 0.45, "uv": 0.55},
	"inbox": {"rough": 0.95, "metal": 0.0, "spec": 0.30, "tex": "wall", "normal": "wall", "nscale": 0.25, "uv": 0.55},
	"cyl": {"rough": 0.56, "metal": 0.24, "spec": 0.60, "tex": "wall", "normal": "", "nscale": 0.0, "uv": 1.1},
	"sphere": {"rough": 0.82, "metal": 0.05, "spec": 0.45, "tex": "wall", "normal": "", "nscale": 0.0, "uv": 0.8},
	"roof": {"rough": 0.76, "metal": 0.08, "spec": 0.50, "tex": "roof", "normal": "roof", "nscale": 0.60, "uv": 0.22},
	"flat": {"rough": 0.92, "metal": 0.0, "spec": 0.38, "tex": "ground", "normal": "ground", "nscale": 0.40, "uv": 0.55, "wet": true, "wet_rough": 0.34, "wet_dark": 0.72},
	"flatcyl": {"rough": 0.88, "metal": 0.0, "spec": 0.42, "tex": "ground", "normal": "ground", "nscale": 0.40, "uv": 0.55, "wet": true, "wet_rough": 0.34, "wet_dark": 0.72},
	"asphalt": {"rough": 0.95, "metal": 0.0, "spec": 0.34, "tex": "asphalt", "normal": "ground", "nscale": 0.50, "uv": 0.35, "wet": true, "wet_rough": 0.30, "wet_dark": 0.68},
	"paving": {"rough": 0.88, "metal": 0.0, "spec": 0.42, "tex": "paving", "normal": "ground", "nscale": 0.45, "uv": 0.50, "wet": true, "wet_rough": 0.32, "wet_dark": 0.70},
	"plaza": {"rough": 0.85, "metal": 0.0, "spec": 0.46, "tex": "plaza", "normal": "ground", "nscale": 0.35, "uv": 0.125, "wet": true, "wet_rough": 0.30, "wet_dark": 0.72},
	"grass": {"rough": 0.97, "metal": 0.0, "spec": 0.22, "tex": "ground", "normal": "ground", "nscale": 0.60, "uv": 0.35, "wet": true, "wet_rough": 0.58, "wet_dark": 0.80},
	"track": {"rough": 0.93, "metal": 0.0, "spec": 0.32, "tex": "ground", "normal": "ground", "nscale": 0.35, "uv": 0.50, "wet": true, "wet_rough": 0.42, "wet_dark": 0.74},
	"court": {"rough": 0.78, "metal": 0.0, "spec": 0.50, "tex": "paving", "normal": "ground", "nscale": 0.25, "uv": 0.30, "wet": true, "wet_rough": 0.28, "wet_dark": 0.72},
	"marking": {"rough": 0.84, "metal": 0.0, "spec": 0.40, "tex": "ground", "normal": "ground", "nscale": 0.30, "uv": 0.80, "wet": true, "wet_rough": 0.38, "wet_dark": 0.78},
	# G3 圆盘孪生 kind（MultiMesh 一批次一网格：胶囊场地两端/球场圆盘须与矩形段分批，参数与本体一致）
	"grasscyl": {"rough": 0.97, "metal": 0.0, "spec": 0.22, "tex": "ground", "normal": "ground", "nscale": 0.60, "uv": 0.35, "wet": true, "wet_rough": 0.58, "wet_dark": 0.80},
	"trackcyl": {"rough": 0.93, "metal": 0.0, "spec": 0.32, "tex": "ground", "normal": "ground", "nscale": 0.35, "uv": 0.50, "wet": true, "wet_rough": 0.42, "wet_dark": 0.74},
	"courtcyl": {"rough": 0.78, "metal": 0.0, "spec": 0.50, "tex": "paving", "normal": "ground", "nscale": 0.25, "uv": 0.30, "wet": true, "wet_rough": 0.28, "wet_dark": 0.72},
	"metalcyl": {"rough": 0.48, "metal": 0.72, "spec": 0.72, "tex": "ground", "normal": "ground", "nscale": 0.30, "uv": 0.80, "wet": true, "wet_rough": 0.30, "wet_dark": 0.80}, # G3 井盖铸铁圆盘
	"metal": {"rough": 0.34, "metal": 0.85, "spec": 0.80, "tex": "", "normal": "", "nscale": 0.0, "uv": 0.55},
	# G2 墙面 PBR 按建筑类型差异（瓷砖贴图周期=1/uv 米，单砖约周期/2×周期/4；
	# 宿舍混凝土走 wall 噪声细颗粒）。ao=true：细节图兼 AO 通道（分缝压暗间接光）。
	"wall_main": {"rough": 0.78, "metal": 0.0, "spec": 0.50, "tex": "tile", "normal": "tile", "nscale": 0.55, "uv": 0.55, "ao": true},
	"wall_teach": {"rough": 0.84, "metal": 0.0, "spec": 0.46, "tex": "tile", "normal": "tile", "nscale": 0.70, "uv": 1.1, "ao": true},
	"wall_dorm": {"rough": 0.92, "metal": 0.0, "spec": 0.36, "tex": "wall", "normal": "wall", "nscale": 0.50, "uv": 0.55, "ao": true},
	"wall_hall": {"rough": 0.80, "metal": 0.0, "spec": 0.48, "tex": "tile", "normal": "tile", "nscale": 0.60, "uv": 0.8, "ao": true},
	"wall_canteen": {"rough": 0.86, "metal": 0.0, "spec": 0.44, "tex": "tile", "normal": "tile", "nscale": 0.65, "uv": 0.9, "ao": true},
	"trim": {"rough": 0.82, "metal": 0.05, "spec": 0.44, "tex": "wall", "normal": "", "nscale": 0.0, "uv": 0.8},
}

## 不投阴影的 kind（地面类+透明+室内）：finalize 统计与 cast_shadow 共用，
## G3 新增地面 kind 必须登记于此，否则贴地薄板进阴影图白耗性能。
const _NO_SHADOW_KINDS: Array[String] = ["glass", "semiglass", "inbox", "glow", "flat", "flatcyl",
	"asphalt", "paving", "plaza", "grass", "track", "court", "marking",
	"grasscyl", "trackcyl", "courtcyl", "metalcyl", "puddle", "snowpatch", "trim", "metal"] # G2: 未亮窗/立面小件/金属小件不投阴影

static var _parent: Node3D
static var _body: StaticBody3D
static var _batches: Dictionary = {} # kind -> {"t": Array[Transform3D], "c": Array[Color]}
static var _shape_cache: Dictionary = {}
static var _font: SystemFont
## 置 true 时 box 批次改入 "inbox"（不投影），供室内生成用，避免 44k 室内实例进阴影图
static var no_shadow: bool = false
## Blender 精细版替换开关（v0.3.1）：置 true 时 _add 只保留碰撞、不生成
## 视觉实例，label/sign_label 跳过，供 Campus/Landmarks 在对应 GLB 存在时
## 抑制程序化建筑外观（碰撞/室内/植被队列不受影响）。no_shadow=true 的
## 室内生成不受抑制（室内视觉须保留）。调用方负责作用域后复位 false，
## begin() 亦复位兜底。地面步道等须保留的视觉由调用方临时关此开关。
static var suppress_visual: bool = false
static var _label_count: int = 0 ## Label3D 数（每个约 1 draw call），finalize 时打印统计
static var _materials: Dictionary = {} ## kind -> StandardMaterial3D（finalize 后注册，供 set_wetness 动态调整）
static var _wetness: float = 0.0 ## 当前湿润度 0~1；finalize 前设置也会在建材质时生效
static var _snow_cover: float = 0.0 ## 当前积雪量 0~1（G3）；同上，finalize 前设置生效

static func system_font() -> SystemFont:
	if _font == null:
		_font = SystemFont.new()
		_font.font_names = PackedStringArray(["Noto Sans CJK SC", "Noto Sans SC", "PingFang SC", "Microsoft YaHei", "sans-serif"])
	return _font

static func begin(parent: Node3D) -> void:
	_parent = parent
	_batches.clear()
	_materials.clear() # 旧批次材质随旧节点释放；_wetness 保留，finalize 建新材质时重新应用
	_shape_cache.clear()
	_label_count = 0
	no_shadow = false
	suppress_visual = false
	_body = StaticBody3D.new()
	_body.name = "WorldCollision"
	parent.add_child(_body)

static func _add(kind: String, pos: Vector3, size: Vector3, color: Color, rot: Vector3, collide: bool) -> void:
	if no_shadow and kind == "box":
		kind = "inbox"
	# Blender 替换：抑制程序化外观视觉，碰撞照常生成（见 suppress_visual）；
	# 室内（no_shadow）不抑制。被抑制且无碰撞的实例直接丢弃，不占批次。
	if not (suppress_visual and not no_shadow):
		if not _batches.has(kind):
			_batches[kind] = {"t": [], "c": []}
		var basis := Basis.from_euler(rot).scaled(size)
		_batches[kind]["t"].append(Transform3D(basis, pos))
		_batches[kind]["c"].append(color)
	if collide:
		var key := "%s|%s|%s" % [snappedf(size.x, 0.01), snappedf(size.y, 0.01), snappedf(size.z, 0.01)]
		var shape: BoxShape3D
		if _shape_cache.has(key):
			shape = _shape_cache[key]
		else:
			shape = BoxShape3D.new()
			shape.size = size
			_shape_cache[key] = shape
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.transform = Transform3D(Basis.from_euler(rot), pos)
		_body.add_child(cs)

## 盒子。kind: "box" 墙面通用 / "glass" 玻璃 / "glow" 自发光 / "roof" 屋面 /
## "flat" 地面薄板(不投阴影) / "asphalt" 路面 / "paving" 人行道铺装 /
## "plaza" 广场拼花 / "metal" 金属件（后四者 G2 新增，地面类不投阴影）
static func box(pos: Vector3, size: Vector3, color: Color, collide: bool = false, yaw: float = 0.0, kind: String = "box") -> void:
	_add(kind, pos, size, color, Vector3(0, yaw, 0), collide)

static func box_rot(pos: Vector3, size: Vector3, color: Color, rot: Vector3, collide: bool = false, kind: String = "box") -> void:
	_add(kind, pos, size, color, rot, collide)

## kind: "cyl" 立柱类投阴影 / "flatcyl" 地面圆盘不投阴影(v0.1.2 性能)
static func cyl(pos: Vector3, size: Vector3, color: Color, collide: bool = false, yaw: float = 0.0, kind: String = "cyl") -> void:
	_add(kind, pos, size, color, Vector3(0, yaw, 0), collide)

static func sphere(pos: Vector3, size: Vector3, color: Color) -> void:
	_add("sphere", pos, size, color, Vector3.ZERO, false)

## 纯碰撞盒（无视觉实例）：伸缩门栏杆阵列、斜坡等视觉稀疏但须阻挡的构件用。
## 须在 begin() 与 finalize() 之间调用（碰撞挂 WorldCollision）。
static func collide_box(pos: Vector3, size: Vector3, rot: Vector3 = Vector3.ZERO) -> void:
	if _body == null:
		return
	var key := "%s|%s|%s" % [snappedf(size.x, 0.01), snappedf(size.y, 0.01), snappedf(size.z, 0.01)]
	var shape: BoxShape3D
	if _shape_cache.has(key):
		shape = _shape_cache[key]
	else:
		shape = BoxShape3D.new()
		shape.size = size
		_shape_cache[key] = shape
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = Transform3D(Basis.from_euler(rot), pos)
	_body.add_child(cs)

## 朝向相机的楼名牌
static func label(text: String, pos: Vector3, height_m: float, color: Color = Color.WHITE) -> void:
	if suppress_visual and not no_shadow:
		return # Blender 版自带招牌/楼名，程序化名牌抑制（见 suppress_visual）
	var l := Label3D.new()
	l.text = text
	l.font = system_font()
	l.font_size = 128
	l.pixel_size = height_m / 128.0
	l.modulate = color
	l.outline_size = 16
	l.outline_modulate = Color(0.08, 0.1, 0.16, 0.9)
	_label_count += 1
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.double_sided = true
	l.position = pos
	_parent.add_child(l)

## 固定朝向的招牌字（yaw=0 朝南/+Z，yaw=PI 朝北，yaw=PI/2 朝东，yaw=-PI/2 朝西）
static func sign_label(text: String, pos: Vector3, height_m: float, color: Color, yaw: float) -> void:
	if suppress_visual and not no_shadow:
		return # 同 label：Blender 版自带招牌字，程序化招牌抑制
	var l := Label3D.new()
	l.text = text
	l.font = system_font()
	l.font_size = 128
	l.pixel_size = height_m / 128.0
	l.modulate = color
	l.outline_size = 10
	l.outline_modulate = Color(0, 0, 0, 0.55)
	_label_count += 1
	l.double_sided = true
	l.position = pos
	l.rotation.y = yaw
	_parent.add_child(l)

static func _tex(key: String) -> Texture2D:
	match key:
		"wall": return _TEX_WALL
		"tile": return _TEX_TILE
		"ground": return _TEX_GROUND
		"asphalt": return _TEX_ASPHALT
		"paving": return _TEX_PAVING
		"plaza": return _TEX_PLAZA
		"roof": return _TEX_ROOF
	return null

static func _normal_tex(key: String) -> Texture2D:
	match key:
		"wall": return _TEX_WALL_N
		"tile": return _TEX_TILE_N
		"ground": return _TEX_GROUND_N
		"roof": return _TEX_ROOF_N
	return null

## 雨天湿地面接口（供 weather 调用）：w=0 干燥、1 湿透，超出范围自动钳制。
## 按 kind 分区降低地面粗糙度并压暗、提镜面（草坪只压暗不发亮，沥青/广场
## 湿透粗糙度下限 0.30 克制反光不镜面），水洼 alpha 随湿润度浮现；
## 只改已注册材质的标量属性，不新增 draw call，可逐帧调用做过渡。
## finalize 之前调用也安全：值被记住，建材质时应用。双渲染器均可用。
static func set_wetness(w: float) -> void:
	_wetness = clampf(w, 0.0, 1.0)
	for kind in _materials.keys():
		_apply_wetness(kind, _materials[kind])

static func get_wetness() -> float:
	return _wetness

## G2 夜晚亮窗接口（供协调者/G6 在昼夜逻辑中调用）：night01=0 白天、1 深夜。
## 只驱动 glass 批次（亮窗子集，比例/色温已在生成期按建筑类型定死），
## semiglass 永不发光。当前 main.gd 直改 Batch_glass 材质为等效路径，二选一。
static func set_night_windows(night01: float) -> void:
	var m: StandardMaterial3D = _materials.get("glass", null)
	if m == null:
		return
	var t := clampf((night01 - 0.45) / 0.55, 0.0, 1.0)
	m.emission_enabled = t > 0.0
	m.emission = Color(1.0, 0.82, 0.5)
	m.emission_energy_multiplier = t * 0.62

## 雪天积雪接口（G3，供 weather 在同步雪量时调用）：s=0 无雪、1 积雪。
## 只驱动 snowpatch 积雪斑 alpha（贴在各区域视觉顶面上的不规则斑块，
## 解决旧整校覆盖层 y=0.10 低于路面/广场/跑道顶面被遮挡、雪只落在
## 基底的问题）；未调用时 alpha=0，行为与旧版一致。可逐帧调用做过渡。
static func set_snow_cover(s: float) -> void:
	_snow_cover = clampf(s, 0.0, 1.0)
	if _materials.has("snowpatch"):
		_apply_snow_cover(_materials["snowpatch"])

static func get_snow_cover() -> float:
	return _snow_cover

static func _apply_snow_cover(m: StandardMaterial3D) -> void:
	var c := m.albedo_color
	c.a = _snow_cover * 0.92
	m.albedo_color = c

static func _apply_wetness(kind: String, m: StandardMaterial3D) -> void:
	if kind == "puddle":
		# 水洼：干燥完全透明，湿透 alpha 0.82 露出低粗糙水面（见 _material）
		var c := m.albedo_color
		c.a = _wetness * 0.82
		m.albedo_color = c
		return
	var p: Dictionary = _KIND_PARAMS.get(kind, {})
	if not bool(p.get("wet", false)):
		return
	var dry_rough := float(p.get("rough", 0.9))
	var wet_rough := float(p.get("wet_rough", maxf(dry_rough * 0.32, 0.18)))
	m.roughness = lerpf(dry_rough, wet_rough, _wetness)
	var g := lerpf(1.0, float(p.get("wet_dark", 0.74)), _wetness) # 湿地面压暗（albedo 乘子，实例色不变）
	m.albedo_color = Color(g, g, g, 1.0)
	m.metallic_specular = lerpf(float(p.get("spec", 0.42)), minf(float(p.get("spec", 0.42)) + 0.26, 1.0), _wetness)

static func _material(kind: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color.WHITE
	if kind == "glass" or kind == "semiglass":
		# G2 半反射玻璃（样板推广）：亮底色乘逐窗实例色差、近镜面吃天空/
		# 反射探针；glass=夜晚亮窗子集（main 驱动自发光），semiglass=未亮窗，
		# 两批参数一致，白天无区别、夜晚只亮子集（控亮窗比例）。
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(0.80, 0.88, 0.94, 0.94)
		m.roughness = 0.06
		m.metallic = 0.80
		m.metallic_specular = 1.0
		return m
	if kind == "glow":
		m.roughness = 0.60
		m.metallic = 0.0
		m.emission_enabled = true
		m.emission = Color(1, 0.95, 0.85)
		m.emission_energy_multiplier = 0.85
		return m
	if kind == "puddle":
		# G3 水洼：深蓝灰水面、低粗糙吃天空/探针反射但不镜面（rough 0.12），
		# alpha 由 set_wetness 驱动（干燥 0 不可见）；实例色只做明暗微差。
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(0.32, 0.40, 0.48, 0.0)
		m.roughness = 0.12
		m.metallic = 0.0
		m.metallic_specular = 0.85
		m.render_priority = 2 # 画在地面与天气覆盖层之上，避免共面闪烁
		_apply_wetness(kind, m)
		return m
	if kind == "snowpatch":
		# G3 积雪斑：哑光微蓝白（不纯白防正午吹白），alpha 由 set_snow_cover
		# 驱动；ground 细节图乘实例色给出不均匀雪面，rough 高不反光。
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(0.93, 0.95, 0.98, 0.0)
		m.roughness = 0.62
		m.metallic = 0.0
		m.metallic_specular = 0.35
		m.albedo_texture = _TEX_GROUND
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3(0.35, 0.35, 0.35)
		m.texture_repeat = true
		m.render_priority = 2
		_apply_snow_cover(m)
		return m
	# 未知 kind 回退 box 参数，避免新调用方传错 kind 时材质全白无细节
	var p: Dictionary = _KIND_PARAMS.get(kind, _KIND_PARAMS["box"])
	m.roughness = float(p["rough"])
	m.metallic = float(p["metal"])
	m.metallic_specular = float(p["spec"])
	var tex := _tex(str(p["tex"]))
	if tex != null:
		m.albedo_texture = tex
		# 细节图同时作粗糙度图（R 通道，近白微变）：分缝/颗粒处粗糙度略低，
		# 与 albedo 明暗同源，不另占一张贴图（沿用既有做法）
		m.roughness_texture = tex
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		m.uv1_triplanar = true
		# G3 地面长薄板（道路 10×326m 等）实例缩放会把三平面纹理沿长边拉丝，
		# 地面 kind 改世界坐标三平面，颗粒/砖缝保持真实米制比例
		if bool(p.get("wet", false)):
			m.uv1_world_triplanar = true
		var sc := float(p["uv"])
		m.uv1_scale = Vector3(sc, sc, sc)
		m.texture_repeat = true # Godot4 为 bool 属性（FLAG_USE_TEXTURE_REPEAT）
		# 各向异性过滤减轻地面掠射角糊化（双渲染器支持）
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if bool(p.get("ao", false)) and tex != null:
		# G2 细节图兼作 AO 通道：瓷砖分缝/混凝土颗粒处压暗间接光（烘焙式遮蔽）
		m.ao_enabled = true
		m.ao_texture = tex
		m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		m.ao_light_affect = 0.25
	var ntex := _normal_tex(str(p["normal"]))
	if ntex != null:
		m.normal_enabled = true
		m.normal_texture = ntex
		m.normal_scale = float(p["nscale"])
	_apply_wetness(kind, m)
	return m

static func _mesh(kind: String) -> Mesh:
	match kind:
		"cyl", "flatcyl", "grasscyl", "trackcyl", "courtcyl", "metalcyl", "puddle", "snowpatch": # 圆盘类（椭圆靠实例缩放）
			var c := CylinderMesh.new()
			c.top_radius = 0.5
			c.bottom_radius = 0.5
			c.height = 1.0
			c.radial_segments = 14
			return c
		"sphere":
			var s := SphereMesh.new()
			s.radius = 0.5
			s.height = 1.0
			s.radial_segments = 10
			s.rings = 6
			return s
		_:
			var b := BoxMesh.new()
			b.size = Vector3.ONE
			return b

static func finalize() -> void:
	var total := 0
	var parts: Array[String] = []
	for kind in _batches.keys():
		var n: int = (_batches[kind]["t"] as Array).size()
		total += n
		parts.append("%s=%d" % [kind, n])
	# 阴影投射实例统计:glass/inbox/glow/地面类(_NO_SHADOW_KINDS)不投阴影
	var shadow_casters := 0
	for kind2 in _batches.keys():
		if kind2 not in _NO_SHADOW_KINDS:
			shadow_casters += (_batches[kind2]["t"] as Array).size()
	print("[WB] batches=", _batches.size(), " instances=", total, " (", ", ".join(parts),
		") labels=", _label_count, " collision_shapes=", _body.get_child_count(),
		" shadow_casters=", shadow_casters,
		" est_draw_calls=", _batches.size() + _label_count)
	for kind in _batches.keys():
		var data: Dictionary = _batches[kind]
		var transforms: Array = data["t"]
		var colors: Array = data["c"]
		if transforms.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _mesh(kind)
		mm.instance_count = transforms.size()
		for i in transforms.size():
			mm.set_instance_transform(i, transforms[i])
			mm.set_instance_color(i, colors[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Batch_" + kind
		mmi.multimesh = mm
		var mat := _material(kind)
		_materials[kind] = mat # 注册供 set_wetness 动态调整地面材质
		mmi.material_override = mat
		# glow(室内灯/屏幕)与地面类不投阴影:阴影图少画约 1/3 实例,画面不变
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if kind in _NO_SHADOW_KINDS else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_parent.add_child(mmi)
	_batches.clear()
