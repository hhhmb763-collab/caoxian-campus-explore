class_name EBike
extends CharacterBody3D
## 两轮小电车（电动自行车）：程序化建模，生成在玩家身旁，靠近点「驾驶」进入，
## 第三人称跟随视角（驾驶中右半屏拖动/鼠标拖动环绕相机，松手保持、
## 行驶中数秒后缓慢回正到车后；摇杆油门/刹车/转向多点触控互不干扰），
## 最高约 40km/h，倒车低速，倾斜转弯。骑手为 Kenney 模型 drive 坐姿。
## 接口：spawn_beside(player) 生成/移至身旁；start_driving(player)/stop_driving()；
## set_joystick(j)；toggle_light()；signal driving_changed(bool)。
## 驾驶与飞行互斥由集成方保证（驾驶中禁用飞行按钮）。HUD 按钮 M3 集成。
## 文件末尾内嵌类 SedanCar：停车场 Kenney 轿车逐辆可驾驶（v0.1.2）。

signal driving_changed(driving: bool)
signal spawn_failed(reason: String) ## CR-32 生成失败原因(全占/飞行中),集成方 toast

const MAX_SPEED := 11.1 # 40 km/h
const MAX_REVERSE := 3.0
# 碰撞胶囊：轴向沿车身 Z（前 -z 后 +z）。车模长约 1.94m（前轮前端 -0.93
# 至尾灯 +1.01）、宽约 0.64m（后视镜）；胶囊高 1.9 半径 0.34，
# 前后 ±0.95、左右 ±0.34、底面贴地（中心 y=半径）与车模吻合。
const CAPSULE_RADIUS := 0.34
const CAPSULE_HEIGHT := 1.9
const QUERY_LIFT := 0.03 ## CR-32 查询胶囊底部抬离地面(减小低障碍漏检,仍不命中地面 slab)

var driving: bool = false
var input_enabled: bool = true ## CR-05 模态打开时集成方关,键盘/摇杆油门转向全查
var _speed: float = 0.0
var _yaw: float = 0.0
var _player: Node3D
var _joystick: VirtualJoystick
var _visual: Node3D
var _wheel_f: MeshInstance3D
var _wheel_r: MeshInstance3D
var _camera: Camera3D
var _headlight: SpotLight3D
var _light_on: bool = false
var _spawned: bool = false
var _collision: CollisionShape3D
var _pending_spawn_player: Node3D ## 生成请求排队到 _physics_process 执行（物理独立线程）
var _pending_stop: bool = false ## 下车落点检查同样排队到物理 tick
# 驾驶环绕相机：相对车身的 yaw/pitch 偏移（弧度），拖动改、松手保持
var _cam_yaw_off: float = 0.0
var _cam_pitch: float = deg_to_rad(18.0) ## 相机仰角（在车后上方）
var _cam_idle: float = 0.0 ## 距上次拖动秒数，行驶中超时缓慢回正
var _cam_touch: int = -1
var _cam_mouse: bool = false
var _cam_snap: bool = true ## 上车首帧相机直达机位，不从旧位置滑过来
var _uniform: int = 0
# 第一人称驾驶（v0.1.2）：滑动转头限角，骑手隐藏只留双手/手臂防穿模
var _first_person: bool = false
var _head_yaw: float = 0.0 ## +右转头，限 ±66°
var _head_pitch: float = 0.0
var _steer_group: Node3D ## 车把组（把/仪表/后视镜/双手），随转向偏转
var _arms: Node3D
var _arm_mat: StandardMaterial3D
var _dash_label: Label3D
var _steer_visual: float = 0.0
var _rider_body: MeshInstance3D
var _rider_src_mesh: Mesh
var _rider_pack_mat: StandardMaterial3D
const CAM_DIST := 6.5
const CAM_PITCH_MIN := deg_to_rad(-5.0)
const CAM_PITCH_MAX := deg_to_rad(55.0)
const CAM_RECENTER_DELAY := 2.5
const CAM_SENSITIVITY := 0.005
var _stop_player_pos: Vector3 ## 请求下车时玩家位置（识别传送后下车，勿把玩家拽回）

static var _box_mesh: BoxMesh
static var _cyl_mesh: CylinderMesh
static var _sphere_mesh: SphereMesh
static var _mat_cache: Dictionary = {}

static func _mat(c: Color) -> StandardMaterial3D:
	var key := c.to_html()
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.6
		_mat_cache[key] = m
	return _mat_cache[key]

static func _ensure_meshes() -> void:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 0.5
		_cyl_mesh.bottom_radius = 0.5
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 16

func _part(parent: Node3D, pos: Vector3, size: Vector3, color: Color, rot: Vector3 = Vector3.ZERO, cyl: bool = false) -> MeshInstance3D:
	_ensure_meshes()
	var mi := MeshInstance3D.new()
	mi.mesh = _cyl_mesh if cyl else _box_mesh
	mi.material_override = _mat(color)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
	parent.add_child(mi)
	return mi

## 球体部件（手/旋钮等），size 为直径三轴。
func _ball(parent: Node3D, pos: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	if _sphere_mesh == null:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 16
		_sphere_mesh.rings = 10
	var mi := MeshInstance3D.new()
	mi.mesh = _sphere_mesh
	mi.material_override = _mat(color)
	mi.position = pos
	mi.scale = size
	parent.add_child(mi)
	return mi

## 两点间圆柱（手臂/连杆），radius 为半径。
func _limb(parent: Node3D, a: Vector3, b: Vector3, radius: float,
		color: Color, mat: Material = null) -> MeshInstance3D:
	_ensure_meshes()
	var mi := MeshInstance3D.new()
	mi.mesh = _cyl_mesh
	mi.material_override = mat if mat != null else _mat(color)
	var dir := b - a
	mi.position = (a + b) * 0.5
	mi.basis = Basis(Quaternion(Vector3.UP, dir.normalized()))
	mi.scale = Vector3(radius * 2.0, dir.length(), radius * 2.0)
	parent.add_child(mi)
	return mi

func _ready() -> void:
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(50.0)
	_build_model()
	_collision = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = CAPSULE_RADIUS
	cap.height = CAPSULE_HEIGHT
	_collision.shape = cap
	# CapsuleShape3D 默认轴向沿 Y；绕 X 旋转 90° 使轴向沿车身 Z
	_collision.rotation.x = PI / 2.0
	_collision.position.y = CAPSULE_RADIUS # 底面贴地，静止时车轮不陷地
	_collision.disabled = true # 未生成前禁用碰撞，杜绝校园中心隐形障碍
	add_child(_collision)
	_camera = Camera3D.new()
	_camera.fov = 65.0
	_camera.far = 420.0 # CR-33 默认与画质中档一致,集成方 set_camera_far 统一读设置
	add_child(_camera)
	visible = false
	# 物理回调常开：未生成时只处理排队的生成/下车请求，不做移动
	set_physics_process(true)

func _build_model() -> void:
	_visual = Node3D.new()
	add_child(_visual)
	var body_colors := [Color.html("#f2f2f2"), Color.html("#23262b"), Color.html("#2b5ea7"), Color.html("#c62f2f")]
	var body: Color = body_colors[randi() % body_colors.size()]
	var dark := Color.html("#1c1e22")
	var chrome := Color.html("#c8ccd2")
	# 车轮（前 -z，后 +z；车头朝 -z 与玩家朝向约定一致）
	_wheel_f = _part(_visual, Vector3(0, 0.31, -0.62), Vector3(0.11, 0.62, 0.62), dark, Vector3(0, 0, PI / 2), true)
	_wheel_r = _part(_visual, Vector3(0, 0.31, 0.58), Vector3(0.11, 0.62, 0.62), dark, Vector3(0, 0, PI / 2), true)
	_part(_visual, Vector3(0, 0.31, -0.62), Vector3(0.14, 0.2, 0.2), chrome, Vector3(0, 0, PI / 2), true)
	_part(_visual, Vector3(0, 0.31, 0.58), Vector3(0.14, 0.24, 0.24), chrome, Vector3(0, 0, PI / 2), true)
	# 前叉 + 前挡泥板 + 车头罩 + 车灯
	_part(_visual, Vector3(0, 0.72, -0.58), Vector3(0.07, 0.85, 0.07), chrome, Vector3(deg_to_rad(14), 0, 0))
	_part(_visual, Vector3(0, 0.66, -0.62), Vector3(0.2, 0.05, 0.55), body)
	_part(_visual, Vector3(0, 0.98, -0.52), Vector3(0.34, 0.42, 0.22), body, Vector3(deg_to_rad(10), 0, 0))
	_part(_visual, Vector3(0, 1.02, -0.65), Vector3(0.2, 0.16, 0.06), Color.html("#fff3b0"))
	# 车把组（绕转向柱偏转，第三/第一人称都可见）：横把+握把+后视镜
	# （镜面朝骑手）+仪表盘（数字速度）+双手握把/手臂（驾驶时显示）。
	_steer_group = Node3D.new()
	_steer_group.position = Vector3(0, 1.16, -0.46)
	_visual.add_child(_steer_group)
	_part(_steer_group, Vector3(0, 0.02, 0), Vector3(0.58, 0.045, 0.045), dark)
	_part(_steer_group, Vector3(0, -0.06, 0.01), Vector3(0.07, 0.16, 0.07), chrome)
	for lr in [-1.0, 1.0]:
		# 握把（橡胶套）+ 刹车拉杆
		_part(_steer_group, Vector3(lr * 0.26, 0.02, 0), Vector3(0.16, 0.055, 0.055),
				Color.html("#26282c"), Vector3(0, 0, PI / 2), true)
		_part(_steer_group, Vector3(lr * 0.24, 0.0, -0.07), Vector3(0.16, 0.015, 0.03),
				chrome, Vector3(0, lr * deg_to_rad(18), 0))
		# 后视镜：支杆+镜壳+镜面（朝骑手 +z，浅蓝反光感）
		_part(_steer_group, Vector3(lr * 0.3, 0.16, 0), Vector3(0.025, 0.26, 0.025), chrome)
		_part(_steer_group, Vector3(lr * 0.33, 0.31, 0), Vector3(0.17, 0.12, 0.03), dark)
		_part(_steer_group, Vector3(lr * 0.33, 0.31, 0.018), Vector3(0.145, 0.095, 0.008),
				Color.html("#bfe0f0"))
	# 仪表盘：壳体+自发光屏+数字速度（Label3D 朝骑手）
	_part(_steer_group, Vector3(0, 0.09, -0.045), Vector3(0.3, 0.17, 0.05), dark,
			Vector3(deg_to_rad(-18), 0, 0))
	var screen_mat := StandardMaterial3D.new()
	screen_mat.albedo_color = Color.html("#0a2e35")
	screen_mat.emission_enabled = true
	screen_mat.emission = Color.html("#19d3c5")
	screen_mat.emission_energy_multiplier = 0.55
	var screen := _part(_steer_group, Vector3(0, 0.098, -0.018),
			Vector3(0.25, 0.125, 0.012), dark, Vector3(deg_to_rad(-18), 0, 0))
	screen.material_override = screen_mat
	_dash_label = Label3D.new()
	_dash_label.text = "0 km/h"
	_dash_label.font = WB.system_font()
	_dash_label.font_size = 56
	_dash_label.pixel_size = 0.0016
	_dash_label.modulate = Color(0.75, 1.0, 0.98)
	_dash_label.outline_size = 6
	_dash_label.outline_modulate = Color(0, 0.15, 0.16, 0.9)
	_dash_label.position = Vector3(0, 0.1, -0.008)
	_dash_label.rotation.x = deg_to_rad(-18)
	_steer_group.add_child(_dash_label)
	for lr in [-1.0, 1.0]: # 仪表两侧转向指示灯
		_part(_steer_group, Vector3(lr * 0.19, 0.05, -0.02), Vector3(0.035, 0.035, 0.02),
				Color.html("#f2a81d"))
	# 双手+手臂：手握握把、前臂向后下到肘部；第一人称只留这组，
	# 第三人称与骑手模型叠加成握把手，不穿车把。
	_arms = Node3D.new()
	_arms.visible = false
	_steer_group.add_child(_arms)
	_arm_mat = StandardMaterial3D.new()
	_arm_mat.albedo_color = Color.html("#c62f2f")
	_arm_mat.roughness = 0.8
	for lr in [-1.0, 1.0]:
		_ball(_arms, Vector3(lr * 0.26, 0.025, 0.01), Vector3(0.1, 0.085, 0.13),
				Color.html("#f0c8a0"))
		_limb(_arms, Vector3(lr * 0.26, 0.02, 0.05), Vector3(lr * 0.35, -0.3, 0.48),
				0.045, Color.WHITE, _arm_mat)
	# 脚踏板 + 车身主体 + 座椅 + 后备箱
	_part(_visual, Vector3(0, 0.3, -0.05), Vector3(0.4, 0.07, 0.62), dark)
	_part(_visual, Vector3(0, 0.52, 0.32), Vector3(0.42, 0.5, 0.72), body)
	_part(_visual, Vector3(0, 0.86, 0.3), Vector3(0.4, 0.14, 0.78), dark)
	_part(_visual, Vector3(0, 0.98, 0.78), Vector3(0.42, 0.34, 0.4), body)
	_part(_visual, Vector3(0, 0.72, 0.98), Vector3(0.24, 0.1, 0.05), Color.html("#d92b2b"))
	# 骑手（驾驶时显示）：Kenney 模型 drive 坐姿 + 校服换色 + 书包/帽子，
	# 与主角同一人；模型不可用回退盒子人形（下肢前倾搭脚踏，不穿车身）。
	_rider = Node3D.new()
	_refresh_rider_visibility()
	_visual.add_child(_rider)
	if not _build_rider_model():
		_part(_rider, Vector3(0, 1.28, 0.28), Vector3(0.42, 0.62, 0.26), Color.html("#2b4a8c"), Vector3(deg_to_rad(8), 0, 0))
		_part(_rider, Vector3(0, 1.78, 0.22), Vector3(0.26, 0.3, 0.26), Color.html("#f0c8a0"))
		_part(_rider, Vector3(0, 1.92, 0.24), Vector3(0.28, 0.12, 0.28), dark)
		for lr in [-1.0, 1.0]:
			_part(_rider, Vector3(lr * 0.28, 1.32, -0.05), Vector3(0.11, 0.55, 0.11), Color.html("#2b4a8c"), Vector3(deg_to_rad(48), 0, lr * deg_to_rad(10)))
			_part(_rider, Vector3(lr * 0.2, 0.72, 0.12), Vector3(0.14, 0.55, 0.14), Color.html("#23262b"), Vector3(deg_to_rad(-38), 0, 0))
	# 车灯光源
	_headlight = SpotLight3D.new()
	_headlight.position = Vector3(0, 1.02, -0.68)
	_headlight.rotation_degrees = Vector3(-8, 0, 0) # CR-10 车头朝-Z,SpotLight 沿-Z 发光,去掉 Y180 不再朝后
	_headlight.spot_range = 26.0
	_headlight.spot_angle = 32.0
	_headlight.light_energy = 2.2
	_headlight.visible = false
	_visual.add_child(_headlight)

var _rider: Node3D

func set_joystick(j: VirtualJoystick) -> void:
	_joystick = j

## CR-05 模态开关:关时驾驶输入归零(车靠阻力滑停,不响应键盘/摇杆)
func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if not enabled:
		_cam_touch = -1
		_cam_mouse = false

## CR-33 相机可视距离统一读画质设置(与玩家相机同一数值)
func set_camera_far(far_m: float) -> void:
	if _camera != null:
		_camera.far = far_m

## 校服换装同步骑手（集成方与 Player.set_uniform 同调）。
func set_uniform(uniform: int) -> void:
	_uniform = clampi(uniform, 0, 1)
	if _rider_body != null and _rider_src_mesh != null:
		var recolored := Player.uniform_body_mesh(_uniform, _rider_src_mesh)
		if recolored != null:
			_rider_body.mesh = recolored
	if _arm_mat != null:
		_arm_mat.albedo_color = Color.html("#c62f2f") if _uniform == 0 \
				else Color.html("#23262b")
	if _rider_pack_mat != null:
		_rider_pack_mat.albedo_color = Color.html("#e07b24") if _uniform == 0 \
				else Color.html("#1f8a70")

## Kenney 骑手：drive 动画为坐姿握把，模型面朝 +Z 转到车头 -Z；
## 根节点抬到座椅面附近，脚搭脚踏板（y≈0.3）不穿车身主体。
func _build_rider_model() -> bool:
	var scene: PackedScene = load(Player.AVATAR_MODEL)
	if scene == null:
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "RiderModel"
	inst.scale = Vector3.ONE * Player.AVATAR_SCALE
	inst.rotation.y = PI
	inst.position = Vector3(0, 0.42, 0.34)
	_rider.add_child(inst)
	var anim: AnimationPlayer = null
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.name == "body-mesh":
			_rider_body = n as MeshInstance3D
			_rider_src_mesh = _rider_body.mesh
		if n is AnimationPlayer:
			anim = n as AnimationPlayer
		for c in n.get_children():
			stack.append(c)
	if anim == null or not anim.has_animation("drive"):
		_rider.remove_child(inst)
		inst.queue_free()
		_rider_body = null
		_rider_src_mesh = null
		return false
	anim.get_animation("drive").loop_mode = Animation.LOOP_LINEAR
	anim.play("drive")
	# 书包 + 帽子（与主角一致，背朝 +Z、帽檐朝车头 -Z）
	_rider_pack_mat = StandardMaterial3D.new()
	_rider_pack_mat.albedo_color = Color.html("#e07b24")
	_rider_pack_mat.roughness = 0.8
	var pack := MeshInstance3D.new()
	var pack_mesh := BoxMesh.new()
	pack_mesh.size = Vector3(0.62, 0.66, 0.24)
	pack.mesh = pack_mesh
	pack.material_override = _rider_pack_mat
	pack.position = Vector3(0, 1.18, 0.82)
	pack.rotation.x = deg_to_rad(10)
	_rider.add_child(pack)
	var cap_mat := StandardMaterial3D.new()
	cap_mat.albedo_color = Color.html("#173a6e")
	cap_mat.roughness = 0.8
	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.52
	cap_mesh.bottom_radius = 0.58
	cap_mesh.height = 0.14
	cap_mesh.radial_segments = 14
	cap.mesh = cap_mesh
	cap.material_override = cap_mat
	cap.position = Vector3(0, 1.98, 0.34)
	_rider.add_child(cap)
	var brim := MeshInstance3D.new()
	var brim_mesh := BoxMesh.new()
	brim_mesh.size = Vector3(0.62, 0.04, 0.34)
	brim.mesh = brim_mesh
	brim.material_override = cap_mat
	brim.position = Vector3(0, 1.92, -0.24)
	_rider.add_child(brim)
	set_uniform(_uniform)
	return true

## 第一/第三人称驾驶切换（集成方视角按钮调，上车继承步行人称状态）。
## 第一人称：相机在骑手眼位看车把/仪表/后视镜/双手，骑手模型隐藏防穿模，
## 滑动转头限角；切回第三人称恢复环绕相机（偏移清零回正车后）。
func set_first_person(on: bool) -> void:
	_first_person = on
	_head_yaw = 0.0
	_head_pitch = 0.0
	if not on:
		_cam_yaw_off = 0.0
		_cam_pitch = deg_to_rad(18.0)
		_cam_snap = true
	_refresh_rider_visibility()

func is_first_person() -> bool:
	return _first_person

func _refresh_rider_visibility() -> void:
	if _rider != null:
		_rider.visible = driving and not _first_person
	if _arms != null:
		_arms.visible = driving

## 当前环绕相机偏移（自测/诊断用）：[yaw_off, pitch] 弧度。
func camera_offset() -> Vector2:
	return Vector2(_cam_yaw_off, _cam_pitch)

func _rotate_cam(delta_px: Vector2) -> void:
	if _first_person: # 转头看左右/上下，限角防扭头穿模
		_head_yaw = clampf(_head_yaw + delta_px.x * 0.0045,
				deg_to_rad(-66), deg_to_rad(66))
		_head_pitch = clampf(_head_pitch - delta_px.y * 0.0045,
				deg_to_rad(-32), deg_to_rad(30))
		_cam_idle = 0.0
		return
	_cam_yaw_off = wrapf(_cam_yaw_off - delta_px.x * CAM_SENSITIVITY, -PI, PI)
	_cam_pitch = clampf(_cam_pitch + delta_px.y * CAM_SENSITIVITY,
			CAM_PITCH_MIN, CAM_PITCH_MAX)
	_cam_idle = 0.0

## 驾驶中转视角：右半屏触摸拖动（左半屏留摇杆，多点触控按 index 隔离，
## 摇杆/按钮由 GUI 先消费）+ 鼠标左键拖动。非驾驶/模态时不响应。
func _unhandled_input(event: InputEvent) -> void:
	if not driving or not input_enabled:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			var vp_w: float = get_viewport().get_visible_rect().size.x
			if _cam_touch == -1 and touch.position.x > vp_w * 0.5:
				_cam_touch = touch.index
				_cam_mouse = false
		elif touch.index == _cam_touch:
			_cam_touch = -1
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _cam_touch:
			_rotate_cam(drag.relative)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if mb.button_index == MOUSE_BUTTON_LEFT and _cam_touch == -1:
			_cam_mouse = mb.pressed
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _cam_mouse and _cam_touch == -1 \
				and motion.device != InputEvent.DEVICE_ID_EMULATION:
			_rotate_cam(motion.relative)

## 在玩家身旁空地生成；已有则移至身旁。
## 物理独立线程（run_on_separate_thread）下 direct_space_state 只能在
## _physics_process 内访问，故此处只排队，下一物理 tick 真正生成。
func spawn_beside(player: Node3D) -> void:
	_pending_spawn_player = player

func _do_spawn_beside(player: Node3D) -> void:
	if driving or player == null or not is_instance_valid(player):
		return
	if bool(player.get("flying")):
		spawn_failed.emit("飞行中不能生成电车,请先落地") # CR-32 飞行禁止空中生成
		return
	var yaw: float = player.rotation.y
	var basis_yaw := Basis(Vector3.UP, yaw)
	# 8 方向 × 3 圈半径逐个检查；fallback 同样检查，绝不无检查硬塞
	var dirs: Array[Vector3] = [
		basis_yaw.x, -basis_yaw.x, -basis_yaw.z, basis_yaw.z,
		(basis_yaw.x - basis_yaw.z).normalized(),
		(-basis_yaw.x - basis_yaw.z).normalized(),
		(basis_yaw.x + basis_yaw.z).normalized(),
		(-basis_yaw.x + basis_yaw.z).normalized(),
	]
	for dist in [2.4, 3.4, 4.4]:
		for dir in dirs:
			var flat := Vector3(dir.x, 0, dir.z).normalized()
			var pos: Vector3 = player.global_position + flat * dist
			# CR-32 落点向下射线贴地:站基座/台阶生成不再悬空坠落,无地面(校外虚空)跳过该点
			var ground_y := _ground_y(pos, player)
			if ground_y == INF:
				continue
			pos.y = ground_y
			if _capsule_free(pos, yaw, CAPSULE_RADIUS, CAPSULE_HEIGHT,
					true, [player]):
				_yaw = yaw
				rotation.y = _yaw
				global_position = pos + Vector3(0, 0.05, 0)
				velocity = Vector3.ZERO
				_speed = 0.0
				visible = true
				_spawned = true
				_collision.set_deferred("disabled", false)
				reset_physics_interpolation() # 瞬移防插值拉丝
				return
	# CR-32 周围全被占:保持原状不硬塞进建筑/墙体,并发信号让集成方 toast
	spawn_failed.emit("周围没有空地,挪开一点再点「电车」")

## CR-32 向下射线找地面高度(排除电车与玩家);无命中返回 INF。
## 从玩家脚底上方 1.5m 起射,避免命中头顶屋顶/阳台;向下 40m 覆盖基座高差。
func _ground_y(pos: Vector3, player: Node3D) -> float:
	var query := PhysicsRayQueryParameters3D.create(
			Vector3(pos.x, pos.y + 1.5, pos.z), Vector3(pos.x, pos.y - 40.0, pos.z))
	query.collision_mask = 1
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var exclude: Array[RID] = [get_rid()]
	if player is CollisionObject3D:
		exclude.append((player as CollisionObject3D).get_rid())
	query.exclude = exclude
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return INF
	return float((hit["position"] as Vector3).y)

## 胶囊在 pos（脚底/车底位置）处是否无障碍。查询胶囊底部抬高 QUERY_LIFT
## 不命中地面；排除自身与 extra 中的碰撞体。仅可在 _physics_process 调用。
func _capsule_free(pos: Vector3, yaw: float, radius: float, height: float,
		axis_z: bool, extra_exclude: Array) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	query.shape = cap
	# axis_z：电车胶囊绕 X 90° 轴向沿 Z，中心高=半径；否则玩家胶囊轴向
	# 沿 Y，中心高=height/2。两者底部均抬高 QUERY_LIFT 不命中地面。
	var basis := Basis(Vector3.UP, yaw)
	var center_y: float
	if axis_z:
		basis = basis * Basis(Vector3.RIGHT, PI / 2.0)
		center_y = radius + QUERY_LIFT
	else:
		center_y = height * 0.5 + QUERY_LIFT
	query.transform = Transform3D(basis, pos + Vector3(0, center_y, 0))
	query.collision_mask = 1
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var exclude: Array[RID] = [get_rid()]
	for node in extra_exclude:
		if node is CollisionObject3D:
			exclude.append((node as CollisionObject3D).get_rid())
	query.exclude = exclude
	return get_world_3d().direct_space_state.intersect_shape(query, 4).is_empty()

func is_spawned() -> bool:
	return _spawned

func speed_kmh() -> float:
	return absf(_speed) * 3.6

func distance_to_player(player: Node3D) -> float:
	return global_position.distance_to(player.global_position) if _spawned else INF

## 开关某节点全部 CollisionShape3D（驾驶中玩家隐形障碍修复）
func _set_collision_enabled(node: Node, enabled: bool) -> void:
	for child in node.get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", not enabled)

func start_driving(player: Node3D) -> bool:
	# CR-31 不只靠按钮可见性:自身查距离/飞行/模态
	if driving or not _spawned or not input_enabled:
		return false
	if player == null or bool(player.get("flying")):
		return false
	if global_position.distance_to(player.global_position) > 3.5:
		return false
	driving = true
	_player = player
	player.visible = false
	player.set_physics_process(false)
	_set_collision_enabled(player, false) # 上车点不留隐形玩家胶囊
	if player.has_method("release_input_state"):
		player.call("release_input_state")
	_refresh_rider_visibility()
	_cam_yaw_off = 0.0
	_cam_pitch = deg_to_rad(18.0)
	_cam_idle = 0.0
	_cam_touch = -1
	_cam_mouse = false
	_cam_snap = true
	_camera.make_current()
	driving_changed.emit(true)
	return true

## 下车：落点检查需访问物理空间，排队到下一物理 tick 执行（约 1/60s）。
func stop_driving() -> void:
	if not driving or _pending_stop:
		return
	_pending_stop = true
	_stop_player_pos = _player.global_position if _player != null else global_position

## CR-31 传送前显式取消 pending 下车并立即脱离驾驶:恢复玩家可见/物理/碰撞/相机,
## 不做下车落点放置(位置由传送决定),杜绝下一 tick 把玩家拽回电车出口的竞态。
func detach_for_teleport() -> void:
	_pending_stop = false
	if not driving:
		return
	driving = false
	_speed = 0.0
	velocity = Vector3.ZERO
	_refresh_rider_visibility()
	if _player != null and is_instance_valid(_player):
		_player.visible = true
		_player.set_physics_process(true)
		_set_collision_enabled(_player, true)
		if _player.get("camera") != null:
			(_player.get("camera") as Camera3D).make_current()
		_player = null
	driving_changed.emit(false)

func _do_stop_driving() -> void:
	driving = false
	_speed = 0.0
	velocity = Vector3.ZERO
	_refresh_rider_visibility()
	if _player != null and is_instance_valid(_player):
		# 传送流程会先 stop_driving 再把玩家 setup 到目的地：
		# 玩家位置已远离请求时位置则只恢复状态，不把玩家拽回电车旁。
		var teleported: bool = _player.global_position.distance_to(
				_stop_player_pos) > 3.0
		if not teleported:
			_player.global_position = _find_exit_pos()
			# CR-08 走 Player.set_yaw_deg 同步内部 _yaw(电车 rotation.y=_yaw,
			# 玩家 rotation.y=-yaw_rad,故 yaw_deg=-rad_to_deg(_yaw)),禁直写 rotation.y
			if _player.has_method("set_yaw_deg"):
				_player.call("set_yaw_deg", -rad_to_deg(_yaw))
			else:
				_player.rotation.y = _yaw
			_player.reset_physics_interpolation()
		_player.visible = true
		_player.set_physics_process(true)
		_set_collision_enabled(_player, true)
		if _player.get("camera") != null:
			(_player.get("camera") as Camera3D).make_current()
		_player = null
	driving_changed.emit(false)

## 下车落点：左右/前后 1.05m 与 1.6m 两圈逐个查玩家胶囊（底抬离地面、
## 排除玩家与电车自身）；全被占则退到右侧上方 1.0m 落下（move_and_slide
## 会把玩家挤出重叠），总好过恢复碰撞时嵌在墙里。
func _find_exit_pos() -> Vector3:
	var basis_yaw := Basis(Vector3.UP, _yaw)
	var dirs: Array[Vector3] = [basis_yaw.x, -basis_yaw.x,
			basis_yaw.z, -basis_yaw.z]
	for dist in [1.05, 1.6]:
		for dir in dirs:
			var flat := Vector3(dir.x, 0, dir.z).normalized()
			var pos: Vector3 = global_position + flat * dist
			pos.y = global_position.y + 0.05
			# 玩家胶囊 r0.35 h1.7（与 player.gd 常量一致）
			if _capsule_free(pos, _yaw, 0.35, 1.7, false, [_player]):
				return pos
	var side := basis_yaw.x
	return global_position + Vector3(side.x, 1.0, side.z)

func toggle_light() -> bool:
	_light_on = not _light_on
	_headlight.visible = _light_on
	return _light_on

func _physics_process(delta: float) -> void:
	# 先处理排队请求（物理空间访问只在此回调内，符合独立线程要求）；
	# 下车先于生成，传送流程 stop->setup->spawn 顺序不乱。
	if _pending_stop:
		_pending_stop = false
		_do_stop_driving()
	if _pending_spawn_player != null:
		var spawn_player := _pending_spawn_player
		_pending_spawn_player = null
		_do_spawn_beside(spawn_player)
	if not _spawned:
		return
	var throttle := 0.0
	var steer := 0.0
	if driving and input_enabled: # CR-05 模态打开时键盘 WASD 不驱动电车
		if _joystick != null:
			throttle = -_joystick.value.y
			steer = _joystick.value.x
		if Input.is_physical_key_pressed(KEY_W):
			throttle += 1.0
		if Input.is_physical_key_pressed(KEY_S):
			throttle -= 1.0
		if Input.is_physical_key_pressed(KEY_A):
			steer -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			steer += 1.0
		throttle = clampf(throttle, -1.0, 1.0)
		steer = clampf(steer, -1.0, 1.0)
	# 加速/刹车/滑行阻力
	if throttle > 0.05:
		_speed = minf(MAX_SPEED, _speed + 5.5 * throttle * delta)
	elif throttle < -0.05:
		if _speed > 0.3:
			_speed = maxf(0.0, _speed + 9.0 * throttle * delta) # 刹车
		else:
			_speed = maxf(-MAX_REVERSE, _speed + 3.0 * throttle * delta) # 倒车
	else:
		_speed = move_toward(_speed, 0.0, 1.6 * delta)
	# 转向：速度越快转角越小，倒车反向
	var turn_rate := steer * clampf(absf(_speed) * 0.16, 0.0, 1.15) * signf(_speed if _speed != 0.0 else 1.0)
	_yaw -= turn_rate * delta
	rotation.y = _yaw
	var forward := -global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	velocity.x = forward.x * _speed
	velocity.z = forward.z * _speed
	velocity.y = velocity.y - 20.0 * delta if not is_on_floor() else -1.0
	var pre_speed := _speed
	move_and_slide()
	if get_slide_collision_count() > 0 and absf(_speed) > 0.5:
		# 撞墙/建筑/树木：减速停下，不穿墙
		var actual := Vector2(velocity.x, velocity.z).length()
		if actual < absf(pre_speed) * 0.45:
			_speed = move_toward(_speed, 0.0, 14.0 * delta)
	# 车身倾斜 + 轮子转动
	_visual.rotation.z = lerpf(_visual.rotation.z, -steer * clampf(absf(_speed) / MAX_SPEED, 0.0, 1.0) * 0.42, delta * 6.0)
	var spin := _speed / 0.31 * delta
	_wheel_f.rotation.x += spin
	_wheel_r.rotation.x += spin
	# 车把组随转向偏转（右转把向右，绕 Y 负转）+ 仪表数字速度
	_steer_visual = lerpf(_steer_visual, steer * 0.35, delta * 8.0)
	if _steer_group != null:
		_steer_group.rotation.y = -_steer_visual
	if _dash_label != null and driving:
		_dash_label.text = "%d km/h" % int(round(speed_kmh()))
	# CR-09 驾驶中每物理帧同步玩家本体到电车(碰撞已禁用):
	# 天气/打卡/地点/对话/小地图读玩家坐标即电车坐标,不再冻结在上车点
	if driving and _player != null and is_instance_valid(_player):
		_player.global_position = global_position
	# 第三人称环绕跟随相机：机位 = 枢轴 + 车后方向按拖动 yaw/pitch 偏移
	# 环绕（旧版每帧硬重置车后且无拖动入口，驾驶中滑不动视角）；
	# 松手保持，行驶中 2.5s 无拖动后缓慢回正。射线防穿墙同 CR-33。
	if driving and _first_person:
		# 眼位在座椅上方（visual 坐标含倾斜），看车把/仪表/后视镜/双手；
		# 转头限角由 _rotate_cam 钳制，车身倾斜带一点 roll 增加骑行感。
		var eye := _visual.global_transform * Vector3(0, 1.72, 0.32)
		_camera.global_transform = Transform3D(
				Basis.from_euler(Vector3(-0.15 + _head_pitch,
						_yaw - _head_yaw, _visual.rotation.z * 0.65)), eye)
	elif driving:
		_cam_idle += delta
		if _cam_touch == -1 and not _cam_mouse \
				and _cam_idle > CAM_RECENTER_DELAY and absf(_speed) > 1.0:
			_cam_yaw_off = move_toward(_cam_yaw_off, 0.0, delta * 0.35)
			_cam_pitch = move_toward(_cam_pitch, deg_to_rad(18.0), delta * 0.2)
		var pivot := global_position + Vector3(0, 1.55, 0)
		var back := Basis(Vector3.UP, _cam_yaw_off) * (-forward)
		var cam_dir := (back * cos(_cam_pitch) \
				+ Vector3.UP * sin(_cam_pitch)).normalized()
		var cam_pos := pivot + cam_dir * CAM_DIST
		var to_cam := cam_pos - pivot
		var query := PhysicsRayQueryParameters3D.create(pivot, cam_pos)
		query.collision_mask = 1
		query.collide_with_bodies = true
		query.collide_with_areas = false
		var exclude: Array[RID] = [get_rid()]
		if _player is CollisionObject3D:
			exclude.append((_player as CollisionObject3D).get_rid())
		query.exclude = exclude
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var hit_pos: Vector3 = hit["position"]
			var dist := pivot.distance_to(hit_pos)
			cam_pos = pivot + to_cam.normalized() * maxf(dist - 0.35, 1.2)
		if _cam_snap or _camera.global_position == Vector3.ZERO:
			_camera.global_position = cam_pos
			_cam_snap = false
		else:
			# 帧率无关平滑（120 档不比 60 档更跟手/更抖）
			_camera.global_position = _camera.global_position.lerp(cam_pos,
					1.0 - exp(-8.0 * delta))
		_camera.look_at(pivot + forward * 1.5, Vector3.UP)

## 停车场轿车（v0.1.2）：Kenney sedan 原地逐辆可驾驶，不召唤。
## 每辆独立实例：开走后车位空着，下车停在原地。接口与 EBike 对齐：
## setup(pos,yaw_deg,tint)/start_driving(player)/stop_driving()/
## detach_for_teleport()/set_joystick(j)/set_input_enabled(b)/
## set_camera_far(m)/distance_to_player(p)/speed_kmh()；
## signal driving_changed(bool)。油门/刹车/倒车/转向与电车同手感，
## 前轮随转向偏转、四轮随速度滚动，第三人称环绕相机可拖动。
class SedanCar:
	extends CharacterBody3D
	signal driving_changed(driving: bool)

	const MAX_SPEED := 16.7 # 60 km/h
	const MAX_REVERSE := 5.0
	const WHEEL_RADIUS := 0.54
	const CAM_DIST := 9.5
	const CAM_PITCH_MIN := deg_to_rad(-5.0)
	const CAM_PITCH_MAX := deg_to_rad(55.0)
	const CAM_RECENTER_DELAY := 2.5
	const CAM_SENSITIVITY := 0.005

	var driving: bool = false
	var input_enabled: bool = true
	var _speed: float = 0.0
	var _yaw: float = 0.0
	var _steer: float = 0.0 ## 当前前轮转角（弧度，+右转）
	var _player: Node3D
	var _joystick: VirtualJoystick
	var _camera: Camera3D
	var _front_pivots: Array[Node3D] = []
	var _wheels: Array[Node3D] = []
	var _pending_stop: bool = false
	var _cam_yaw_off: float = 0.0
	var _cam_pitch: float = deg_to_rad(17.0)
	var _cam_idle: float = 0.0
	var _cam_touch: int = -1
	var _cam_mouse: bool = false
	var _cam_snap: bool = true
	# 第一人称车内（v0.1.2）：程序化内饰，Kenney 车体实心无内饰，
	# 相机在车内时车体背面剔除透视，内饰壳体框住视野；第三人称
	# 内饰藏在实心车体内不可见。驾驶位在 +x 侧（模型左前轮同侧）。
	var _first_person: bool = false
	var _head_yaw: float = 0.0
	var _head_pitch: float = 0.0
	var _wheel_spin: Node3D ## 方向盘转动层（随转向）
	var _body_meshes: Array[MeshInstance3D] = [] ## 车体外壳（FP 隐藏）
	var _needle: Node3D ## 速度表指针枢轴
	var _dash_label: Label3D
	var _imeshes: Array = [] ## [box, cyl, sphere] 内饰共享网格
	var _imats: Dictionary = {}

	## pos 为地面碰撞面坐标（y=0）；模型内部抬高 0.16 对齐停车场面层。
	## yaw_deg：0 时车头朝 +z（模型 wheel-front 在 +z），180 朝北。
	func setup(pos: Vector3, yaw_deg: float, tint: Color) -> void:
		position = pos
		_yaw = deg_to_rad(yaw_deg)
		rotation.y = _yaw
		floor_snap_length = 0.3
		floor_max_angle = deg_to_rad(50.0)
		var scene: PackedScene = load("res://assets/models/kenney-sedan.glb")
		if scene != null:
			var model: Node3D = scene.instantiate()
			model.name = "SedanModel"
			model.scale = Vector3.ONE * 1.8 # 长约 4.6m
			model.position.y = 0.16
			add_child(model)
			_collect_wheels(model)
			_apply_tint(model, tint)
			var stack: Array[Node] = [model]
			while not stack.is_empty():
				var n: Node = stack.pop_back()
				if n is MeshInstance3D and str(n.name) == "body":
					_body_meshes.append(n as MeshInstance3D)
				for c in n.get_children():
					stack.append(c)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.1, 1.45, 4.5)
		cs.shape = box
		cs.position.y = 0.78
		add_child(cs)
		_build_interior()
		_camera = Camera3D.new()
		_camera.fov = 68.0
		_camera.near = 0.05
		_camera.far = 420.0
		add_child(_camera)
		set_physics_process(true)

	func _imat(c: Color, emission: float = 0.0) -> StandardMaterial3D:
		var key := c.to_html() + str(emission)
		if not _imats.has(key):
			var m := StandardMaterial3D.new()
			m.albedo_color = c
			m.roughness = 0.75
			if emission > 0.0:
				m.emission_enabled = true
				m.emission = c
				m.emission_energy_multiplier = emission
			if c.a < 1.0:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			_imats[key] = m
		return _imats[key]

	## kind: 0 盒 / 1 圆柱(轴Y) / 2 球，size 为整体尺寸。
	func _ipart(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
			rot: Vector3 = Vector3.ZERO, kind: int = 0,
			emission: float = 0.0) -> MeshInstance3D:
		if _imeshes.is_empty():
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.5
			cyl.bottom_radius = 0.5
			cyl.height = 1.0
			cyl.radial_segments = 20
			var sph := SphereMesh.new()
			sph.radius = 0.5
			sph.height = 1.0
			sph.radial_segments = 16
			sph.rings = 10
			_imeshes = [box, cyl, sph]
		var mi := MeshInstance3D.new()
		mi.mesh = _imeshes[kind]
		mi.material_override = _imat(color, emission)
		mi.position = pos
		mi.scale = size
		mi.rotation = rot
		parent.add_child(mi)
		return mi

	## 程序化内饰（车头 +z、驾驶位 +x）：仪表台/方向盘/速度表/中控屏/
	## 座椅/挡风玻璃/A柱/后视镜/车门内衬/顶棚。全部收在车体包络内
	## （x±1.35、y<2.45、z±2.25），第三人称不穿模、仅侧镜外探。
	func _build_interior() -> void:
		var root := Node3D.new()
		root.name = "Interior"
		add_child(root)
		var dash_c := Color.html("#22252b")
		var trim_c := Color.html("#343943")
		var seat_c := Color.html("#3a4a63")
		var dark := Color.html("#14161a")
		# 地板 + 中央通道 + 档杆
		_ipart(root, Vector3(0, 0.52, -0.1), Vector3(2.3, 0.1, 3.7), Color.html("#26282e"))
		_ipart(root, Vector3(0, 0.78, 0.2), Vector3(0.5, 0.36, 1.5), trim_c)
		_ipart(root, Vector3(0, 1.02, 0.42), Vector3(0.05, 0.3, 0.05),
				Color.html("#c8ccd2"), Vector3(deg_to_rad(14), 0, 0), 1)
		_ipart(root, Vector3(0, 1.18, 0.38), Vector3(0.11, 0.11, 0.11), dark,
				Vector3.ZERO, 2)
		# 仪表台 + 台面
		_ipart(root, Vector3(0, 1.16, 1.0), Vector3(2.3, 0.44, 0.55), dash_c)
		_ipart(root, Vector3(0, 1.42, 0.95), Vector3(2.3, 0.1, 0.72), trim_c,
				Vector3(deg_to_rad(-6), 0, 0))
		# 仪表盘（驾驶位正前方）：罩+表盘面+双表圈+指针+数字速度
		_ipart(root, Vector3(0.55, 1.4, 0.8), Vector3(0.9, 0.3, 0.4), dash_c)
		_ipart(root, Vector3(0.55, 1.33, 0.62), Vector3(0.82, 0.36, 0.04), dark)
		for gx in [0.36, 0.74]:
			_ipart(root, Vector3(gx, 1.34, 0.6), Vector3(0.3, 0.03, 0.3),
					Color.html("#e8ecf2"), Vector3(PI / 2, 0, 0), 1)
			_ipart(root, Vector3(gx, 1.34, 0.585), Vector3(0.24, 0.035, 0.24),
					Color.html("#1a2030"), Vector3(PI / 2, 0, 0), 1)
		_needle = Node3D.new()
		_needle.position = Vector3(0.36, 1.34, 0.56)
		root.add_child(_needle)
		_ipart(_needle, Vector3(0, 0.085, 0), Vector3(0.022, 0.19, 0.012),
				Color.html("#e83a2f"), Vector3.ZERO, 0, 0.6)
		_ipart(root, Vector3(0.74, 1.4, 0.56), Vector3(0.02, 0.12, 0.012),
				Color.html("#f2c230"), Vector3(0, 0, deg_to_rad(35)))
		_dash_label = Label3D.new()
		_dash_label.text = "0 km/h"
		_dash_label.font = WB.system_font()
		_dash_label.font_size = 64
		_dash_label.pixel_size = 0.0018
		_dash_label.modulate = Color(0.7, 0.95, 1.0)
		_dash_label.position = Vector3(0.55, 1.52, 0.58)
		_dash_label.rotation.y = PI # 朝驾驶员（-z 侧）
		root.add_child(_dash_label)
		# 中控屏（自发光）+ 出风口 + 按键排
		_ipart(root, Vector3(-0.08, 1.36, 0.74), Vector3(0.62, 0.4, 0.05), dark)
		_ipart(root, Vector3(-0.08, 1.36, 0.71), Vector3(0.54, 0.32, 0.02),
				Color.html("#155e75"), Vector3.ZERO, 0, 0.8)
		for vx in [-0.85, 0.05, 1.0]:
			_ipart(root, Vector3(vx, 1.28, 0.71), Vector3(0.3, 0.09, 0.03),
					Color.html("#101216"))
		for i in 5:
			_ipart(root, Vector3(-0.32 + float(i) * 0.12, 1.08, 0.71),
					Vector3(0.08, 0.05, 0.02), Color.html("#4a5160"))
		# 方向盘：转向柱 + 倾斜枢轴 + 转动层（圈/辐条/喇叭盖/双手）
		_ipart(root, Vector3(0.55, 1.18, 0.66), Vector3(0.09, 0.42, 0.09),
				dark, Vector3(deg_to_rad(62), 0, 0), 1)
		var wheel_pivot := Node3D.new()
		wheel_pivot.position = Vector3(0.55, 1.3, 0.44)
		wheel_pivot.rotation.x = deg_to_rad(-16)
		root.add_child(wheel_pivot)
		_wheel_spin = Node3D.new()
		wheel_pivot.add_child(_wheel_spin)
		var torus := TorusMesh.new()
		torus.inner_radius = 0.185
		torus.outer_radius = 0.225
		torus.rings = 24
		torus.ring_segments = 10
		var rim := MeshInstance3D.new()
		rim.mesh = torus
		rim.material_override = _imat(Color.html("#1c1e24"))
		_wheel_spin.add_child(rim)
		_ipart(_wheel_spin, Vector3(0, -0.02, 0.01), Vector3(0.4, 0.055, 0.04), trim_c)
		_ipart(_wheel_spin, Vector3(0, -0.13, 0.01), Vector3(0.055, 0.24, 0.04), trim_c)
		_ipart(_wheel_spin, Vector3(0, 0, -0.02), Vector3(0.17, 0.13, 0.07), dash_c)
		for lr in [-1.0, 1.0]: # 双手握盘 9/3 点，随盘转动
			_ipart(_wheel_spin, Vector3(lr * 0.205, 0.01, -0.01),
					Vector3(0.09, 0.11, 0.09), Color.html("#f0c8a0"),
					Vector3.ZERO, 2)
		# 前排座椅（驾驶/副驾）+ 后排长椅
		for sx in [0.55, -0.55]:
			_ipart(root, Vector3(sx, 0.72, -0.18), Vector3(0.64, 0.18, 0.66), seat_c)
			_ipart(root, Vector3(sx, 1.14, -0.52), Vector3(0.64, 0.88, 0.17),
					seat_c, Vector3(deg_to_rad(10), 0, 0))
			_ipart(root, Vector3(sx, 1.72, -0.6), Vector3(0.36, 0.24, 0.14), seat_c)
		_ipart(root, Vector3(0, 0.74, -1.38), Vector3(2.0, 0.2, 0.62), seat_c)
		_ipart(root, Vector3(0, 1.16, -1.72), Vector3(2.0, 0.85, 0.17), seat_c,
				Vector3(deg_to_rad(10), 0, 0))
		for hx in [-0.6, 0.0, 0.6]:
			_ipart(root, Vector3(hx, 1.72, -1.8), Vector3(0.36, 0.22, 0.13), seat_c)
		# 车门内衬 + 窗框下沿 + B柱 + 门把手/扶手（两侧）
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.16, 0.98, -0.1), Vector3(0.09, 0.85, 3.5), trim_c)
			_ipart(root, Vector3(lr * 1.16, 1.44, -0.1), Vector3(0.1, 0.09, 3.5), dash_c)
			_ipart(root, Vector3(lr * 1.16, 1.82, -0.62), Vector3(0.1, 0.85, 0.15), trim_c)
			_ipart(root, Vector3(lr * 1.1, 1.06, -0.15), Vector3(0.08, 0.07, 0.9), dash_c)
			_ipart(root, Vector3(lr * 1.1, 1.3, 0.35), Vector3(0.05, 0.05, 0.3),
					Color.html("#c8ccd2"))
			# 侧窗玻璃（淡蓝透明）
			_ipart(root, Vector3(lr * 1.17, 1.86, -0.1), Vector3(0.02, 0.78, 3.3),
					Color(0.62, 0.8, 0.92, 0.16))
		# A柱（斜）+ C柱 + 顶棚 + 前横梁 + 遮阳板
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.1, 1.88, 0.88), Vector3(0.11, 1.2, 0.15),
					trim_c, Vector3(deg_to_rad(-32), 0, 0))
			_ipart(root, Vector3(lr * 1.12, 1.88, -1.72), Vector3(0.12, 1.05, 0.3),
					trim_c, Vector3(deg_to_rad(24), 0, 0))
			_ipart(root, Vector3(lr * 0.55, 2.18, 0.92), Vector3(0.72, 0.03, 0.3),
					Color.html("#9aa0aa"), Vector3(deg_to_rad(-18), 0, 0))
		_ipart(root, Vector3(0, 2.34, -0.35), Vector3(2.3, 0.09, 3.1),
				Color.html("#8b9099"))
		_ipart(root, Vector3(0, 2.26, 1.08), Vector3(2.3, 0.16, 0.18), trim_c)
		# 挡风玻璃（斜面淡蓝透明）+ 后窗
		_ipart(root, Vector3(0, 1.9, 1.06), Vector3(2.18, 1.12, 0.02),
				Color(0.62, 0.8, 0.92, 0.14), Vector3(deg_to_rad(-32), 0, 0))
		_ipart(root, Vector3(0, 1.9, -1.88), Vector3(2.1, 0.95, 0.02),
				Color(0.62, 0.8, 0.92, 0.14), Vector3(deg_to_rad(26), 0, 0))
		# 车内后视镜（镜面朝驾驶员）+ 两侧外后视镜（探出车体，TP 可见）
		_ipart(root, Vector3(0, 2.08, 0.98), Vector3(0.66, 0.22, 0.05), dark)
		_ipart(root, Vector3(0, 2.08, 0.945), Vector3(0.6, 0.17, 0.012),
				Color.html("#bfe0f0"))
		_ipart(root, Vector3(0, 2.24, 1.02), Vector3(0.05, 0.16, 0.05), dark)
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.32, 1.42, 0.82), Vector3(0.3, 0.06, 0.08), dark)
			_ipart(root, Vector3(lr * 1.5, 1.48, 0.82), Vector3(0.36, 0.24, 0.07), dark)
			_ipart(root, Vector3(lr * 1.5, 1.48, 0.775), Vector3(0.31, 0.19, 0.012),
					Color.html("#bfe0f0"))

	## 找四个车轮节点并套转向枢轴：枢轴转 Y（前轮转向），轮子转 X（滚动）。
	func _collect_wheels(model: Node3D) -> void:
		var found: Array[Node3D] = []
		var stack: Array[Node] = [model]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is Node3D and str(n.name).begins_with("wheel-"):
				found.append(n as Node3D)
			for c in n.get_children():
				stack.append(c)
		for wheel in found:
			var parent := wheel.get_parent() as Node3D
			var pivot := Node3D.new()
			pivot.name = wheel.name + "_pivot"
			pivot.position = wheel.position
			parent.add_child(pivot)
			wheel.reparent(pivot)
			wheel.position = Vector3.ZERO
			_wheels.append(wheel)
			if str(wheel.name).contains("front"):
				_front_pivots.append(pivot)

	## 车身换色：复制材质后 albedo 乘 tint（保留 colormap 贴图明暗）。
	func _apply_tint(model: Node3D, tint: Color) -> void:
		if tint == Color.WHITE:
			return
		var stack: Array[Node] = [model]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is MeshInstance3D and str(n.name) == "body":
				var mi := n as MeshInstance3D
				var mat := mi.get_surface_override_material(0)
				if mat == null and mi.mesh != null:
					mat = mi.mesh.surface_get_material(0)
				if mat is StandardMaterial3D:
					var dup := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					dup.albedo_color = tint
					mi.set_surface_override_material(0, dup)
			for c in n.get_children():
				stack.append(c)

	func set_joystick(j: VirtualJoystick) -> void:
		_joystick = j

	func set_input_enabled(enabled: bool) -> void:
		input_enabled = enabled
		if not enabled:
			_cam_touch = -1
			_cam_mouse = false

	func set_camera_far(far_m: float) -> void:
		if _camera != null:
			_camera.far = far_m

	func distance_to_player(player: Node3D) -> float:
		return global_position.distance_to(player.global_position)

	func speed_kmh() -> float:
		return absf(_speed) * 3.6

	## 第一/第三人称驾驶切换（上车继承步行人称，集成方视角按钮调）。
	## 第一人称车内眼位看方向盘/仪表/中控/后视镜，滑动转头限角；
	## 切回第三人称恢复环绕相机。主角模型驾驶中本就隐藏，无穿模。
	func set_first_person(on: bool) -> void:
		_first_person = on
		_head_yaw = 0.0
		_head_pitch = 0.0
		if not on:
			_cam_yaw_off = 0.0
			_cam_pitch = deg_to_rad(17.0)
			_cam_snap = true
		_refresh_body_visibility()

	## Kenney 车体材质双面：第一人称在车内会看到实心内壁，故驾驶 FP
	## 时隐藏车体外壳（内饰壳体+侧镜+车轮保留），其余情况恢复。
	func _refresh_body_visibility() -> void:
		for mi in _body_meshes:
			mi.visible = not (driving and _first_person)

	func is_first_person() -> bool:
		return _first_person

	func _set_collision_enabled(node: Node, enabled: bool) -> void:
		for child in node.get_children():
			if child is CollisionShape3D:
				(child as CollisionShape3D).set_deferred("disabled", not enabled)

	func start_driving(player: Node3D) -> bool:
		if driving or not input_enabled or player == null:
			return false
		if bool(player.get("flying")):
			return false
		if distance_to_player(player) > 3.8:
			return false
		driving = true
		_refresh_body_visibility()
		_player = player
		player.visible = false
		player.set_physics_process(false)
		_set_collision_enabled(player, false)
		if player.has_method("release_input_state"):
			player.call("release_input_state")
		_cam_yaw_off = 0.0
		_cam_pitch = deg_to_rad(17.0)
		_cam_idle = 0.0
		_cam_touch = -1
		_cam_mouse = false
		_cam_snap = true
		_camera.make_current()
		driving_changed.emit(true)
		return true

	func stop_driving() -> void:
		if driving and not _pending_stop:
			_pending_stop = true

	## 传送/复位脱离：车留在原地停稳，玩家位置由传送决定。
	func detach_for_teleport() -> void:
		_pending_stop = false
		if not driving:
			return
		driving = false
		_refresh_body_visibility()
		_speed = 0.0
		velocity = Vector3.ZERO
		if _player != null and is_instance_valid(_player):
			_player.visible = true
			_player.set_physics_process(true)
			_set_collision_enabled(_player, true)
			if _player.get("camera") != null:
				(_player.get("camera") as Camera3D).make_current()
			_player = null
		driving_changed.emit(false)

	func _do_stop_driving() -> void:
		driving = false
		_refresh_body_visibility()
		_speed = 0.0
		velocity = Vector3.ZERO
		if _player != null and is_instance_valid(_player):
			_player.global_position = _find_exit_pos()
			if _player.has_method("set_yaw_deg"):
				_player.call("set_yaw_deg", 180.0 - rad_to_deg(_yaw))
			_player.reset_physics_interpolation()
			_player.visible = true
			_player.set_physics_process(true)
			_set_collision_enabled(_player, true)
			if _player.get("camera") != null:
				(_player.get("camera") as Camera3D).make_current()
			_player = null
		driving_changed.emit(false)

	## 下车落点：车身左右优先（驾驶位侧），再前后，逐个查玩家胶囊。
	func _find_exit_pos() -> Vector3:
		var basis_yaw := Basis(Vector3.UP, _yaw)
		var candidates: Array[Vector3] = [
			basis_yaw.x * 1.9, -basis_yaw.x * 1.9,
			basis_yaw.x * 2.7, -basis_yaw.x * 2.7,
			basis_yaw.z * 3.1, -basis_yaw.z * 3.1,
		]
		for offset in candidates:
			var pos: Vector3 = global_position + Vector3(offset.x, 0.05, offset.z)
			if _capsule_free(pos):
				return pos
		var side := basis_yaw.x
		return global_position + Vector3(side.x * 1.9, 1.0, side.z * 1.9)

	func _capsule_free(pos: Vector3) -> bool:
		var query := PhysicsShapeQueryParameters3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.35
		cap.height = 1.7
		query.shape = cap
		query.transform = Transform3D(Basis.IDENTITY, pos + Vector3(0, 0.88, 0))
		query.collision_mask = 1
		query.collide_with_bodies = true
		query.collide_with_areas = false
		var exclude: Array[RID] = [get_rid()]
		if _player is CollisionObject3D:
			exclude.append((_player as CollisionObject3D).get_rid())
		query.exclude = exclude
		return get_world_3d().direct_space_state.intersect_shape(query, 4).is_empty()

	func _rotate_cam(delta_px: Vector2) -> void:
		if _first_person: # 车内转头看左右/后视镜，限角
			_head_yaw = clampf(_head_yaw + delta_px.x * 0.0045,
					deg_to_rad(-72), deg_to_rad(72))
			_head_pitch = clampf(_head_pitch - delta_px.y * 0.0045,
					deg_to_rad(-34), deg_to_rad(30))
			_cam_idle = 0.0
			return
		_cam_yaw_off = wrapf(_cam_yaw_off - delta_px.x * CAM_SENSITIVITY, -PI, PI)
		_cam_pitch = clampf(_cam_pitch + delta_px.y * CAM_SENSITIVITY,
				CAM_PITCH_MIN, CAM_PITCH_MAX)
		_cam_idle = 0.0

	func _unhandled_input(event: InputEvent) -> void:
		if not driving or not input_enabled:
			return
		if event is InputEventScreenTouch:
			var touch := event as InputEventScreenTouch
			if touch.pressed:
				var vp_w: float = get_viewport().get_visible_rect().size.x
				if _cam_touch == -1 and touch.position.x > vp_w * 0.5:
					_cam_touch = touch.index
					_cam_mouse = false
			elif touch.index == _cam_touch:
				_cam_touch = -1
		elif event is InputEventScreenDrag:
			var drag := event as InputEventScreenDrag
			if drag.index == _cam_touch:
				_rotate_cam(drag.relative)
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.device == InputEvent.DEVICE_ID_EMULATION:
				return
			if mb.button_index == MOUSE_BUTTON_LEFT and _cam_touch == -1:
				_cam_mouse = mb.pressed
		elif event is InputEventMouseMotion:
			var motion := event as InputEventMouseMotion
			if _cam_mouse and _cam_touch == -1 \
					and motion.device != InputEvent.DEVICE_ID_EMULATION:
				_rotate_cam(motion.relative)

	func _physics_process(delta: float) -> void:
		if _pending_stop:
			_pending_stop = false
			_do_stop_driving()
		var throttle := 0.0
		var steer_in := 0.0
		if driving and input_enabled:
			if _joystick != null:
				throttle = -_joystick.value.y
				steer_in = _joystick.value.x
			if Input.is_physical_key_pressed(KEY_W):
				throttle += 1.0
			if Input.is_physical_key_pressed(KEY_S):
				throttle -= 1.0
			if Input.is_physical_key_pressed(KEY_A):
				steer_in -= 1.0
			if Input.is_physical_key_pressed(KEY_D):
				steer_in += 1.0
			throttle = clampf(throttle, -1.0, 1.0)
			steer_in = clampf(steer_in, -1.0, 1.0)
		# 油门/刹车/倒车/滑行（与电车同逻辑，参数按汽车）
		if throttle > 0.05:
			_speed = minf(MAX_SPEED, _speed + 7.0 * throttle * delta)
		elif throttle < -0.05:
			if _speed > 0.3:
				_speed = maxf(0.0, _speed + 12.0 * throttle * delta)
			else:
				_speed = maxf(-MAX_REVERSE, _speed + 4.5 * throttle * delta)
		else:
			_speed = move_toward(_speed, 0.0, 2.2 * delta)
		# 转向：前轮转角随速度收小，横摆率 = v/轴距 * tan(转角)
		var max_steer := lerpf(0.55, 0.16, clampf(absf(_speed) / MAX_SPEED, 0.0, 1.0))
		_steer = move_toward(_steer, steer_in * max_steer, delta * 2.6)
		if absf(_speed) > 0.05:
			_yaw -= _speed / 2.38 * tan(_steer) * delta
		rotation.y = _yaw
		var forward := Basis(Vector3.UP, _yaw).z # 模型车头 +z
		velocity.x = forward.x * _speed
		velocity.z = forward.z * _speed
		velocity.y = velocity.y - 20.0 * delta if not is_on_floor() else -1.0
		var pre_speed := _speed
		move_and_slide()
		if get_slide_collision_count() > 0 and absf(_speed) > 0.5:
			var actual := Vector2(velocity.x, velocity.z).length()
			if actual < absf(pre_speed) * 0.45:
				_speed = move_toward(_speed, 0.0, 18.0 * delta)
		# 车轮：前轮偏转（右转时轮面朝右 = 绕 Y 负转）+ 四轮滚动
		for pivot in _front_pivots:
			pivot.rotation.y = -_steer
		var spin := _speed / WHEEL_RADIUS * delta
		for wheel in _wheels:
			wheel.rotation.x += spin
		# 方向盘随转向转动（右转顺时针，驾驶员视角）+ 速度表指针/数字
		if _wheel_spin != null:
			_wheel_spin.rotation.z = _steer * 2.4
		if _needle != null:
			_needle.rotation.z = lerpf(deg_to_rad(120), deg_to_rad(-120),
					clampf(speed_kmh() / 80.0, 0.0, 1.0))
		if _dash_label != null and driving:
			_dash_label.text = "%d km/h" % int(round(speed_kmh()))
		if driving and _player != null and is_instance_valid(_player):
			_player.global_position = global_position
		if driving:
			_update_camera(delta)

	func _update_camera(delta: float) -> void:
		if _first_person:
			# 驾驶位眼位（车头 +z，yaw=PI 朝前），转头限角见 _rotate_cam
			_camera.global_transform = global_transform * Transform3D(
					Basis.from_euler(Vector3(-0.09 + _head_pitch,
							PI - _head_yaw, 0.0)),
					Vector3(0.55, 1.72, -0.34))
			return
		_cam_idle += delta
		if _cam_touch == -1 and not _cam_mouse and _cam_idle > CAM_RECENTER_DELAY \
				and absf(_speed) > 1.0:
			_cam_yaw_off = move_toward(_cam_yaw_off, 0.0, delta * 0.35)
			_cam_pitch = move_toward(_cam_pitch, deg_to_rad(17.0), delta * 0.2)
		var pivot := global_position + Vector3(0, 1.7, 0)
		var forward := Basis(Vector3.UP, _yaw).z
		var back := Basis(Vector3.UP, _cam_yaw_off) * (-forward)
		var cam_dir := (back * cos(_cam_pitch) \
				+ Vector3.UP * sin(_cam_pitch)).normalized()
		var cam_pos := pivot + cam_dir * CAM_DIST
		var query := PhysicsRayQueryParameters3D.create(pivot, cam_pos)
		query.collision_mask = 1
		query.collide_with_bodies = true
		query.collide_with_areas = false
		var exclude: Array[RID] = [get_rid()]
		if _player is CollisionObject3D:
			exclude.append((_player as CollisionObject3D).get_rid())
		query.exclude = exclude
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var dist := pivot.distance_to(hit["position"] as Vector3)
			cam_pos = pivot + (cam_pos - pivot).normalized() * maxf(dist - 0.35, 1.6)
		if _cam_snap:
			_camera.global_position = cam_pos
			_cam_snap = false
		else:
			_camera.global_position = _camera.global_position.lerp(cam_pos,
					1.0 - exp(-8.0 * delta))
		_camera.look_at(pivot + forward * 2.0, Vector3.UP)
