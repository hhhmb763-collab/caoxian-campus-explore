class_name NPC
extends Node3D
## 学生路人：沿巡逻点循环行走，平滑转身。无碰撞体（不挡玩家）。
## 外观优先 Kenney Mini Characters CC0 单个 GLB（male-f / female-e，见 LICENSES.md）：
## 自带 walk/idle 骨骼动画（7 骨骼、32 动画，只用 walk/idle 并设循环），
## 校服换色按骨骼分区重映射 body 网格 UV 到 colormap 色板格
## （躯干/袖/裤/鞋分别取白/红/蓝/黑格，头与手保留原贴图）。
## 模型朝向 +Z，yaw = atan2(dir.x, dir.z)；原高 male 0.67m / female 0.72m，
## 统一缩放 ×2.40 → 身高约 1.61~1.72m（脚底 y=0）。
## 注意该系列为大头 Q 版比例（头高约占身高一半），与玩家正常比例不同；
## 如需回退，把 USE_MODEL 置 false 即恢复原程序化低多边形学生
## （摆臂摆腿、每人约 11~12 个 MeshInstance3D）。模型加载失败也会自动回退。
## route 点 y 应为 0（地面），行走时 y 固定 0。

var _route: Array[Vector3] = []
var _speed: float = 1.2
var _phase: float = 0.0
var _target_idx: int = 0
var _anim: float = 0.0 # 距离驱动的步态相位（弧度）
var _built: bool = false

var _body: Node3D # 浮动/前倾层（程序化模式）
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D

# ---- 现成模型模式（Kenney Mini Characters） ----
const USE_MODEL := true
const MODEL_SCALE := 2.40
const MODEL_PATHS: Array[String] = [
	"res://assets/models/kenney-character-male-f.glb",
	"res://assets/models/kenney-character-female-e.glb",
]
static var _model_scenes: Array = [] # PackedScene 或 null，与 MODEL_PATHS 对应
static var _models_tried: bool = false
static var _uniform_meshes: Dictionary = {} # "模型下标_校服" -> 换色后的 body ArrayMesh
var _anim_player: AnimationPlayer
var _cur_anim: String = ""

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
	_anim_player = null
	_cur_anim = ""

	# 外观变体：由 phase 确定性派生，同一 phase 每次外观一致
	var variant: int = absi(int(round(_phase * 7.0))) % 12
	if USE_MODEL and _build_model(uniform, variant):
		return
	_build_procedural(uniform, variant)

func _build_procedural(uniform: int, variant: int) -> void:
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

## CR-34 显隐统一入口:隐藏停 AnimationPlayer(独立于脚本 _process 运行),
## 显示恢复当前动画。集成方按画质档位调此函数,不要只改 visible/set_process。
func set_active(active: bool) -> void:
	visible = active
	set_process(active)
	if _anim_player != null:
		if active:
			_anim_player.process_mode = Node.PROCESS_MODE_INHERIT
			var anim := _cur_anim if not _cur_anim.is_empty() else "walk"
			_cur_anim = ""
			_play_anim(anim)
		else:
			_anim_player.stop()
			_anim_player.process_mode = Node.PROCESS_MODE_DISABLED

func _notification(what: int) -> void:
	# CR-34 兜底:外部直接改 visible 时也停/恢复动画
	if what == NOTIFICATION_VISIBILITY_CHANGED and _anim_player != null:
		if visible:
			_anim_player.process_mode = Node.PROCESS_MODE_INHERIT
		else:
			_anim_player.stop()
			_anim_player.process_mode = Node.PROCESS_MODE_DISABLED

func _process(delta: float) -> void:
	if not _built or not visible:
		return # CR-34 隐藏不更新行走/姿态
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

## 模型模式切 walk/idle 动画；程序化模式走原摆臂摆腿姿态。
func _play_anim(anim_name: String) -> void:
	if _anim_player == null or _cur_anim == anim_name:
		return
	if not _anim_player.has_animation(anim_name):
		return
	_cur_anim = anim_name
	_anim_player.play(anim_name, 0.18)
	if anim_name == "walk":
		# 步频随移速缩放，避免滑步感；相位错开避免全体同步
		_anim_player.speed_scale = clampf(_speed / 1.25, 0.7, 1.4)
	else:
		_anim_player.speed_scale = 1.0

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
	if _anim_player != null:
		_play_anim("walk" if moving else "idle")
		return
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

# ---------------------------------------------------------------- 现成模型外观

static func _ensure_models() -> void:
	if _models_tried:
		return
	_models_tried = true
	for path in MODEL_PATHS:
		var scene: PackedScene = load(path)
		if scene == null:
			push_warning("NPC: 角色模型加载失败，回退程序化外观: " + path)
		_model_scenes.append(scene)

## 用 Kenney Mini Characters 模型建外观。variant 奇偶决定男女模型。
## 返回 false 表示模型不可用，调用方回退程序化。
func _build_model(uniform: int, variant: int) -> bool:
	_ensure_models()
	var model_idx: int = variant % MODEL_PATHS.size()
	var scene: PackedScene = _model_scenes[model_idx]
	if scene == null:
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "Model"
	inst.scale = Vector3.ONE * MODEL_SCALE
	add_child(inst)
	# 找 body 网格换校服色、找 AnimationPlayer 并把 walk/idle 设为循环
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.visibility_range_end = 120.0 # 远处路人整批剔除
			mi.visibility_range_end_margin = 15.0
			if n.name == "body-mesh":
				var recolored := _uniform_body_mesh(model_idx, uniform, mi.mesh)
				if recolored != null:
					mi.mesh = recolored
		if n is AnimationPlayer:
			_anim_player = n as AnimationPlayer
			for anim_name in ["walk", "idle"]:
				if _anim_player.has_animation(anim_name):
					_anim_player.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
		for c in n.get_children():
			stack.append(c)
	if _anim_player == null:
		# 无动画则模型不可用，拆掉回退程序化
		remove_child(inst)
		inst.queue_free()
		return false
	# 起始动画与相位错开（避免全体同步迈步）
	_cur_anim = ""
	_play_anim("walk" if _route.size() >= 2 and _speed > 0.01 else "idle")
	if _cur_anim == "walk" and _anim_player.has_animation("walk"):
		var walk_len: float = _anim_player.get_animation("walk").length
		if walk_len > 0.01:
			_anim_player.seek(fmod(absf(_phase), walk_len), true)
	return true

## colormap 色板格中心 UV（512 图、16×16 格）：白/红/蓝/藏青/黑
static func _palette_uv(cell_x: int, cell_y: int) -> Vector2:
	return Vector2((float(cell_x) + 0.5) / 16.0, (float(cell_y) + 0.5) / 16.0)

## 按骨骼分区把 body 网格 UV 重映射到校服色板格（结果按模型+校服缓存共享）。
## 骨骼序（GLB skin joints）：0 root / 1 leg-left / 2 leg-right / 3 torso /
## 4 arm-left / 5 arm-right / 6 head。头网格不换色（头发/脸保留），
## 手（|x|>0.325）与脖子（躯干 y>0.315）保留原肤色 UV。
static func _uniform_body_mesh(model_idx: int, uniform: int, src: Mesh) -> ArrayMesh:
	var cache_key := "%d_%d" % [model_idx, uniform]
	if _uniform_meshes.has(cache_key):
		return _uniform_meshes[cache_key]
	if src.get_surface_count() < 1:
		return null
	var arrays := src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if verts.is_empty() or uvs.size() != verts.size() or bones.size() < verts.size() * 4:
		return null
	# 校服配色（色板格）：[上衣, 袖子, 胸前条纹, 裤子, 鞋]
	var white := _palette_uv(14, 12)
	var red := _palette_uv(14, 8)
	var blue := _palette_uv(0, 4)
	var navy := _palette_uv(2, 12)
	var black := _palette_uv(6, 12)
	var scheme: Array = []
	match uniform:
		0: # 红白校服：白上衣 + 红袖/红条纹 + 藏青裤 + 白鞋
			scheme = [white, red, red, navy, white]
		1: # 蓝黑校服：蓝上衣/蓝袖 + 白条纹 + 黑裤 + 黑鞋
			scheme = [blue, blue, white, black, black]
		_: # 白上衣：白上衣/白袖 + 蓝条纹 + 蓝裤 + 白鞋
			scheme = [white, white, blue, blue, white]
	var new_uvs := PackedVector2Array()
	new_uvs.resize(uvs.size())
	for i in verts.size():
		# 主导骨骼（权重最大者）
		var bone: int = bones[i * 4]
		var best_w: float = weights[i * 4]
		for k in range(1, 4):
			if weights[i * 4 + k] > best_w:
				best_w = weights[i * 4 + k]
				bone = bones[i * 4 + k]
		var p: Vector3 = verts[i]
		var uv: Vector2 = uvs[i] # 默认保留原贴图（肤色/头发等）
		match bone:
			3: # torso
				if p.y <= 0.315:
					uv = scheme[2] if (p.z > 0.09 and p.y > 0.255 and p.y < 0.295) else scheme[0]
			4, 5: # arms：长袖到腕，手保留肤色
				if absf(p.x) <= 0.325:
					uv = scheme[1]
			1, 2: # legs：长裤 + 鞋
				uv = scheme[4] if p.y < 0.05 else scheme[3]
		new_uvs[i] = uv
	arrays[Mesh.ARRAY_TEX_UV] = new_uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(0, src.surface_get_material(0))
	_uniform_meshes[cache_key] = am
	return am
