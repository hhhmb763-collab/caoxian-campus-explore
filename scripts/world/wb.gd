class_name WB
extends RefCounted
## World Builder: 整个静态校园用 MultiMesh 批处理渲染（几种材质 = 几个 draw call），
## 碰撞形状挂在同一个 StaticBody3D 下。1 单位 = 1 米。

static var _parent: Node3D
static var _body: StaticBody3D
static var _batches: Dictionary = {} # kind -> {"t": Array[Transform3D], "c": Array[Color]}
static var _shape_cache: Dictionary = {}
static var _font: SystemFont
## 置 true 时 box 批次改入 "inbox"（不投影），供室内生成用，避免 44k 室内实例进阴影图
static var no_shadow: bool = false
static var _label_count: int = 0 ## Label3D 数（每个约 1 draw call），finalize 时打印统计

static func system_font() -> SystemFont:
	if _font == null:
		_font = SystemFont.new()
		_font.font_names = PackedStringArray(["Noto Sans CJK SC", "Noto Sans SC", "PingFang SC", "Microsoft YaHei", "sans-serif"])
	return _font

static func begin(parent: Node3D) -> void:
	_parent = parent
	_batches.clear()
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

## 盒子。kind: "box" 不透明 / "glass" 玻璃 / "glow" 自发光 / "roof" 屋面 / "flat" 地面薄板(不投阴影)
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

static var _noise_tex: ImageTexture

## 程序化细节纹理：细噪声 + 铺装格线（灰度，乘顶点色），三平面映射避免拉伸
static func _detail_texture() -> ImageTexture:
	if _noise_tex != null:
		return _noise_tex
	var size := 256
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261222
	for y in size:
		for x in size:
			var n := rng.randf_range(-0.055, 0.055)
			var blotch := sin(x * 0.045) * cos(y * 0.038) * 0.028
			var v := clampf(0.965 + n + blotch, 0.82, 1.0)
			if x % 64 == 0 or y % 64 == 0:
				v *= 0.88 # 铺装/墙面分格线
			img.set_pixel(x, y, Color(v, v, v * 0.995))
	_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex

static func _material(kind: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color.WHITE
	m.roughness = 0.94
	m.metallic = 0.0
	if kind in ["box", "inbox", "cyl", "roof", "flat", "flatcyl"]:
		m.albedo_texture = _detail_texture()
		m.uv1_triplanar = true
		# 屋面分格更疏（瓦垄/板缝尺度），墙面细噪声
		var sc := 0.22 if kind == "roof" else 0.55
		m.uv1_scale = Vector3(sc, sc, sc)
		m.roughness_texture = _detail_texture()
		if kind == "roof":
			m.roughness = 0.82
	if kind == "glass":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# 深色铝合金窗感（航拍）：低透明度避免白墙透出变 pale，保留天空反光
		m.albedo_color = Color(0.62, 0.72, 0.82, 0.86)
		m.roughness = 0.16
		m.metallic = 0.45
	elif kind == "glow":
		m.emission_enabled = true
		m.emission = Color(1, 0.95, 0.85)
		m.emission_energy_multiplier = 0.85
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
	# v0.1.2 阴影投射实例统计:glass/inbox/glow/flat/flatcyl 不投阴影
	var shadow_casters := 0
	for kind2 in _batches.keys():
		if kind2 not in ["glass", "inbox", "glow", "flat", "flatcyl"]:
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
		mmi.material_override = _material(kind)
		# v0.1.2 glow(室内灯/屏幕)与 flat/flatcyl(地面薄板/圆盘)不投阴影:阴影图少画约 1/3 实例,画面不变
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if kind in ["glass", "inbox", "glow", "flat", "flatcyl"] else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_parent.add_child(mmi)
	_batches.clear()
