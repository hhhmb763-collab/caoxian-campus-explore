class_name Player
extends CharacterBody3D
## 第一人称玩家：步行 / 疾跑 / 跳跃 / 飞行，键盘 + 鼠标 + 触屏 + 虚拟摇杆。
## 坐标约定与校园一致：x 东、z 南、y 上，1 单位 = 1 米。
## 节点原点在脚底，胶囊高 1.7m、半径 0.35m，相机眼高 1.62m。
## 集成方式：var p := Player.new(); add_child(p); p.setup(spawn, yaw_deg)
##           p.set_joystick(hud.joystick)（或 hud.bind_player(p) 自动接好）

signal fly_changed(enabled: bool)

const WALK_SPEED := 4.6
const SPRINT_SPEED := 8.0
const FLY_SPEED := 22.0
const FLY_SPRINT_SPEED := 40.0
const FLY_VERTICAL_RATIO := 0.65 ## 飞行升降速度 = 飞行速度 × 此比例
const GRAVITY := 20.0
const JUMP_VELOCITY := 6.6 ## 跳高约 1.1m
const MAX_FALL_SPEED := 32.0
const EYE_HEIGHT := 1.62
const CAPSULE_RADIUS := 0.35
const CAPSULE_HEIGHT := 1.7
const WORLD_LIMIT := 340.0 ## 水平位置钳制范围（±340m）
const MAX_HEIGHT := 220.0
const PITCH_LIMIT := deg_to_rad(80.0)
const MOUSE_SENSITIVITY := 0.0042 ## 弧度/像素
const TOUCH_SENSITIVITY := 0.005

var flying: bool = false
var camera: Camera3D
var input_enabled: bool = true ## CR-05 模态(设置/地图)打开时由集成方关,键盘/触屏/摇杆全查此开关

var _joystick: VirtualJoystick
var _spawn_pos: Vector3 = Vector3.ZERO
var _spawn_yaw_deg: float = 0.0
var _yaw: float = 0.0 ## 弧度，0 朝北(-Z)，增大向东转（顺时针俯视）
var _pitch: float = 0.0 ## 弧度，正值抬头
var _btn_up: bool = false ## HUD 上升按钮按住中
var _btn_down: bool = false ## HUD 下降按钮按住中
var _mouse_looking: bool = false
var _look_touch: int = -1 ## 正在转视角的触摸点 index
var _jump_buffer: float = 0.0
var _coyote: float = 0.0

func _init() -> void:
	floor_snap_length = 0.35
	floor_max_angle = deg_to_rad(50.0)
	safe_margin = 0.04
	var shape := CapsuleShape3D.new()
	shape.radius = CAPSULE_RADIUS
	shape.height = CAPSULE_HEIGHT
	var cs := CollisionShape3D.new()
	cs.name = "Collision"
	cs.shape = shape
	cs.position = Vector3(0, CAPSULE_HEIGHT * 0.5, 0)
	add_child(cs)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.position = Vector3(0, EYE_HEIGHT, 0)
	camera.fov = 68.0
	camera.near = 0.08
	camera.far = 1500.0
	add_child(camera)

func _ready() -> void:
	camera.make_current()

## 设置出生点与初始朝向(仅开局调用;CR-22 传送走 teleport 不改重生点)。
## spawn_pos 为脚底位置（地面 y≈0）；yaw_deg：0 朝北(-Z)，90 朝东，180 朝南。
func setup(spawn_pos: Vector3, yaw_deg: float) -> void:
	_spawn_pos = spawn_pos
	_spawn_yaw_deg = yaw_deg
	_respawn()
	if is_inside_tree():
		camera.make_current()

## CR-22 传送:只移位置/朝向,不改出生点(掉出世界仍回开局出生点)。
func teleport(pos: Vector3, yaw_deg: float) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_clear_input_state()
	set_yaw_deg(yaw_deg)
	_pitch = 0.0
	_apply_rotation()
	if is_inside_tree():
		reset_physics_interpolation()

## CR-08 统一朝向入口:同步内部 _yaw 与节点旋转,禁止外部直写 rotation.y。
func set_yaw_deg(yaw_deg: float) -> void:
	_yaw = deg_to_rad(yaw_deg)
	_apply_rotation()

func yaw_deg() -> float:
	return rad_to_deg(_yaw)

## CR-05 模态开关:关时释放全部按住状态,键盘轮询/事件/摇杆一并失效。
func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if not enabled:
		release_input_state()

func set_joystick(j: VirtualJoystick) -> void:
	_joystick = j

## 切换飞行/步行，返回切换后的状态。飞行时无重力，可升降；
## 切回步行时从当前高度自然下落。
## force=true 供集成方内部强制切换(驾驶互斥/传送落地),绕过模态开关。
func toggle_fly(force: bool = false) -> bool:
	if not input_enabled and not force:
		return flying
	flying = not flying
	if flying:
		motion_mode = MOTION_MODE_FLOATING
		velocity.y = 0.0
	else:
		motion_mode = MOTION_MODE_GROUNDED
		velocity.y = minf(velocity.y, 0.0)
	_btn_up = false
	_btn_down = false
	fly_changed.emit(flying)
	return flying

## 跳跃按钮：步行时跳跃（带 0.15s 输入缓冲）；飞行时向上窜升一下。
func press_jump() -> void:
	if not input_enabled:
		return
	if flying:
		velocity.y = maxf(velocity.y, FLY_SPEED * 0.4)
	else:
		_jump_buffer = 0.15

## 飞行升降按钮：dir=+1 上升、-1 下降，pressed 为按下/松开。
func set_vertical(dir: float, pressed: bool) -> void:
	if not input_enabled and pressed:
		return # 松开(pressed=false)永远放行,防升降卡住
	if dir > 0.0:
		_btn_up = pressed
	elif dir < 0.0:
		_btn_down = pressed

func _clear_input_state() -> void:
	_btn_up = false
	_btn_down = false
	_jump_buffer = 0.0
	_coyote = 0.0
	release_input_state()

func _respawn() -> void:
	# CR-22 重生清全部输入/运动状态:升降/跳跃缓冲/coyote/飞行
	if flying:
		flying = false
		motion_mode = MOTION_MODE_GROUNDED
		fly_changed.emit(false)
	_clear_input_state()
	global_position = _spawn_pos
	velocity = Vector3.ZERO
	# 传送/重生是瞬移：重置物理插值，避免一帧拉丝（官方 Node 文档建议）
	if is_inside_tree():
		reset_physics_interpolation()
	_yaw = deg_to_rad(_spawn_yaw_deg)
	_pitch = 0.0
	_apply_rotation()

func _apply_rotation() -> void:
	# Godot 前方为 -Z；rotation.y 取负使 _yaw 增大时朝东转（与罗盘方位一致）
	rotation.y = -_yaw
	camera.rotation.x = _pitch

func _rotate_view(delta_px: Vector2, sensitivity: float) -> void:
	_yaw += delta_px.x * sensitivity
	_pitch = clampf(_pitch - delta_px.y * sensitivity, -PITCH_LIMIT, PITCH_LIMIT)
	_apply_rotation()

## 释放全部按住状态（模态打开/驾驶/失焦时由 HUD 或系统调用，防卡住）
func release_input_state() -> void:
	_look_touch = -1
	_mouse_looking = false
	_btn_up = false
	_btn_down = false

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release_input_state()

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return # CR-05 模态打开时 F/空格/鼠标/触摸转视角全挡
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo:
			match key.physical_keycode:
				KEY_F:
					toggle_fly()
				KEY_SPACE:
					press_jump()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return # 触摸模拟的鼠标事件交给触摸分支，避免重复转视角
		if mb.button_index == MOUSE_BUTTON_LEFT and _look_touch == -1:
			_mouse_looking = mb.pressed
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# 触摸模拟鼠标 device 恒为官方常量 DEVICE_ID_EMULATION(-1)，忽略之；
		# 触摸转视角进行中时也忽略真实鼠标移动，避免重复转视角
		if _mouse_looking and _look_touch == -1 \
				and motion.device != InputEvent.DEVICE_ID_EMULATION:
			_rotate_view(motion.relative, MOUSE_SENSITIVITY)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			# 左半屏留给摇杆，右半屏拖动转视角；按钮区由 GUI 先消费，不会到这里
			var vp_w: float = get_viewport().get_visible_rect().size.x
			if _look_touch == -1 and touch.position.x > vp_w * 0.5:
				_look_touch = touch.index
				_mouse_looking = false # 清掉触摸模拟鼠标刚置的状态
		elif touch.index == _look_touch:
			_look_touch = -1 # 含 touch.canceled（pressed=false）：取消也释放
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _look_touch:
			_rotate_view(drag.relative, TOUCH_SENSITIVITY)

func _physics_process(delta: float) -> void:
	# ---- 输入方向：x 右正、y 前正，长度 ≤1（保留摇杆模拟量） ----
	var move := Vector2.ZERO
	# CR-05 模态打开时键盘+摇杆都不产生移动(重力/贴地仍照常结算)
	if input_enabled:
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			move.y += 1.0
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			move.y -= 1.0
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			move.x += 1.0
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			move.x -= 1.0
		if _joystick != null:
			move.x += _joystick.value.x
			move.y += -_joystick.value.y # 摇杆 y 向下为正，前推为负
	if move.length() > 1.0:
		move = move.normalized()
	# CR-18 疾跑:Shift 或触屏摇杆推满(>0.92)自动疾跑
	var sprint: bool = input_enabled and (Input.is_physical_key_pressed(KEY_SHIFT) \
			or (_joystick != null and _joystick.value.length() > 0.92))

	# 朝向的水平前后/左右（飞行也保持水平移动，高度由升降控制）
	var forward := Vector3(sin(_yaw), 0, -cos(_yaw))
	var right := Vector3(cos(_yaw), 0, sin(_yaw))
	var wish: Vector3 = right * move.x + forward * move.y

	var speed: float
	if flying:
		speed = FLY_SPRINT_SPEED if sprint else FLY_SPEED
	else:
		speed = SPRINT_SPEED if sprint else WALK_SPEED
	var target_h: Vector3 = wish * speed
	var rate: float = 10.0 if (flying or is_on_floor()) else 2.5
	var blend: float = 1.0 - exp(-rate * delta)
	velocity.x = lerpf(velocity.x, target_h.x, blend)
	velocity.z = lerpf(velocity.z, target_h.z, blend)

	if flying:
		var v_in: float = 0.0
		if input_enabled and (_btn_up or Input.is_physical_key_pressed(KEY_SPACE) \
				or Input.is_physical_key_pressed(KEY_E)):
			v_in += 1.0
		if input_enabled and (_btn_down or Input.is_physical_key_pressed(KEY_CTRL) \
				or Input.is_physical_key_pressed(KEY_C) \
				or Input.is_physical_key_pressed(KEY_Q)):
			v_in -= 1.0
		var target_y: float = v_in * speed * FLY_VERTICAL_RATIO
		velocity.y = lerpf(velocity.y, target_y, 1.0 - exp(-8.0 * delta))
	else:
		_jump_buffer = maxf(_jump_buffer - delta, 0.0)
		if is_on_floor():
			_coyote = 0.12
		else:
			_coyote = maxf(_coyote - delta, 0.0)
		if _jump_buffer > 0.0 and (is_on_floor() or _coyote > 0.0):
			velocity.y = JUMP_VELOCITY
			_jump_buffer = 0.0
			_coyote = 0.0
		elif is_on_floor():
			if velocity.y < 0.0:
				velocity.y = -1.5 # 贴地，保证下坡/台阶不飘
		else:
			velocity.y = maxf(velocity.y - GRAVITY * delta, -MAX_FALL_SPEED)

	move_and_slide()

	# ---- 世界边界与掉出保护 ----
	var pos: Vector3 = global_position
	pos.x = clampf(pos.x, -WORLD_LIMIT, WORLD_LIMIT)
	pos.z = clampf(pos.z, -WORLD_LIMIT, WORLD_LIMIT)
	if pos.y > MAX_HEIGHT:
		pos.y = MAX_HEIGHT
		velocity.y = minf(velocity.y, 0.0)
	global_position = pos
	if pos.y < -15.0:
		_respawn()
