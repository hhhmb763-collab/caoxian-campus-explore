class_name EBike
extends CharacterBody3D
## 两轮小电车（电动自行车）：程序化建模，生成在玩家身旁，靠近点「驾驶」进入，
## 第三人称跟随视角，摇杆油门/刹车/转向，最高约 40km/h，倒车低速，倾斜转弯。
## 接口：spawn_beside(player) 生成/移至身旁；start_driving(player)/stop_driving()；
## set_joystick(j)；toggle_light()；signal driving_changed(bool)。
## 驾驶与飞行互斥由集成方保证（驾驶中禁用飞行按钮）。HUD 按钮 M3 集成。

signal driving_changed(driving: bool)

const MAX_SPEED := 11.1 # 40 km/h
const MAX_REVERSE := 3.0

var driving: bool = false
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
	_build_model()
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.75
	cs.shape = cap
	cs.rotation.z = PI / 2.0
	cs.position.y = 0.5
	add_child(cs)
	_camera = Camera3D.new()
	_camera.fov = 65.0
	_camera.far = 900.0
	add_child(_camera)
	visible = false
	set_physics_process(false)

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
	# 骑行人形（驾驶时显示，校服蓝黑）
	_rider = Node3D.new()
	_rider.visible = false
	_visual.add_child(_rider)
	_part(_rider, Vector3(0, 1.28, 0.28), Vector3(0.42, 0.62, 0.26), Color.html("#2b4a8c"), Vector3(deg_to_rad(8), 0, 0))
	_part(_rider, Vector3(0, 1.78, 0.22), Vector3(0.26, 0.3, 0.26), Color.html("#f0c8a0"))
	_part(_rider, Vector3(0, 1.92, 0.24), Vector3(0.28, 0.12, 0.28), dark)
	for lr in [-1.0, 1.0]:
		_part(_rider, Vector3(lr * 0.28, 1.32, -0.05), Vector3(0.11, 0.55, 0.11), Color.html("#2b4a8c"), Vector3(deg_to_rad(48), 0, lr * deg_to_rad(10)))
		_part(_rider, Vector3(lr * 0.2, 0.72, 0.12), Vector3(0.14, 0.55, 0.14), Color.html("#23262b"), Vector3(deg_to_rad(-38), 0, 0))
	# 车灯光源
	_headlight = SpotLight3D.new()
	_headlight.position = Vector3(0, 1.02, -0.68)
	_headlight.rotation_degrees = Vector3(-8, 180, 0)
	_headlight.spot_range = 26.0
	_headlight.spot_angle = 32.0
	_headlight.light_energy = 2.2
	_headlight.visible = false
	_visual.add_child(_headlight)

var _rider: Node3D

func set_joystick(j: VirtualJoystick) -> void:
	_joystick = j

## 在玩家身旁空地生成；已有则移至身旁。尝试四个方向避开建筑/玩家重叠。
func spawn_beside(player: Node3D) -> void:
	var basis_yaw := player.global_transform.basis
	var candidates := [basis_yaw.x, -basis_yaw.x, -basis_yaw.z, basis_yaw.z]
	var space := get_world_3d().direct_space_state
	var placed := false
	for dir in candidates:
		var pos: Vector3 = player.global_position + Vector3(dir.x, 0, dir.z).normalized() * 2.4
		pos.y = player.global_position.y + 0.1
		var query := PhysicsShapeQueryParameters3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.5
		cap.height = 1.8
		query.shape = cap
		query.transform = Transform3D(Basis.IDENTITY, pos + Vector3(0, 0.6, 0))
		query.collision_mask = 1
		if space.intersect_shape(query, 4).is_empty():
			global_position = pos
			placed = true
			break
	if not placed:
		global_position = player.global_position + Vector3(2.4, 0.1, 0)
	_yaw = player.rotation.y
	rotation.y = _yaw
	_speed = 0.0
	visible = true
	_spawned = true
	set_physics_process(true)

func is_spawned() -> bool:
	return _spawned

func distance_to_player(player: Node3D) -> float:
	return global_position.distance_to(player.global_position) if _spawned else INF

func start_driving(player: Node3D) -> bool:
	if driving or not _spawned:
		return false
	driving = true
	_player = player
	player.visible = false
	player.set_physics_process(false)
	_rider.visible = true
	_camera.make_current()
	driving_changed.emit(true)
	return true

func stop_driving() -> void:
	if not driving:
		return
	driving = false
	_speed = 0.0
	_rider.visible = false
	if _player != null:
		var side := global_transform.basis.x
		_player.global_position = global_position + Vector3(side.x, 0.2, side.z)
		_player.rotation.y = _yaw
		_player.visible = true
		_player.set_physics_process(true)
		if _player.get("camera") != null:
			(_player.get("camera") as Camera3D).make_current()
		_player = null
	driving_changed.emit(false)

func toggle_light() -> bool:
	_light_on = not _light_on
	_headlight.visible = _light_on
	return _light_on

func _physics_process(delta: float) -> void:
	var throttle := 0.0
	var steer := 0.0
	if driving:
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
	# 第三人称跟随相机
	if driving:
		var cam_pos := global_position - forward * 6.5 + Vector3(0, 3.0, 0)
		_camera.global_position = _camera.global_position.lerp(cam_pos, minf(1.0, delta * 5.0)) \
			if _camera.global_position != Vector3.ZERO else cam_pos
		_camera.look_at(global_position + forward * 4.0 + Vector3(0, 1.2, 0), Vector3.UP)
