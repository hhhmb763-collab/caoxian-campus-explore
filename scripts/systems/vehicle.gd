class_name EBike
extends CharacterBody3D
## 两轮小电车（电动自行车）：程序化建模，生成在玩家身旁，靠近点「驾驶」进入，
## 第三人称跟随视角（驾驶中右半屏拖动/鼠标拖动环绕相机，松手保持、
## 行驶中数秒后缓慢回正到车后；摇杆油门/刹车/转向多点触控互不干扰），
## 最高约 40km/h，倒车低速，倾斜转弯。骑手为真实比例主角模型
## （VehicleDriver：Driving 坐姿+前倾+双臂 IK 握把+绑骨书包）。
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
var _wheel_f: Node3D ## 前轮（程序化 MeshInstance 或 GLB 活动组枢轴）
var _wheel_r: Node3D ## 后轮（同上）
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
var _steer_group: Node3D ## 车把组（把/仪表/后视镜/FP 手臂），随转向偏转
var _dash_label: Label3D
var _steer_visual: float = 0.0
var _driver: VehicleDriver ## 真实比例骑手（第三人称显示，第一人称隐藏）
var _contact: MeshInstance3D ## 车下接触暗角（贴视觉地面）
var _ground_off: float = -1.0 ## 视觉地面偏移（-1 未吸附，生成时对齐）
var _headlamp_mat: StandardMaterial3D ## 大灯灯罩（开关灯改自发光）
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
static var _contact_tex: Texture2D
static var _contact_meshes: Dictionary = {}

## G5 半写实材质分区：kind -> [粗糙度, 金属度, 高光]
const MAT_KINDS := {
	"paint": [0.34, 0.18, 0.65], # 车漆：低粗糙+微金属清漆感
	"tire": [0.94, 0.0, 0.22], # 轮胎哑光
	"rubber": [0.90, 0.0, 0.28], # 握把/脚踏橡胶
	"plastic": [0.62, 0.0, 0.45], # 硬塑料壳体
	"matte": [0.80, 0.0, 0.32], # 哑光内饰/地板
	"seat": [0.90, 0.0, 0.30], # 座椅布面/皮面
	"chrome": [0.28, 0.90, 0.80], # 镀铬件
	"metal": [0.42, 0.75, 0.65], # 金属杆件
	"mirror": [0.10, 0.85, 0.85], # 后视镜面
	"glass": [0.12, 0.0, 0.70], # 车窗玻璃
	"gauge": [0.30, 0.0, 0.60], # 仪表表盘面
	"lamp_amber": [0.25, 0.0, 0.65], # 转向灯（自发光见下）
	"lamp_tail": [0.25, 0.0, 0.65], # 尾灯
}

static func _mat(c: Color, kind: String = "plastic") -> StandardMaterial3D:
	var key := c.to_html() + "|" + kind
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		var prm: Array = MAT_KINDS.get(kind, MAT_KINDS["plastic"])
		m.roughness = float(prm[0])
		m.metallic = float(prm[1])
		m.metallic_specular = float(prm[2])
		m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
		m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		if kind == "lamp_amber" or kind == "lamp_tail":
			m.emission_enabled = true
			m.emission = c
			m.emission_energy_multiplier = 0.45
		if c.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_mat_cache[key] = m
	return _mat_cache[key]

## 载具脚下接触暗角（与人物同法径向渐变）：真实阴影之外补接地感，
## 不悬浮。返回 [MeshInstance3D, 材质]，调用方按视觉地面摆 y/调 alpha。
static func _make_contact(size: Vector2, alpha: float) -> Array:
	if _contact_tex == null:
		var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
		for y in 128:
			for x in 128:
				var d := Vector2(float(x) - 63.5, float(y) - 63.5).length() / 63.5
				var a := pow(clampf(1.0 - d, 0.0, 1.0), 1.6)
				img.set_pixel(x, y, Color(0.030, 0.028, 0.025, a))
		img.generate_mipmaps()
		_contact_tex = ImageTexture.create_from_image(img)
	var key := "%s_%s" % [size.x, size.y]
	if not _contact_meshes.has(key):
		var quad := QuadMesh.new()
		quad.orientation = QuadMesh.FACE_Y
		quad.size = size
		_contact_meshes[key] = quad
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _contact_tex
	mat.albedo_color = Color(1, 1, 1, alpha)
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 1
	var mi := MeshInstance3D.new()
	mi.name = "ContactShadow"
	mi.mesh = _contact_meshes[key]
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return [mi, mat]

static func _ensure_meshes() -> void:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 0.5
		_cyl_mesh.bottom_radius = 0.5
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 16

func _part(parent: Node3D, pos: Vector3, size: Vector3, color: Color, rot: Vector3 = Vector3.ZERO, cyl: bool = false, kind: String = "plastic") -> MeshInstance3D:
	_ensure_meshes()
	var mi := MeshInstance3D.new()
	mi.mesh = _cyl_mesh if cyl else _box_mesh
	mi.material_override = _mat(color, kind)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
	parent.add_child(mi)
	return mi

## 球体部件（手/旋钮等），size 为直径三轴。
func _ball(parent: Node3D, pos: Vector3, size: Vector3, color: Color, kind: String = "plastic") -> MeshInstance3D:
	if _sphere_mesh == null:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 16
		_sphere_mesh.rings = 10
	var mi := MeshInstance3D.new()
	mi.mesh = _sphere_mesh
	mi.material_override = _mat(color, kind)
	mi.position = pos
	mi.scale = size
	parent.add_child(mi)
	return mi

## 两点间圆柱（手臂/连杆），radius 为半径。
func _limb(parent: Node3D, a: Vector3, b: Vector3, radius: float,
		color: Color, mat: Material = null, kind: String = "metal") -> MeshInstance3D:
	_ensure_meshes()
	var mi := MeshInstance3D.new()
	mi.mesh = _cyl_mesh
	mi.material_override = mat if mat != null else _mat(color, kind)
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
	# 精细版 ebike GLB（车头 -z/原点地面中心/轮心/座面/车把枢轴与
	# 程序化逐项对齐）：车身/双轮/车把组换 GLB，活动组 wheel_f/
	# wheel_r 绕 X 滚动、steer 绕 Y 偏转接原动画；骑手/FP 手臂/仪表
	# 数字/车灯光源/接触暗角/碰撞/驾驶逻辑全保留。缺失回退程序化。
	if BlenderProps.usable("ebike"):
		var inst := BlenderProps.instantiate("ebike")
		_visual.add_child(inst)
		var mats := BlenderProps.recolor(inst,
			{"paint": body, "lamp_head": Color.html("#fff3b0")})
		if mats.has("lamp_head"):
			_headlamp_mat = mats["lamp_head"]
			_headlamp_mat.emission_enabled = true
			_headlamp_mat.emission = Color.html("#ffedb5")
			_headlamp_mat.emission_energy_multiplier = 0.25
		_wheel_f = BlenderProps.wrap_group(inst, "wheel_f")
		_wheel_r = BlenderProps.wrap_group(inst, "wheel_r")
		_steer_group = BlenderProps.wrap_group(inst, "steer")
		if _wheel_f == null:
			_wheel_f = Node3D.new()
		if _wheel_r == null:
			_wheel_r = Node3D.new()
		if _steer_group == null:
			_steer_group = Node3D.new()
			_steer_group.position = Vector3(0, 1.28, -0.36)
			_visual.add_child(_steer_group)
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
	else:
		# 车轮（前 -z，后 +z；车头朝 -z 与玩家朝向约定一致）
		_wheel_f = _part(_visual, Vector3(0, 0.31, -0.62), Vector3(0.11, 0.62, 0.62), dark, Vector3(0, 0, PI / 2), true, "tire")
		_wheel_r = _part(_visual, Vector3(0, 0.31, 0.58), Vector3(0.11, 0.62, 0.62), dark, Vector3(0, 0, PI / 2), true, "tire")
		_part(_visual, Vector3(0, 0.31, -0.62), Vector3(0.14, 0.2, 0.2), chrome, Vector3(0, 0, PI / 2), true, "chrome")
		_part(_visual, Vector3(0, 0.31, 0.58), Vector3(0.14, 0.24, 0.24), chrome, Vector3(0, 0, PI / 2), true, "chrome")
		# 前叉 + 前挡泥板 + 车头罩 + 车灯
		_part(_visual, Vector3(0, 0.72, -0.58), Vector3(0.07, 0.85, 0.07), chrome, Vector3(deg_to_rad(14), 0, 0), false, "chrome")
		_part(_visual, Vector3(0, 0.66, -0.62), Vector3(0.2, 0.05, 0.55), body, Vector3.ZERO, false, "paint")
		_part(_visual, Vector3(0, 0.98, -0.52), Vector3(0.34, 0.42, 0.22), body, Vector3(deg_to_rad(10), 0, 0), false, "paint")
		var headlamp := _part(_visual, Vector3(0, 1.02, -0.65), Vector3(0.2, 0.16, 0.06), Color.html("#fff3b0"), Vector3.ZERO, false, "gauge")
		_headlamp_mat = (headlamp.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		_headlamp_mat.emission_enabled = true
		_headlamp_mat.emission = Color.html("#ffedb5")
		_headlamp_mat.emission_energy_multiplier = 0.25 # 关灯时灯罩微亮，开灯 1.6
		headlamp.material_override = _headlamp_mat
		# 车把组（绕转向柱偏转，第三/第一人称都可见）：横把+握把+后视镜
		# （镜面朝骑手）+仪表盘（数字速度）+双手握把/手臂（驾驶时显示）。
		# 转向柱连杆：车头罩顶斜连到车把组（把位后移抬高，骑手前倾够把）
		_limb(_visual, Vector3(0, 0.98, -0.50), Vector3(0, 1.27, -0.37),
				0.035, chrome)
		_steer_group = Node3D.new()
		_steer_group.position = Vector3(0, 1.28, -0.36)
		_visual.add_child(_steer_group)
		_part(_steer_group, Vector3(0, 0.02, 0), Vector3(0.58, 0.045, 0.045), dark, Vector3.ZERO, false, "metal")
		_part(_steer_group, Vector3(0, -0.06, 0.01), Vector3(0.07, 0.16, 0.07), chrome, Vector3.ZERO, false, "chrome")
		for lr in [-1.0, 1.0]:
			# 握把（橡胶套）+ 刹车拉杆
			_part(_steer_group, Vector3(lr * 0.26, 0.02, 0), Vector3(0.16, 0.055, 0.055),
					Color.html("#26282c"), Vector3(0, 0, PI / 2), true, "rubber")
			_part(_steer_group, Vector3(lr * 0.24, 0.0, -0.07), Vector3(0.16, 0.015, 0.03),
					chrome, Vector3(0, lr * deg_to_rad(18), 0), false, "chrome")
			# 后视镜：支杆+镜壳+镜面（朝骑手 +z，浅蓝反光感）
			_part(_steer_group, Vector3(lr * 0.3, 0.16, 0), Vector3(0.025, 0.26, 0.025), chrome, Vector3.ZERO, false, "chrome")
			_part(_steer_group, Vector3(lr * 0.33, 0.31, 0), Vector3(0.17, 0.12, 0.03), dark)
			_part(_steer_group, Vector3(lr * 0.33, 0.31, 0.018), Vector3(0.145, 0.095, 0.008),
					Color.html("#bfe0f0"), Vector3.ZERO, false, "mirror")
		# 仪表盘：壳体+自发光屏+数字速度（Label3D 朝骑手）
		_part(_steer_group, Vector3(0, 0.09, -0.045), Vector3(0.3, 0.17, 0.05), dark,
				Vector3(deg_to_rad(-18), 0, 0))
		var screen_mat := StandardMaterial3D.new()
		screen_mat.albedo_color = Color.html("#0a2e35")
		screen_mat.emission_enabled = true
		screen_mat.emission = Color.html("#19d3c5")
		screen_mat.emission_energy_multiplier = 0.55
		screen_mat.roughness = 0.25 # 仪表屏玻璃面
		screen_mat.metallic_specular = 0.65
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
					Color.html("#f2a81d"), Vector3.ZERO, false, "lamp_amber")
		# 脚踏板（抬高加长对齐坐姿脚底）+ 车身主体 + 座椅（前移）+ 后备箱
		_part(_visual, Vector3(0, 0.435, -0.12), Vector3(0.4, 0.07, 0.72), dark, Vector3.ZERO, false, "rubber")
		_part(_visual, Vector3(0, 0.52, 0.32), Vector3(0.42, 0.5, 0.72), body, Vector3.ZERO, false, "paint")
		_part(_visual, Vector3(0, 0.86, 0.18), Vector3(0.4, 0.14, 0.78), dark, Vector3.ZERO, false, "seat")
		_part(_visual, Vector3(0, 0.98, 0.78), Vector3(0.42, 0.34, 0.4), body, Vector3.ZERO, false, "paint")
		_part(_visual, Vector3(0, 0.72, 0.98), Vector3(0.24, 0.1, 0.05), Color.html("#d92b2b"), Vector3.ZERO, false, "lamp_tail")
	# 真实比例骑手：座面高 0.93、pelvis 约 (0,1.04,0.16)，前倾 25° 双臂
	# IK 握把（握把 ±0.26/1.30/-0.36），脚踏板面 0.47，书包绑骨在背
	# 不穿尾箱（尾箱前沿 z=0.58）。第一人称隐藏骑手、只留 FP 手臂。
	_driver = VehicleDriver.new()
	_driver.name = "Driver"
	_driver.setup(_uniform, "ebike")
	_driver.position = Vector3(0, 0.53, -0.17)
	_driver.rotation.y = PI # 模型面朝 +Z，转到车头 -Z
	_visual.add_child(_driver)
	_driver.set_backpack_visible(true)
	_driver.build_fp_arms(_steer_group)
	# FP 手臂（车把组坐标）：肩在眼位下后方，肘外张下沉，手握握把
	_driver.update_fp_arms(
			Vector3(-0.22, 0.08, 0.16), Vector3(-0.37, -0.04, 0.12),
			Vector3(-0.26, 0.025, 0.01),
			Vector3(0.22, 0.08, 0.16), Vector3(0.37, -0.04, 0.12),
			Vector3(0.26, 0.025, 0.01))
	_refresh_driver_visibility()
	# 车下接触暗角（不随车身倾斜，贴视觉地面，见 _update_ground_visual）
	var contact := _make_contact(Vector2(1.05, 2.35), 0.30)
	_contact = contact[0]
	_contact.position.y = 0.02
	add_child(_contact)
	# 车灯光源
	_headlight = SpotLight3D.new()
	_headlight.position = Vector3(0, 1.02, -0.68)
	_headlight.rotation_degrees = Vector3(-8, 0, 0) # CR-10 车头朝-Z,SpotLight 沿-Z 发光,去掉 Y180 不再朝后
	_headlight.spot_range = 26.0
	_headlight.spot_angle = 32.0
	_headlight.light_energy = 2.2
	_headlight.visible = false
	_visual.add_child(_headlight)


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
	if _driver != null:
		_driver.set_uniform(_uniform)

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
	_refresh_driver_visibility()

func is_first_person() -> bool:
	return _first_person

func _refresh_driver_visibility() -> void:
	if _driver != null:
		_driver.visible = driving and not _first_person
		_driver.set_fp_arms_visible(driving and _first_person)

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
				_ground_off = -1.0 # 生成点视觉地面重新吸附
				_update_ground_visual(0.0)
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
	_refresh_driver_visibility()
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
	_refresh_driver_visibility()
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
	_refresh_driver_visibility()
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
	if _headlamp_mat != null:
		_headlamp_mat.emission_energy_multiplier = 1.6 if _light_on else 0.25
	return _light_on

## 视觉地面贴合（G5/脚陷地同因）：碰撞胶囊底恒在碰撞面 0，道路/
## 广场等视觉薄板顶面高出 0.14~0.24，车模整体按 ground_visual_offset
## 平滑抬升贴视觉面（轮胎不陷路、骑手/车灯随 _visual 同抬），
## 接触暗角贴在视觉面 +0.02。跨薄板边缘平滑过渡不跳变。
func _update_ground_visual(delta: float) -> void:
	var target := Campus.ground_visual_offset(global_position.x, global_position.z)
	if _ground_off < 0.0 or absf(target - _ground_off) < 0.0005:
		_ground_off = target
	else:
		_ground_off = lerpf(_ground_off, target, 1.0 - exp(-10.0 * delta))
	if _visual != null:
		_visual.position.y = _ground_off
	if _contact != null:
		_contact.position.y = _ground_off + 0.02
		_contact.visible = _spawned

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
	_update_ground_visual(delta)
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
	if driving and not _first_person and _driver != null:
		# 骑手双手 IK 跟随握把（车把偏转时握点随之移动，左手在 -x 侧）
		var steer_basis := Basis(Vector3.UP, -_steer_visual)
		_driver.set_hand_targets_vehicle(
				_steer_group.position + steer_basis * Vector3(-0.26, 0.02, 0),
				_steer_group.position + steer_basis * Vector3(0.26, 0.02, 0))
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
		var eye := _visual.global_transform * Vector3(0, 1.70, 0.02) # 对齐前倾30°头位
		_camera.global_transform = Transform3D(
				Basis.from_euler(Vector3(-0.22 + _head_pitch,
						_yaw - _head_yaw, _visual.rotation.z * 0.65)), eye)
	elif driving:
		_cam_idle += delta
		if _cam_touch == -1 and not _cam_mouse \
				and _cam_idle > CAM_RECENTER_DELAY and absf(_speed) > 1.0:
			_cam_yaw_off = move_toward(_cam_yaw_off, 0.0, delta * 0.35)
			_cam_pitch = move_toward(_cam_pitch, deg_to_rad(18.0), delta * 0.2)
		var pivot := global_position + Vector3(0, 1.55 + maxf(_ground_off, 0.0), 0)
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
## 驾驶员为真实比例主角（VehicleDriver）：第三人称透过车窗可见——
## 车体实心无窗洞，驾驶时换「车窗镂空」车体（按 colormap 浅蓝窗面
## 剔除三角面，保留车顶/立柱），内饰+驾驶员随之可见；第一人称隐藏
## 车体与驾驶员、只留 FP 手臂握方向盘；停放恢复完整车体。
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
	var _wheel_pivot_pos := Vector3(0.55, 1.66, 0.12) ## 方向盘枢轴（车内坐标）
	var _body_meshes: Array[MeshInstance3D] = [] ## 完整车体（停放显示）
	var _body_cutout: MeshInstance3D ## 车窗镂空车体（驾驶第三人称显示）
	var _glass_nodes: Array[MeshInstance3D] = [] ## GLB 玻璃件（FP 隐藏防 tint）
	var _interior: Node3D
	var _driver: VehicleDriver ## 真实比例驾驶员（书包隐藏防穿靠背）
	var _uniform: int = 0
	var _needle: Node3D ## 速度表指针枢轴
	var _dash_label: Label3D
	var _imeshes: Array = [] ## [box, cyl, sphere] 内饰共享网格
	var _imats: Dictionary = {}
	var _body_root: Node3D ## 车体/内饰/驾驶员视觉层（按视觉地面抬升）
	var _contact: MeshInstance3D ## 车下接触暗角
	var _ground_off: float = -1.0 ## 视觉地面偏移（停车场 0.16 为基准）

	## pos 为地面碰撞面坐标（y=0）；模型内部抬高 0.16 对齐停车场面层。
	## yaw_deg：0 时车头朝 +z（模型 wheel-front 在 +z），180 朝北。
	func setup(pos: Vector3, yaw_deg: float, tint: Color) -> void:
		position = pos
		_yaw = deg_to_rad(yaw_deg)
		rotation.y = _yaw
		floor_snap_length = 0.3
		floor_max_angle = deg_to_rad(50.0)
		_body_root = Node3D.new()
		_body_root.name = "BodyRoot"
		add_child(_body_root)
		# 精细版 car GLB（车头 +z/原点=BodyRoot/轮底 0.16 内置/驾驶座
		# +x/方向盘枢轴与程序化内饰逐项对齐，自带内饰+透明玻璃）：
		# 替 Kenney 车体+程序化内饰，四轮活动组套前轮转向枢轴、
		# steering 组接方向盘转动；驾驶员/FP 手臂/数字速度/接触暗角/
		# 碰撞/驾驶逻辑全保留，第三人称透透明玻璃见驾驶员（无需镂空
		# 车体），FP 只隐藏玻璃件。缺失回退 Kenney+程序化内饰。
		var glb_car := false
		if BlenderProps.usable("car"):
			var inst := BlenderProps.instantiate("car")
			if inst != null:
				glb_car = true
				_body_root.add_child(inst)
				BlenderProps.recolor(inst, {"paint": tint})
				_glass_nodes = BlenderProps.nodes_with_material(inst, "glass")
				for gname in ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]:
					var wheel := BlenderProps.wrap_group(inst, gname)
					if wheel == null:
						continue
					_wheels.append(wheel)
					if gname in ["wheel_fl", "wheel_fr"]:
						var pivot := Node3D.new()
						pivot.name = gname + "_pivot"
						pivot.position = wheel.position
						wheel.get_parent().add_child(pivot)
						wheel.reparent(pivot)
						wheel.position = Vector3.ZERO
						_front_pivots.append(pivot)
				_wheel_spin = BlenderProps.wrap_group(inst, "steering")
				_interior = Node3D.new()
				_interior.name = "InteriorGLB"
				_body_root.add_child(_interior)
				_dash_label = Label3D.new()
				_dash_label.text = "0 km/h"
				_dash_label.font = WB.system_font()
				_dash_label.font_size = 64
				_dash_label.pixel_size = 0.0018
				_dash_label.modulate = Color(0.7, 0.95, 1.0)
				_dash_label.position = Vector3(0.55, 1.88, 0.58)
				_dash_label.rotation.y = PI
				_interior.add_child(_dash_label)
		if not glb_car:
			var scene: PackedScene = load("res://assets/models/kenney-sedan.glb")
			if scene != null:
				var model: Node3D = scene.instantiate()
				model.name = "SedanModel"
				model.scale = Vector3.ONE * 1.8 # 长约 4.6m
				model.position.y = 0.16
				_body_root.add_child(model)
				_collect_wheels(model)
				_apply_tint(model, tint)
				var stack: Array[Node] = [model]
				while not stack.is_empty():
					var n: Node = stack.pop_back()
					if n is MeshInstance3D and str(n.name) == "body":
						_body_meshes.append(n as MeshInstance3D)
					for c in n.get_children():
						stack.append(c)
				if not _body_meshes.is_empty():
					_build_body_cutout(_body_meshes[0])
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.1, 1.45, 4.5)
		cs.shape = box
		cs.position.y = 0.78
		add_child(cs)
		if not glb_car:
			_build_interior()
		var contact := EBike._make_contact(Vector2(2.55, 5.05), 0.32)
		_contact = contact[0]
		_contact.position.y = 0.18
		add_child(_contact)
		_update_ground_visual(0.0) # 停放即贴视觉地面
		# 真实比例驾驶员：座面高约 1.17（抬高对齐车窗带 y1.84~2.14，
		# 头中心约 1.90 透窗可见），pelvis 约 (0.55,1.28,-0.20)，
		# 双臂 IK 握方向盘 9/3 点并随盘转动，脚踏地板 0.64。
		_driver = VehicleDriver.new()
		_driver.name = "Driver"
		_driver.setup(_uniform, "car")
		_driver.position = Vector3(0.55, 0.77, 0.093)
		_body_root.add_child(_driver)
		_driver.set_backpack_visible(false)
		_driver.build_fp_arms(_interior)
		_update_driver_hands()
		_refresh_driver_visibility()
		_camera = Camera3D.new()
		_camera.fov = 68.0
		_camera.near = 0.05
		_camera.far = 420.0
		add_child(_camera)
		set_physics_process(true)

	## G5 内饰材质分区（复用 EBike.MAT_KINDS 参数表）
	func _imat(c: Color, emission: float = 0.0,
			kind: String = "plastic") -> StandardMaterial3D:
		var key := c.to_html() + str(emission) + "|" + kind
		if not _imats.has(key):
			var m := StandardMaterial3D.new()
			m.albedo_color = c
			var prm: Array = EBike.MAT_KINDS.get(kind, EBike.MAT_KINDS["plastic"])
			m.roughness = float(prm[0])
			m.metallic = float(prm[1])
			m.metallic_specular = float(prm[2])
			m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
			m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
			if emission > 0.0:
				m.emission_enabled = true
				m.emission = c
				m.emission_energy_multiplier = emission
				m.roughness = 0.25 # 仪表/中控屏玻璃面
				m.metallic_specular = 0.65
			if c.a < 1.0:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				m.roughness = 0.12 # 车窗玻璃
				m.metallic_specular = 0.70
				m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			_imats[key] = m
		return _imats[key]

	## kind: 0 盒 / 1 圆柱(轴Y) / 2 球，size 为整体尺寸。
	func _ipart(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
			rot: Vector3 = Vector3.ZERO, kind: int = 0,
			emission: float = 0.0, mat_kind: String = "plastic") -> MeshInstance3D:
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
		mi.material_override = _imat(color, emission, mat_kind)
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
		_interior = root
		_body_root.add_child(root)
		var dash_c := Color.html("#22252b")
		var trim_c := Color.html("#343943")
		var seat_c := Color.html("#3a4a63")
		var dark := Color.html("#14161a")
		# 地板 + 中央通道 + 档杆（座面抬高对齐车窗带，地板 0.57 踏脚）
		_ipart(root, Vector3(0, 0.59, -0.1), Vector3(2.3, 0.1, 3.7), Color.html("#26282e"), Vector3.ZERO, 0, 0.0, "matte")
		_ipart(root, Vector3(0, 0.92, 0.2), Vector3(0.5, 0.36, 1.5), trim_c)
		_ipart(root, Vector3(0, 1.16, 0.42), Vector3(0.05, 0.3, 0.05),
				Color.html("#c8ccd2"), Vector3(deg_to_rad(14), 0, 0), 1, 0.0, "chrome")
		_ipart(root, Vector3(0, 1.32, 0.38), Vector3(0.11, 0.11, 0.11), dark,
				Vector3.ZERO, 2)
		# 仪表台 + 台面
		_ipart(root, Vector3(0, 1.52, 1.0), Vector3(2.3, 0.44, 0.55), dash_c)
		_ipart(root, Vector3(0, 1.78, 0.95), Vector3(2.3, 0.1, 0.72), trim_c,
				Vector3(deg_to_rad(-6), 0, 0))
		# 仪表盘（驾驶位正前方）：罩+表盘面+双表圈+指针+数字速度
		_ipart(root, Vector3(0.55, 1.76, 0.8), Vector3(0.9, 0.3, 0.4), dash_c)
		_ipart(root, Vector3(0.55, 1.69, 0.62), Vector3(0.82, 0.36, 0.04), dark)
		for gx in [0.36, 0.74]:
			_ipart(root, Vector3(gx, 1.70, 0.6), Vector3(0.3, 0.03, 0.3),
					Color.html("#e8ecf2"), Vector3(PI / 2, 0, 0), 1)
			_ipart(root, Vector3(gx, 1.70, 0.585), Vector3(0.24, 0.035, 0.24),
					Color.html("#1a2030"), Vector3(PI / 2, 0, 0), 1, 0.0, "gauge")
		_needle = Node3D.new()
		_needle.position = Vector3(0.36, 1.70, 0.56)
		root.add_child(_needle)
		_ipart(_needle, Vector3(0, 0.085, 0), Vector3(0.022, 0.19, 0.012),
				Color.html("#e83a2f"), Vector3.ZERO, 0, 0.6)
		_ipart(root, Vector3(0.74, 1.76, 0.56), Vector3(0.02, 0.12, 0.012),
				Color.html("#f2c230"), Vector3(0, 0, deg_to_rad(35)))
		_dash_label = Label3D.new()
		_dash_label.text = "0 km/h"
		_dash_label.font = WB.system_font()
		_dash_label.font_size = 64
		_dash_label.pixel_size = 0.0018
		_dash_label.modulate = Color(0.7, 0.95, 1.0)
		_dash_label.position = Vector3(0.55, 1.88, 0.58)
		_dash_label.rotation.y = PI # 朝驾驶员（-z 侧）
		root.add_child(_dash_label)
		# 中控屏（自发光）+ 出风口 + 按键排
		_ipart(root, Vector3(-0.08, 1.72, 0.74), Vector3(0.62, 0.4, 0.05), dark)
		_ipart(root, Vector3(-0.08, 1.72, 0.71), Vector3(0.54, 0.32, 0.02),
				Color.html("#155e75"), Vector3.ZERO, 0, 0.8)
		for vx in [-0.85, 0.05, 1.0]:
			_ipart(root, Vector3(vx, 1.64, 0.71), Vector3(0.3, 0.09, 0.03),
					Color.html("#101216"))
		for i in 5:
			_ipart(root, Vector3(-0.32 + float(i) * 0.12, 1.44, 0.71),
					Vector3(0.08, 0.05, 0.02), Color.html("#4a5160"))
		# 方向盘：转向柱 + 倾斜枢轴 + 转动层（圈/辐条/喇叭盖；
		# 双手由 VehicleDriver IK/FP 手臂握盘，随盘转动）
		_ipart(root, Vector3(0.55, 1.56, 0.38), Vector3(0.09, 0.55, 0.09),
				dark, Vector3(deg_to_rad(62), 0, 0), 1)
		var wheel_pivot := Node3D.new()
		wheel_pivot.position = _wheel_pivot_pos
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
		rim.material_override = _imat(Color.html("#1c1e24"), 0.0, "rubber") # 方向盘橡胶圈
		_wheel_spin.add_child(rim)
		_ipart(_wheel_spin, Vector3(0, -0.02, 0.01), Vector3(0.4, 0.055, 0.04), trim_c)
		_ipart(_wheel_spin, Vector3(0, -0.13, 0.01), Vector3(0.055, 0.24, 0.04), trim_c)
		_ipart(_wheel_spin, Vector3(0, 0, -0.02), Vector3(0.17, 0.13, 0.07), dash_c)
		# 前排座椅（驾驶/副驾，座面 1.05 对齐车窗带）+ 后排长椅
		for sx in [0.55, -0.55]:
			_ipart(root, Vector3(sx, 0.78, -0.18), Vector3(0.5, 0.42, 0.5), dark)
			_ipart(root, Vector3(sx, 1.08, -0.18), Vector3(0.64, 0.18, 0.66), seat_c, Vector3.ZERO, 0, 0.0, "seat")
			_ipart(root, Vector3(sx, 1.50, -0.52), Vector3(0.64, 0.88, 0.17),
					seat_c, Vector3(deg_to_rad(10), 0, 0), 0, 0.0, "seat")
			_ipart(root, Vector3(sx, 2.08, -0.6), Vector3(0.36, 0.24, 0.14), seat_c, Vector3.ZERO, 0, 0.0, "seat")
		_ipart(root, Vector3(0, 1.02, -1.38), Vector3(2.0, 0.2, 0.62), seat_c, Vector3.ZERO, 0, 0.0, "seat")
		_ipart(root, Vector3(0, 1.44, -1.72), Vector3(2.0, 0.85, 0.17), seat_c,
				Vector3(deg_to_rad(10), 0, 0), 0, 0.0, "seat")
		for hx in [-0.6, 0.0, 0.6]:
			_ipart(root, Vector3(hx, 2.0, -1.8), Vector3(0.36, 0.22, 0.13), seat_c, Vector3.ZERO, 0, 0.0, "seat")
		# 车门内衬 + 窗框下沿 + B柱 + 门把手/扶手（两侧）
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.16, 0.98, -0.1), Vector3(0.09, 1.0, 3.5), trim_c)
			_ipart(root, Vector3(lr * 1.16, 1.56, -0.1), Vector3(0.1, 0.09, 3.5), dash_c)
			_ipart(root, Vector3(lr * 1.16, 1.98, -0.62), Vector3(0.1, 0.75, 0.15), trim_c)
			_ipart(root, Vector3(lr * 1.1, 1.24, -0.15), Vector3(0.08, 0.07, 0.9), dash_c)
			_ipart(root, Vector3(lr * 1.1, 1.48, 0.35), Vector3(0.05, 0.05, 0.3),
					Color.html("#c8ccd2"), Vector3.ZERO, 0, 0.0, "chrome")
			# 侧窗玻璃（淡蓝透明，与车体窗洞对齐）
			_ipart(root, Vector3(lr * 1.17, 1.99, -0.1), Vector3(0.02, 0.66, 3.3),
					Color(0.62, 0.8, 0.92, 0.16))
		# A柱（斜）+ C柱 + 顶棚 + 前横梁 + 遮阳板
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.1, 2.0, 0.88), Vector3(0.11, 1.0, 0.15),
					trim_c, Vector3(deg_to_rad(-32), 0, 0))
			_ipart(root, Vector3(lr * 1.12, 2.0, -1.72), Vector3(0.12, 0.9, 0.3),
					trim_c, Vector3(deg_to_rad(24), 0, 0))
			_ipart(root, Vector3(lr * 0.55, 2.26, 0.92), Vector3(0.72, 0.03, 0.3),
					Color.html("#9aa0aa"), Vector3(deg_to_rad(-18), 0, 0))
		_ipart(root, Vector3(0, 2.38, -0.35), Vector3(2.3, 0.09, 3.1),
				Color.html("#8b9099"), Vector3.ZERO, 0, 0.0, "matte")
		_ipart(root, Vector3(0, 2.32, 1.08), Vector3(2.3, 0.16, 0.18), trim_c)
		# 挡风玻璃（斜面淡蓝透明）+ 后窗
		_ipart(root, Vector3(0, 2.0, 1.06), Vector3(2.18, 0.95, 0.02),
				Color(0.62, 0.8, 0.92, 0.14), Vector3(deg_to_rad(-32), 0, 0))
		_ipart(root, Vector3(0, 2.0, -1.88), Vector3(2.1, 0.85, 0.02),
				Color(0.62, 0.8, 0.92, 0.14), Vector3(deg_to_rad(26), 0, 0))
		# 车内后视镜（镜面朝驾驶员）+ 两侧外后视镜（探出车体，TP 可见）
		_ipart(root, Vector3(0, 2.18, 0.98), Vector3(0.66, 0.22, 0.05), dark)
		_ipart(root, Vector3(0, 2.18, 0.945), Vector3(0.6, 0.17, 0.012),
				Color.html("#bfe0f0"), Vector3.ZERO, 0, 0.0, "mirror")
		_ipart(root, Vector3(0, 2.32, 1.02), Vector3(0.05, 0.16, 0.05), dark)
		for lr in [-1.0, 1.0]:
			_ipart(root, Vector3(lr * 1.32, 1.62, 0.82), Vector3(0.3, 0.06, 0.08), dark)
			_ipart(root, Vector3(lr * 1.5, 1.68, 0.82), Vector3(0.36, 0.24, 0.07), dark)
			_ipart(root, Vector3(lr * 1.5, 1.68, 0.775), Vector3(0.31, 0.19, 0.012),
					Color.html("#bfe0f0"), Vector3.ZERO, 0, 0.0, "mirror")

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

	## G5 车漆 PBR：albedo 乘 tint（白车也处理）+ colormap 颜色分类
	## 粗糙度分区贴图（车窗 0.16/车漆 0.34/深色饰条 0.68/灯罩 0.25），
	## 微金属+高光模拟清漆；轮胎网格单独哑光分区。
	func _apply_tint(model: Node3D, tint: Color) -> void:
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
					dup.metallic = 0.18
					dup.metallic_specular = 0.65
					dup.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
					dup.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
					dup.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
					var rough := _paint_roughness_texture(dup.albedo_texture)
					if rough != null:
						dup.roughness = 1.0 # 贴图值为绝对粗糙度
						dup.roughness_texture = rough
					else:
						dup.roughness = 0.36
					mi.set_surface_override_material(0, dup)
			elif n is MeshInstance3D and str(n.name).begins_with("wheel-"):
				var wmi := n as MeshInstance3D
				var wmat := wmi.get_surface_override_material(0)
				if wmat == null and wmi.mesh != null:
					wmat = wmi.mesh.surface_get_material(0)
				if wmat is StandardMaterial3D:
					var wdup := (wmat as StandardMaterial3D).duplicate() as StandardMaterial3D
					wdup.roughness = 0.92 # 轮胎哑光（轮毂同网格取中）
					wdup.metallic = 0.0
					wdup.metallic_specular = 0.28
					wmi.set_surface_override_material(0, wdup)
			for c in n.get_children():
				stack.append(c)

	static var _paint_rough_tex: Texture2D
	static var _paint_rough_tried: bool = false

	## 由 colormap 颜色分类生成粗糙度贴图（全体轿车共享缓存）。
	static func _paint_roughness_texture(albedo: Texture2D) -> Texture2D:
		if _paint_rough_tried:
			return _paint_rough_tex
		_paint_rough_tried = true
		if albedo == null:
			return null
		var img := albedo.get_image()
		if img == null or img.is_empty():
			return null
		img = img.duplicate() as Image
		if img.is_compressed() and img.decompress() != OK:
			return null
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		img.resize(256, 256, Image.INTERPOLATE_NEAREST) # 色板格不插值串色
		var out := Image.create(256, 256, false, Image.FORMAT_RGBA8)
		for y in 256:
			for x in 256:
				var c := img.get_pixel(x, y)
				var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
				var rough := 0.34 # 车漆
				if c.r > 0.85 and c.g > 0.92 and c.b > 0.97:
					rough = 0.16 # 车窗玻璃
				elif lum < 0.16:
					rough = 0.68 # 深色饰条/保险杠
				elif c.r > 0.9 and c.g > 0.75 and c.b < 0.45:
					rough = 0.25 # 前大灯罩
				elif c.r > 0.75 and c.g < 0.35 and c.b < 0.35:
					rough = 0.28 # 尾灯罩
				out.set_pixel(x, y, Color(rough, rough, rough, 1.0))
		out.generate_mipmaps()
		_paint_rough_tex = ImageTexture.create_from_image(out)
		return _paint_rough_tex

	## 视觉地面贴合：模型/内饰/驾驶员以停车场面层 0.16 为基准建模，
	## 行驶到道路 0.14/广场 0.21/草地 0.06 时视觉层整体平滑对齐
	## 视觉面（轮胎不陷不悬），接触暗角贴视觉面 +0.02，碰撞不动。
	func _update_ground_visual(delta: float) -> void:
		var target := Campus.ground_visual_offset(global_position.x, global_position.z)
		if _ground_off < 0.0 or absf(target - _ground_off) < 0.0005:
			_ground_off = target
		else:
			_ground_off = lerpf(_ground_off, target, 1.0 - exp(-10.0 * delta))
		if _body_root != null:
			_body_root.position.y = _ground_off - 0.16
		if _contact != null:
			_contact.position.y = _ground_off + 0.02

	## 车窗镂空车体：复制 body 网格，剔除 colormap 浅蓝窗面三角
	## （窗带车内坐标 y 约 1.84~2.14，实测 10 面），其余面保留，
	## 驾驶第三人称透窗见驾驶员/内饰，车顶立柱不缺。失败则回退
	## 完整车体（驾驶员被遮，不报错）。
	func _build_body_cutout(body: MeshInstance3D) -> void:
		if body.mesh == null or body.mesh.get_surface_count() == 0:
			return
		var mat := body.get_surface_override_material(0)
		if mat == null:
			mat = body.mesh.surface_get_material(0)
		if not (mat is StandardMaterial3D):
			return
		var tex := (mat as StandardMaterial3D).albedo_texture
		if tex == null:
			return
		var img := tex.get_image()
		if img == null or img.is_empty():
			return
		img = img.duplicate() as Image
		if img.is_compressed() and img.decompress() != OK:
			return
		img.convert(Image.FORMAT_RGBA8)
		var arrays := body.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if verts.is_empty() or uvs.is_empty() or idx.is_empty():
			return
		var kept := PackedInt32Array()
		var removed := 0
		for t in idx.size() / 3:
			var centroid := Vector3.ZERO
			var uv := Vector2.ZERO
			for k in 3:
				centroid += verts[idx[t * 3 + k]]
				uv += uvs[idx[t * 3 + k]]
			centroid /= 3.0
			uv /= 3.0
			# 网格本地 -> 车内坐标（模型缩放 1.8、抬高 0.16）
			var car_y: float = (body.transform * centroid).y * 1.8 + 0.16
			var px := clampi(int(uv.x * img.get_width()), 0, img.get_width() - 1)
			var py := clampi(int(uv.y * img.get_height()), 0, img.get_height() - 1)
			var col := img.get_pixel(px, py)
			var is_window := car_y > 1.55 and col.r > 0.85 \
					and col.g > 0.92 and col.b > 0.97
			if is_window:
				removed += 1
			else:
				kept.append(idx[t * 3])
				kept.append(idx[t * 3 + 1])
				kept.append(idx[t * 3 + 2])
		if removed == 0 or kept.is_empty():
			return
		arrays[Mesh.ARRAY_INDEX] = kept
		var cut_mesh := ArrayMesh.new()
		cut_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_body_cutout = MeshInstance3D.new()
		_body_cutout.name = "BodyWindowCutout"
		_body_cutout.mesh = cut_mesh
		_body_cutout.transform = body.transform
		_body_cutout.set_surface_override_material(0, mat)
		_body_cutout.visible = false
		body.get_parent().add_child(_body_cutout)

	func set_joystick(j: VirtualJoystick) -> void:
		_joystick = j

	## 校服换装同步驾驶员（集成方与 Player.set_uniform 同调）。
	func set_uniform(uniform: int) -> void:
		_uniform = clampi(uniform, 0, 1)
		if _driver != null:
			_driver.set_uniform(_uniform)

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
	## 切回第三人称恢复环绕相机并透窗见驾驶员。
	func set_first_person(on: bool) -> void:
		_first_person = on
		_head_yaw = 0.0
		_head_pitch = 0.0
		if not on:
			_cam_yaw_off = 0.0
			_cam_pitch = deg_to_rad(17.0)
			_cam_snap = true
		_refresh_driver_visibility()

	## 车体/驾驶员显隐：停放完整车体无驾驶员；驾驶第三人称换车窗
	## 镂空车体+驾驶员（透窗可见手握方向盘）；驾驶第一人称隐藏车体
	## 与驾驶员（内饰壳体+侧镜+车轮+FP 手臂保留），防实心内壁穿模。
	func _refresh_driver_visibility() -> void:
		var tp_driving := driving and not _first_person
		for mi in _body_meshes:
			mi.visible = not driving or _body_cutout == null and not _first_person
			if driving and _first_person:
				mi.visible = false
		if _body_cutout != null:
			_body_cutout.visible = tp_driving
		for glass_mi in _glass_nodes: # GLB 玻璃 FP 隐藏，内饰/方向盘保留
			glass_mi.visible = not (driving and _first_person)
		if _driver != null:
			_driver.visible = tp_driving
			_driver.set_fp_arms_visible(driving and _first_person)

	## 方向盘握点（车内坐标）：9/3 点随盘转动，手转角钳制 ±0.7 rad
	## （大转角时手在盘面滑动，不交叉手臂）。左手在 +x 侧。
	func _wheel_hand_pos(side: float) -> Vector3:
		var hand_angle := clampf(_steer * 2.4, -0.7, 0.7)
		var basis := Basis(Vector3.RIGHT, deg_to_rad(-16.0)) \
				* Basis(Vector3.BACK, hand_angle)
		return _wheel_pivot_pos + basis * Vector3(side * 0.205, 0.01, -0.01)

	## 同步驾驶员双手：第三人称 IK 握盘、第一人称 FP 手臂握盘。
	func _update_driver_hands() -> void:
		if _driver == null:
			return
		var left_hand := _wheel_hand_pos(1.0)
		var right_hand := _wheel_hand_pos(-1.0)
		_driver.set_hand_targets_vehicle(left_hand, right_hand)
		_driver.update_fp_arms(
				Vector3(0.75, 1.76, -0.28), Vector3(0.89, 1.44, -0.12), left_hand,
				Vector3(0.35, 1.76, -0.28), Vector3(0.21, 1.44, -0.12), right_hand)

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
		_refresh_driver_visibility()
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
		_refresh_driver_visibility()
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
		_refresh_driver_visibility()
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
		_update_ground_visual(delta)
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
		if driving:
			_update_driver_hands()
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
					Basis.from_euler(Vector3(-0.16 + _head_pitch,
							PI - _head_yaw, 0.0)),
					Vector3(0.55, 1.98 + maxf(_ground_off, 0.0) - 0.16, -0.40))
			return
		_cam_idle += delta
		if _cam_touch == -1 and not _cam_mouse and _cam_idle > CAM_RECENTER_DELAY \
				and absf(_speed) > 1.0:
			_cam_yaw_off = move_toward(_cam_yaw_off, 0.0, delta * 0.35)
			_cam_pitch = move_toward(_cam_pitch, deg_to_rad(17.0), delta * 0.2)
		var pivot := global_position + Vector3(0, 1.7 + maxf(_ground_off, 0.0) - 0.16, 0)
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
