class_name GuardEasterEgg
extends Node3D
## 门卫追逃学彩蛋（v0.2.0，REQUIREMENTS #59）：玩家出校门（越过校园围墙
## 边界）触发，门卫从门卫室冲出按玩家方式追赶——步行跑步追、骑电车骑
## 电车追、开汽车开巡逻车追、飞行/直升机地面开车追赶喊话（不骑直升机）；
## 速度按「约 5 秒必抓」公式动态匹配（略快于玩家且随剩余时间收紧），
## 抓到时气泡喊话，随后黑屏淡入→人回出生点、载具回原停放点/校门内→
## 大字「叫你逃学，好好学习」停留约 2.3 秒→黑屏淡出。
## 地图传送/复位按钮经 notify_teleport() 取消追赶且不误触发（边沿触发：
## 必须先在校内、再越界才触发；传送到校外/在校外开启开关都不触发，
## 须重新进校再出校）。设置开关默认开、持久化（settings.gd），关闭后
## 出校门自由探索（门卫仍在门卫室门口站岗，不追赶）。
## 集成（main.gd 最小接入）：setup(player, bike, heli, cars, 出生点,
## 出生朝向, 开关初值)；_process 里以 is_freezing() 冻结输入（抓到黑屏期）；
## 复位/传送后调 notify_teleport()；设置面板信号接 set_enabled()。
## 门卫外观：Quaternius 真实人物（CC0，与 NPC 同模型）+ 教师装贴图运行时
## 改色为保安深蓝制服 + 保安帽/反光带/胸牌；电车/巡逻车程序化建模
## （与 vehicle.gd 同风格，巡逻车带红蓝警灯与透明车窗可见驾驶员）。

signal chase_started(mode: String) ## mode: foot/bike/car/air
signal caught(mode: String)

const POST_POS := Vector3(-64.6, 0.0, 158.2) ## 门卫室（landmarks: 中心 -69,154）东南角门口
const GATE_PASSAGE := Vector3(-41.0, 0.0, 164.0) ## 伸缩门东侧通行口外
const CATCH_TIME := 5.0 ## 约 5 秒必抓（公式目标）
const FORCE_CATCH_TIME := 5.2 ## 超时强制判定，保证 100%
const MODEL_PATH := "res://assets/models/quaternius_character_male.glb"
const ANIM_PATH := "res://assets/models/quaternius_animations.glb"
const UNIFORM_TEXTURE := "res://assets/textures/character_male_teacher_512.jpg"
const NAVY := Color(0.114, 0.184, 0.322) # #1d2f52 保安深蓝
const NAVY_DARK := Color(0.078, 0.129, 0.235) # #14213c
const HIVIS := Color(0.847, 0.878, 0.129) # #d8e021 反光黄绿

enum State { IDLE, CHASE, CAUGHT }

var _player: Player
var _bike: EBike
var _heli: Helicopter
var _cars: Array = []
var _spawn_pos := Vector3(-50, 0.3, 152)
var _spawn_yaw_deg := 0.0
var _enabled := true
var _state: int = State.IDLE
var _mode := "foot"
var _chase_t := 0.0
var _caught_t := 0.0
var _teleported := false
var _staged := false ## 截图摆拍：冻结追赶/黑屏时间线，动画照常
var _prev_inside := true
var _prev_pos := Vector3.ZERO
var _player_vel := Vector3.ZERO
var _guard_speed := 0.0
var _bubble_stage := 0
var _half := Vector2(213.5, 163.0) ## 校园半宽/半深（campus.json meta 427×326）
var _car_homes: Array = [] ## [[pos, yaw], ...] 与 _cars 对应
var _heli_home_pos := Vector3(129, 0, 47)
var _heli_home_yaw := PI / 2.0

var _guard: Node3D ## 门卫根（地面坐标，朝向 +Z 为前方）
var _model: Node3D
var _anim: AnimationPlayer
var _cur_anim := ""
var _bubble: Label3D
var _ebike_visual: Node3D
var _car_visual: Node3D
var _wheels: Array[Node3D] = [] # 程序化轮或 GLB 活动组枢轴
var _light_red: StandardMaterial3D
var _light_blue: StandardMaterial3D
var _black: ColorRect
var _big_text: Label
var _sub_text: Label

static var _box_mesh: BoxMesh
static var _cyl_mesh: CylinderMesh
static var _sphere_mesh: SphereMesh
static var _mat_cache: Dictionary = {}

# ------------------------------------------------------------------ 接口
func setup(player: Player, bike: EBike, heli: Helicopter, cars: Array,
		spawn_pos: Vector3, spawn_yaw_deg: float, enabled: bool) -> void:
	_player = player
	_bike = bike
	_heli = heli
	_cars = cars
	_spawn_pos = spawn_pos
	_spawn_yaw_deg = spawn_yaw_deg
	_enabled = enabled
	var size: Array = Campus.data().get("meta", {}).get("campus_size", [427, 326])
	if size.size() >= 2:
		_half = Vector2(float(size[0]) * 0.5, float(size[1]) * 0.5)
	for car in _cars:
		_car_homes.append([(car as Node3D).global_position, (car as Node3D).rotation.y])
	if _heli != null:
		_heli_home_pos = _heli.global_position
		_heli_home_yaw = _heli.rotation.y
	_build_guard()
	_build_vehicles()
	_build_ui()
	_return_to_post()
	_prev_pos = _effective_pos()
	_prev_inside = _inside_rearm(_prev_pos)

func set_enabled(on: bool) -> void:
	_enabled = on
	if not on and _state == State.CHASE:
		_cancel_chase()
	elif on and _player != null:
		# 在校外开启不立即触发：须先进校再出校（边沿触发）
		_prev_inside = _inside_rearm(_effective_pos())
		_prev_pos = _effective_pos()

func is_enabled() -> bool:
	return _enabled

func is_chasing() -> bool:
	return _state == State.CHASE

## 抓到黑屏期间冻结玩家/载具输入（main._process 查询）。
func is_freezing() -> bool:
	return _state == State.CAUGHT

## 地图传送/复位后调用：取消进行中的追赶，且按新位置重算校内状态，
## 传送本身永不触发彩蛋。黑屏抓回流程中忽略（流程约 4 秒自完成）。
func notify_teleport() -> void:
	if _state == State.CHASE:
		_cancel_chase()
	if _player != null:
		_prev_pos = _effective_pos()
		_prev_inside = _inside_rearm(_prev_pos)
		_player_vel = Vector3.ZERO

# ------------------------------------------------------------------ 判定
func _driving_kind() -> String:
	if _heli != null and _heli.driving:
		return "heli"
	for car in _cars:
		if car.driving:
			return "car"
	if _bike != null and _bike.driving:
		return "bike"
	return ""

func _effective_pos() -> Vector3:
	match _driving_kind():
		"heli":
			return _heli.global_position
		"car":
			for car in _cars:
				if car.driving:
					return (car as Node3D).global_position
		"bike":
			return _bike.global_position
	return _player.global_position if _player != null else Vector3.ZERO

## 越界触发线：围墙外 1.2m（校门通行口 z=163 墙线外约一步触发）。
func _outside_trigger(p: Vector3) -> bool:
	return absf(p.x) > _half.x + 1.2 or absf(p.z) > _half.y + 1.2

## 重新武装线：回到墙内 1m 才算校内（迟滞防边界抖动反复触发）。
func _inside_rearm(p: Vector3) -> bool:
	return absf(p.x) < _half.x - 1.0 and absf(p.z) < _half.y - 1.0

func _process(delta: float) -> void:
	if _player == null or _guard == null:
		return
	var pos := _effective_pos()
	if delta > 0.0001:
		var raw_vel := (pos - _prev_pos) / delta
		if raw_vel.length() < 60.0: # 传送跳变不计入速度估计
			_player_vel = _player_vel.lerp(raw_vel, 1.0 - exp(-6.0 * delta))
	_prev_pos = pos
	match _state:
		State.IDLE:
			if _inside_rearm(pos):
				_prev_inside = true
			elif _enabled and _prev_inside and _outside_trigger(pos):
				_prev_inside = false
				_start_chase()
		State.CHASE:
			if not _staged:
				_update_chase(delta, pos)
		State.CAUGHT:
			if not _staged:
				_update_caught(delta)
	_update_lights()

# ------------------------------------------------------------------ 追赶
func _start_chase() -> void:
	match _driving_kind():
		"heli":
			_mode = "air"
		"car":
			_mode = "car"
		"bike":
			_mode = "bike"
		_:
			_mode = "air" if _player.flying else "foot"
	_state = State.CHASE
	_chase_t = 0.0
	_guard_speed = 0.0
	_bubble_stage = 0
	_guard.global_position = POST_POS # 从门卫室门口冲出
	_apply_mode_visual()
	_show_bubble(_chase_line(0))
	chase_started.emit(_mode)
	print("[Guard] chase started mode=", _mode, " player=", _effective_pos())

func _chase_line(stage: int) -> String:
	if _mode == "air":
		return ["同学！快下来！危险！", "再不下来我报告班主任啦！"][mini(stage, 1)]
	return ["站住！别跑！上课时间往哪跑！", "再跑就记过啦！站住！"][mini(stage, 1)]

func _update_chase(delta: float, pos: Vector3) -> void:
	_chase_t += delta
	var target := Vector3(pos.x, 0.0, pos.z)
	var to := target - _guard.global_position
	to.y = 0.0
	var dist := to.length()
	var dir := to / dist if dist > 0.01 else Vector3(0, 0, 1)
	# 速度公式：玩家远离分量 + 距离/剩余时间 + 余量，始终略快且
	# 约 5 秒收拢；玩家停下/回头则提前接触抓到，横移躲闪由剩余
	# 时间收紧自动提速，5.2 秒强制判定兜底 100%。
	var away := maxf(Vector2(_player_vel.x, _player_vel.z).dot(Vector2(dir.x, dir.z)), 0.0)
	var remaining := maxf(CATCH_TIME - _chase_t, 0.45)
	var min_speed := float({"foot": 6.5, "bike": 9.0, "car": 12.0, "air": 12.0}[_mode])
	var cap := float({"foot": 15.0, "bike": 22.0, "car": 34.0, "air": 36.0}[_mode])
	if dist > 70.0:
		cap = 42.0 # 翻墙/飞出远侧：巡逻速度拉满，仍保证约 5 秒判定
	var want := clampf(away + dist / remaining + 0.6, min_speed, cap)
	var accel := 20.0 if _mode == "foot" else 15.0
	_guard_speed = move_toward(_guard_speed, want, accel * delta)
	_guard.global_position += dir * _guard_speed * delta
	_guard.global_position.y = 0.0
	var target_yaw := atan2(dir.x, dir.z)
	_guard.rotation.y = lerp_angle(_guard.rotation.y, target_yaw,
			1.0 - exp(-7.0 * delta))
	_guard.reset_physics_interpolation()
	_pose_for_mode(_guard_speed)
	if _chase_t > 2.4 and _bubble_stage == 0:
		_bubble_stage = 1
		_show_bubble(_chase_line(1))
	var catch_dist := float({"foot": 1.9, "bike": 2.4, "car": 3.4, "air": 6.0}[_mode])
	var contact := dist <= catch_dist and _chase_t >= 4.7 # 贴近约 5 秒才判定接触
	if _mode == "air":
		contact = dist <= catch_dist and _chase_t >= 4.95 # 地面劝返判定
	if contact or _chase_t >= FORCE_CATCH_TIME:
		_on_caught(pos)

func _on_caught(pos: Vector3) -> void:
	_state = State.CAUGHT
	_caught_t = 0.0
	_teleported = false
	_guard_speed = 0.0
	# 贴到玩家身旁（地面投影）：强制判定时也瞬移到旁侧，不隔空抓人
	var ground := Vector3(pos.x, 0.0, pos.z)
	var side := Vector3(1.7, 0, 0.6) if _mode == "foot" else Vector3(3.2, 0, -1.2)
	if _guard.global_position.distance_to(ground) > side.length() + 1.5:
		_guard.global_position = ground + side
		_guard.reset_physics_interpolation()
	var look := ground - _guard.global_position
	if look.length() > 0.1:
		_guard.rotation.y = atan2(look.x, look.z)
	_pose_for_mode(0.0)
	_show_bubble("抓到你了！跟我回学校！")
	_black.visible = true
	_black.color = Color(0, 0, 0, 0)
	caught.emit(_mode)
	print("[Guard] caught mode=", _mode, " chase_t=", snappedf(_chase_t, 0.01))

func _cancel_chase() -> void:
	_state = State.IDLE
	_guard_speed = 0.0
	_return_to_post()
	print("[Guard] chase cancelled (teleport/reset/disabled)")

# ------------------------------------------------------------------ 抓回
## 时间线：0~0.85s 气泡喊话 → 0.85~1.3s 黑屏淡入 → 1.3s 传送回出生点
## 并亮大字 → 大字停留至 3.6s（2.9~3.6s 黑屏淡出露出生点）→
## 3.6~4.0s 大字淡出 → 结束。
func _update_caught(delta: float) -> void:
	_caught_t += delta
	var t := _caught_t
	if t < 0.85:
		_black.color.a = 0.0
	elif t < 1.3:
		_black.color.a = (t - 0.85) / 0.45
	elif t < 2.9:
		_black.color.a = 1.0
	elif t < 3.6:
		_black.color.a = 1.0 - (t - 2.9) / 0.7
	else:
		_black.color.a = 0.0
	if t >= 1.3 and not _teleported:
		_teleported = true
		_reset_world()
		_big_text.visible = true
		_sub_text.visible = true
		_big_text.modulate.a = 1.0
		_sub_text.modulate.a = 1.0
	if t >= 3.6 and _big_text.visible:
		var a := clampf(1.0 - (t - 3.6) / 0.4, 0.0, 1.0)
		_big_text.modulate.a = a
		_sub_text.modulate.a = a
	if t >= 4.05:
		_state = State.IDLE
		_black.visible = false
		_big_text.visible = false
		_sub_text.visible = false
		_prev_inside = true
		_prev_pos = _effective_pos()
		_player_vel = Vector3.ZERO

## 人回出生点；载具：驾驶中或停在校外的回原停放点（汽车/直升机）或
## 校门内出生点旁（电车为召唤载具无原停放点）；校内停放的不动。
func _reset_world() -> void:
	var bike_was := _bike != null and _bike.driving
	var heli_was := _heli != null and _heli.driving
	var car_was: Array[bool] = []
	for car in _cars:
		car_was.append(bool(car.driving))
	if bike_was:
		_bike.detach_for_teleport()
	if heli_was:
		_heli.detach_for_teleport()
	for i in _cars.size():
		if car_was[i]:
			_cars[i].detach_for_teleport()
	if _player.flying:
		_player.toggle_fly(true)
	_player.teleport(_spawn_pos, _spawn_yaw_deg)
	if _bike != null and _bike.is_spawned() \
			and (bike_was or _outside_trigger(_bike.global_position)):
		_bike.spawn_beside(_player) # 校门内出生点旁
	for i in _cars.size():
		var car := _cars[i] as CharacterBody3D
		if car_was[i] or _outside_trigger(car.global_position):
			var home: Array = _car_homes[i]
			car.global_position = home[0]
			car.rotation.y = float(home[1])
			car.set("_yaw", float(home[1])) # SedanCar 物理帧以 _yaw 写 rotation
			car.set("_speed", 0.0)
			car.velocity = Vector3.ZERO
			car.reset_physics_interpolation()
	if _heli != null and (heli_was or _outside_trigger(_heli.global_position)):
		_heli.global_position = _heli_home_pos
		_heli.rotation.y = _heli_home_yaw
		_heli.set("_yaw", _heli_home_yaw)
		_heli.set("_auto_land", false) # 否则空中缓降逻辑会把飞机拽走
		_heli.set("_rotor_speed", 0.15)
		_heli.velocity = Vector3.ZERO
		_heli.reset_physics_interpolation()
	_return_to_post()
	_bubble.visible = false

func _return_to_post() -> void:
	_mode = "foot"
	_guard.global_position = POST_POS
	var dir := GATE_PASSAGE - POST_POS
	_guard.rotation.y = atan2(dir.x, dir.z)
	_guard.reset_physics_interpolation()
	_apply_mode_visual()
	_pose_for_mode(0.0)
	if _bubble != null:
		_bubble.visible = false

# ------------------------------------------------------------------ 外观
func _apply_mode_visual() -> void:
	_ebike_visual.visible = _mode == "bike"
	_car_visual.visible = _mode in ["car", "air"]
	match _mode:
		"bike":
			_model.position = Vector3(0, 0.58, -0.08)
			_bubble.position = Vector3(0, 2.55, 0)
		"car", "air":
			_model.position = Vector3(0.42, 0.22, -0.12) # 左驾（面朝 +Z 时左侧为 +X），头不穿车顶
			_bubble.position = Vector3(0, 2.75, 0)
		_:
			_model.position = Vector3(0, 0.055, 0)
			_bubble.position = Vector3(0, 2.3, 0)

func _pose_for_mode(speed: float) -> void:
	if _anim == null:
		return
	match _mode:
		"bike", "car", "air":
			_play_anim("Driving" if _anim.has_animation("Driving") else "Sitting_Idle")
			_anim.speed_scale = 1.0
		_:
			if speed > 5.5:
				_play_anim("Sprint")
				_anim.speed_scale = clampf(speed / 7.5, 0.9, 1.9)
			elif speed > 1.8:
				_play_anim("Jog_Fwd")
				_anim.speed_scale = clampf(speed / 2.6, 0.8, 1.6)
			elif speed > 0.2:
				_play_anim("Walk")
				_anim.speed_scale = 1.0
			else:
				_play_anim("Idle")
				_anim.speed_scale = 1.0
	for w in _wheels:
		if w.visible and speed > 0.1:
			w.rotation.x += float(w.get_meta("spin_sign", 1.0)) \
				* speed / 0.34 * get_process_delta_time()

func _play_anim(anim_name: String) -> void:
	if _anim == null or _cur_anim == anim_name:
		return
	if not _anim.has_animation(anim_name):
		return
	_cur_anim = anim_name
	_anim.play(anim_name, 0.18)

func _show_bubble(text: String) -> void:
	_bubble.text = text
	_bubble.visible = true

func _update_lights() -> void:
	if _light_red == null:
		return
	var on := _state == State.CHASE and _mode in ["car", "air"]
	var phase := int(Time.get_ticks_msec() / 220) % 2 == 0
	_light_red.emission_energy_multiplier = 2.6 if on and phase else 0.25
	_light_blue.emission_energy_multiplier = 2.6 if on and not phase else 0.25

static func _mat(c: Color, roughness: float = 0.75, emission: float = 0.0) -> StandardMaterial3D:
	var key := "%s_%.2f_%.2f" % [c.to_html(), roughness, emission]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = roughness
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = emission
	_mat_cache[key] = m
	return m

static func _ensure_meshes() -> void:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 0.5
		_cyl_mesh.bottom_radius = 0.5
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 20
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 16
		_sphere_mesh.rings = 10

func _part(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
		rot: Vector3 = Vector3.ZERO, kind: int = 0, emission: float = 0.0) -> MeshInstance3D:
	_ensure_meshes()
	var mi := MeshInstance3D.new()
	mi.mesh = [_box_mesh, _cyl_mesh, _sphere_mesh][kind]
	mi.material_override = _mat(color, 0.7, emission)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _build_guard() -> void:
	_guard = Node3D.new()
	_guard.name = "Guard"
	add_child(_guard)
	_model = Node3D.new()
	_model.name = "GuardModel"
	_guard.add_child(_model)
	var scene: PackedScene = load(MODEL_PATH)
	var lib := _anim_library()
	if scene != null and lib != null:
		var inst: Node3D = scene.instantiate()
		inst.scale = Vector3.ONE * 0.98 # 约 1.78m 成年男性
		_model.add_child(inst)
		var skeleton: Skeleton3D = null
		var stack: Array = [inst]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is Skeleton3D:
				skeleton = n as Skeleton3D
			if n is MeshInstance3D:
				var mi := n as MeshInstance3D
				if n.name.begins_with("Super"):
					mi.material_override = _uniform_material()
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				else:
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for c in n.get_children():
				stack.append(c)
		_anim = AnimationPlayer.new()
		_anim.name = "GuardAnim"
		inst.add_child(_anim)
		_anim.add_animation_library("", lib)
		if skeleton != null:
			_build_cap(skeleton)
			_build_vest(skeleton, inst.scale.x)
	else:
		_build_fallback_figure()
	_bubble = Label3D.new()
	_bubble.font = WB.system_font()
	_bubble.font_size = 72
	_bubble.pixel_size = 0.0052
	_bubble.modulate = Color(0.07, 0.09, 0.15)
	_bubble.outline_size = 26
	_bubble.outline_modulate = Color(1, 1, 1, 0.95)
	_bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bubble.double_sided = true
	_bubble.position = Vector3(0, 2.3, 0)
	_bubble.visible = false
	_guard.add_child(_bubble)

func _anim_library() -> AnimationLibrary:
	var scene: PackedScene = load(ANIM_PATH)
	if scene == null:
		return null
	var inst: Node = scene.instantiate()
	var lib: AnimationLibrary = null
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is AnimationPlayer:
			var ap := n as AnimationPlayer
			if ap.has_animation_library(""):
				lib = ap.get_animation_library("").duplicate() as AnimationLibrary
				for anim_name in lib.get_animation_list():
					if not anim_name.begins_with("Jump"):
						lib.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
			break
		for c in n.get_children():
			stack.append(c)
	inst.free()
	return lib

## 教师装贴图运行时改色为保安深蓝制服：暖色皮肤保留，冷色衣物按亮度
## 映射到深蓝阶（上衣略亮、裤子/鞋更深），不新增贴图资产。
func _uniform_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = 0.85
	var tex: Texture2D = load(UNIFORM_TEXTURE)
	if tex == null:
		m.albedo_color = NAVY
		return m
	var img := tex.get_image()
	if img == null:
		m.albedo_texture = tex
		return m
	img = img.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	img.resize(256, 256, Image.INTERPOLATE_BILINEAR) # 门卫单人 256 足够，改色循环不卡启动
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var skin := c.r > c.g + 0.07 and c.g > c.b + 0.03 and c.r > 0.35
			if skin:
				continue
			var lum := (c.r + c.g + c.b) / 3.0
			var k := clampf(lum / 0.26, 0.25, 1.6)
			img.set_pixel(x, y, Color(0.10 * k, 0.16 * k, 0.34 * k, c.a))
	img.generate_mipmaps()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

## 保安帽：发盖 + 深蓝帽冠 + 帽檐（面朝 +Z）+ 金色帽徽，挂 Head 骨。
func _build_cap(skeleton: Skeleton3D) -> void:
	var attach := BoneAttachment3D.new()
	attach.bone_name = "Head"
	attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.add_child(attach)
	_part(attach, Vector3(0, 0.115, -0.01), Vector3(0.21, 0.18, 0.235),
			Color.html("#1a1512"), Vector3.ZERO, 2) # 发盖
	_part(attach, Vector3(0, 0.205, 0.005), Vector3(0.235, 0.11, 0.26),
			NAVY, Vector3.ZERO, 1) # 帽冠
	_part(attach, Vector3(0, 0.155, 0.145), Vector3(0.19, 0.018, 0.14),
			NAVY_DARK) # 帽檐
	_part(attach, Vector3(0, 0.215, 0.125), Vector3(0.045, 0.045, 0.02),
			Color.html("#e8b93c"), Vector3.ZERO, 2, 0.3) # 帽徽

## 反光带 + 胸牌：挂脊柱骨（同 NPC 书包基座法），跑动随躯干运动。
func _build_vest(skeleton: Skeleton3D, model_scale: float) -> void:
	var bone := -1
	for bone_name in ["spine_03", "spine_02", "Chest", "chest", "Spine", "spine_01"]:
		bone = skeleton.find_bone(bone_name)
		if bone >= 0:
			break
	if bone < 0:
		return
	var attach := BoneAttachment3D.new()
	attach.bone_name = skeleton.get_bone_name(bone)
	attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.add_child(attach)
	var top_root := Vector3(0, 1.28, 0)
	var rest := skeleton.get_bone_global_rest(bone)
	var base := Node3D.new()
	base.transform = Transform3D(
			rest.basis.inverse().orthonormalized().scaled(Vector3.ONE / model_scale),
			rest.affine_inverse() * (top_root / model_scale))
	attach.add_child(base)
	# 荧光反光横带环绕躯干（前后+两侧），保安背心识别特征
	_part(base, Vector3(0, -0.10, 0.145), Vector3(0.45, 0.075, 0.02), HIVIS, Vector3.ZERO, 0, 0.35)
	_part(base, Vector3(0, -0.10, -0.145), Vector3(0.45, 0.075, 0.02), HIVIS, Vector3.ZERO, 0, 0.35)
	for lr in [-1.0, 1.0]:
		_part(base, Vector3(lr * 0.225, -0.10, 0), Vector3(0.02, 0.075, 0.29), HIVIS, Vector3.ZERO, 0, 0.35)
	_part(base, Vector3(0.13, 0.10, 0.15), Vector3(0.07, 0.09, 0.015),
			Color.html("#e8b93c"), Vector3.ZERO, 0, 0.3) # 胸牌

func _build_fallback_figure() -> void:
	_part(_model, Vector3(0, 1.15, 0), Vector3(0.44, 0.65, 0.26), NAVY)
	_part(_model, Vector3(0, 1.68, 0), Vector3(0.26, 0.3, 0.26), Color.html("#f0c8a0"))
	_part(_model, Vector3(0, 1.86, 0), Vector3(0.3, 0.1, 0.3), NAVY_DARK)
	for lr in [-1.0, 1.0]:
		_part(_model, Vector3(lr * 0.13, 0.42, 0), Vector3(0.16, 0.84, 0.18), NAVY_DARK)
		_part(_model, Vector3(lr * 0.3, 1.12, 0), Vector3(0.12, 0.6, 0.14), NAVY)

# ------------------------------------------------------------------ 载具外观
## 门卫电车（面朝 +Z）：深蓝车身 + 白色尾箱 + 红蓝小警灯，尺寸同玩家电车。
func _build_vehicles() -> void:
	_ebike_visual = Node3D.new()
	_ebike_visual.name = "GuardEBike"
	_guard.add_child(_ebike_visual)
	# 精细版 ebike GLB（车头 -z，转 PI 对齐门卫电车 +z；深蓝车漆+
	# 红蓝警灯保留在尾箱顶，轮组接滚动动画——根节点转 PI 后本地
	# 滚动符号取反）。巡逻车 GLB car 尺寸/坐姿与门卫小车不匹配，
	# 保持程序化。缺失回退程序化电车。
	if BlenderProps.usable("ebike"):
		var inst := BlenderProps.instantiate("ebike")
		inst.rotation.y = PI
		_ebike_visual.add_child(inst)
		BlenderProps.recolor(inst, {"paint": NAVY})
		for gname in ["wheel_f", "wheel_r"]:
			var wheel := BlenderProps.wrap_group(inst, gname)
			if wheel != null:
				wheel.set_meta("spin_sign", -1.0)
				_wheels.append(wheel)
		_part(_ebike_visual, Vector3(-0.12, 1.18, -0.78), Vector3(0.14, 0.07, 0.2),
				Color.html("#e33b3b"), Vector3.ZERO, 0, 0.6)
		_part(_ebike_visual, Vector3(0.12, 1.18, -0.78), Vector3(0.14, 0.07, 0.2),
				Color.html("#2b6fe3"), Vector3.ZERO, 0, 0.6)
	else:
		var dark := Color.html("#1c1e22")
		var chrome := Color.html("#c8ccd2")
		for wz in [0.62, -0.58]:
			var wheel := _part(_ebike_visual, Vector3(0, 0.31, wz),
					Vector3(0.11, 0.62, 0.62), dark, Vector3(0, 0, PI / 2), 1)
			_wheels.append(wheel)
			_part(_ebike_visual, Vector3(0, 0.31, wz), Vector3(0.14, 0.2, 0.2),
					chrome, Vector3(0, 0, PI / 2), 1)
		_part(_ebike_visual, Vector3(0, 0.72, 0.58), Vector3(0.07, 0.85, 0.07),
				chrome, Vector3(deg_to_rad(-14), 0, 0)) # 前叉
		_part(_ebike_visual, Vector3(0, 0.98, 0.52), Vector3(0.34, 0.42, 0.22),
				NAVY, Vector3(deg_to_rad(-10), 0, 0)) # 车头罩
		_part(_ebike_visual, Vector3(0, 1.02, 0.65), Vector3(0.2, 0.16, 0.06),
				Color.html("#fff3b0"), Vector3.ZERO, 0, 0.8) # 车灯
		_part(_ebike_visual, Vector3(0, 1.18, 0.46), Vector3(0.58, 0.045, 0.045), dark) # 车把
		for lr in [-1.0, 1.0]:
			_part(_ebike_visual, Vector3(lr * 0.3, 1.32, 0.46), Vector3(0.025, 0.26, 0.025), chrome)
			_part(_ebike_visual, Vector3(lr * 0.33, 1.47, 0.46), Vector3(0.17, 0.12, 0.03), dark)
		_part(_ebike_visual, Vector3(0, 0.3, 0.05), Vector3(0.4, 0.07, 0.62), dark) # 脚踏板
		_part(_ebike_visual, Vector3(0, 0.52, -0.32), Vector3(0.42, 0.5, 0.72), NAVY) # 车身
		_part(_ebike_visual, Vector3(0, 0.86, -0.3), Vector3(0.4, 0.14, 0.78), dark) # 座椅
		_part(_ebike_visual, Vector3(0, 0.98, -0.78), Vector3(0.42, 0.34, 0.4),
				Color.html("#f2f2f2")) # 白色尾箱
		_part(_ebike_visual, Vector3(-0.12, 1.18, -0.78), Vector3(0.14, 0.07, 0.2),
				Color.html("#e33b3b"), Vector3.ZERO, 0, 0.6)
		_part(_ebike_visual, Vector3(0.12, 1.18, -0.78), Vector3(0.14, 0.07, 0.2),
				Color.html("#2b6fe3"), Vector3.ZERO, 0, 0.6)
		_part(_ebike_visual, Vector3(0, 0.72, -0.98), Vector3(0.24, 0.1, 0.05),
				Color.html("#d92b2b"), Vector3.ZERO, 0, 0.6) # 尾灯
	_build_patrol_car()

## 保安巡逻车（面朝 +Z）：白车身深蓝腰线 + 透明车窗（可见门卫驾驶）
## + 车顶红蓝警灯（追赶时交替闪烁）+ 车侧「保安巡逻」字。
func _build_patrol_car() -> void:
	_car_visual = Node3D.new()
	_car_visual.name = "GuardPatrolCar"
	_guard.add_child(_car_visual)
	var white := Color.html("#eef0f2")
	var dark := Color.html("#1c1e22")
	_part(_car_visual, Vector3(0, 0.55, 0), Vector3(1.85, 0.62, 4.5), white) # 下车身
	_part(_car_visual, Vector3(0, 0.62, 0), Vector3(1.88, 0.2, 4.52), NAVY) # 腰线
	_part(_car_visual, Vector3(0, 0.92, 1.55), Vector3(1.8, 0.16, 1.3), white) # 引擎盖
	_part(_car_visual, Vector3(0, 0.92, -1.8), Vector3(1.8, 0.16, 0.9), white) # 后备箱盖
	# 座舱：立柱 + 车顶 + 透明玻璃（驾驶员可见）
	for px in [-0.86, 0.86]:
		for pz in [0.95, -1.05]:
			_part(_car_visual, Vector3(px, 1.2, pz), Vector3(0.09, 0.62, 0.09), NAVY)
	_part(_car_visual, Vector3(0, 1.54, -0.05), Vector3(1.8, 0.09, 2.2), white) # 车顶
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.45, 0.65, 0.8, 0.32)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.15
	for spec in [[Vector3(0, 1.22, 1.0), Vector3(1.66, 0.58, 0.04)],
			[Vector3(0, 1.22, -1.1), Vector3(1.66, 0.58, 0.04)],
			[Vector3(-0.9, 1.22, -0.05), Vector3(0.04, 0.58, 2.0)],
			[Vector3(0.9, 1.22, -0.05), Vector3(0.04, 0.58, 2.0)]]:
		var g := _part(_car_visual, spec[0], spec[1], Color.WHITE)
		g.material_override = glass
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 座椅 + 方向盘（左驾 +X 侧）
	for sx in [0.42, -0.42]:
		_part(_car_visual, Vector3(sx, 0.62, -0.35), Vector3(0.55, 0.18, 0.55),
				Color.html("#3a4a63"))
		_part(_car_visual, Vector3(sx, 0.98, -0.62), Vector3(0.55, 0.62, 0.14),
				Color.html("#3a4a63"))
	_part(_car_visual, Vector3(0.42, 1.02, 0.62), Vector3(0.42, 0.42, 0.05),
			dark, Vector3(deg_to_rad(65), 0, 0), 1) # 方向盘
	# 车轮 + 灯具
	for wx in [-0.84, 0.84]:
		for wz in [1.45, -1.45]:
			var wheel := _part(_car_visual, Vector3(wx, 0.34, wz),
					Vector3(0.24, 0.68, 0.68), dark, Vector3(0, 0, PI / 2), 1)
			_wheels.append(wheel)
			_part(_car_visual, Vector3(wx, 0.34, wz), Vector3(0.26, 0.34, 0.34),
					Color.html("#c8ccd2"), Vector3(0, 0, PI / 2), 1)
	for lx in [-0.62, 0.62]:
		_part(_car_visual, Vector3(lx, 0.72, 2.26), Vector3(0.42, 0.18, 0.05),
				Color.html("#fff3b0"), Vector3.ZERO, 0, 0.9)
		_part(_car_visual, Vector3(lx, 0.72, -2.26), Vector3(0.42, 0.18, 0.05),
				Color.html("#d92b2b"), Vector3.ZERO, 0, 0.7)
	_part(_car_visual, Vector3(0, 0.5, 2.26), Vector3(0.9, 0.22, 0.05), dark) # 格栅
	# 车顶红蓝警灯
	_part(_car_visual, Vector3(0, 1.62, -0.05), Vector3(1.1, 0.07, 0.34), dark)
	var red := _part(_car_visual, Vector3(-0.28, 1.72, -0.05),
			Vector3(0.52, 0.14, 0.3), Color.html("#e33b3b"), Vector3.ZERO, 0, 0.4)
	var blue := _part(_car_visual, Vector3(0.28, 1.72, -0.05),
			Vector3(0.52, 0.14, 0.3), Color.html("#2b6fe3"), Vector3.ZERO, 0, 0.4)
	_light_red = (red.material_override as StandardMaterial3D).duplicate()
	red.material_override = _light_red
	_light_blue = (blue.material_override as StandardMaterial3D).duplicate()
	blue.material_override = _light_blue
	for lr in [-1.0, 1.0]:
		var label := Label3D.new()
		label.text = "保安巡逻"
		label.font = WB.system_font()
		label.font_size = 96
		label.pixel_size = 0.0032
		label.modulate = Color.WHITE
		label.outline_size = 10
		label.outline_modulate = NAVY
		label.position = Vector3(lr * 0.96, 0.62, -0.2)
		label.rotation.y = lr * PI / 2.0
		_car_visual.add_child(label)

# ------------------------------------------------------------------ UI
func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 30 # 高于 HUD/设置，黑屏盖住全部界面
	add_child(layer)
	_black = ColorRect.new()
	_black.color = Color(0, 0, 0, 0)
	_black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_black.mouse_filter = Control.MOUSE_FILTER_STOP # 黑屏期挡住按钮防误触传送
	_black.visible = false
	layer.add_child(_black)
	_big_text = Label.new()
	_big_text.text = "叫你逃学，好好学习"
	_big_text.set_anchors_preset(Control.PRESET_FULL_RECT)
	_big_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_big_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_big_text.add_theme_font_override("font", WB.system_font())
	_big_text.add_theme_font_size_override("font_size", 76)
	_big_text.add_theme_color_override("font_color", Color.WHITE)
	_big_text.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_big_text.add_theme_constant_override("shadow_offset_x", 3)
	_big_text.add_theme_constant_override("shadow_offset_y", 3)
	_big_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_big_text.visible = false
	layer.add_child(_big_text)
	_sub_text = Label.new()
	_sub_text.text = "门卫把你带回了学校"
	_sub_text.set_anchors_preset(Control.PRESET_CENTER)
	_sub_text.position = Vector2(-300, 70)
	_sub_text.size = Vector2(600, 40)
	_sub_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_text.add_theme_font_override("font", WB.system_font())
	_sub_text.add_theme_font_size_override("font_size", 28)
	_sub_text.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	_sub_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sub_text.visible = false
	layer.add_child(_sub_text)

# ------------------------------------------------------------------ 截图摆拍
## main --shot=guard* 校验用：摆出追赶帧/大字帧，冻结时间线只播动画。
func stage_screenshot(kind: String) -> void:
	_staged = true
	if kind == "guard_text":
		_state = State.CAUGHT
		_player.teleport(_spawn_pos, _spawn_yaw_deg)
		_return_to_post()
		_black.visible = true
		_black.color = Color(0, 0, 0, 0.62)
		_big_text.visible = true
		_sub_text.visible = true
		return
	_mode = {"guard_bike": "bike", "guard_car": "car",
			"guard_air": "air"}.get(kind, "foot")
	_state = State.CHASE
	_chase_t = 3.2
	# 摆拍构图：玩家校门外、门卫自校门方向追来（正面入镜，校门作背景）
	_player.teleport(Vector3(-40.5, 0.3, 176.5), 0.0)
	_guard.global_position = Vector3(-43.4, 0, 172.6) if _mode == "foot" \
			else Vector3(-44.0, 0, 171.4)
	_guard.rotation.y = 0.5 # 朝东南追向玩家（模型 +Z 为前方）
	_guard.reset_physics_interpolation()
	_apply_mode_visual()
	_pose_for_mode(9.0)
	_show_bubble(_chase_line(0))
