class_name Helicopter
extends CharacterBody3D
## 程序化直升机（v0.1.2）：停在操场足球场中心，靠近点「驾驶」上机，
## 主旋翼加速后起飞。操作：摇杆/WASD 前后+转向、Q/E 左右平移、
## 升降按钮/空格上升/Ctrl(C) 下降；第三人称环绕相机（右半屏拖动，
## 松手保持、飞行中数秒后缓慢回正到机尾后方）。落地停稳才能下机；
## 复位/传送 detach 时若在空中自动缓降落地，飞机留在原地。
## 接口与 EBike 对齐：start_driving(player)/stop_driving()->bool/
## detach_for_teleport()/set_joystick(j)/set_input_enabled(b)/
## set_camera_far(m)/set_vertical(dir,pressed)/distance_to_player(p)；
## signal driving_changed(bool)、exit_denied(reason)。
## 与飞行/电车/汽车互斥由集成方保证（驾驶中禁用飞行与其它载具入口）。

signal driving_changed(driving: bool)
signal exit_denied(reason: String) ## 空中/未停稳按「下机」时发，集成方 toast

const MAX_SPEED := 26.0 ## 水平最高约 94km/h
const MAX_CLIMB := 7.0
const MAX_SINK := 5.5
const CEILING := 180.0
const WORLD_LIMIT := 335.0
const ROTOR_FULL := 28.0 ## 主旋翼全速角速度 rad/s（视觉）
const CAM_DIST := 15.0
const CAM_PITCH_MIN := deg_to_rad(-8.0)
const CAM_PITCH_MAX := deg_to_rad(60.0)
const CAM_RECENTER_DELAY := 3.0
const CAM_SENSITIVITY := 0.005

var driving: bool = false
var input_enabled: bool = true ## 模态打开时集成方关，键盘/摇杆/升降全查
var _player: Node3D
var _joystick: VirtualJoystick
var _visual: Node3D ## 机身姿态层（俯仰/横滚），不含碰撞
var _rotor: Node3D
var _tail_rotor: Node3D
var _camera: Camera3D
var _yaw: float = 0.0
var _rotor_speed: float = 0.0 ## 0..1 旋翼转速比，起飞需 >0.7
var _btn_up: bool = false
var _btn_down: bool = false
var _auto_land: bool = false ## detach 后空中自动缓降
var _pending_stop: bool = false ## 下机落点检查排队到物理 tick（独立线程）
var _cam_yaw_off: float = 0.0
var _cam_pitch: float = deg_to_rad(16.0)
var _cam_idle: float = 0.0
var _cam_touch: int = -1
var _cam_mouse: bool = false
var _cam_snap: bool = true
# 第一人称座舱（v0.1.2）：滑动转头限角，主角模型驾驶中本就隐藏
var _first_person: bool = false
var _head_yaw: float = 0.0
var _head_pitch: float = 0.0
var _stick: Node3D ## 周期变距杆枢轴（随输入倾斜）
var _dash_label: Label3D

static var _box_mesh: BoxMesh
static var _cyl_mesh: CylinderMesh
static var _sphere_mesh: SphereMesh
static var _mat_cache: Dictionary = {}

static func _mat(c: Color, rough: float = 0.55) -> StandardMaterial3D:
	var key := c.to_html() + str(rough)
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = rough
		_mat_cache[key] = m
	return _mat_cache[key]

## kind: 0 盒 / 1 圆柱（轴 Y）/ 2 球；size 为整体尺寸（直径/长宽高）
func _part(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
		rot: Vector3 = Vector3.ZERO, kind: int = 0, rough: float = 0.55) -> MeshInstance3D:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 0.5
		_cyl_mesh.bottom_radius = 0.5
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 18
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 24
		_sphere_mesh.rings = 14
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh if kind == 0 else (_cyl_mesh if kind == 1 else _sphere_mesh)
	mi.material_override = _mat(color, rough)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _ready() -> void:
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50.0)
	_build_model()
	# 碰撞：机身胶囊轴向沿 Z（机头 -z、尾梁 +z），底面贴滑橇底
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 1.05
	cap.height = 6.4
	cs.shape = cap
	cs.rotation.x = PI / 2.0
	cs.position = Vector3(0, 1.35, 0.6)
	add_child(cs)
	_camera = Camera3D.new()
	_camera.fov = 68.0
	_camera.near = 0.05
	_camera.far = 420.0
	add_child(_camera)
	set_physics_process(true)

## 机头朝 -z。整体约长 9.5m（机身+尾梁）、宽 2.2m、高 3.1m、旋翼直径 10.4m，
## 红白醒目配色 + 深蓝座舱玻璃 + 黄色桨尖。模型整体抬高 0.32m 对齐足球场面层，
## 物理原点在地面碰撞顶面（y=0），停放不陷地。
func _build_model() -> void:
	_visual = Node3D.new()
	_visual.position.y = 0.32
	add_child(_visual)
	var red := Color.html("#c62f2f")
	var white := Color.html("#f2f3f5")
	var dark := Color.html("#1c1e22")
	var glass := Color.html("#14344d")
	var yellow := Color.html("#f2c230")
	var grey := Color.html("#8a9099")
	# 机身主体（球体拉长）+ 白色腰线 + 机腹
	_part(_visual, Vector3(0, 1.55, 0.1), Vector3(2.2, 2.0, 4.6), red, Vector3.ZERO, 2, 0.35)
	_part(_visual, Vector3(0, 1.28, 0.15), Vector3(2.24, 0.55, 4.2), white, Vector3.ZERO, 2, 0.4)
	_part(_visual, Vector3(0, 0.78, 0.3), Vector3(1.7, 0.6, 3.4), dark, Vector3.ZERO, 2)
	# 座舱玻璃（机头上半）+ 驾驶舱内饰暗色块，避免透视空洞感
	_part(_visual, Vector3(0, 1.85, -1.55), Vector3(1.85, 1.35, 1.9), glass, Vector3.ZERO, 2, 0.12)
	_part(_visual, Vector3(0, 0.98, -1.5), Vector3(1.7, 0.45, 0.9), dark)
	# 发动机舱 + 排气口
	_part(_visual, Vector3(0, 2.62, 0.45), Vector3(1.5, 0.62, 2.2), white, Vector3.ZERO, 0, 0.4)
	for lr in [-1.0, 1.0]:
		_part(_visual, Vector3(lr * 0.82, 2.55, 1.15), Vector3(0.22, 0.34, 0.8), dark,
				Vector3(deg_to_rad(90), 0, 0), 1)
	# 尾梁（渐细用两段圆柱）+ 水平安定面 + 垂直尾翼
	_part(_visual, Vector3(0, 1.95, 3.1), Vector3(0.62, 3.4, 0.62), red,
			Vector3(deg_to_rad(88), 0, 0), 1, 0.4)
	_part(_visual, Vector3(0, 2.12, 5.6), Vector3(0.4, 2.2, 0.4), white,
			Vector3(deg_to_rad(86), 0, 0), 1, 0.4)
	_part(_visual, Vector3(0, 2.25, 5.2), Vector3(2.3, 0.1, 0.62), red)
	_part(_visual, Vector3(0, 2.75, 6.35), Vector3(0.12, 1.5, 0.85), red,
			Vector3(deg_to_rad(-12), 0, 0))
	_part(_visual, Vector3(0, 1.85, 6.45), Vector3(0.1, 0.8, 0.6), yellow,
			Vector3(deg_to_rad(14), 0, 0))
	# 尾桨（右侧面，绕 X 轴转）+ 桨尖黄
	_tail_rotor = Node3D.new()
	_tail_rotor.position = Vector3(0.28, 2.8, 6.35)
	_visual.add_child(_tail_rotor)
	_part(_tail_rotor, Vector3.ZERO, Vector3(0.07, 1.9, 0.16), dark)
	_part(_tail_rotor, Vector3(0, 0.86, 0), Vector3(0.08, 0.24, 0.17), yellow)
	_part(_tail_rotor, Vector3(0, -0.86, 0), Vector3(0.08, 0.24, 0.17), yellow)
	_part(_visual, Vector3(0.14, 2.8, 6.35), Vector3(0.3, 0.3, 0.3), grey, Vector3.ZERO, 2)
	# 滑橇起落架：两根纵管 + 前后支柱
	for lr in [-1.0, 1.0]:
		_part(_visual, Vector3(lr * 0.95, 0.14, 0.1), Vector3(0.14, 4.6, 0.14), grey,
				Vector3(deg_to_rad(90), 0, 0), 1)
		_part(_visual, Vector3(lr * 0.95, 0.3, -2.05), Vector3(0.13, 0.9, 0.13), grey,
				Vector3(deg_to_rad(52), 0, 0), 1)
		for zz in [-1.15, 1.25]:
			_part(_visual, Vector3(lr * 0.82, 0.48, zz), Vector3(0.11, 0.85, 0.11), grey,
					Vector3(0, 0, lr * deg_to_rad(18)), 1)
	# 主旋翼：桅杆 + 桨毂 + 4 桨叶（黄尖），整组绕 Y 转
	_part(_visual, Vector3(0, 3.05, 0.25), Vector3(0.2, 0.55, 0.2), dark, Vector3.ZERO, 1)
	_rotor = Node3D.new()
	_rotor.position = Vector3(0, 3.36, 0.25)
	_visual.add_child(_rotor)
	_part(_rotor, Vector3.ZERO, Vector3(0.55, 0.3, 0.55), dark, Vector3.ZERO, 2)
	for i in 4:
		var blade := Node3D.new()
		blade.rotation.y = float(i) * PI / 2.0
		_rotor.add_child(blade)
		_part(blade, Vector3(2.75, 0, 0), Vector3(5.0, 0.06, 0.34), dark)
		_part(blade, Vector3(5.02, 0, 0), Vector3(0.55, 0.07, 0.35), yellow)
	# 机头探照灯 + 机身两侧红闪灯（夜里醒目）
	var lamp := SpotLight3D.new()
	lamp.position = Vector3(0, 1.1, -2.25)
	lamp.rotation_degrees = Vector3(-18, 0, 0)
	lamp.spot_range = 40.0
	lamp.spot_angle = 30.0
	lamp.light_energy = 2.4
	lamp.visible = false
	lamp.name = "SearchLight"
	_visual.add_child(lamp)
	_build_cockpit()
	for lr in [-1.0, 1.0]:
		var beacon := OmniLight3D.new()
		beacon.position = Vector3(lr * 1.15, 2.1, 0.4)
		beacon.light_color = Color(1.0, 0.2, 0.15)
		beacon.light_energy = 0.0
		beacon.omni_range = 6.0
		beacon.name = "Beacon"
		_visual.add_child(beacon)

## 第一人称座舱内饰（visual 坐标，机头 -z、飞行员右座 +x）：仪表板
## （表盘阵列/姿态球/多功能屏/数字高度速度）+ 周期变距杆（随输入
## 倾斜）+ 总距杆 + 脚蹬 + 双座椅 + 风挡框/顶棚/后舱隔板。全部在
## 机身包络内，第三人称藏在不透明座舱玻璃/机身内不可见。
func _build_cockpit() -> void:
	var root := Node3D.new()
	root.name = "Cockpit"
	_visual.add_child(root)
	var panel := Color.html("#1e2126")
	var trim_c := Color.html("#333842")
	var seat_c := Color.html("#4a3b2c")
	var dark := Color.html("#121418")
	# 地板 + 中央控制台（开关点阵）
	_part(root, Vector3(0, 0.6, -0.7), Vector3(1.9, 0.1, 2.7), Color.html("#26282e"))
	_part(root, Vector3(0, 0.92, -1.15), Vector3(0.44, 0.52, 1.25), trim_c)
	for i in 6:
		_part(root, Vector3(-0.12 + float(i % 3) * 0.12, 1.2, -1.5 + float(i / 3) * 0.35),
				Vector3(0.05, 0.03, 0.05),
				Color.html("#f2c230") if i % 2 == 0 else Color.html("#19d3c5"))
	# 仪表板 + 遮光罩
	_part(root, Vector3(0, 1.4, -1.86), Vector3(1.9, 0.72, 0.26), panel,
			Vector3(deg_to_rad(10), 0, 0))
	_part(root, Vector3(0, 1.88, -1.78), Vector3(1.9, 0.07, 0.52), dark)
	# 表盘阵列 4x2（白圈+深面，朝飞行员 +z）
	for row in 2:
		for col in 4:
			var gx := -0.66 + float(col) * 0.44
			var gy := 1.62 - float(row) * 0.38
			_part(root, Vector3(gx, gy, -1.71), Vector3(0.26, 0.04, 0.26),
					Color.html("#d8dde6"), Vector3(PI / 2, 0, 0), 1)
			_part(root, Vector3(gx, gy, -1.69), Vector3(0.2, 0.045, 0.2),
					Color.html("#141c28"), Vector3(PI / 2, 0, 0), 1)
	# 姿态球（蓝天/棕地）+ 多功能屏（自发光绿）
	_part(root, Vector3(0.44, 1.62, -1.63), Vector3(0.26, 0.26, 0.1),
			Color.html("#2b6cb0"), Vector3.ZERO, 2)
	_part(root, Vector3(0.44, 1.55, -1.63), Vector3(0.26, 0.12, 0.1),
			Color.html("#7a5230"), Vector3.ZERO, 2)
	var screen := _part(root, Vector3(-0.44, 1.24, -1.66), Vector3(0.52, 0.34, 0.03), dark)
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color.html("#0b3d2e")
	smat.emission_enabled = true
	smat.emission = Color.html("#2ee6a8")
	smat.emission_energy_multiplier = 0.7
	screen.material_override = smat
	# 数字高度/速度（朝飞行员）
	_dash_label = Label3D.new()
	_dash_label.text = "0 km/h\n0 m"
	_dash_label.font = WB.system_font()
	_dash_label.font_size = 56
	_dash_label.pixel_size = 0.0012
	_dash_label.modulate = Color(0.75, 1.0, 0.9)
	_dash_label.position = Vector3(-0.05, 1.74, -1.58)
	root.add_child(_dash_label)
	# 周期变距杆（飞行员两腿间，随前后/横向输入倾斜）+ 握把
	_stick = Node3D.new()
	_stick.position = Vector3(0.44, 0.66, -1.42)
	root.add_child(_stick)
	_part(_stick, Vector3(0, 0.42, 0), Vector3(0.055, 0.85, 0.055), dark,
			Vector3.ZERO, 1)
	_part(_stick, Vector3(0, 0.88, 0), Vector3(0.09, 0.16, 0.09), dark,
			Vector3(deg_to_rad(18), 0, 0))
	_part(_stick, Vector3(0.02, 0.96, -0.03), Vector3(0.1, 0.09, 0.1),
			Color.html("#f0c8a0"), Vector3.ZERO, 2) # 手握杆头
	# 总距杆（座椅外侧）+ 脚蹬
	_part(root, Vector3(0.92, 0.85, -0.85), Vector3(0.06, 0.75, 0.06), dark,
			Vector3(deg_to_rad(-38), 0, 0), 1)
	_part(root, Vector3(0.92, 1.16, -1.08), Vector3(0.09, 0.09, 0.2), dark)
	for px in [0.24, 0.64]:
		_part(root, Vector3(px, 0.78, -1.6), Vector3(0.2, 0.26, 0.04), trim_c,
				Vector3(deg_to_rad(-32), 0, 0))
	# 双座椅（飞行员右座 +x，眼位在其上方）+ 安全带色条
	for sx in [0.44, -0.44]:
		_part(root, Vector3(sx, 0.86, -0.62), Vector3(0.66, 0.18, 0.66), seat_c)
		_part(root, Vector3(sx, 1.3, -0.28), Vector3(0.66, 0.95, 0.17), seat_c,
				Vector3(deg_to_rad(9), 0, 0))
		_part(root, Vector3(sx, 1.9, -0.36), Vector3(0.38, 0.26, 0.14), seat_c)
		_part(root, Vector3(sx, 1.32, -0.38), Vector3(0.12, 0.8, 0.03),
				Color.html("#c62f2f"), Vector3(deg_to_rad(9), 0, deg_to_rad(18)))
	# 风挡中柱/侧柱 + 顶棚 + 顶置面板 + 门内衬 + 后舱隔板
	_part(root, Vector3(0, 2.0, -2.02), Vector3(0.08, 1.15, 0.08), trim_c,
			Vector3(deg_to_rad(-16), 0, 0))
	for lr in [-1.0, 1.0]:
		_part(root, Vector3(lr * 0.94, 1.95, -1.72), Vector3(0.1, 1.25, 0.12),
				trim_c, Vector3(deg_to_rad(-14), 0, lr * deg_to_rad(6)))
		_part(root, Vector3(lr * 1.0, 1.05, -0.7), Vector3(0.07, 0.85, 2.3), trim_c)
	_part(root, Vector3(0, 2.52, -0.55), Vector3(1.95, 0.09, 2.5),
			Color.html("#7d838d"))
	_part(root, Vector3(0, 2.42, -1.45), Vector3(1.3, 0.07, 0.65), panel,
			Vector3(deg_to_rad(14), 0, 0))
	for i in 8:
		_part(root, Vector3(-0.49 + float(i) * 0.14, 2.38, -1.5),
				Vector3(0.06, 0.04, 0.06),
				Color.html("#f2c230") if i % 3 == 0 else Color.html("#4a5160"))
	_part(root, Vector3(0, 1.55, 0.55), Vector3(1.95, 2.0, 0.1), trim_c)
	_part(root, Vector3(0, 1.95, 0.49), Vector3(0.9, 0.6, 0.04),
			Color(0.62, 0.8, 0.92, 0.35))

func set_joystick(j: VirtualJoystick) -> void:
	_joystick = j

func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if not enabled:
		_btn_up = false
		_btn_down = false
		_cam_touch = -1
		_cam_mouse = false

func set_camera_far(far_m: float) -> void:
	if _camera != null:
		_camera.far = far_m

## HUD 升降按钮（按住生效），与玩家飞行升降同接口。
## 第一/第三人称驾驶切换（上车继承步行人称，集成方视角按钮调）。
## 第一人称座舱眼位看仪表板/操纵杆，滑动转头限角；切回恢复环绕。
func set_first_person(on: bool) -> void:
	_first_person = on
	_head_yaw = 0.0
	_head_pitch = 0.0
	if not on:
		_cam_yaw_off = 0.0
		_cam_pitch = deg_to_rad(16.0)
		_cam_snap = true

func is_first_person() -> bool:
	return _first_person

func set_vertical(dir: float, pressed: bool) -> void:
	if dir > 0.0:
		_btn_up = pressed
	else:
		_btn_down = pressed

func distance_to_player(player: Node3D) -> float:
	return global_position.distance_to(player.global_position)

## 高度（距地面碰撞面，m）与水平速度（km/h），HUD 状态显示用。
func altitude_m() -> float:
	return maxf(global_position.y, 0.0)

func speed_kmh() -> float:
	return Vector2(velocity.x, velocity.z).length() * 3.6

func rotor_ratio() -> float:
	return _rotor_speed

func is_airborne() -> bool:
	return global_position.y > 0.8

func _set_collision_enabled(node: Node, enabled: bool) -> void:
	for child in node.get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", not enabled)

func start_driving(player: Node3D) -> bool:
	if driving or not input_enabled or player == null:
		return false
	if bool(player.get("flying")):
		return false
	if distance_to_player(player) > 5.5:
		return false
	driving = true
	_auto_land = false
	_player = player
	_yaw = rotation.y
	player.visible = false
	player.set_physics_process(false)
	_set_collision_enabled(player, false)
	if player.has_method("release_input_state"):
		player.call("release_input_state")
	_cam_yaw_off = 0.0
	_cam_pitch = deg_to_rad(16.0)
	_cam_idle = 0.0
	_cam_touch = -1
	_cam_mouse = false
	_cam_snap = true
	_camera.make_current()
	driving_changed.emit(true)
	return true

## 下机：必须落地停稳。空中/滑行中拒绝并 exit_denied，返回 false。
func stop_driving() -> bool:
	if not driving or _pending_stop:
		return false
	if is_airborne() or Vector2(velocity.x, velocity.z).length() > 1.5 \
			or absf(velocity.y) > 1.2:
		exit_denied.emit("直升机还没落地停稳，不能下机")
		return false
	_pending_stop = true
	return true

## 传送/复位前显式脱离：恢复玩家，飞机留在原地；空中则自动缓降落地。
func detach_for_teleport() -> void:
	_pending_stop = false
	if not driving:
		return
	driving = false
	_btn_up = false
	_btn_down = false
	_auto_land = is_airborne()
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
	_btn_up = false
	_btn_down = false
	velocity = Vector3.ZERO
	if _player != null and is_instance_valid(_player):
		_player.global_position = _find_exit_pos()
		if _player.has_method("set_yaw_deg"):
			_player.call("set_yaw_deg", -rad_to_deg(_yaw))
		_player.reset_physics_interpolation()
		_player.visible = true
		_player.set_physics_process(true)
		_set_collision_enabled(_player, true)
		if _player.get("camera") != null:
			(_player.get("camera") as Camera3D).make_current()
		_player = null
	driving_changed.emit(false)

## 下机落点：左右/前后逐个查玩家胶囊，全占退到左侧上方落下。
func _find_exit_pos() -> Vector3:
	var basis_yaw := Basis(Vector3.UP, _yaw)
	var dirs: Array[Vector3] = [basis_yaw.x, -basis_yaw.x, -basis_yaw.z, basis_yaw.z]
	for dist in [2.6, 3.6]:
		for dir in dirs:
			var flat := Vector3(dir.x, 0, dir.z).normalized()
			var pos: Vector3 = global_position + flat * dist
			pos.y = global_position.y + 0.05
			if _capsule_free(pos):
				return pos
	var side := basis_yaw.x
	return global_position + Vector3(side.x * 2.6, 1.0, side.z * 2.6)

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
	if _first_person: # 座舱内转头看左右，限角
		_head_yaw = clampf(_head_yaw + delta_px.x * 0.0045,
				deg_to_rad(-72), deg_to_rad(72))
		_head_pitch = clampf(_head_pitch - delta_px.y * 0.0045,
				deg_to_rad(-36), deg_to_rad(32))
		_cam_idle = 0.0
		return
	_cam_yaw_off = wrapf(_cam_yaw_off - delta_px.x * CAM_SENSITIVITY, -PI, PI)
	_cam_pitch = clampf(_cam_pitch + delta_px.y * CAM_SENSITIVITY,
			CAM_PITCH_MIN, CAM_PITCH_MAX)
	_cam_idle = 0.0

## 驾驶中右半屏拖动环绕相机（左半屏留摇杆，多点触控按 index 隔离）。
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
	# 旋翼转速：驾驶中加速到全速，下机/自动落地后减速停转
	var rotor_target := 1.0 if (driving or _auto_land) else 0.0
	_rotor_speed = move_toward(_rotor_speed, rotor_target, delta / 2.6)
	_rotor.rotation.y += ROTOR_FULL * _rotor_speed * delta
	_tail_rotor.rotation.x += ROTOR_FULL * 4.2 * _rotor_speed * delta
	# 红闪灯随旋翼转速闪烁
	var blink: float = (0.4 + 0.4 * sin(Time.get_ticks_msec() * 0.012)) \
			if _rotor_speed > 0.15 else 0.0
	for child in _visual.get_children():
		if child is OmniLight3D:
			(child as OmniLight3D).light_energy = blink

	var fwd_in := 0.0 ## 前后（+前）
	var turn_in := 0.0 ## 转向（+右转）
	var strafe_in := 0.0 ## 左右平移（+右，Q/E）
	var lift_in := 0.0
	if driving and input_enabled:
		if _joystick != null:
			fwd_in = -_joystick.value.y
			turn_in = _joystick.value.x
		if Input.is_physical_key_pressed(KEY_W):
			fwd_in += 1.0
		if Input.is_physical_key_pressed(KEY_S):
			fwd_in -= 1.0
		if Input.is_physical_key_pressed(KEY_A):
			turn_in -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			turn_in += 1.0
		if Input.is_physical_key_pressed(KEY_Q):
			strafe_in -= 1.0
		if Input.is_physical_key_pressed(KEY_E):
			strafe_in += 1.0
		if _btn_up or Input.is_physical_key_pressed(KEY_SPACE):
			lift_in += 1.0
		if _btn_down or Input.is_physical_key_pressed(KEY_CTRL) \
				or Input.is_physical_key_pressed(KEY_C):
			lift_in -= 1.0
		fwd_in = clampf(fwd_in, -1.0, 1.0)
		turn_in = clampf(turn_in, -1.0, 1.0)
		strafe_in = clampf(strafe_in, -1.0, 1.0)
		lift_in = clampf(lift_in, -1.0, 1.0)

	if driving:
		# 转向只在旋翼够速时生效；地面原地可慢转对方向
		if _rotor_speed > 0.55:
			_yaw -= turn_in * 0.85 * delta
		rotation.y = _yaw
		var basis_yaw := Basis(Vector3.UP, _yaw)
		var forward := -basis_yaw.z
		var right := basis_yaw.x
		var can_fly := _rotor_speed > 0.7
		var target_h := Vector3.ZERO
		if can_fly and (is_airborne() or lift_in > 0.05):
			target_h = (forward * fwd_in + right * strafe_in) * MAX_SPEED
			if target_h.length() > MAX_SPEED:
				target_h = target_h.normalized() * MAX_SPEED
		# 水平速度指数趋近目标（惯性感），地面摩擦更强
		var rate := 1.1 if is_airborne() else 3.5
		var blend := 1.0 - exp(-rate * delta)
		velocity.x = lerpf(velocity.x, target_h.x, blend)
		velocity.z = lerpf(velocity.z, target_h.z, blend)
		# 升降：旋翼未够速不离地；空中无输入悬停（垂直速度趋 0）
		var target_vy := 0.0
		if can_fly:
			target_vy = lift_in * (MAX_CLIMB if lift_in > 0.0 else MAX_SINK)
		if not is_airborne() and target_vy < 0.0:
			target_vy = -1.0
		velocity.y = lerpf(velocity.y, target_vy, 1.0 - exp(-2.2 * delta))
		if global_position.y >= CEILING and velocity.y > 0.0:
			velocity.y = 0.0
	elif _auto_land:
		# 无人驾驶自动缓降：水平减速、垂直 -2.2m/s，触地停转
		velocity.x = move_toward(velocity.x, 0.0, 6.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 6.0 * delta)
		velocity.y = -2.2
		if is_on_floor() or global_position.y <= 0.05:
			_auto_land = false
			velocity = Vector3.ZERO
	else:
		# 停放：重力贴地、水平速度清零（被撞也不滑走）
		velocity.x = 0.0
		velocity.z = 0.0
		velocity.y = -1.0 if is_on_floor() else velocity.y - 20.0 * delta

	move_and_slide()
	# 世界边界钳制（与玩家 WORLD_LIMIT 一致量级）
	global_position.x = clampf(global_position.x, -WORLD_LIMIT, WORLD_LIMIT)
	global_position.z = clampf(global_position.z, -WORLD_LIMIT, WORLD_LIMIT)
	if global_position.y > CEILING:
		global_position.y = CEILING
	# 机身姿态：前进低头、平移/转向横滚，停放回正
	var target_pitch := clampf(fwd_in * 0.16, -0.16, 0.16) if driving else 0.0
	var target_roll := clampf(-strafe_in * 0.14 - turn_in * 0.1, -0.22, 0.22) \
			if driving else 0.0
	_visual.rotation.x = lerpf(_visual.rotation.x, target_pitch, delta * 2.5)
	_visual.rotation.z = lerpf(_visual.rotation.z, target_roll, delta * 2.5)
	# 周期变距杆随前后/横向输入倾斜 + 仪表数字高度/速度
	if _stick != null:
		_stick.rotation.x = lerpf(_stick.rotation.x,
				-fwd_in * 0.28 if driving else 0.0, delta * 6.0)
		_stick.rotation.z = lerpf(_stick.rotation.z,
				-strafe_in * 0.28 if driving else 0.0, delta * 6.0)
	if _dash_label != null and driving:
		_dash_label.text = "%d km/h\n%d m" % [int(round(speed_kmh())),
				int(round(altitude_m()))]
	# 驾驶中同步玩家本体（天气/小地图/地点读玩家坐标即飞机坐标）
	if driving and _player != null and is_instance_valid(_player):
		_player.global_position = global_position
	if driving:
		_update_camera(delta)

func _update_camera(delta: float) -> void:
	if _first_person:
		# 飞行员右座眼位（visual 坐标含机身姿态），看仪表板/操纵杆
		var eye := _visual.global_transform * Vector3(0.44, 2.0, -0.86) # 须在座舱玻璃球内，否则被不透明玻璃挡住
		_camera.global_transform = Transform3D(
				Basis.from_euler(Vector3(-0.16 + _head_pitch
						+ _visual.rotation.x, _yaw - _head_yaw,
						_visual.rotation.z * 0.8)), eye)
		return
	_cam_idle += delta
	if _cam_touch == -1 and not _cam_mouse and _cam_idle > CAM_RECENTER_DELAY \
			and Vector2(velocity.x, velocity.z).length() > 2.0:
		_cam_yaw_off = move_toward(_cam_yaw_off, 0.0, delta * 0.3)
		_cam_pitch = move_toward(_cam_pitch, deg_to_rad(16.0), delta * 0.18)
	var pivot := global_position + Vector3(0, 2.2, 0)
	var forward := -Basis(Vector3.UP, _yaw).z
	var back := Basis(Vector3.UP, _cam_yaw_off) * (-forward)
	var cam_dir := (back * cos(_cam_pitch) + Vector3.UP * sin(_cam_pitch)).normalized()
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
		cam_pos = pivot + (cam_pos - pivot).normalized() * maxf(dist - 0.4, 2.0)
	if _cam_snap:
		_camera.global_position = cam_pos
		_cam_snap = false
	else:
		_camera.global_position = _camera.global_position.lerp(cam_pos,
				1.0 - exp(-6.0 * delta))
	_camera.look_at(pivot + forward * 3.0, Vector3.UP)
