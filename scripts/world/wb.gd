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
## 新增可选 asphalt 路面 / paving 人行道铺装 / plaza 广场拼花 / metal 金属件
## （campus.gd 传 kind 后才产生批次，未用时零 draw call 增量）。
## 雨天湿地面接口：WB.set_wetness(0.0~1.0)，供 weather 在过渡中逐帧调用。

const _TEX_WALL: Texture2D = preload("res://assets/textures/wall_detail.png")
const _TEX_WALL_N: Texture2D = preload("res://assets/textures/wall_normal.png")
const _TEX_GROUND: Texture2D = preload("res://assets/textures/ground_detail.png")
const _TEX_GROUND_N: Texture2D = preload("res://assets/textures/ground_normal.png")
const _TEX_ASPHALT: Texture2D = preload("res://assets/textures/asphalt_detail.png")
const _TEX_PAVING: Texture2D = preload("res://assets/textures/paving_detail.png")
const _TEX_PLAZA: Texture2D = preload("res://assets/textures/plaza_detail.png")
const _TEX_ROOF: Texture2D = preload("res://assets/textures/roof_detail.png")
const _TEX_ROOF_N: Texture2D = preload("res://assets/textures/roof_normal.png")

## kind -> PBR 参数。tex/normal 为贴图键（""=无），uv 为三平面缩放（重复周期=1/uv 米），
## wet=true 的地面类受 set_wetness 影响。glass/glow 走 _material 内特殊分支。
const _KIND_PARAMS: Dictionary = {
	"box": {"rough": 0.92, "metal": 0.0, "spec": 0.38, "tex": "wall", "normal": "wall", "nscale": 0.45, "uv": 0.55},
	"inbox": {"rough": 0.95, "metal": 0.0, "spec": 0.30, "tex": "wall", "normal": "wall", "nscale": 0.25, "uv": 0.55},
	"cyl": {"rough": 0.56, "metal": 0.24, "spec": 0.60, "tex": "wall", "normal": "", "nscale": 0.0, "uv": 1.1},
	"sphere": {"rough": 0.82, "metal": 0.05, "spec": 0.45, "tex": "wall", "normal": "", "nscale": 0.0, "uv": 0.8},
	"roof": {"rough": 0.76, "metal": 0.08, "spec": 0.50, "tex": "roof", "normal": "roof", "nscale": 0.60, "uv": 0.22},
	"flat": {"rough": 0.90, "metal": 0.0, "spec": 0.42, "tex": "ground", "normal": "ground", "nscale": 0.40, "uv": 0.55, "wet": true},
	"flatcyl": {"rough": 0.86, "metal": 0.0, "spec": 0.45, "tex": "ground", "normal": "ground", "nscale": 0.40, "uv": 0.55, "wet": true},
	"asphalt": {"rough": 0.94, "metal": 0.0, "spec": 0.38, "tex": "asphalt", "normal": "ground", "nscale": 0.35, "uv": 0.40, "wet": true},
	"paving": {"rough": 0.88, "metal": 0.0, "spec": 0.42, "tex": "paving", "normal": "ground", "nscale": 0.45, "uv": 0.25, "wet": true},
	"plaza": {"rough": 0.84, "metal": 0.0, "spec": 0.48, "tex": "plaza", "normal": "ground", "nscale": 0.35, "uv": 0.125, "wet": true},
	"metal": {"rough": 0.34, "metal": 0.85, "spec": 0.80, "tex": "", "normal": "", "nscale": 0.0, "uv": 0.55},
}

static var _parent: Node3D
static var _body: StaticBody3D
static var _batches: Dictionary = {} # kind -> {"t": Array[Transform3D], "c": Array[Color]}
static var _shape_cache: Dictionary = {}
static var _font: SystemFont
## 置 true 时 box 批次改入 "inbox"（不投影），供室内生成用，避免 44k 室内实例进阴影图
static var no_shadow: bool = false
static var _label_count: int = 0 ## Label3D 数（每个约 1 draw call），finalize 时打印统计
static var _materials: Dictionary = {} ## kind -> StandardMaterial3D（finalize 后注册，供 set_wetness 动态调整）
static var _wetness: float = 0.0 ## 当前湿润度 0~1；finalize 前设置也会在建材质时生效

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
	_body = StaticBody3D.new()
	_body.name = "WorldCollision"
	parent.add_child(_body)

static func _add(kind: String, pos: Vector3, size: Vector3, color: Color, rot: Vector3, collide: bool) -> void:
	if no_shadow and kind == "box":
		kind = "inbox"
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
		"ground": return _TEX_GROUND
		"asphalt": return _TEX_ASPHALT
		"paving": return _TEX_PAVING
		"plaza": return _TEX_PLAZA
		"roof": return _TEX_ROOF
	return null

static func _normal_tex(key: String) -> Texture2D:
	match key:
		"wall": return _TEX_WALL_N
		"ground": return _TEX_GROUND_N
		"roof": return _TEX_ROOF_N
	return null

## 雨天湿地面接口（供 weather 调用）：w=0 干燥、1 湿透，超出范围自动钳制。
## 动态降低地面类 kind（flat/flatcyl/asphalt/paving/plaza）粗糙度并压暗、提镜面，
## 形成湿地面反光；只改已注册材质的标量属性，不新增 draw call，可逐帧调用做过渡。
## finalize 之前调用也安全：值被记住，建材质时应用。双渲染器均可用。
static func set_wetness(w: float) -> void:
	_wetness = clampf(w, 0.0, 1.0)
	for kind in _materials.keys():
		_apply_wetness(kind, _materials[kind])

static func get_wetness() -> float:
	return _wetness

static func _apply_wetness(kind: String, m: StandardMaterial3D) -> void:
	var p: Dictionary = _KIND_PARAMS.get(kind, {})
	if not bool(p.get("wet", false)):
		return
	var dry_rough := float(p.get("rough", 0.9))
	# 湿透粗糙度约为干燥的 1/3（下限 0.18 避免镜面过曝），配合探针/天空反射出水光
	m.roughness = lerpf(dry_rough, maxf(dry_rough * 0.32, 0.18), _wetness)
	var g := lerpf(1.0, 0.74, _wetness) # 湿地面压暗（albedo 乘子，实例色不变）
	m.albedo_color = Color(g, g, g, 1.0)
	m.metallic_specular = lerpf(float(p.get("spec", 0.42)), minf(float(p.get("spec", 0.42)) + 0.30, 1.0), _wetness)

static func _material(kind: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color.WHITE
	if kind == "glass":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# 深色铝合金窗感（航拍）：低透明度避免白墙透出变 pale；
		# G2 低粗糙+较高金属度吃天空/反射探针反射（G3 探针接入后更明显）
		m.albedo_color = Color(0.62, 0.72, 0.82, 0.86)
		m.roughness = 0.08
		m.metallic = 0.60
		m.metallic_specular = 0.90
		return m
	if kind == "glow":
		m.roughness = 0.60
		m.metallic = 0.0
		m.emission_enabled = true
		m.emission = Color(1, 0.95, 0.85)
		m.emission_energy_multiplier = 0.85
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
		var sc := float(p["uv"])
		m.uv1_scale = Vector3(sc, sc, sc)
		m.texture_repeat = true # Godot4 为 bool 属性（FLAG_USE_TEXTURE_REPEAT）
		# 各向异性过滤减轻地面掠射角糊化（双渲染器支持）
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var ntex := _normal_tex(str(p["normal"]))
	if ntex != null:
		m.normal_enabled = true
		m.normal_texture = ntex
		m.normal_scale = float(p["nscale"])
	_apply_wetness(kind, m)
	return m

static func _mesh(kind: String) -> Mesh:
	match kind:
		"cyl", "flatcyl":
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
	# v0.1.2 阴影投射实例统计:glass/inbox/glow/地面类(flat/flatcyl/asphalt/paving/plaza)不投阴影
	var shadow_casters := 0
	for kind2 in _batches.keys():
		if kind2 not in ["glass", "inbox", "glow", "flat", "flatcyl", "asphalt", "paving", "plaza"]:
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
		# v0.1.2 glow(室内灯/屏幕)与地面类不投阴影:阴影图少画约 1/3 实例,画面不变
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if kind in ["glass", "inbox", "glow", "flat", "flatcyl", "asphalt", "paving", "plaza"] else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_parent.add_child(mmi)
	_batches.clear()
