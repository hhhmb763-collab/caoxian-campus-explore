class_name NPC
extends Node3D
## 低多边形学生路人：沿巡逻点循环行走，摆臂摆腿 + 上下浮动，平滑转身。
## 无碰撞体（不挡玩家）。网格/材质全实例共享缓存，每人约 11~12 个 MeshInstance3D。
## 模型朝向 +Z（鞋尖/胸前条纹在 +Z 侧），yaw = atan2(dir.x, dir.z)。
## 身高约 1.67m（脚底 y=0）。route 点 y 应为 0（地面），行走时 y 固定 0、浮动只作用于身体子节点。

var _route: Array[Vector3] = []
var _speed: float = 1.2
var _phase: float = 0.0
var _target_idx: int = 0
var _anim: float = 0.0 # 距离驱动的步态相位（弧度）
var _built: bool = false

var _body: Node3D # 浮动/前倾层
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D

# ---- 共享缓存（所有 NPC 共用，避免重复建网格/材质） ----
static var _box_mesh: BoxMesh
static var _sphere_mesh: SphereMesh
static var _mat_cache: Dictionary = {} # Color -> StandardMaterial3D

static func _shared_box() -> BoxMesh:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
	return _box_mesh

static func _shared_sphere() -> SphereMesh:
	if _sphere_mesh == null:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 10
		_sphere_mesh.rings = 6
	return _sphere_mesh

static func _mat(color: Color) -> StandardMaterial3D:
	if _mat_cache.has(color):
		return _mat_cache[color]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.88
	m.metallic = 0.0
	_mat_cache[color] = m
	return m

## route: Array[Vector3] 巡逻点（y=0），循环行走；uniform: 0=红白校服 1=蓝黑校服 2=白上衣；
## phase: 步态相位偏移（弧度），同时用于确定性地挑选肤色/发色/书包等外观变体。
func setup(route: Array, speed: float, uniform: int, phase: float) -> void:
	_route.clear()
	for p in route:
		var pt: Vector3 = p
		_route.append(Vector3(pt.x, 0.0, pt.z))
	_speed = maxf(speed, 0.0)
	_phase = phase
	_anim = 0.0
	_build(uniform)
	if _route.size() >= 1:
		position = _route[0]
		_target_idx = 1 % _route.size()
		if _route.size() >= 2:
			var dir: Vector3 = _route[_target_idx] - _route[0]
			if dir.length_squared() > 0.0001:
				rotation.y = atan2(dir.x, dir.z)

func _part(parent: Node3D, mesh: Mesh, pos: Vector3, size: Vector3, color: Color, shadow: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.scale = size
	mi.material_override = _mat(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _build(uniform: int) -> void:
	if _built:
		for child in get_children():
			remove_child(child)
			child.queue_free()
	_built = true

	# 外观变体：由 phase 确定性派生，同一 phase 每次外观一致
	var variant: int = absi(int(round(_phase * 7.0))) % 12
	var skins: Array[Color] = [Color.html("#f2c9a0"), Color.html("#e8b88a"), Color.html("#d9a06b")]
	var hairs: Array[Color] = [Color.html("#1c1a18"), Color.html("#2e2118"), Color.html("#17130f")]
	var skin: Color = skins[variant % skins.size()]
	var hair: Color = hairs[(variant / 3) % hairs.size()]

	var top: Color
	var sleeve: Color
	var accent: Color
	var pants: Color
	var shoes: Color
	match uniform:
		0: # 红白校服
			top = Color.html("#f4f2ee")
			sleeve = Color.html("#c62f2f")
			accent = Color.html("#c62f2f")
			pants = Color.html("#2b3350")
			shoes = Color.html("#f0f0f0")
		1: # 蓝黑校服
			top = Color.html("#2b5ea7")
			sleeve = Color.html("#22497f")
			accent = Color.html("#dfe9f5")
			pants = Color.html("#1e2126")
			shoes = Color.html("#2a2d33")
		_: # 白上衣
			top = Color.html("#f6f6f4")
			sleeve = Color.html("#e9e9e6")
			accent = Color.html("#2b5ea7")
			pants = Color.html("#3d5a80")
			shoes = Color.html("#e8e8e8")

	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var box := _shared_box()
	var sph := _shared_sphere()

	# 躯干 + 胸前条纹 + 拉链
	_part(_body, box, Vector3(0, 1.08, 0), Vector3(0.44, 0.56, 0.27), top, true)
	_part(_body, box, Vector3(0, 1.24, 0), Vector3(0.455, 0.09, 0.285), accent)
	_part(_body, box, Vector3(0, 1.06, 0.14), Vector3(0.035, 0.5, 0.012), accent)
	# 脖子 + 头 + 头发（球体压扁的发盖，略偏后）
	_part(_body, box, Vector3(0, 1.39, 0), Vector3(0.11, 0.09, 0.11), skin)
	_part(_body, sph, Vector3(0, 1.52, 0), Vector3(0.28, 0.30, 0.29), skin, true)
	_part(_body, sph, Vector3(0, 1.60, -0.025), Vector3(0.305, 0.20, 0.315), hair)
	if variant % 4 == 3: # 部分 NPC 长发：后背发片
		_part(_body, box, Vector3(0, 1.38, -0.145), Vector3(0.24, 0.42, 0.06), hair)
	# 书包（约 2/3 的学生背）
	if variant % 3 != 0:
		var pack_colors: Array[Color] = [Color.html("#274b73"), Color.html("#7a2020"), Color.html("#2e4f43"), Color.html("#4a4a52")]
		_part(_body, box, Vector3(0, 1.10, -0.205), Vector3(0.34, 0.44, 0.16), pack_colors[variant % pack_colors.size()])

	# 双臂（肩部为枢轴）
	_arm_l = _limb(Vector3(-0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	_arm_r = _limb(Vector3(0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	# 双腿（髋部为枢轴）+ 鞋
	_leg_l = _limb(Vector3(-0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)
	_leg_r = _limb(Vector3(0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)

## 肢体：枢轴 Node3D + 主段盒子 + 末端盒子（手/鞋）。is_arm 时末端为手（肤色小盒），否则为鞋（向前伸）。
func _limb(pivot: Vector3, size: Vector3, color: Color, end_color: Color, is_arm: bool) -> Node3D:
	var node := Node3D.new()
	node.position = pivot
	_body.add_child(node)
	var box := _shared_box()
	_part(node, box, Vector3(0, -size.y * 0.5, 0), size, color, not is_arm)
	if is_arm:
		_part(node, box, Vector3(0, -size.y - 0.045, 0), Vector3(0.10, 0.11, 0.11), end_color)
	else:
		_part(node, box, Vector3(0, -0.775, 0.045), Vector3(0.16, 0.09, 0.27), end_color)
	return node

var _paused: bool = false # 对话中暂停行走
var _face_target: Vector3 = Vector3.INF

## 对话互动：停下并转身面对目标点；resume 恢复行走
func pause_and_face(target: Vector3) -> void:
	_paused = true
	_face_target = target

func resume_walk() -> void:
	_paused = false
	_face_target = Vector3.INF

func _process(delta: float) -> void:
	if not _built:
		return
	if _paused:
		if _face_target != Vector3.INF:
			var d := _face_target - position
			d.y = 0.0
			if d.length() > 0.05:
				rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, delta * 8.0))
		_pose(delta, false)
		return
	var moving: bool = false
	if _route.size() >= 2 and _speed > 0.01:
		moving = _walk(delta)
	_pose(delta, moving)

## 朝当前目标点移动；到达则切下一点（循环）。返回本帧是否在移动。
func _walk(delta: float) -> bool:
	# 跳过与当前位置重合的目标点（防零长路段卡死），最多绕一圈
	var guard: int = 0
	while guard < _route.size():
		var to: Vector3 = _route[_target_idx] - position
		to.y = 0.0
		if to.length() > 0.02:
			break
		_target_idx = (_target_idx + 1) % _route.size()
		guard += 1
	if guard >= _route.size():
		return false

	var target: Vector3 = _route[_target_idx]
	var delta_pos: Vector3 = target - position
	delta_pos.y = 0.0
	var dist: float = delta_pos.length()
	var dir: Vector3 = delta_pos / dist

	# 平滑转身朝向移动方向
	var target_yaw: float = atan2(dir.x, dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, minf(1.0, delta * 7.0))

	var step: float = _speed * delta
	if step >= dist:
		position = Vector3(target.x, 0.0, target.z)
		_target_idx = (_target_idx + 1) % _route.size()
		_anim += dist * 3.4
	else:
		position += dir * step
		position.y = 0.0
		_anim += step * 3.4 # 步频与速度成正比，脚步不打滑感
	return true

func _pose(delta: float, moving: bool) -> void:
	if moving:
		var swing: float = sin(_anim + _phase)
		_leg_l.rotation.x = swing * 0.58
		_leg_r.rotation.x = -swing * 0.58
		_arm_l.rotation.x = -swing * 0.48
		_arm_r.rotation.x = swing * 0.48
		_arm_l.rotation.z = 0.07
		_arm_r.rotation.z = -0.07
		_body.position.y = absf(cos(_anim + _phase)) * 0.035
		_body.rotation.x = 0.045 # 轻微前倾
		_body.rotation.z = swing * 0.02
	else:
		# 站立：肢体回正 + 极轻微呼吸浮动
		var t: float = Time.get_ticks_msec() * 0.001
		var k: float = minf(1.0, delta * 6.0)
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.0, k)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.0, k)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.0, k)
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.0, k)
		_arm_l.rotation.z = 0.05
		_arm_r.rotation.z = -0.05
		_body.position.y = sin(t * 1.6 + _phase) * 0.006
		_body.rotation.x = 0.0
		_body.rotation.z = 0.0
