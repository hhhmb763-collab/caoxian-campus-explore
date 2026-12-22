class_name EBike
extends CharacterBody3D
## 两轮小电车（电动自行车）：程序化建模，生成在玩家身旁，靠近点「驾驶」进入，
## 第三人称跟随视角（驾驶中右半屏拖动/鼠标拖动环绕相机，松手保持、
## 行驶中数秒后缓慢回正到车后；摇杆油门/刹车/转向多点触控互不干扰），
## 最高约 40km/h，倒车低速，倾斜转弯。骑手为 Kenney 模型 drive 坐姿。
## 接口：spawn_beside(player) 生成/移至身旁；start_driving(player)/stop_driving()；
## set_joystick(j)；toggle_light()；signal driving_changed(bool)。
## 驾驶与飞行互斥由集成方保证（驾驶中禁用飞行按钮）。HUD 按钮 M3 集成。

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
static var _mat_cache: Dictionary = {}

static func _mat(c: Color) -> StandardMaterial3D:
	var key := c.to_html()
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.6
		_mat_cache[key] = m
	return _mat_cache[key]

func _part(parent: Node3D, pos: Vector3, size: Vector3, color: Color, rot: Vector3 = Vector3.ZERO, cyl: bool = false) -> MeshInstance3D:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 0.5
		_cyl_mesh.bottom_radius = 0.5
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 16
	var mi := MeshInstance3D.new()
	mi.mesh = _cyl_mesh if cyl else _box_mesh
	mi.material_override = _mat(color)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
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
	# 车把 + 后视镜
	_part(_visual, Vector3(0, 1.18, -0.46), Vector3(0.58, 0.05, 0.05), dark)
	for lr in [-1.0, 1.0]:
		_part(_visual, Vector3(lr * 0.3, 1.3, -0.46), Vector3(0.03, 0.24, 0.03), chrome)
		_part(_visual, Vector3(lr * 0.32, 1.44, -0.46), Vector3(0.16, 0.11, 0.03), dark)
	# 脚踏板 + 车身主体 + 座椅 + 后备箱
	_part(_visual, Vector3(0, 0.3, -0.05), Vector3(0.4, 0.07, 0.62), dark)
	_part(_visual, Vector3(0, 0.52, 0.32), Vector3(0.42, 0.5, 0.72), body)
	_part(_visual, Vector3(0, 0.86, 0.3), Vector3(0.4, 0.14, 0.78), dark)
	_part(_visual, Vector3(0, 0.98, 0.78), Vector3(0.42, 0.34, 0.4), body)
	_part(_visual, Vector3(0, 0.72, 0.98), Vector3(0.24, 0.1, 0.05), Color.html("#d92b2b"))
	# 骑手（驾驶时显示）：Kenney 模型 drive 坐姿 + 校服换色 + 书包/帽子，
	# 与主角同一人；模型不可用回退盒子人形（下肢前倾搭脚踏，不穿车身）。
	_rider = Node3D.new()
	_rider.visible = false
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

## 当前环绕相机偏移（自测/诊断用）：[yaw_off, pitch] 弧度。
func camera_offset() -> Vector2:
	return Vector2(_cam_yaw_off, _cam_pitch)

func _rotate_cam(delta_px: Vector2) -> void:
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
	_rider.visible = true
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
	_rider.visible = false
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
	_rider.visible = false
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
	# CR-09 驾驶中每物理帧同步玩家本体到电车(碰撞已禁用):
	# 天气/打卡/地点/对话/小地图读玩家坐标即电车坐标,不再冻结在上车点
	if driving and _player != null and is_instance_valid(_player):
		_player.global_position = global_position
	# 第三人称环绕跟随相机：机位 = 枢轴 + 车后方向按拖动 yaw/pitch 偏移
	# 环绕（旧版每帧硬重置车后且无拖动入口，驾驶中滑不动视角）；
	# 松手保持，行驶中 2.5s 无拖动后缓慢回正。射线防穿墙同 CR-33。
	if driving:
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
